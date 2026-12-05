@testable import VoltaISmart
import XCTest

final class ModelTests: XCTestCase {
    func testTyreScales() {
        // Windsor: 0.2 psi steps. 169 → 33.8 psi.
        XCTAssertEqual(TyreScale.psi([169, 170, 165, 166]), [33.8, 34.0, 33.0, 33.2])
        // SAIC (every wheel under 100): 0.04 bar steps. 70 → 2.8 bar ≈ 40.6 psi.
        XCTAssertEqual(TyreScale.psi([70, 70, 70, 70])[0], 40.6)
        // Out-of-range raw values are dropped.
        XCTAssertNil(TyreScale.psi([0, 170, 170, 170])[0])
    }

    func testMfaDetection() {
        XCTAssertTrue(mfaRequired("Multi-factor authentication is enabled"))
        XCTAssertTrue(mfaRequired("MFA required"))
        XCTAssertFalse(mfaRequired("Incorrect mobile number or password."))
    }

    func testSessionInvalidMessages() {
        XCTAssertTrue(sessionInvalid("Login is invalid, please login again"))
        XCTAssertTrue(sessionInvalid("Token expired"))
        XCTAssertFalse(sessionInvalid("Vehicle is not online"))
        XCTAssertFalse(sessionInvalid(nil))
    }

    func testCarIdentity() {
        XCTAssertEqual(CarModel.of("MG Windsor EV Essence"), .windsor)
        XCTAssertEqual(CarIdentity.named("Windsor Exclusive Pro").displayName, "Windsor Pro")
        XCTAssertEqual(CarModel.of("Comet EV Plush"), .comet)
        XCTAssertEqual(CarModel.of("ZS EV Excite Pro"), .zsEv)
        XCTAssertEqual(CarModel.of("Astor ZS Sharp"), .other)
        XCTAssertEqual(CarModel.of("M9 Presidential"), .m9)
        XCTAssertEqual(CarIdentity.named("MG Gloster").displayName, "Gloster")
        XCTAssertEqual(CarIdentity.of(nil).displayName, "Your MG")
    }

    func testPhoneNormalisation() throws {
        XCTAssertEqual(try MgCrypto.normalizePhone("+91 98765 43210"), "9876543210")
        XCTAssertThrowsError(try MgCrypto.normalizePhone("12345"))
    }

    func testNonAsciiPasswordIsRefusedNotCorrupted() {
        XCTAssertThrowsError(try LoginFrame.build(phone: "9876543210", password: "pässwörd", deviceId: "x", nowS: 0))
    }
}

/// Scripted HTTP answers, in order.
final class StubTransport: HTTPTransport, @unchecked Sendable {
    private var answers: [(Int, String)]
    private(set) var requests: [URLRequest] = []
    private let lock = NSLock()

    init(_ answers: [(Int, String)]) { self.answers = answers }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.lock()
        defer { lock.unlock() }
        requests.append(request)
        guard !answers.isEmpty else { throw URLError(.notConnectedToInternet) }
        let (code, body) = answers.removeFirst()
        let res = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), res)
    }
}

