import Foundation

public enum RideField: String, CaseIterable, Hashable {
    case profile
    case soc
    case core
    case dash
    case energy
    case remain
    case battery
    case volts
    case meter
    case color
    case center
    case dis
    case c0e
    case c0f
    case c1a
    case c1e

    public var label: String {
        switch self {
        case .profile: return "计量档位"
        case .soc: return "计量电量"
        case .core: return "容量"
        case .dash: return "仪表版本"
        case .energy: return "剩余能量"
        case .remain: return "剩余容量"
        case .battery: return "仪表电量"
        case .volts: return "铅酸电压"
        case .meter: return "计量版本"
        case .color: return "彩屏版本"
        case .center: return "中控版本"
        case .dis: return "仪表电压"
        case .c0e, .c0f, .c1a, .c1e: return "容量候选"
        }
    }

    public var index: Int {
        switch self {
        case .profile: return 0
        case .soc: return 2
        case .core: return 28
        case .dash: return 0x1A
        case .energy: return 0x1E
        case .remain: return 0x44
        case .battery: return 0xB5
        case .volts: return 0xB1
        case .meter: return 0x3D
        case .color: return 0xD1
        case .center: return 2
        case .dis: return 0x92
        case .c0e: return 14
        case .c0f: return 15
        case .c1a: return 26
        case .c1e: return 30
        }
    }

    public var module: Int {
        switch self {
        case .center: return 9
        case .profile, .soc, .core, .c0e, .c0f, .c1a, .c1e: return 16
        default: return 1
        }
    }

    public var width: Int {
        switch self {
        case .profile, .soc: return 1
        default: return 2
        }
    }

    public func request() -> [UInt8] {
        Hex.decode("5AA5013E") + [UInt8(module), 1, UInt8(index), UInt8(width)]
    }

    public func parse(_ p: [UInt8]) -> Int? {
        guard p.count >= 7 + width,
              Int(p[3]) == module,
              Int(p[4]) == 62,
              Int(p[5]) == 4,
              Int(p[6]) == index else { return nil }
        return Int(p[7]) + (width == 2 ? Int(p[8]) << 8 : 0)
    }

    public func voltage(_ raw: Int?) -> Int? {
        guard let raw, (0...255).contains(raw), self == .dis || self == .profile else { return nil }
        let index = (raw & 15) - (self == .dis ? 1 : 0)
        guard RideField.voltages.indices.contains(index) else { return nil }
        return RideField.voltages[index]
    }

    public func describe(_ raw: Int?) -> String {
        guard let voltage = voltage(raw), let raw else { return "未知" }
        if self == .dis { return "\(voltage) V" }
        let capacity = RideField.capacity(raw) ?? 0
        return "\(voltage) V · \(capacity) mAh · 档 \(raw >> 4)"
    }

    public static let voltages = [72, 60, 48]

    public static var basic: [RideField] {
        let end = allCases.firstIndex(of: .dis) ?? 11
        return Array(allCases.prefix(end + 1))
    }

    public static let scan: [RideField] = [.c0e, .c0f, .c1a, .core, .c1e]

    private static let capacities = [
        20000, 10500, 18000, 36000, 10500, 26000, 14000, 38000,
        13000, 22000, 39000, 45000, 46000, 55000, 52000, 18000
    ]

    public static func capacity(_ profile: Int?) -> Int? {
        guard let profile, RideField.profile.voltage(profile) != nil else { return nil }
        if profile == 0x52 { return 24500 }
        let index = profile >> 4
        guard capacities.indices.contains(index) else { return nil }
        return capacities[index]
    }
}

public struct VehicleInfo: Equatable {
    public var values: [RideField: Int]
    public var scanned: [RideField: Int]

    public init(values: [RideField: Int] = [:], scanned: [RideField: Int] = [:]) {
        self.values = values
        self.scanned = scanned
    }

    public subscript(field: RideField) -> Int? { values[field] }

    public var expected: Int? { RideField.capacity(values[.profile]) }

