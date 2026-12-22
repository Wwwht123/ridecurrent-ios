import Foundation

public protocol RideTransportListener: AnyObject {
    func connected()
    func received(_ chunk: [UInt8])
    func sent()
    func failed(_ reason: String)
}

public protocol RideTransport: AnyObject {
    func connect(listener: RideTransportListener)
    func send(_ packet: [UInt8])
    func close()
}

public protocol RideTimer: AnyObject {
    func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void)
    func clear()
}

public final class VehicleSession: RideTransportListener {
    private enum Step {
        case connect, hello, prepare, confirm, auth, ready, read, write
        case info, backup, calibrate, verify, delay
    }

    public let name: String
    private let link: RideTransport
    private let timer: RideTimer
    private let update: (String) -> Void
    private let disconnected: (String) -> Void
    private let backup: ((VehicleInfo, @escaping (Bool) -> Void) -> Void)?

    private let proto: RideProtocol
    private let manual: Bool
    private var secret: [UInt8]
    private var serial: [UInt8] = []
    private var step: Step = .connect
    private var closed = false
    private var expected: Int?
    private var buffer: [UInt8] = []
    private var amps: Int?
    private var pending: Calibration?
    private var written = false
    private var attempts = 0
    private var queue: [RideField] = []
    private var values: [RideField: Int] = [:]
    private var samples: [RideField: [Int]] = [:]
    private var scanning = false
    private var infoValue = VehicleInfo()

    public var reading: Int? { amps }
    public var ready: Bool { step == .ready && !closed }
    public var info: VehicleInfo { infoValue }

    public init(
        name: String,
        key: [UInt8]?,
        link: RideTransport,
        timer: RideTimer,
        update: @escaping (String) -> Void,
        disconnected: @escaping (String) -> Void,
        backup: ((VehicleInfo, @escaping (Bool) -> Void) -> Void)? = nil
    ) {
        self.name = name
        self.link = link
        self.timer = timer
        self.update = update
        self.disconnected = disconnected
        self.backup = backup
        self.proto = RideProtocol(name: name)
        self.manual = key != nil
        if let key {
            self.secret = key
        } else {
            self.secret = (0..<32).map { _ in UInt8.random(in: 0...255) }
        }
    }

    private func timeout() {
        switch step {
        case .read:
            amps = nil
            if expected == nil && backup != nil {
                guarded { self.readInfo() }
                return
            }
            step = .ready
            update(expected == nil ? "读取超时，请重试" : "未能核对写入结果，请重新读取")
            expected = nil
        case .confirm:
            close("车端确认超时")
        case .auth:
            close("认证超时，请检查密钥或重新配对")
        default:
            close("通信超时，请重新连接")
        }
    }

    private func waitFor(_ next: Step, _ message: String, _ timeout: TimeInterval = 6.0) {
        step = next
        timer.clear()
        timer.schedule(timeout) { [weak self] in
            guard let self else { return }
            self.guarded { self.timeout() }
        }
        update(message)
    }

    public func connect() {
        guarded {
            waitFor(.connect, "正在连接车辆…", 15.0)
            link.connect(listener: self)
        }
    }

    public func close(_ message: String = "已断开连接") {
        if closed { return }
        closed = true
        timer.clear()
        secret = [UInt8](repeating: 0, count: secret.count)
        link.close()
        disconnected(written ? "\(message)，写入结果未确认，请重新连接读取" : message)
    }

    private func guarded(_ action: () throws -> Void) {
        if closed { return }
        do {
            try action()
        } catch let error as RideProtocol.ProtocolError {
            close(error.localizedDescription)
        } catch {
            close(error.localizedDescription)
        }
    }

    public func failed(_ reason: String) {
        close(reason)
    }

    public func connected() {
        guarded {
            waitFor(.hello, "正在核对序列号…")
            try send(proto.hello())
        }
    }

    private func send(_ packet: [UInt8]) throws {
        link.send(packet)
    }

    public func sent() {
        if step == .calibrate && !closed {
            delay(pending?.field == .dis ? 2200.0 : 2400.0) { [weak self] in self?.verify() }
        }
        if step == .write && !closed {
            timer.schedule(0.45) { [weak self] in
                guard let self, self.step == .write else { return }
                self.guarded { self.requestReading() }
            }
        }
    }

