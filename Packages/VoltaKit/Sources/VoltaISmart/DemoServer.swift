import CommonCrypto
import Foundation

/// A stand-in for MG's servers, built from recorded answers (the golden vectors). It lets UI tests run the whole app
/// (sign-in, vehicle list, status polling) without an MG account. The app only uses it when a UI test asks for it.
public final class DemoServer: HTTPTransport, @unchecked Sendable {
    public enum Scenario: String, Sendable {
        /// Sign-in works and the car answers (after one "pending" reply, as a waking car does).
        case success
        /// MG rejects the password.
        case wrongPassword
        /// MG says multi-factor login is on.
        case mfa
        /// No network at all.
        case offline
    }

    public static let demoVin = DemoData.vin
    private static let demoToken = "demotokendemotokendemotokendemotoken0001"
    private static let demoUid = String(repeating: "0", count: 36) + "12345678901234"

    private let scenario: Scenario
    private let latencyNanos: UInt64
    private let lock = NSLock()
    private var statusCalls = 0

    public init(scenario: Scenario, latencyMs: UInt64 = 300) {
        self.scenario = scenario
        latencyNanos = latencyMs * 1_000_000
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if latencyNanos > 0 { try await Task.sleep(nanoseconds: latencyNanos) }
        guard scenario != .offline else { throw URLError(.notConnectedToInternet) }
        guard let url = request.url else { throw URLError(.badURL) }
        let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        if url.path.hasSuffix("ota.mp") { return try reply(url, tapV11(body)) }
        if url.path.hasSuffix("ota.mpv21") { return try reply(url, tapV21(body)) }
        if url.path.hasSuffix("/vehicle/userVinList") { return try gateway(url) }
        return reply(url, "", status: 404)
    }

    private func reply(_ url: URL, _ body: String, status: Int = 200, headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
    }

    // MARK: Login and PIN (TAP v1.1)

    private func tapV11(_ body: String) throws -> String {
        let chars = Array(body.utf8)
        if chars.count > 5, let payload = try? Hex.bytes(String(decoding: chars[5...], as: UTF8.self)), payload.count > 4 {
            let dLen = Int(payload[2]) + (Int(payload[3]) << 8)
            if dLen <= payload.count, let d = try? Tap.decodeDispatcherV11(Array(payload[4..<dLen])), d.applicationId == Tap.pinApp {
                return DemoData.pinOkResponse
            }
        }
        switch scenario {
        case .wrongPassword: return try Self.loginResponse(result: 3, message: "Incorrect mobile number or password.")
        case .mfa: return try Self.loginResponse(result: 3, message: "Multi-factor authentication is enabled for this account")
        default: return try Self.loginResponse(result: 0, message: nil)
        }
    }

    /// A login answer shaped like MG's: a v1.1 dispatcher whose uid lands at bit 300, then the token twice.
    static func loginResponse(result: Int, message: String?) throws -> String {
        let dispatcher = try Tap.encodeDispatcherV11(Tap.DispatcherV11(
            uid: demoUid, token: nil, applicationId: "001", vin: nil, eventCreationTime: 0, eventId: nil, messageId: 2,
            messageCounter: nil, simInfo: nil, iccId: "12345678901234567890", appDataLength: 0, appDataEncoding: nil,
            appProtocolVersion: Tap.appProtocol, testFlag: nil, result: result, errorMessage: message.map { Array($0.utf8) }
        ))
        var app: [UInt8] = []
        if result == 0 {
            app = try BitWriter().bits(0, 6).ia5Fixed(demoToken, 40).ia5Fixed(demoToken, 40).toBytes()
        }
        let dLen = dispatcher.count + 4
        let payload: [UInt8] = [UInt8(Tap.protocolV11), 0, UInt8(dLen & 0xFF), UInt8(dLen >> 8)] + dispatcher + app
        return String(format: "%04X", payload.count * 2 + 5) + "1" + Hex.upper(payload)
    }

    // MARK: Status, charge and commands (TAP v2.1)

    private func tapV21(_ body: String) throws -> String {
        let chars = Array(body.utf8)
        let data = try Hex.bytes(String(decoding: chars[5...], as: UTF8.self))
        let dEnd = Tap.reserved + Int(data[1])
        let d = try Tap.decodeDispatcher(Array(data[19..<dEnd]))
        if d.applicationId == Tap.controlApp { return DemoData.controlDoneResponse }
        if d.messageId == Tap.chargeMessageId { return DemoData.chargeResponse }
        lock.lock()
        statusCalls += 1
        let first = statusCalls % 2 == 1
        lock.unlock()
        // A sleeping car answers "pending" first; the next poll gets the status.
        return first ? DemoData.pendingResponse : DemoData.statusResponse
    }

    // MARK: Gateway (vehicle list)

    private func gateway(_ url: URL) throws -> (Data, HTTPURLResponse) {
        let ts = String(Int64(Date().timeIntervalSince1970 * 1000))
        let json = #"{"code":0,"message":"success","data":[{"vin":"\#(Self.demoVin)","modelName":"Windsor","series":"Essence Pro","colorName":"Starburst Black","isSubaccount":false}]}"#
        let cipher = try MgCrypto.encryptGatewayBody(json, timestamp: ts, contentType: "application/json")
        return reply(url, cipher, headers: ["APP-SEND-DATE": ts, "ORIGINAL-CONTENT-TYPE": "application/json"])
    }
}

extension MgCrypto {
    /// The inverse of `decryptGatewayBody`, for the demo server and tests.
    static func encryptGatewayBody(_ plain: String, timestamp: String, contentType: String) throws -> String {
        let key = try Hex.bytes(md5Hex(timestamp + "1" + contentType))
        let iv = try Hex.bytes(md5Hex(timestamp))
        let input = Array(plain.utf8)
        var out = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        let outCapacity = out.count
        var moved = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
            key, key.count, iv, input, input.count, &out, outCapacity, &moved
        )
        guard status == kCCSuccess else { throw TapFormatError("encrypt failed (\(status))") }
        return Hex.lower(out[0..<moved])
    }
}