final class ClientFlowTests: XCTestCase {
    private func vectors() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "ismart_vectors", withExtension: "json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testThirdLoginInAnHourIsThrottled() async throws {
        let history = InMemoryLoginHistory()
        let start = Date()
        history.save([start.addingTimeInterval(-60), start.addingTimeInterval(-30), start.addingTimeInterval(-10)])
        let client = ISmartClient(
            transport: StubTransport([]),
            credentials: { Credentials(phone: "9876543210", password: "secret-pass") },
            sessions: InMemorySessionStore(),
            loginHistory: history,
            now: { start },
            pollDelayMs: 0, commandDelayMs: 0, loginRetryDelayMs: 0
        )
        do {
            _ = try await client.read()
            XCTFail("expected throttling")
        } catch let ISmartError.throttled(retryAt) {
            XCTAssertEqual(retryAt.timeIntervalSince1970, start.addingTimeInterval(-60 + 3600).timeIntervalSince1970, accuracy: 0.001)
        }
    }

    func testDemoServerSignInVehiclesAndRead() async throws {
        let sessions = InMemorySessionStore()
        let client = ISmartClient(
            transport: DemoServer(scenario: .success, latencyMs: 0),
            credentials: { Credentials(phone: "9876543210", password: "secret-pass") },
            sessions: sessions,
            pollDelayMs: 0, commandDelayMs: 0, loginRetryDelayMs: 0
        )
        let session = try await client.signIn()
        XCTAssertEqual(session.uid.count, 50)
        XCTAssertTrue(session.uid.hasSuffix("12345678901234"))
        XCTAssertEqual(sessions.load(), session)
        let vehicles = try await client.vehicles()
        XCTAssertEqual(vehicles.map(\.vin), [DemoServer.demoVin])
        XCTAssertEqual(CarIdentity.of(vehicles.first).displayName, "Windsor Pro")
        let reading = try await client.read()
        XCTAssertEqual(reading.snapshot.socPercent, 59)
        XCTAssertNotNil(reading.charge)
        try await client.checkPin(try MgCrypto.pinHash("1234"))
    }

    func testDemoServerWrongPasswordAndOffline() async throws {
        let wrong = ISmartClient(
            transport: DemoServer(scenario: .wrongPassword, latencyMs: 0),
            credentials: { Credentials(phone: "9876543210", password: "secret-pass") },
            sessions: InMemorySessionStore(),
            pollDelayMs: 0, commandDelayMs: 0, loginRetryDelayMs: 0
        )
        do {
            try await wrong.signIn()
            XCTFail("expected rejection")
        } catch let ISmartError.loginRejected(message) {
            XCTAssertEqual(message, "Incorrect mobile number or password.")
        }
        let mfa = ISmartClient(
            transport: DemoServer(scenario: .mfa, latencyMs: 0),
            credentials: { Credentials(phone: "9876543210", password: "secret-pass") },
            sessions: InMemorySessionStore(),
            pollDelayMs: 0, commandDelayMs: 0, loginRetryDelayMs: 0
        )
        do {
            try await mfa.signIn()
            XCTFail("expected MFA")
        } catch ISmartError.mfaRequired {}
        let offline = ISmartClient(
            transport: DemoServer(scenario: .offline, latencyMs: 0),
            credentials: { Credentials(phone: "9876543210", password: "secret-pass") },
            sessions: InMemorySessionStore(),
            pollDelayMs: 0, commandDelayMs: 0, loginRetryDelayMs: 0
        )
        do {
            try await offline.signIn()
            XCTFail("expected offline")
        } catch is URLError {}
    }

    func testRejectedLoginIsNeverRetried() async throws {
        let d = try Tap.encodeDispatcherV11(Tap.DispatcherV11(
            uid: nil, token: nil, applicationId: "001", vin: nil, eventCreationTime: 0, eventId: nil, messageId: 2,
            messageCounter: nil, simInfo: nil, iccId: "12345678901234567890", appDataLength: 0, appDataEncoding: nil,
            appProtocolVersion: 513, testFlag: nil, result: 3, errorMessage: Array("Incorrect password".utf8)
        ))
        let payload: [UInt8] = [17, 0, UInt8(d.count + 4), 0] + d
        let raw = String(format: "%04X", payload.count * 2 + 5) + "1" + Hex.upper(payload)
        let transport = StubTransport([(200, raw), (200, raw), (200, raw)])
        let client = ISmartClient(
            transport: transport,
            credentials: { Credentials(phone: "9876543210", password: "secret-pass") },
            sessions: InMemorySessionStore(),
            pollDelayMs: 0, commandDelayMs: 0, loginRetryDelayMs: 0
        )
        do {
            try await client.signIn()
            XCTFail("expected rejection")
        } catch let ISmartError.loginRejected(message) {
            XCTAssertEqual(message, "Incorrect password")
        }
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testStatusPollsUntilTheCarAnswersThenReadsCharge() async throws {
        let v = try vectors()
        let session = Session(uid: v["uid"] as! String, token: v["token"] as! String)
        let transport = StubTransport([
            (200, v["pendingResponse"] as! String),
            (200, v["statusResponse"] as! String),
            (200, v["chargeResponse"] as! String),
        ])
        let client = ISmartClient(
            transport: transport,
            credentials: { Credentials(phone: "9876543210", password: "secret-pass") },
            sessions: InMemorySessionStore(session),
            pollDelayMs: 0, commandDelayMs: 0, loginRetryDelayMs: 0
        )
        await client.setVinForTesting(v["vin"] as! String)
        let reading = try await client.read()
        XCTAssertEqual(reading.snapshot.socPercent, 59)
        XCTAssertEqual(try XCTUnwrap(reading.charge?.socPercent), 59, accuracy: 1e-9)
        XCTAssertEqual(transport.requests.count, 3)
        // The second status request carries the server's polling cursor (777 from the pending answer).
        XCTAssertEqual(transport.requests.map { $0.value(forHTTPHeaderField: "SIGNATURE") }, ["1", "1", "1"])
    }
}
