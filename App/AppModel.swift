import Foundation
import CryptoKit
import Combine
import RideCurrentCore

struct ControllerState {
    var message: String = "扫描附近的车辆，选择序列号进行配对"
    var name: String? = nil
    var manual: Bool = false
    var ready: Bool = false
    var reading: Int? = nil
    var target: Int? = nil
    var info = VehicleInfo()
    var originals: [RideField: Int] = [:]

    var editable: Bool { ready && reading != nil }
    var canWrite: Bool { editable && target != nil && target != reading }
}

final class MainTimer: RideTimer {
    private var token = 0

    func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) {
        token += 1
        let current = token
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.token == current else { return }
            action()
        }
    }

    func clear() {
        token += 1
    }
}

final class AppModel: ObservableObject {
    @Published var state = ControllerState()
    @Published var candidates: [VehicleCandidate] = []
    @Published var scanning = false
    @Published var scanError: String? = nil
    @Published var scanMessage = "正在扫描附近车辆…"

    private var session: VehicleSession?
    private var key: [UInt8]?
    private var originals: [RideField: Int] = [:]
    private var connectionToken: UUID?
    private let defaults = UserDefaults.standard

    private func storageID(_ name: String) -> String {
        let digest = SHA256.hash(data: Data(name.uppercased().utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func loadOriginals(_ name: String) -> [RideField: Int] {
        let id = storageID(name)
        var result: [RideField: Int] = [:]
        for field in [RideField.dis, .profile] {
            if defaults.object(forKey: "original-\(id)-\(field.rawValue)") != nil {
                let raw = defaults.integer(forKey: "original-\(id)-\(field.rawValue)")
                if field.voltage(raw) != nil { result[field] = raw }
            }
        }
        return result
    }

    private func sync(_ message: String) {
        let session = self.session
        let ready = session?.ready == true
        let target: Int?
        if ready, let reading = session?.reading {
            target = min(max(reading, CurrentRegister.range.lowerBound), CurrentRegister.range.upperBound)
        } else if session == nil {
            target = nil
        } else {
            target = state.target
        }
        state = ControllerState(
            message: message,
            name: session?.name,
            manual: key != nil,
            ready: ready,
            reading: session?.reading,
            target: target,
            info: session?.info ?? VehicleInfo(),
            originals: originals
        )
    }

    func show(_ message: String) {
        sync(message)
    }

    @discardableResult
    func changeKey(_ text: String?) -> Bool {
        if let text {
            guard !text.isEmpty,
                  text.range(of: "(?i)^([0-9a-f]{32}){1,2}$", options: .regularExpression) != nil else {
                return false
            }
            key = Hex.decode(text)
        } else {
            key = nil
        }
        show(key == nil ? "下次连接时使用车端按键配对" : "下次连接时使用自定义密钥")
        return true
    }

    func connect(_ candidate: VehicleCandidate) {
        if session != nil { return }
        let token = UUID()
        connectionToken = token
        originals = loadOriginals(candidate.name)
        let link = BluetoothHub.shared.makeTransport(for: candidate)
        let session = VehicleSession(
            name: candidate.name,
            key: key,
            link: link,
            timer: MainTimer(),
            update: { [weak self] message in self?.show(message) },
            disconnected: { [weak self] message in
                guard let self, self.connectionToken == token else { return }
                self.session = nil
                self.connectionToken = nil
                self.originals = [:]
                self.show(message)
            },
            backup: { [weak self] info, done in
                self?.saveBackup(info, name: candidate.name, token: token, done: done)
            }
        )
        self.session = session
        sync("正在连接车辆…")
        session.connect()
    }

    private func saveBackup(_ info: VehicleInfo, name: String, token: UUID, done: @escaping (Bool) -> Void) {
        let id = storageID(name)
        for field in [RideField.dis, .profile] {
            guard let raw = info[field], field.voltage(raw) != nil else { continue }
            let key = "original-\(id)-\(field.rawValue)"
            if defaults.object(forKey: key) == nil {
                defaults.set(raw, forKey: key)
            }
        }
        let snapshot = "\(Int(Date().timeIntervalSince1970 * 1000)) \(info.values) \(info.scanned)"
        defaults.set(snapshot, forKey: "snapshot-\(id)")
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connectionToken == token else {
                done(false)
                return
            }
            self.originals = self.loadOriginals(name)
            done(true)
        }
    }

    func select(_ value: Int) {
        guard state.editable, CurrentRegister.range.contains(value) else { return }
        state.target = value
    }

    func apply(target: Int) {
        guard state.canWrite, state.target == target else { return }
        session?.applyCurrent(target)
    }

    func refresh() {
        session?.refresh()
    }

    func calibrate(_ change: Calibration) {
        guard state.ready else { return }
        session?.calibrate(change)
    }

    func disconnect() {
        session?.close()
    }

    func startScan() {
        candidates = []
        scanError = nil
        scanning = true
        scanMessage = "正在扫描附近车辆…"
        BluetoothHub.shared.startScan(
            found: { [weak self] candidate in
                self?.candidates.append(candidate)
                self?.scanMessage = "选择车辆序列号"
            },
            finished: { [weak self] error in
                guard let self else { return }
                self.scanning = false
                if let error {
                    self.scanError = error
                    self.scanMessage = error
                    self.show(error)
                } else {
                    self.scanError = nil
                    self.scanMessage = self.candidates.isEmpty ? "未找到车辆，请靠近后重试" : "选择车辆序列号"
                }
            }
        )
    }

    func stopScan() {
        BluetoothHub.shared.stopScan()
        scanning = false
        scanError = nil
    }

    func diagnoseText() -> String {
        let s = state
        var lines: [String] = ["模块 / 寄存器　原始值"]
        func hexValue(_ v: Int?) -> String { v.map { String(format: "0x%02X", $0) } ?? "—" }
        for f in RideField.basic {
            lines.append("\(f.label)  \(String(format: "%02X/%02X", f.module, f.index))　\(hexValue(s.info[f]))")
        }
        if s.info.needsScan {
            lines.append("")
            lines.append("容量扫描 · 三次中至少两次一致")
            for f in RideField.scan {
                lines.append("\(hexValue(f.index))　\(hexValue(s.info.scanned[f]))")
            }
        }
        lines.append("")
        lines.append(s.detail(.dis))
        lines.append(s.detail(.profile))
        return lines.joined(separator: "\n")
    }
}

extension ControllerState {
    func detail(_ field: RideField) -> String {
        var text = "\(field.label)　\(field.describe(info[field]))"
        if let original = originals[field] {
            text += "\n首次备份　\(field.describe(original))"
        }
        if ready, let name, let blocked = info.blocked(name: name, field: field) {
            text += "\n只读：\(blocked)"
        }
        return text
    }

    func canEdit(_ field: RideField) -> Bool {
        ready && name != nil && info.blocked(name: name ?? "", field: field) == nil
    }

    var restorable: [Calibration] {
        originals.map { Calibration(field: $0.key, target: $0.value) }
            .filter { ready && name != nil && $0.allowed(name: name ?? "", info: info) }
    }

    var summary: String {
        func unit(_ f: RideField, _ suffix: String) -> String {
            info[f].map { "\($0) \(suffix)" } ?? "—"
        }
        func percent(_ f: RideField) -> String {
            guard let v = info[f], (0...100).contains(v) else { return "—" }
            return "\(v)%"
        }
        func version(_ f: RideField) -> String {
            guard let v = info[f] else { return "—" }
            return "\((v >> 8) & 15).\((v >> 4) & 15).\(v & 15)"
        }
        let dis = RideField.dis.voltage(info[.dis])
        let nominal = dis ?? info.estimatedVoltage
        let meter = RideField.profile.voltage(info[.profile])
        var lines: [String] = []
        lines.append("仪表电量  \(percent(.battery))　计量电量  \(percent(.soc))")
        if let volts = info[.volts] {
            lines.append("铅酸电压  \(Double(volts) / 100.0) V")
        } else {
            lines.append("铅酸电压  —")
        }
        lines.append("仪表档位  \(nominal.map { "\($0) V" } ?? "—")\(dis == nil && nominal != nil ? "（推算）" : "")")
        lines.append("计量档位  \(RideField.profile.describe(info[.profile]))")
        if let nominal, let meter, nominal != meter {
            lines.append("注意：仪表与计量电压档不一致")
        }
        lines.append("计量容量  \(unit(.core, "mAh"))")
        if let compatible = info.compatibleCapacity {
            lines.append("兼容扫描  \(compatible) mAh")
        }
        lines.append("剩余容量  \(unit(.remain, "mAh")) · \(unit(.energy, "Wh"))")
        lines.append("电流上限  \(reading.map { "\($0) A" } ?? "—")")
        lines.append("")
        lines.append("仪表  \(version(.dash))　计量  \(version(.meter))")
        lines.append("彩屏  \(version(.color))　中控  \(version(.center))")
        lines.append("计量通信  \(info.mode ?? (ready ? "不支持写入" : "—"))")
        return lines.joined(separator: "\n")
    }
}