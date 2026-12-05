// Ported from volta-android (core/ismart/Crypto.kt), itself a port of mg-ismart-india-client by John Lazarus (MIT).

import CommonCrypto
import CryptoKit
import Foundation

/// Request signing and response decryption used by the MG India app.
public enum MgCrypto {
    public static func md5Hex(_ s: String) -> String {
        Hex.lower(Insecure.MD5.hash(data: Data(s.utf8)))
    }

    static func sha256Hex(_ s: String) -> String {
        Hex.lower(SHA256.hash(data: Data(s.utf8)))
    }

    /// HMAC-SHA256 whose key is the UTF-8 bytes of `key` (an ASCII hex string, not decoded bytes).
    static func hmacSha256Hex(key: String, message: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(key.utf8)))
        return Hex.lower(mac)
    }

    public static func tapSignature(_ body: String) -> String {
        let chars = Array(body.utf8)
        let end = chars.count / 2
        let part = end > 1 ? String(decoding: chars[1..<end], as: UTF8.self) : ""
        return hmacSha256Hex(key: md5Hex(part), message: body)
    }

    public static func gatewaySignature(path: String, timestamp: String, contentType: String = "application/json") -> String {
        let part1 = md5Hex(path)
        let part2 = md5Hex(part1 + timestamp + "1" + contentType)
        let key = md5Hex(part2 + timestamp)
        return hmacSha256Hex(key: key, message: path + timestamp + "1" + contentType)
    }

    public static func decryptGatewayBody(_ cipherHex: String, timestamp: String, contentType: String) throws -> String {
        let key = try Hex.bytes(md5Hex(timestamp + "1" + contentType))
        let iv = try Hex.bytes(md5Hex(timestamp))
        let cipher = try Hex.bytes(cipherHex.trimmingCharacters(in: .whitespacesAndNewlines))
        var out = [UInt8](repeating: 0, count: cipher.count + kCCBlockSizeAES128)
        let outCapacity = out.count
        var moved = 0
        let status = CCCrypt(
            CCOperation(kCCDecrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionPKCS7Padding),
            key, key.count,
            iv,
            cipher, cipher.count,
            &out, outCapacity,
            &moved
        )
        guard status == kCCSuccess else { throw TapFormatError("gateway response could not be decrypted (\(status))") }
        return String(decoding: out[0..<moved], as: UTF8.self)
    }

    /// The control PIN is never stored; only this hash is.
    public static func pinHash(_ pin: String) throws -> String {
        guard pin.count == 4, pin.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw ISmartError.invalidPin
        }
        return md5Hex(pin + "00").uppercased()
    }

    public static func normalizePhone(_ phone: String) throws -> String {
        let digits = String(phone.filter { $0.isASCII && $0.isNumber }.suffix(10))
        guard digits.count == 10 else { throw ISmartError.invalidPhone }
        return digits
    }

    /// Stable per-install device id, padded to the 103 characters the app sends.
    public static func deviceId(phone: String, prefix: String) throws -> String {
        let seed = sha256Hex("mg-ismart-india:" + (try normalizePhone(phone)))
        return String((prefix + seed + String(repeating: "0", count: 120)).prefix(103))
    }
}

/// Fixed-layout login frame.
public enum LoginFrame {
    static let dispatcherTemplate =
        "11005600882c60c183060c183060c183060c183060c183060c183060c183060c183060c183" +
        "060c183060c183060c183060c1ab06200000000020200468acf134468acf1342468acf134" +
        "2468acf1342000000000100a0"

    /// MG's app trims passwords to 16 characters; sending more fails as "incorrect password".
    public static let passwordMaxLength = 16

    public static func build(phone: String, password: String, deviceId: String, nowS: Int) throws -> String {
        var dispatcher = try Hex.bytes(dispatcherTemplate)
        let app = try BitWriter()
            .bits(1, 1)
            .ia5(String(password.prefix(passwordMaxLength)), 6, 30)
            .ia5(deviceId, 1, 200)
            .toBytes()
        let normalized = try MgCrypto.normalizePhone(phone)
        FixedBits.set7bit(&dispatcher, 48, String(repeating: "0", count: 50 - normalized.count) + normalized)
        FixedBits.set(&dispatcher, 419, 32, UInt64(nowS))
        let n = dispatcher.count
        let len = UInt64(app.count * 2)
        for i in 0..<4 {
            dispatcher[n - 7 + i] = UInt8(truncatingIfNeeded: len >> UInt64(8 * (3 - i)))
        }
        dispatcher[n - 3] = 1
        dispatcher[n - 2] = 0
        dispatcher[n - 1] = 160
        let raw = "1" + Hex.upper(dispatcher + app)
        return String(format: "%04X", raw.count + 4) + raw
    }

    public enum Result: Equatable {
        case ok(Session)
        /// Definitive server verdict (bad password, unregistered, daily limit). Never retried automatically.
        case rejected(String)
    }

    public static func decode(_ raw: String) throws -> Result {
        let chars = Array(raw.utf8)
        guard chars.count >= 5, chars[4] == UInt8(ascii: "1") else {
            throw TapFormatError("Unexpected TAP login response framing")
        }
        let payload = try Hex.bytes(String(decoding: chars[5...], as: UTF8.self))
        guard payload.count >= 4 else { throw TapFormatError("TAP login response is too short") }
        let dLen = Int(payload[2]) + (Int(payload[3]) << 8)
        guard dLen >= 4, dLen <= payload.count else { throw TapFormatError("Invalid TAP login dispatcher length") }
        if let d = try? Tap.decodeDispatcherV11(Array(payload[4..<dLen])) {
            let result = d.result ?? 0
            if result != 0 {
                let text = d.errorMessage
                    .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) }
                    .flatMap { $0.isEmpty ? nil : $0 }
                return .rejected(text ?? "result \(result)")
            }
        }
        let dispatcher = Array(payload[0..<dLen])
        let app = Array(payload[dLen...])
        if dispatcher.count < 50 || app.count * 8 < 6 + 40 * 7 * 2 {
            return .rejected("Login rejected (check phone/password, or the account may not be allowed to use this app)")
        }
        let uidPart = FixedBits.read7bit(dispatcher, 300, 14)
        let uid = String(repeating: "0", count: max(0, 50 - uidPart.count)) + uidPart
        let r = BitReader(app)
        _ = try r.bits(6)
        let token = try r.ia5Fixed(40)
        let refresh = try r.ia5Fixed(40)
        guard token == refresh else { throw TapFormatError("Login token and refresh token differ") }
        return .ok(Session(uid: uid, token: token))
    }
}

/// An MG i-SMART session: user id and login token.
public struct Session: Codable, Equatable, Sendable {
    public let uid: String
    public let token: String

    public init(uid: String, token: String) {
        self.uid = uid
        self.token = token
    }
}