    public func received(_ chunk: [UInt8]) {
        guarded {
            buffer.append(contentsOf: chunk)
            while !closed && buffer.count >= 3 {
                guard buffer[0] == 90 && buffer[1] == 165 else {
                    throw RideProtocol.ProtocolError.malformedPacket
                }
                let size = 13 + Int(buffer[2])
                if buffer.count < size { break }
                let packet = Array(buffer.prefix(size))
                buffer.removeFirst(size)
                try receive(packet)
            }
        }
    }

    private func authFrame() -> [UInt8] {
        Hex.decode("5AA50E3E045D00") + serial
    }

    private func authenticate() throws {
        proto.session(secret)
        waitFor(.auth, "正在认证…")
        try send(proto.seal(authFrame()))
    }

    private func prepare(_ index: Int) {
        guarded {
            if index == 3 {
                proto.session(proto.identity)
                waitFor(.confirm, "请在 60 秒内按下车辆配对键", 60.0)
                try send(proto.seal(Hex.decode("5AA5203E045C00") + secret))
            } else {
                try send(proto.seal(authFrame()))
                timer.schedule(0.51) { [weak self] in
                    guard let self else { return }
                    self.guarded { self.prepare(index + 1) }
                }
            }
        }
    }

    private func receive(_ packet: [UInt8]) throws {
        if step == .hello {
            serial = try proto.identify(packet)
            guard let serialText = String(bytes: serial, encoding: .ascii),
                  serialText.caseInsensitiveCompare(name) == .orderedSame else {
                throw SessionError("序列号与所选车辆不符")
            }
            if manual {
                try authenticate()
            } else {
                proto.session(secret)
                waitFor(.prepare, "正在准备配对…")
                prepare(0)
            }
            return
        }
        if step == .prepare || step == .connect { return }
        var plain = proto.open(packet)
        if plain == nil && step == .confirm {
            proto.session(secret)
            plain = proto.open(packet)
            if plain == nil { proto.session(proto.identity) }
        }
        guard let plain, plain.count > 5, plain[4] == 62 else { return }
        let command = plain[5]
        switch step {
        case .confirm:
            if plain[3] == 4 && command == 92 && plain.count == 7 {
                switch plain[6] {
                case 0:
                    return
                case 1:
                    try authenticate()
                default:
                    close("车辆拒绝配对")
                }
            }
        case .auth:
            if plain[3] == 4 && command == 93 {
                guard plain.count > 6, plain[6] == 1 else {
                    throw SessionError("认证失败，请检查密钥")
                }
                secret = [UInt8](repeating: 0, count: secret.count)
                requestReading()
            }
        case .read:
            guard let result = CurrentRegister.parse(plain) else { return }
            timer.clear()
            amps = result
            if expected == nil && backup != nil {
                readInfo()
                return
            }
            step = .ready
            let target = expected
            expected = nil
            if let target {
                update(target == result ? "已写入并核对 \(result) A" : "写入未确认，实际读数为 \(result) A")
            } else {
                update("已读取控制器设置")
            }
        case .info:
            if let field = queue.first, let value = field.parse(plain) {
                accept(value)
            }
        case .verify:
            if let field = pending?.field, let value = field.parse(plain) {
                checked(value)
            }
        default:
            break
        }
    }

    private func requestReading() {
        guarded {
            waitFor(.read, expected == nil ? "正在读取电流上限…" : "正在核对写入结果…")
            try send(proto.seal(CurrentRegister.read))
        }
    }

    public func refresh() {
        guarded { if ready { requestReading() } }
    }

    public func calibrate(_ change: Calibration) {
        guarded {
            guard ready, backup != nil, change.allowed(name: name, info: infoValue) else { return }
            pending = change
            readInfo()
        }
    }

    private func readInfo() {
        values.removeAll()
        samples.removeAll()
        scanning = false
        queue.removeAll()
        queue = RideField.basic
        next()
    }

