@testable import VoltaISmart
import XCTest

/// Byte-exact agreement with the Python and Kotlin clients: ismart_vectors.json holds their output for fixed,
/// made-up inputs (ported from volta-android GoldenVectorTest).
final class GoldenVectorTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "ismart_vectors", withExtension: "json"))
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func s(_ k: String) -> String { v[k] as! String }
    private func obj(_ k: String) -> [String: Any] { v[k] as! [String: Any] }
    private var t: Int { (v["time"] as! NSNumber).intValue }
    private var uid: String { s("uid") }
    private var token: String { s("token") }
    private var vin: String { s("vin") }

    func testStatusRequest() throws {
        XCTAssertEqual(try Tap.statusRequest(uid: uid, token: token, vin: vin, eventId: 7, nowS: t), s("statusRequest"))
    }

    func testChargeRequest() throws {
        XCTAssertEqual(try Tap.chargeRequest(uid: uid, token: token, vin: vin, eventId: 0, nowS: t), s("chargeRequest"))
    }

    func testLockRequest() throws {
        XCTAssertEqual(
            try Tap.controlRequest(uid: uid, token: token, vin: vin, eventId: 0, type: 1, params: [], nowS: t),
            s("lockRequest")
        )
    }

    func testUnlockRequest() throws {
        let params: [(Int, [UInt8])] = [(4, [0]), (5, [0]), (6, [0]), (7, [3]), (255, [0])]
        XCTAssertEqual(
            try Tap.controlRequest(uid: uid, token: token, vin: vin, eventId: 99, type: 2, params: params, nowS: t),
            s("unlockRequest")
        )
    }

    func testClimateRequest() throws {
        let params: [(Int, [UInt8])] = [(19, [3]), (20, [3]), (255, [0])]
        XCTAssertEqual(
            try Tap.controlRequest(uid: uid, token: token, vin: vin, eventId: 0, type: 6, params: params, nowS: t),
            s("climateOnRequest")
        )
    }

    func testRemoteCommandParamsMatchVectors() throws {
        let unlock = RemoteCommand.unlock.params.map { ($0.0, [UInt8($0.1)]) }
        XCTAssertEqual(
            try Tap.controlRequest(uid: uid, token: token, vin: vin, eventId: 99, type: RemoteCommand.unlock.type, params: unlock, nowS: t),
            s("unlockRequest")
        )
    }

    func testPinHashAndRequest() throws {
        XCTAssertEqual(try MgCrypto.pinHash("1234"), s("pinHash"))
        XCTAssertEqual(try Tap.pinRequest(uid: uid, token: token, vin: vin, pinHash: s("pinHash"), nowS: t), s("pinRequest"))
    }

    func testLoginBody() throws {
        let device = s("deviceId")
        XCTAssertEqual(try LoginFrame.build(phone: "9876543210", password: "secret-pass", deviceId: device, nowS: t), s("loginBody"))
        XCTAssertEqual(try MgCrypto.deviceId(phone: "9876543210", prefix: "haos-mg-ismart-india-"), device)
    }

    func testSignatures() {
        XCTAssertEqual(MgCrypto.tapSignature(s("statusRequest")), s("tapSignature"))
        XCTAssertEqual(MgCrypto.gatewaySignature(path: "/vehicle/userVinList", timestamp: "1792979136000"), s("gatewaySignature"))
    }

    func testGatewayDecrypt() throws {
        let g = obj("gateway")
        XCTAssertEqual(
            try MgCrypto.decryptGatewayBody(g["cipher"] as! String, timestamp: g["timestamp"] as! String, contentType: "application/json"),
            g["plain"] as! String
        )
    }

    func testStatusResponseDecodes() throws {
        let res = try Tap.decodeV21(s("statusResponse"))
        XCTAssertEqual(res.dispatcher.eventId, 4242)
        XCTAssertEqual(res.dispatcher.vin, vin)
        let f = try Tap.decodeStatusApp(try XCTUnwrap(res.app))
        let e = obj("statusExpect")
        func int(_ k: String) -> Int { (e[k] as! NSNumber).intValue }
        XCTAssertEqual(f.statusTime, int("statusTime"))
        XCTAssertEqual(f.basic.fuelLevelPrc, int("soc"))
        XCTAssertEqual(f.basic.mileage, int("mileage"))
        XCTAssertEqual(f.basic.locked, (e["locked"] as! NSNumber).boolValue)
        XCTAssertEqual(f.basic.tyreFrontLeft, int("tyreFL"))
        XCTAssertEqual(f.basic.batteryVoltage, int("battery"))
        XCTAssertEqual(f.basic.journeyId, int("journeyId"))
        XCTAssertEqual(f.alerts.count, int("alerts"))
        XCTAssertEqual(f.position.altitudeM, -2)

        let st = VehicleSnapshot.fromStatus(f)
        XCTAssertEqual(st.socPercent, int("soc"))
        XCTAssertEqual(try XCTUnwrap(st.odometerKm), Double(int("mileage")) / 10, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(st.tyres).frontLeft, (Double(int("tyreFL")) * 0.2 * 10).rounded() / 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(st.auxVolts), Double(int("battery")) / 10, accuracy: 1e-9)
    }

    func testChargeResponseDecodes() throws {
        let res = try Tap.decodeV21(s("chargeResponse"))
        let app = try XCTUnwrap(res.app)
        XCTAssertEqual(app.count, (v["chargeAppLen"] as! NSNumber).intValue)
        let c = ChargeStatus.from(try Tap.decodeChargeApp(app))
        XCTAssertEqual(try XCTUnwrap(c.socPercent), 59.0, accuracy: 1e-9)
        XCTAssertEqual(c.batteryEnergyKwh, 21.9, accuracy: 1e-9)
        XCTAssertEqual(c.rangeKm, 187.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.distanceSinceChargeKm), 36.6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.energySinceChargeKwh), 6.1, accuracy: 1e-9)
        XCTAssertEqual(c.currentA, 0.0, accuracy: 1e-9)
        XCTAssertEqual(c.voltageV, 375.5, accuracy: 1e-9)
        XCTAssertFalse(c.charging)
        XCTAssertFalse(c.pluggedIn)
        XCTAssertNil(c.minutesRemaining)
        XCTAssertNotNil(Tap.decodeChargeAppOrNil(app))
    }

    func testPendingAndSessionResults() throws {
        let pending = try Tap.decodeV21(s("pendingResponse"))
        XCTAssertEqual(pending.dispatcher.result, 4)
        XCTAssertEqual(pending.dispatcher.eventId, 777)
        XCTAssertNil(pending.app)
        XCTAssertEqual(try Tap.decodeV21(s("sessionInvalidResponse")).dispatcher.result, 2)
    }

    func testControlAndPinResponses() throws {
        let c = try Tap.decodeControlApp(try XCTUnwrap(try Tap.decodeV21(s("controlDoneResponse")).app))
        XCTAssertEqual(c.reqType, 1)
        XCTAssertEqual(c.reqStatus, 2)
        XCTAssertEqual(try Tap.decodePinResponse(s("pinOkResponse")).result, 0)
    }

    func testLoginRejectionIsReported() throws {
        let d = try Tap.encodeDispatcherV11(Tap.DispatcherV11(
            uid: nil, token: nil, applicationId: "001", vin: nil, eventCreationTime: t, eventId: nil, messageId: 2,
            messageCounter: nil, simInfo: nil, iccId: "12345678901234567890", appDataLength: 0, appDataEncoding: nil,
            appProtocolVersion: 513, testFlag: nil, result: 3, errorMessage: Array("Incorrect password".utf8)
        ))
        let payload: [UInt8] = [17, 0, UInt8(d.count + 4), 0] + d
        let raw = String(format: "%04X", payload.count * 2 + 5) + "1" + Hex.upper(payload)
        XCTAssertEqual(try LoginFrame.decode(raw), .rejected("Incorrect password"))
    }
}
