import Foundation
import CommonCrypto

public enum CurrentRegister {
    public static let range = 40...85
    public static var read: [UInt8] { Hex.decode("5AA5013E0101A602") }

    public static func write(_ amps: Int) -> [UInt8] {
        precondition(range.contains(amps), "电流超出范围")
        return Hex.decode("5AA5023E0102A6") + [UInt8(amps), 0]
    }

    public static func parse(_ frame: [UInt8]) -> Int? {
        guard (8...9).contains(frame.count),
              Int(frame[2]) == frame.count - 7,
              Array(frame[3..<7]) == Hex.decode("013E04A6") else { return nil }
        return Int(frame[7]) + (frame.count == 9 ? Int(frame[8]) << 8 : 0)
    }
}

/// One Enc2 session per GATT connection. The peer shares the packet counter.
public final class RideProtocol {
    public let identity: [UInt8]
    private let fixed = Hex.decode("97CFB802844143DE56002B3B34780A5D")
    private var challenge = [UInt8](repeating: 0, count: 16)
    private var next = 2
    private var lastReceived = -1
    private var aesKey = [UInt8](repeating: 0, count: 16)

    public init(name: String) {
        var id = Array(name.utf8.prefix(16))
        if id.count < 16 { id += [UInt8](repeating: 0, count: 16 - id.count) }
        identity = id
    }

    private func pad16(_ bytes: [UInt8]) -> [UInt8] {
        if bytes.count >= 16 { return Array(bytes.prefix(16)) }
        return bytes + [UInt8](repeating: 0, count: 16 - bytes.count)
    }

    private func sha1(_ data: [UInt8]) -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBytes { raw in
            _ = CC_SHA1(raw.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest
    }

    private func aes(_ input: [UInt8]) -> [UInt8] {
        let inputData = Data(input)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var outputLength = 0
        let status = inputData.withUnsafeBytes { inputPtr in
            aesKey.withUnsafeBytes { keyPtr in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionECBMode),
                    keyPtr.baseAddress,
                    kCCKeySizeAES128,
                    nil,
                    inputPtr.baseAddress,
                    input.count,
                    &output,
                    output.count,
                    &outputLength
                )
            }
        }
        precondition(status == kCCSuccess, "AES 加密失败")
        return Array(output.prefix(outputLength))
    }

    private func key(_ a: [UInt8], _ b: [UInt8]) {
        let digest = sha1(pad16(a) + b)
        aesKey = Array(digest.prefix(16))
    }

    private func initial(_ body: [UInt8]) -> [UInt8] {
        key(identity, fixed)
        let mask = aes(fixed)
        return body.enumerated().map { index, value in value ^ mask[index % 16] }
    }

    public func hello() -> [UInt8] {
        let body = Hex.decode("3E045B00")
        let sum = (~body.reduce(0) { $0 + Int($1) }) & 0xFFFF
        return Hex.decode("5AA500") + initial(body) + [
            0, 0, UInt8(sum & 0xFF), UInt8((sum >> 8) & 0xFF), 0, 0
        ]
    }

    public enum ProtocolError: Error, LocalizedError {
        case malformedPacket
        case invalidHello

        public var errorDescription: String? {
            switch self {
            case .malformedPacket: return "无效的车辆数据帧"
            case .invalidHello: return "车辆握手应答无效"
            }
        }
    }

    public func identify(_ packet: [UInt8]) throws -> [UInt8] {
        guard packet.count >= 43 else { throw ProtocolError.malformedPacket }
        let body = initial(Array(packet[3..<(packet.count - 6)]))
        guard body.count >= 34, Array(body[0..<3]) == Hex.decode("043E5B") else {
            throw ProtocolError.invalidHello
        }
        challenge = Array(body[4..<20])
        return Array(body[20..<34])
    }

    public func session(_ password: [UInt8]) {
        key(password, challenge)
    }

    private func block(flag: Int, counter: Int, suffix: Int) -> [UInt8] {
        [
            UInt8(flag & 0xFF), 0, 0,
            UInt8((counter >> 8) & 0xFF), UInt8(counter & 0xFF)
        ] + Array(challenge.prefix(8)) + [
            0,
            UInt8((suffix >> 8) & 0xFF), UInt8(suffix & 0xFF)
        ]
    }

    private func transform(_ frame: [UInt8], counter: Int) -> [UInt8] {
        var result = frame
        var start = 3
        while start < frame.count {
            let mask = aes(block(flag: 1, counter: counter, suffix: 1 + (start - 3) / 16))
            let count = min(16, frame.count - start)
            for i in 0..<count {
                result[start + i] = frame[start + i] ^ mask[i]
            }
            start += 16
        }
        return result
    }

    private func tag(_ frame: [UInt8], counter: Int) -> [UInt8] {
        var state = aes(block(flag: 89, counter: counter, suffix: frame.count - 3))
        func absorb(_ start: Int, _ count: Int) {
            for i in 0..<count {
                state[i] ^= frame[start + i]
            }
            state = aes(state)
        }
        absorb(0, 3)
        var start = 3
        while start < frame.count {
            absorb(start, min(16, frame.count - start))
            start += 16
        }
        let mask = aes(block(flag: 1, counter: counter, suffix: 0))
        return (0..<4).map { state[$0] ^ mask[$0] }
    }

    public func seal(_ frame: [UInt8]) -> [UInt8] {
        precondition(next <= 65535, "会话计数器溢出")
        let counter = next
        next += 1
        return transform(frame, counter: counter)
            + tag(frame, counter: counter)
            + [UInt8((counter >> 8) & 0xFF), UInt8(counter & 0xFF)]
    }

    public func open(_ packet: [UInt8]) -> [UInt8]? {
        let end = packet.count - 6
        guard end >= 7, Int(packet[2]) == end - 7 else { return nil }
        let counter = Int(packet[end + 4]) * 256 + Int(packet[packet.count - 1])
        guard counter > lastReceived else { return nil }
        let plain = transform(Array(packet[0..<end]), counter: counter)
        let expectedTag = tag(plain, counter: counter)
        let actualTag = Array(packet[end..<(end + 4)])
        guard expectedTag == actualTag else { return nil }
        lastReceived = counter
        next = max(next, counter + 1)
        return plain
    }
}