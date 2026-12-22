import XCTest
@testable import RideCurrentCore

final class VehicleSessionTests: XCTestCase {
    private let vehicleName = "ABCDEFGHIJKLMN"
    private let key = Hex.decode("101112131415161718191a1b1c1d1e1f")
    private let hello = Hex.decode("5aa51ecdc3117dc1402b59eedfeb09765da778c5f0447280036a1eaf9caa46371ee63f84b3000001fb0000")
    private let readingFrame = Hex.decode("5aa502637936aa5eaff162be860005")

    private final class MockTransport: RideTransport {
        var sent: [[UInt8]] = []
        var closed = false
        weak var listener: RideTransportListener?

        func connect(listener: RideTransportListener) {
            self.listener = listener
            listener.connected()
        }

        func send(_ packet: [UInt8]) {
            sent.append(packet)
        }

        func close() {
            closed = true
        }
    }

    private final class MockTimer: RideTimer {
        var tasks: [Double: () -> Void] = [:]

        func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) {
            tasks[delay] = action
        }

        func clear() {
            tasks.removeAll()
        }
    }

    private var transport: MockTransport!
    private var timer: MockTimer!
    private var status = ""
    private var backup: ((VehicleInfo, @escaping (Bool) -> Void) -> Void)?

    override func setUp() {
        super.setUp()
        transport = MockTransport()
        timer = MockTimer()
        status = ""
        backup = nil
    }

    private func tick(_ ms: Double) throws {
        let action = try XCTUnwrap(timer.tasks.removeValue(forKey: ms / 1000.0), "缺少 \(ms)ms 定时任务")
        action()
    }

    private func makeSession(password: [UInt8]?) -> VehicleSession {
        let session = VehicleSession(
            name: vehicleName,
            key: password,
            link: transport,
            timer: timer,
            update: { [weak self] in self?.status = $0 },
            disconnected: { [weak self] in self?.status = $0 },
            backup: backup
        )
        return session
    }

    private func start(password: [UInt8]?) throws -> VehicleSession {
        let session = makeSession(password: password)
        session.connect()
        XCTAssertEqual(transport.sent.count, 1)
        XCTAssertEqual(transport.sent[0], Hex.decode("5aa500f7f9117d000062ff0000"))
        session.received(Array(hello.prefix(12)))
        session.received(Array(hello.dropFirst(12)))
        return session
    }

    private func authenticate() throws -> VehicleSession {
        let session = try start(password: key)
        XCTAssertEqual(transport.sent.last, Hex.decode("5aa50e2329a80a0d344724ae27778e80d2c76b53be841189b60002"))
        session.received(Hex.decode("5aa500401c10488b2f4c750003"))
        XCTAssertEqual(transport.sent.last, Hex.decode("5aa5015023574fa65b442f640004"))
        return session
    }

    func testWriteRequiresMatchingReadback() throws {
        let session = try authenticate()
        session.received(readingFrame)
        XCTAssertEqual(session.reading, 50)
        for target in [39, 50, 86] { session.applyCurrent(target) }
        XCTAssertEqual(transport.sent.count, 3)
        session.applyCurrent(51)
        XCTAssertEqual(transport.sent.last, Hex.decode("5aa50271898c2652319a99048c0006"))
        session.sent()
        session.received(Hex.decode("5aa5007d2f3a2bd76c1f240007"))
        XCTAssertFalse(session.ready)
        try tick(450)
        XCTAssertEqual(transport.sent.last, Hex.decode("5aa501a351c964ce6a04fe970008"))
        session.received(Hex.decode("5aa502af4ac57b1c4372a0f2ac0009"))
        XCTAssertTrue(session.ready)
        XCTAssertEqual(session.reading, 51)
        XCTAssertTrue(status.contains("已写入并核对"))
    }

    func testBadTagAndReplayCannotEnableWriting() throws {
        let session = try authenticate()
        var bad = readingFrame
        bad[6] = 0
        session.received(bad)
        XCTAssertNil(session.reading)
        session.received(readingFrame)
        session.refresh()
        session.received(readingFrame)
        try tick(6000)
        XCTAssertNil(session.reading)
        XCTAssertTrue(session.ready)
        session.applyCurrent(55)
        XCTAssertEqual(transport.sent.count, 4)
    }

    func testPhysicalConfirmationTransitionsToNewKey() throws {
        let session = try start(password: nil)
        for _ in 0..<3 { try tick(510) }
        let peer = RideProtocol(name: vehicleName)
        _ = try peer.identify(hello)
        peer.session(peer.identity)
        let packet = try XCTUnwrap(transport.sent.last)
        let request = try XCTUnwrap(peer.open(packet))
        XCTAssertEqual(Array(request.prefix(7)), Hex.decode("5aa5203e045c00"))
        session.received(peer.seal(Hex.decode("5aa500043e5c00")))
        XCTAssertFalse(session.ready)
        session.received(peer.seal(Hex.decode("5aa500043e5c01")))
        peer.session(Array(request[7..<39]))
        XCTAssertEqual(peer.open(try XCTUnwrap(transport.sent.last)), Hex.decode("5aa50e3e045d00") + Array(vehicleName.utf8))
        session.received(peer.seal(Hex.decode("5aa500043e5d01")))
        session.received(peer.seal(Hex.decode("5aa502013e04a63200")))
        XCTAssertEqual(session.reading, 50)
        XCTAssertTrue(session.ready)
    }

    func testLateConfirmationCannotReviveTimedOutSession() throws {
        let session = try start(password: nil)
        for _ in 0..<3 { try tick(510) }
        try tick(60000)
        XCTAssertTrue(transport.closed)
        session.received(hello)
        XCTAssertTrue(timer.tasks.isEmpty)
        XCTAssertEqual(transport.sent.count, 5)
    }

    private func peerSession() throws -> RideProtocol {
        let peer = RideProtocol(name: vehicleName)
        _ = try peer.identify(hello)
        peer.session(key)
        return peer
    }

    private func reply(_ session: VehicleSession, _ peer: RideProtocol, raw: Int) throws {
        let packet = try XCTUnwrap(transport.sent.last)
        let request = try XCTUnwrap(peer.open(packet))
        let width = Int(request[7])
        var response: [UInt8] = [90, 165, UInt8(width), request[4], 62, 4, request[6], UInt8(raw & 0xFF)]
        if width != 1 {
            response.append(UInt8((raw >> 8) & 0xFF))
        }
        session.received(peer.seal(response))
    }

    private func readInfo(_ session: VehicleSession, _ peer: RideProtocol, dis: Int = 0x51, profile: Int = 0, capacity: Int = 20000) throws {
        let values = [profile, 80, capacity, 0x259, 720, 10000, 80, 7200, 0x429, 0x155, 0x5CA, dis]
        for value in values { try reply(session, peer, raw: value) }
    }

    func testDashboardRequiresFreshSnapshotAndTwoReadbacksEvenWithoutAck() throws {
        var saved: VehicleInfo?
        backup = { snapshot, done in
            saved = snapshot
            done(true)
        }
        let session = try authenticate()
        let peer = try peerSession()
        session.received(readingFrame)
        try readInfo(session, peer)
        XCTAssertTrue(session.ready)
        XCTAssertFalse(Calibration(field: .dis, target: 0xC2).allowed(name: vehicleName, info: session.info))
        XCTAssertFalse(Calibration(field: .dis, target: 0x52).allowed(name: "N123", info: session.info))
        session.calibrate(Calibration(field: .dis, target: 0x52))
        try readInfo(session, peer)
        XCTAssertEqual(saved?[.dis], 0x51)
        XCTAssertEqual(peer.open(try XCTUnwrap(transport.sent.last)), Hex.decode("5AA5023E0102925200"))
        session.sent()
        try tick(2200)
        try reply(session, peer, raw: 0x51)
        try tick(1000)
        try reply(session, peer, raw: 0x52)
        XCTAssertFalse(session.ready)
        try tick(3000)
        try readInfo(session, peer, dis: 0x52)
        XCTAssertTrue(session.ready)
        XCTAssertTrue(status.contains("已回读核对"))
    }

    func testChangedConfigurationOrFailedBackupCancelsBeforeSending() throws {
        backup = { _, done in done(false) }
        let session = try authenticate()
        let peer = try peerSession()
        session.received(readingFrame)
        try readInfo(session, peer)
        session.calibrate(Calibration(field: .dis, target: 0x52))
        try readInfo(session, peer, dis: 0x53)
        XCTAssertTrue(status.contains("重新确认"))
        session.calibrate(Calibration(field: .profile, target: 0x52))
        try readInfo(session, peer, dis: 0x53)
        XCTAssertTrue(status.contains("备份失败"))
        XCTAssertTrue(session.ready)
    }

    func testProfileWriteVerifiesSpecial48VoltCapacity() throws {
        backup = { _, done in done(true) }
        let session = try authenticate()
        let peer = try peerSession()
        session.received(readingFrame)
        try readInfo(session, peer)
        session.calibrate(Calibration(field: .profile, target: 0x52))
        try readInfo(session, peer)
        XCTAssertEqual(peer.open(try XCTUnwrap(transport.sent.last)), Hex.decode("5AA5013E10020052"))
        session.sent()
        try tick(2400)
        try reply(session, peer, raw: 0x52)
        try tick(3000)
        try readInfo(session, peer, profile: 0x52, capacity: 24500)
        XCTAssertTrue(session.ready)
        XCTAssertTrue(status.contains("档位和容量已核对"))
    }

    func testMissingFirmwareBlocksDashboardButNotControllerAndScanRequiresConsensus() throws {
        backup = { _, _ in XCTFail("不应触发备份") }
        let session = try authenticate()
        let peer = try peerSession()
        session.received(readingFrame)
        for value in [0, 75, 0, 0x259, 720, 10000, 75, 7200, 0x429, 0x155] {
            try reply(session, peer, raw: value)
        }
        try tick(3000)
        try reply(session, peer, raw: 0x51)
        for value in [10000, 20000, 30000, 22000, 22000, 0] {
            try reply(session, peer, raw: value)
        }
        for _ in 0..<9 { try tick(650) }
        XCTAssertEqual(session.info.compatibleCapacity, 22000)
        XCTAssertNil(session.info.scanned[.c0e])
        XCTAssertFalse(Calibration(field: .dis, target: 0x52).allowed(name: vehicleName, info: session.info))
        session.applyCurrent(51)
        XCTAssertEqual(peer.open(try XCTUnwrap(transport.sent.last)), Hex.decode("5AA5023E0102A63300"))
    }

    func testCalibrationEncodingMatchesRegisterLayout() {
        XCTAssertEqual(CalibrationEncoding.dashboardTarget(old: 0x51, voltageIndex: 1), 0x52)
        XCTAssertEqual(RideField.dis.voltage(0x52), 60)
        XCTAssertEqual(CalibrationEncoding.dashboardTarget(old: 0x51, voltageIndex: 2), 0x53)
        XCTAssertEqual(RideField.dis.voltage(0x53), 48)
        XCTAssertEqual(CalibrationEncoding.dashboardTarget(old: 0x41, voltageIndex: 1), 0x42)
        XCTAssertEqual(RideField.dis.voltage(0x42), 60)
        XCTAssertNil(CalibrationEncoding.dashboardTarget(old: 0x50, voltageIndex: 0))
        XCTAssertEqual(CalibrationEncoding.meterTarget(slot: 5, voltageIndex: 2), 0x52)
        XCTAssertEqual(RideField.profile.voltage(0x52), 48)
        XCTAssertEqual(RideField.profile.capacity(0x52), 24500)
        XCTAssertNil(CalibrationEncoding.meterTarget(slot: 16, voltageIndex: 0))
    }
}