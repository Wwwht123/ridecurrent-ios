import Foundation

public enum Hex {
    public static func decode(_ string: String) -> [UInt8] {
        var bytes = [UInt8]()
        var index = string.startIndex
        while index < string.endIndex {
            let next = string.index(index, offsetBy: 2, limitedBy: string.endIndex) ?? string.endIndex
            let chunk = String(string[index..<next])
            guard chunk.count == 2, let value = UInt8(chunk, radix: 16) else { return [] }
            bytes.append(value)
            index = next
        }
        return bytes
    }

    public static func encode(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

public extension Array where Element == UInt8 {
    var uint8Clamped: UInt8 { isEmpty ? 0 : self[0] }
}