    public var needsScan: Bool {
        guard let expected else { return false }
        let meter = values[.meter]
        return !(meter == 0x286 || meter == 0x429) || values[.core] != expected
    }

    public var compatibleCapacity: Int? {
        func valid(_ field: RideField) -> Int? {
            guard let value = scanned[field], (5000...100000).contains(value) else { return nil }
            return value
        }
        let a = valid(.c0e)
        let b = valid(.c0f)
        let c = valid(.c1a)
        let d = valid(.core)
        let e = valid(.c1e)
        if let a, a == b { return a }
        if let expected, [a, b, d].contains(expected) { return expected }
        if let d, d == a || d == b { return d }
        if let c, c == e { return c }
        return a ?? b ?? d
    }

    public var mode: String? {
        guard let expected else { return nil }
        let soc = values[.soc]
        if let soc, (0...100).contains(soc), values[.core] == expected { return "标准" }
        let battery = values[.battery]
        let hasSOC = soc.map { (0...100).contains($0) } ?? false
        let hasBattery = battery.map { (0...100).contains($0) } ?? false
        if compatibleCapacity != nil && (hasSOC || hasBattery) { return "容量兼容" }
        return nil
    }

    public var estimatedVoltage: Int? {
        guard let remain = values[.remain], remain >= 500, let energy = values[.energy] else { return nil }
        let estimate = Double(energy) * 1000.0 / Double(remain)
        return RideField.voltages.first { abs(estimate - Double($0)) <= 4.5 }
    }

    public func blocked(name: String, field: RideField) -> String? {
        if name.uppercased().hasPrefix("N") {
            return "此序列号仅支持读取仪表和计量模块"
        }
        if field.voltage(self[field]) == nil {
            return "\(field.label)未读到或无法识别"
        }
        if mode == nil {
            return "计量档位、电量或容量未通过校验"
        }
        if field == .dis && (self[.dash] != 0x259 || self[.color] != 0x155 ||
            self[.center] != 0x5CA || self[.meter] != 0x429) {
            return "四项固件版本未匹配已验证组合"
        }
        return nil
    }

    public func sameConfig(_ other: VehicleInfo) -> Bool {
        let fields: [RideField] = [.dis, .profile, .core, .meter, .center, .color, .dash]
        return fields.allSatisfy { self[$0] == other[$0] } &&
            mode == other.mode && compatibleCapacity == other.compatibleCapacity
    }
}

public struct Calibration: Equatable {
    public let field: RideField
    public let target: Int

    public init(field: RideField, target: Int) {
        self.field = field
        self.target = target
    }

    public func allowed(name: String, info: VehicleInfo) -> Bool {
        guard let old = info[field] else { return false }
        return info.blocked(name: name, field: field) == nil &&
            field.voltage(target) != nil && old != target &&
            (field == .profile || old >> 4 == target >> 4)
    }

    public func packet() -> [UInt8] {
        switch field {
        case .dis:
            return Hex.decode("5AA5023E010292") + [UInt8(target), 0]
        case .profile:
            return Hex.decode("5AA5013E100200") + [UInt8(target)]
        default:
            fatalError("只读字段")
        }
    }
}

/// 把界面的电压档位/容量槽位编码成车辆寄存器原始值。
/// DIS: 低 4 位是 电压档位索引 + 1；PROFILE: 低 4 位是电压档位索引，高 4 位是容量表槽位。
public enum CalibrationEncoding {
    public static func dashboardTarget(old: Int, voltageIndex: Int) -> Int? {
        guard RideField.dis.voltage(old) != nil,
              RideField.voltages.indices.contains(voltageIndex) else { return nil }
        return (old & 0xF0) | (voltageIndex + 1)
    }

    public static func meterTarget(slot: Int, voltageIndex: Int) -> Int? {
        guard (0..<16).contains(slot), RideField.voltages.indices.contains(voltageIndex) else { return nil }
        return (slot << 4) | voltageIndex
    }
}