    private func next() {
        timer.clear()
        if queue.isEmpty && !scanning && VehicleInfo(values: values).needsScan {
            scanning = true
            for field in RideField.scan {
                for _ in 0..<3 { queue.append(field) }
            }
        }
        if queue.isEmpty {
            var stable: [RideField: Int] = [:]
            for (field, list) in samples {
                if let value = list.first(where: { candidate in list.filter { $0 == candidate }.count >= 2 }) {
                    stable[field] = value
                }
            }
            complete(VehicleInfo(values: values, scanned: stable))
            return
        }
        step = .info
        let field = queue[0]
        let phase: String
        if written {
            phase = "写后核对"
        } else if pending != nil {
            phase = "写前核对"
        } else if scanning {
            phase = "容量兼容扫描"
        } else {
            phase = "正在读取"
        }
        update("\(phase) · \(field.label)…")
        timer.schedule(scanning ? 0.65 : 3.0) { [weak self] in
            guard let self else { return }
            self.guarded { self.accept(nil) }
        }
        guarded { try send(proto.seal(field.request())) }
    }

    private func accept(_ value: Int?) {
        guard !queue.isEmpty else { return }
        let field = queue.removeFirst()
        if let value {
            if scanning {
                samples[field, default: []].append(value)
            } else {
                values[field] = value
            }
        }
        next()
    }

    private func finish(_ message: String) {
        timer.clear()
        pending = nil
        written = false
        step = .ready
        update(message)
    }

    private func complete(_ fresh: VehicleInfo) {
        let old = infoValue
        infoValue = fresh
        guard let change = pending else {
            var message = "车辆信息已读取 · 仪表 \(values.count)/\(RideField.basic.count)"
            if amps == nil { message += " · 电流未读到" }
            finish(message)
            return
        }
        if written {
            if infoValue[change.field] != change.target {
                finish("写入未确认，请重新读取")
            } else if change.field == .dis {
                finish("仪表电压已回读核对，断电保持仍需验证")
            } else if infoValue[.core] != infoValue.expected {
                finish("计量档位已核对，容量尚未匹配")
            } else {
                finish("计量档位和容量已核对")
            }
            return
        }
        if !old.sameConfig(infoValue) || !change.allowed(name: name, info: infoValue) {
            finish("配置发生变化或读取不完整，请重新确认")
            return
        }
        waitFor(.backup, "正在保存原始配置…")
        guard let backup = backup else {
            finish("备份不可用，未写入")
            return
        }
        backup(infoValue) { [weak self] ok in
            guard let self else { return }
            self.guarded {
                guard self.step == .backup else { return }
                if !ok {
                    self.finish("备份失败，未写入")
                    return
                }
                self.attempts = 0
                self.written = true
                self.waitFor(.calibrate, "正在写入\(change.field.label)…")
                try self.send(self.proto.seal(change.packet()))
            }
        }
    }

    private func delay(_ ms: Double, action: @escaping () -> Void) {
        timer.clear()
        step = .delay
        update("等待车辆更新，准备回读…")
        timer.schedule(ms / 1000.0) { [weak self] in
            guard let self else { return }
            self.guarded { action() }
        }
    }

    private func verify() {
        step = .verify
        attempts += 1
        timer.schedule(4.5) { [weak self] in
            guard let self else { return }
            self.guarded { self.checked(nil) }
        }
        guarded {
            guard let pending = pending else { return }
            try send(proto.seal(pending.field.request()))
        }
    }

    private func checked(_ raw: Int?) {
        timer.clear()
        if raw == pending?.target {
            delay(3000) { [weak self] in self?.readInfo() }
        } else if attempts < 3 {
            delay(1000) { [weak self] in self?.verify() }
        } else {
            infoValue = VehicleInfo()
            finish("写入未确认，请重新读取车辆信息")
        }
    }

    public func applyCurrent(_ target: Int) {
        guarded {
            guard ready, let amps = amps, target != amps, CurrentRegister.range.contains(target) else { return }
            expected = target
            waitFor(.write, "正在写入 \(target) A…")
            try send(proto.seal(CurrentRegister.write(target)))
        }
    }
}

private struct SessionError: Error, LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}