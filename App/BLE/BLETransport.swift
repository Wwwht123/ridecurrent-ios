import Foundation
import CoreBluetooth
import RideCurrentCore

struct VehicleCandidate: Identifiable {
    let id: UUID
    let name: String
    let peripheral: CBPeripheral

    var display: String {
        "\(name)\n\(id.uuidString.prefix(8))…"
    }
}

final class BluetoothHub: NSObject, CBCentralManagerDelegate {
    static let shared = BluetoothHub()
    static let serviceUUID = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    static let txUUID = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    static let rxUUID = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

    private(set) var central: CBCentralManager!
    private var seen = Set<UUID>()
    private var scanWork: DispatchWorkItem?
    private var scanActive = false
    private var found: ((VehicleCandidate) -> Void)?
    private var finished: ((String?) -> Void)?
    private weak var activeTransport: BLETransport?

    private override init() {
        super.init()
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: true]
        )
    }

    func startScan(found: @escaping (VehicleCandidate) -> Void, finished: @escaping (String?) -> Void) {
        stopScan()
        seen.removeAll()
        self.found = found
        self.finished = finished
        scanActive = true
        if central.state == .poweredOn {
            beginScan()
        } else if central.state == .poweredOff || central.state == .unauthorized || central.state == .unsupported {
            finishScan("无法扫描，请检查蓝牙和权限")
        }
        // .unknown / .resetting：等待 centralManagerDidUpdateState 回调后再开始扫描
    }

    func stopScan() {
        scanActive = false
        scanWork?.cancel()
        scanWork = nil
        found = nil
        finished = nil
        if central.state == .poweredOn {
            central.stopScan()
        }
    }

    private func beginScan() {
        guard scanActive, central.state == .poweredOn else { return }
        central.stopScan()
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        let work = DispatchWorkItem { [weak self] in
            self?.finishScan(nil)
        }
        scanWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    private func finishScan(_ error: String?) {
        guard scanActive else { return }
        scanActive = false
        scanWork?.cancel()
        scanWork = nil
        if central.state == .poweredOn {
            central.stopScan()
        }
        let callback = finished
        found = nil
        finished = nil
        callback?(error)
    }

    func makeTransport(for candidate: VehicleCandidate) -> BLETransport {
        let transport = BLETransport(central: central, peripheral: candidate.peripheral)
        activeTransport = transport
        return transport
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard scanActive else { return }
        switch central.state {
        case .poweredOn:
            beginScan()
        case .poweredOff, .unauthorized, .unsupported:
            finishScan("无法扫描，请检查蓝牙和权限")
        case .resetting, .unknown:
            break
        @unknown default:
            finishScan("蓝牙扫描失败 (\(central.state.rawValue))")
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard scanActive else { return }
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = (advertised?.isEmpty == false ? advertised : nil) ?? peripheral.name
        guard let name, name.count == 14 else { return }
        let id = peripheral.identifier
        guard seen.insert(id).inserted else { return }
        found?(VehicleCandidate(id: id, name: name, peripheral: peripheral))
    }

    // CBCentralManager 的 delegate 是 BluetoothHub；把连接事件转发给当前 BLE 传输层。
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        activeTransport?.centralManager(central, didConnect: peripheral)
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        activeTransport?.centralManager(central, didFailToConnect: peripheral, error: error)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        activeTransport?.centralManager(central, didDisconnectPeripheral: peripheral, error: error)
    }
}

final class BLETransport: NSObject, RideTransport, CBPeripheralDelegate {
    private let central: CBCentralManager
    private let peripheral: CBPeripheral
    private weak var listener: RideTransportListener?
    private var tx: CBCharacteristic?
    private var rx: CBCharacteristic?
    private var writeQueue: [[UInt8]] = []
    private var writeType: CBCharacteristicWriteType = .withResponse
    private var waitingForReady = false

    init(central: CBCentralManager, peripheral: CBPeripheral) {
        self.central = central
        self.peripheral = peripheral
        super.init()
    }

    func connect(listener: RideTransportListener) {
        self.listener = listener
        peripheral.delegate = self
        if peripheral.state == .connected {
            peripheral.discoverServices([BluetoothHub.serviceUUID])
        } else {
            central.connect(peripheral, options: nil)
        }
    }

    func send(_ packet: [UInt8]) {
        writeQueue.append(packet)
        if writeQueue.count == 1 {
            writeNext()
        }
    }

    func close() {
        listener = nil
        waitingForReady = false
        writeQueue.removeAll()
        tx = nil
        rx = nil
        peripheral.delegate = nil
        if peripheral.state != .disconnected {
            central.cancelPeripheralConnection(peripheral)
        }
    }

    private func fail(_ reason: String) {
        let callback = listener
        listener = nil
        waitingForReady = false
        writeQueue.removeAll()
        callback?.failed(reason)
    }

    private func writeNext() {
        guard !writeQueue.isEmpty, !waitingForReady else { return }
        guard let tx = tx, peripheral.state == .connected else {
            fail("BLE 写入通道不可用")
            return
        }
        let packet = writeQueue[0]
        let canWriteWithoutResponse = tx.properties.contains(.writeWithoutResponse)
        let limit = peripheral.maximumWriteValueLength(for: .withoutResponse)
        let useNoResponse = canWriteWithoutResponse && packet.count <= limit
        if !useNoResponse && !tx.properties.contains(.write) {
            fail("BLE 单包长度不足（最大 \(limit) 字节）")
            return
        }
        if useNoResponse && !peripheral.canSendWriteWithoutResponse {
            waitingForReady = true
            return
        }
        writeType = useNoResponse ? .withoutResponse : .withResponse
        peripheral.writeValue(Data(packet), for: tx, type: writeType)
        if writeType == .withoutResponse {
            writeQueue.removeFirst()
            if writeQueue.isEmpty {
                listener?.sent()
            } else {
                writeNext()
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        peripheral.discoverServices([BluetoothHub.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        fail(error?.localizedDescription ?? "连接失败")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if listener != nil {
            fail("连接已断开")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            fail(error.localizedDescription)
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == BluetoothHub.serviceUUID }) else {
            fail("未找到控制器服务")
            return
        }
        peripheral.discoverCharacteristics([BluetoothHub.txUUID, BluetoothHub.rxUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            fail(error.localizedDescription)
            return
        }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == BluetoothHub.txUUID { tx = characteristic }
            if characteristic.uuid == BluetoothHub.rxUUID { rx = characteristic }
        }
        guard let tx = tx, let rx = rx else {
            fail("控制器不提供所需的 BLE 服务")
            return
        }
        writeType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            fail(error.localizedDescription)
            return
        }
        guard characteristic.uuid == BluetoothHub.rxUUID else { return }
        if characteristic.isNotifying {
            listener?.connected()
        } else {
            fail("通知通道未开启")
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            fail(error.localizedDescription)
            return
        }
        guard characteristic.uuid == BluetoothHub.rxUUID, let value = characteristic.value else { return }
        listener?.received([UInt8](value))
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === self.peripheral, waitingForReady else { return }
        waitingForReady = false
        writeNext()
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        if let error {
            fail(error.localizedDescription)
            return
        }
        guard !writeQueue.isEmpty else { return }
        writeQueue.removeFirst()
        if writeQueue.isEmpty {
            listener?.sent()
        } else {
            writeNext()
        }
    }
}