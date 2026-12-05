// Ported from volta-android (core/ismart/Tap.kt), itself a port of mg-ismart-india-client by John Lazarus (MIT).
// Every encoder/decoder mirrors one ASN.1 type field-for-field; golden vectors pin the exact bytes.

import Foundation

public enum Tap {
    static let protocolV21 = 33
    static let protocolV11 = 17
    static let appProtocol = 513
    static let reserved = 16
    static let statusApp = "511"
    static let controlApp = "510"
    static let pinApp = "313"
    static let chargeMessageId = 8
    static let i31 = 2_147_483_647
    static let u32 = 4_294_967_295
    static let u48 = 281_474_976_710_655

    // MARK: Dispatcher v2.1

    public struct Dispatcher: Equatable {
        public var uid: String?
        public var token: String?
        public var applicationId: String
        public var vin: String?
        public var messageId: Int
        public var eventCreationTime: Int
        public var eventId: Int?
        public var ulCounter: Int?
        public var dlCounter: Int?
        public var ackCounter: Int?
        public var ackRequired: Bool?
        public var appDataLength: Int?
        public var appDataEncoding: Int?
        public var appProtocolVersion: Int?
        public var testFlag: Int?
        public var result: Int?
        public var errorMessage: [UInt8]?

        /// The server's reason for a non-zero result, as readable text, or nil when it sent none.
        public var errorText: String? {
            guard let bytes = errorMessage else { return nil }
            let text = String(decoding: bytes, as: UTF8.self)
            let kept = String(String.UnicodeScalarView(text.unicodeScalars.filter {
                $0 == " " || !CharacterSet.controlCharacters.contains($0)
            }))
            let trimmed = kept.trimmingCharacters(in: .whitespacesAndNewlines)
            let capped = String(trimmed.prefix(200))
            return capped.isEmpty ? nil : capped
        }
    }

    static func encodeDispatcher(_ d: Dispatcher) throws -> [UInt8] {
        let w = BitWriter()
        let present: [Bool] = [
            d.uid != nil, d.token != nil, d.vin != nil, d.eventId != nil, d.ulCounter != nil, d.dlCounter != nil,
            d.ackCounter != nil, d.ackRequired != nil, d.appDataLength != nil, d.appDataEncoding != nil,
            d.appProtocolVersion != nil, d.testFlag != nil, d.result != nil, d.errorMessage != nil,
        ]
        for p in present { w.bit(p) }
        if let v = d.uid { try w.ia5Fixed(v, 50) }
        if let v = d.token { try w.ia5Fixed(v, 40) }
        try w.ia5Fixed(d.applicationId, 3)
        if let v = d.vin { try w.ia5Fixed(v, 17) }
        try w.int(d.messageId, 0, 255)
        try w.int(d.eventCreationTime, 0, i31)
        if let v = d.eventId { try w.int(v, 0, i31) }
        if let v = d.ulCounter { try w.int(v, 0, 65535) }
        if let v = d.dlCounter { try w.int(v, 0, 65535) }
        if let v = d.ackCounter { try w.int(v, 0, 65535) }
        if let v = d.ackRequired { w.bit(v) }
        if let v = d.appDataLength { try w.int(v, 0, 65535) }
        if let v = d.appDataEncoding { try w.int(v, 0, 2) }
        if let v = d.appProtocolVersion { try w.int(v, 0, 65535) }
        if let v = d.testFlag { try w.int(v, 1, 3) }
        if let v = d.result { try w.int(v, 0, 65535) }
        if let v = d.errorMessage { try w.octets(v, 1, 1024) }
        return w.toBytes()
    }

    static func decodeDispatcher(_ bytes: [UInt8]) throws -> Dispatcher {
        let r = BitReader(bytes)
        var p = [Bool]()
        for _ in 0..<14 { p.append(try r.bit()) }
        let uid = try p[0] ? r.ia5Fixed(50) : nil
        let token = try p[1] ? r.ia5Fixed(40) : nil
        let app = try r.ia5Fixed(3)
        let vin = try p[2] ? r.ia5Fixed(17) : nil
        let msg = try r.int(0, 255)
        let created = try r.int(0, i31)
        let eventId = try p[3] ? r.int(0, i31) : nil
        let ul = try p[4] ? r.int(0, 65535) : nil
        let dl = try p[5] ? r.int(0, 65535) : nil
        let ack = try p[6] ? r.int(0, 65535) : nil
        let ackReq = try p[7] ? r.bit() : nil
        let len = try p[8] ? r.int(0, 65535) : nil
        let enc = try p[9] ? r.int(0, 2) : nil
        let proto = try p[10] ? r.int(0, 65535) : nil
        let test = try p[11] ? r.int(1, 3) : nil
        let result = try p[12] ? r.int(0, 65535) : nil
        let err = try p[13] ? r.octets(1, 1024) : nil
        return Dispatcher(
            uid: uid, token: token, applicationId: app, vin: vin, messageId: msg, eventCreationTime: created,
            eventId: eventId, ulCounter: ul, dlCounter: dl, ackCounter: ack, ackRequired: ackReq, appDataLength: len,
            appDataEncoding: enc, appProtocolVersion: proto, testFlag: test, result: result, errorMessage: err
        )
    }

    // MARK: Requests

    private static func requestDispatcher(
        uid: String, token: String, vin: String, appId: String, app: [UInt8], eventId: Int, nowS: Int, messageId: Int = 1
    ) throws -> [UInt8] {
        try encodeDispatcher(Dispatcher(
            uid: uid, token: token, applicationId: appId, vin: vin, messageId: messageId, eventCreationTime: nowS,
            eventId: eventId, ulCounter: 0, dlCounter: 0, ackCounter: 0, ackRequired: false, appDataLength: app.count,
            appDataEncoding: 0, appProtocolVersion: appProtocol, testFlag: 2, result: 0, errorMessage: nil
        ))
    }

    private static func frameV21(_ dispatcher: [UInt8], _ app: [UInt8]) throws -> String {
        let dLen = dispatcher.count + 3
        guard dLen <= 255 else { throw TapFormatError("TAP dispatcher too large") }
        let payload: [UInt8] = [UInt8(protocolV21), UInt8(dLen), 0] + [UInt8](repeating: 0, count: reserved) + dispatcher + app
        return "1" + String(format: "%04X", payload.count + 3) + Hex.upper(payload)
    }

    public static func statusRequest(uid: String, token: String, vin: String, eventId: Int, nowS: Int) throws -> String {
        let app = try BitWriter().int(2, 0, 255).toBytes()
        return try frameV21(
            requestDispatcher(uid: uid, token: token, vin: vin, appId: statusApp, app: app, eventId: eventId, nowS: nowS),
            app
        )
    }

    public static func chargeRequest(uid: String, token: String, vin: String, eventId: Int, nowS: Int) throws -> String {
        try frameV21(
            requestDispatcher(
                uid: uid, token: token, vin: vin, appId: statusApp, app: [], eventId: eventId, nowS: nowS,
                messageId: chargeMessageId
            ),
            []
        )
    }

    /// OTARVCReq: remote command `type` with (paramId, value) pairs.
    public static func controlRequest(
        uid: String, token: String, vin: String, eventId: Int, type: Int, params: [(Int, [UInt8])], nowS: Int
    ) throws -> String {
        let w = BitWriter().bit(!params.isEmpty)
        try w.octetsFixed([UInt8(truncatingIfNeeded: type)])
        if !params.isEmpty {
            try w.int(params.count, 1, 10)
            for (id, value) in params {
                try w.int(id, 0, 65535)
                try w.octets(value, 1, 255)
            }
        }
        let app = w.toBytes()
        return try frameV21(
            requestDispatcher(uid: uid, token: token, vin: vin, appId: controlApp, app: app, eventId: eventId, nowS: nowS),
            app
        )
    }

    public static func pinRequest(uid: String, token: String, vin: String, pinHash: String, nowS: Int) throws -> String {
        let app = try BitWriter().ia5Fixed(pinHash, 32).toBytes()
        let body = try encodeDispatcherV11(DispatcherV11(
            uid: uid, token: token, applicationId: pinApp, vin: vin, eventCreationTime: nowS, eventId: nil,
            messageId: 1, messageCounter: (1, 0), simInfo: "1234567890987654321", iccId: "12345678901234567890",
            appDataLength: app.count, appDataEncoding: 0, appProtocolVersion: appProtocol, testFlag: 2,
            result: nil, errorMessage: nil
        ))
        let dLen = body.count + 4
        guard dLen <= 255 else { throw TapFormatError("TAP PIN dispatcher too large") }
        let payload: [UInt8] = [UInt8(protocolV11), 0, UInt8(dLen), 0] + body + app
        return String(format: "%04X", payload.count * 2 + 5) + "1" + Hex.upper(payload)
    }

    // MARK: Dispatcher v1.1 (login and PIN)

    public struct DispatcherV11 {
        public var uid: String?
        public var token: String?
        public var applicationId: String
        public var vin: String?
        public var eventCreationTime: Int
        public var eventId: Int?
        public var messageId: Int
        public var messageCounter: (Int, Int)?
        public var simInfo: String?
        public var iccId: String
        public var appDataLength: Int
        public var appDataEncoding: Int?
        public var appProtocolVersion: Int
        public var testFlag: Int?
        public var result: Int?
        public var errorMessage: [UInt8]?
    }

    static func encodeDispatcherV11(_ d: DispatcherV11) throws -> [UInt8] {
        let w = BitWriter()
        // OPTIONAL bitmap: uid token vin eventID messageCounter ackRequired stateless crqm basicPosition
        // networkInfo simInfo hmiLanguage applicationDataEncoding testFlag result errorMessage
        let present: [Bool] = [
            d.uid != nil, d.token != nil, d.vin != nil, d.eventId != nil, d.messageCounter != nil, false, false, false,
            false, false, d.simInfo != nil, false, d.appDataEncoding != nil, d.testFlag != nil, d.result != nil,
            d.errorMessage != nil,
        ]
        for p in present { w.bit(p) }
        if let v = d.uid { try w.ia5Fixed(v, 50) }
        if let v = d.token { try w.ia5Fixed(v, 40) }
        try w.ia5Fixed(d.applicationId, 3)
        if let v = d.vin { try w.ia5Fixed(v, 17) }
        try w.int(d.eventCreationTime, 0, u32)
        if let v = d.eventId { try w.int(v, 0, u48) }
        try w.int(d.messageId, 0, 255)
        if let counter = d.messageCounter {
            try w.int(counter.0, 0, 255)
            try w.int(counter.1, 0, 255)
        }
        if let v = d.simInfo { try w.numericFixed(v, 19) }
        try w.numericFixed(d.iccId, 20)
        try w.int(d.appDataLength, 0, u32)
        if let v = d.appDataEncoding { try w.int(v, 0, 2) }
        try w.int(d.appProtocolVersion, 0, 65535)
        if let v = d.testFlag { try w.int(v, 1, 3) }
        if let v = d.result { try w.int(v, 0, 65535) }
        if let v = d.errorMessage { try w.octets(v, 1, 1024) }
        return w.toBytes()
    }

    static func decodeDispatcherV11(_ bytes: [UInt8]) throws -> DispatcherV11 {
        let r = BitReader(bytes)
        var p = [Bool]()
        for _ in 0..<16 { p.append(try r.bit()) }
        let uid = try p[0] ? r.ia5Fixed(50) : nil
        let token = try p[1] ? r.ia5Fixed(40) : nil
        let app = try r.ia5Fixed(3)
        let vin = try p[2] ? r.ia5Fixed(17) : nil
        let created = try r.int(0, u32)
        let eventId = try p[3] ? r.int(0, u48) : nil
        let msg = try r.int(0, 255)
        var counter: (Int, Int)?
        if p[4] {
            let up = try r.int(0, 255)
            let down = try r.int(0, 255)
            counter = (up, down)
        }
        if p[5] { _ = try r.bit() }
        if p[6] { _ = try r.bit() }
        if p[7] { _ = try r.bit() }
        if p[8] {
            _ = try r.int(-90_000_000, 90_000_000)
            _ = try r.int(-180_000_000, 180_000_000)
        }
        if p[9] {
            for _ in 0..<4 { _ = try r.numericFixed(3) }
            _ = try r.int(0, 99)
        }
        let sim = try p[10] ? r.numericFixed(19) : nil
        if p[11] { _ = try r.int(0, 4) }
        let icc = try r.numericFixed(20)
        let len = try r.int(0, u32)
        let enc = try p[12] ? r.int(0, 2) : nil
        let proto = try r.int(0, 65535)
        let test = try p[13] ? r.int(1, 3) : nil
        let result = try p[14] ? r.int(0, 65535) : nil
        let err = try p[15] ? r.octets(1, 1024) : nil
        return DispatcherV11(
            uid: uid, token: token, applicationId: app, vin: vin, eventCreationTime: created, eventId: eventId,
            messageId: msg, messageCounter: counter, simInfo: sim, iccId: icc, appDataLength: len, appDataEncoding: enc,
            appProtocolVersion: proto, testFlag: test, result: result, errorMessage: err
        )
    }

    // MARK: Responses

    public struct V21Response {
        public let dispatcher: Dispatcher
        public let app: [UInt8]?
    }

    public static func decodeV21(_ raw: String) throws -> V21Response {
        let chars = Array(raw.utf8)
        guard chars.count >= 5, chars[0] == UInt8(ascii: "1") else {
            throw TapFormatError("unexpected TAP v2.1 response framing")
        }
        let data = try Hex.bytes(String(decoding: chars[5...], as: UTF8.self))
        guard data.count >= 19 else { throw TapFormatError("short TAP v2.1 response") }
        guard Int(data[0]) == protocolV21 else { throw TapFormatError("unsupported TAP response protocol") }
        let dLen = Int(data[1])
        let dEnd = reserved + dLen
        guard dLen >= 3, dEnd <= data.count else { throw TapFormatError("invalid TAP dispatcher length") }
        let d = try decodeDispatcher(Array(data[19..<dEnd]))
        if let enc = d.appDataEncoding, enc != 0 { throw TapFormatError("unsupported TAP app encoding") }
        if let proto = d.appProtocolVersion, proto != appProtocol { throw TapFormatError("unsupported TAP app protocol") }
        guard [0, 4, 6].contains(d.result ?? 0) else { return V21Response(dispatcher: d, app: nil) }
        let appLen = d.appDataLength ?? 0
        if appLen == 0 { return V21Response(dispatcher: d, app: nil) }
        guard dEnd + appLen <= data.count else { throw TapFormatError("truncated TAP app data") }
        return V21Response(dispatcher: d, app: Array(data[dEnd..<(dEnd + appLen)]))
    }

    public static func decodePinResponse(_ raw: String) throws -> DispatcherV11 {
        let chars = Array(raw.utf8)
        let hex = (chars.count >= 5 && chars[4] == UInt8(ascii: "1")) ? String(decoding: chars[5...], as: UTF8.self) : raw
        let payload = try Hex.bytes(hex)
        guard payload.count >= 4 else { throw TapFormatError("short TAP PIN header") }
        let dLen = Int(payload[2]) + (Int(payload[3]) << 8)
        guard Int(payload[0]) == protocolV11, dLen >= 5, dLen <= payload.count else {
            throw TapFormatError("invalid TAP PIN dispatcher header")
        }
        let d = try decodeDispatcherV11(Array(payload[4..<dLen]))
        guard d.applicationId == pinApp else { throw TapFormatError("unexpected PIN application identity") }
        return d
    }

    // MARK: Vehicle status payloads

    public struct Position: Equatable {
        public let latitudeMicro: Int
        public let longitudeMicro: Int
        public let altitudeM: Int
        public let heading: Int
        public let speedTenths: Int
        public let hdop: Int
        public let satellites: Int
        public let timeSeconds: Int
        public let gpsStatus: Int
    }

    private static func readPosition(_ r: BitReader) throws -> Position {
        let lat = try r.int(-90_000_000, 90_000_000)
        let lon = try r.int(-180_000_000, 180_000_000)
        let alt = try r.int(-100, 8900)
        let heading = try r.int(0, 359)
        let speed = try r.int(-1000, 4500)
        let hdop = try r.int(0, 1000)
        let sats = try r.int(0, 16)
        let time = try r.int(0, i31)
        let gps = try r.int(0, 3)
        return Position(
            latitudeMicro: lat, longitudeMicro: lon, altitudeM: alt, heading: heading, speedTenths: speed, hdop: hdop,
            satellites: sats, timeSeconds: time, gpsStatus: gps
        )
    }

    /// RvsBasicStatus513, in raw protocol units.
    public struct BasicStatus: Equatable {
        public let driverDoor, passengerDoor, rearLeftDoor, rearRightDoor, boot, bonnet, locked: Bool
        public let driverWindow, passengerWindow, rearLeftWindow, rearRightWindow, sunroof: Bool?
        public let tyreFrontRight, tyreFrontLeft, tyreRearRight, tyreRearLeft, tyreMonitor: Int?
        public let sideLights, dippedBeam, mainBeam: Bool
        public let alarm: Int?
        public let engineStatus, powerMode, lastKeySeen, journeyDistance: Int
        public let journeyId: Int
        public let interiorTemp, exteriorTemp, fuelLevelPrc, fuelRange, remoteClimate: Int
        public let seatHeatLeft, seatHeatRight: Int?
        public let canBusActive: Bool
        public let lastCanActivity: Int
        public let clusterFuelSegment: Int
        public let mileage: Int
        public let batteryVoltage: Int
        public let ext1, ext2: Int?
        public let handBrake: Bool
    }

    private static func readBasic(_ r: BitReader) throws -> BasicStatus {
        var p = [Bool]()
        for _ in 0..<15 { p.append(try r.bit()) }
        func ob(_ i: Int) throws -> Bool? { try p[i] ? r.bit() : nil }
        func oi(_ i: Int) throws -> Int? { try p[i] ? r.int(0, 255) : nil }
        let dd = try r.bit()
        let pd = try r.bit()
        let rl = try r.bit()
        let rr = try r.bit()
        let bt = try r.bit()
        let bn = try r.bit()
        let lk = try r.bit()
        let dw = try ob(0)
        let pw = try ob(1)
        let rlw = try ob(2)
        let rrw = try ob(3)
        let sr = try ob(4)
        let tfr = try oi(5)
        let tfl = try oi(6)
        let trr = try oi(7)
        let trl = try oi(8)
        let tm = try oi(9)
        let side = try r.bit()
        let dip = try r.bit()
        let main = try r.bit()
        let alarm = try oi(10)
        let engine = try r.int(0, 255)
        let power = try r.int(0, 255)
        let key = try r.int(0, 65535)
        let jd = try r.int(0, 65535)
        let jid = try r.int(0, i31)
        let inside = try r.int(-128, 127)
        let outside = try r.int(-128, 127)
        let fuel = try r.int(0, 255)
        let range = try r.int(0, 65535)
        let climate = try r.int(0, 255)
        let shl = try oi(11)
        let shr = try oi(12)
        let can = try r.bit()
        let canT = try r.int(0, i31)
        let seg = try r.int(0, 255)
        let mileage = try r.int(0, i31)
        let volt = try r.int(0, 65535)
        let e1 = try p[13] ? r.int(0, i31) : nil
        let e2 = try p[14] ? r.int(0, i31) : nil
        let hb = try r.bit()
        return BasicStatus(
            driverDoor: dd, passengerDoor: pd, rearLeftDoor: rl, rearRightDoor: rr, boot: bt, bonnet: bn, locked: lk,
            driverWindow: dw, passengerWindow: pw, rearLeftWindow: rlw, rearRightWindow: rrw, sunroof: sr,
            tyreFrontRight: tfr, tyreFrontLeft: tfl, tyreRearRight: trr, tyreRearLeft: trl, tyreMonitor: tm,
            sideLights: side, dippedBeam: dip, mainBeam: main, alarm: alarm, engineStatus: engine, powerMode: power,
            lastKeySeen: key, journeyDistance: jd, journeyId: jid, interiorTemp: inside, exteriorTemp: outside,
            fuelLevelPrc: fuel, fuelRange: range, remoteClimate: climate, seatHeatLeft: shl, seatHeatRight: shr,
            canBusActive: can, lastCanActivity: canT, clusterFuelSegment: seg, mileage: mileage, batteryVoltage: volt,
            ext1: e1, ext2: e2, handBrake: hb
        )
    }

    public struct StatusFrame: Equatable {
        public let statusTime: Int
        public let position: Position
        public let basic: BasicStatus
        public let alerts: [Alert]

        public struct Alert: Equatable {
            public let code: Int
            public let value: Int
        }
    }

    public static func decodeStatusApp(_ app: [UInt8]) throws -> StatusFrame {
        let r = BitReader(app)
        let hasExt = try r.bit()
        let time = try r.int(0, i31)
        let pos = try readPosition(r)
        let basic = try readBasic(r)
        var alerts = [StatusFrame.Alert]()
        if hasExt {
            let n = try r.int(0, 64)
            for _ in 0..<n {
                let code = try r.int(0, 255)
                let value = try r.int(0, 255)
                alerts.append(.init(code: code, value: value))
            }
        }
        return StatusFrame(statusTime: time, position: pos, basic: basic, alerts: alerts)
    }

    public struct ControlFrame: Equatable {
        public let reqType: Int
        public let reqStatus: Int
        public let failureType: Int?
    }

    public static func decodeControlApp(_ app: [UInt8]) throws -> ControlFrame {
        let r = BitReader(app)
        let hasFailure = try r.bit()
        let type = Int(try r.octetsFixed(1)[0])
        let status = Int(try r.octetsFixed(1)[0])
        let failure = try hasFailure ? r.int(0, 255) : nil
        return ControlFrame(reqType: type, reqStatus: status, failureType: failure)
    }

    /// RvsChargingStatus, in raw protocol units.
    public struct ChargeFrame: Equatable {
        public let statusTime: Int
        public let realtimePower: Int
        public let powerLevelPrc: Int?
        public let charging: Bool
        public let gunConnected: Bool
        public let fuelRange: Int
        public let chargingType: Int
        public let timeLevelPrc: Int?
        public let startTime: Int?
        public let endTime: Int?
        public let current: Int
        public let voltage: Int
        public let pileId: String?
        public let pileSupplier: String?
        public let workingCurrent: Int?
        public let workingVoltage: Int?
        public let mileageSinceCharge: Int?
        public let powerUsageSinceCharge: Int?
        public let mileageOfDay: Int?
        public let powerUsageOfDay: Int?
        public let staticConsumption: Int?
        public let phase: Int?
        public let duration: Int?
        public let lastChargeEndingPower: Int?
        public let totalCapacity: Int?
        public let fotaLowestVoltage: Int?
        public let mileage: Int
    }

    /// 2020-01-01: a charging frame stamped earlier than this was not decoded right.
    static let minPlausibleTimeS = 1_577_836_800

    /// The charging frame from any model, or nil when `app` isn't one (checked by decoding, not by length).
    public static func decodeChargeAppOrNil(_ app: [UInt8]) -> ChargeFrame? {
        guard !app.isEmpty, let f = try? decodeChargeApp(app) else { return nil }
        guard f.statusTime >= minPlausibleTimeS, (f.powerLevelPrc ?? 0) <= 1000 else { return nil }
        return f
    }

    public static func decodeChargeApp(_ app: [UInt8]) throws -> ChargeFrame {
        let r = BitReader(app)
        let time = try r.int(0, i31)
        _ = try readPosition(r)
        var p = [Bool]()
        for _ in 0..<22 { p.append(try r.bit()) }
        func o16(_ i: Int) throws -> Int? { try p[i] ? r.int(0, 65535) : nil }
        func o31(_ i: Int) throws -> Int? { try p[i] ? r.int(0, i31) : nil }
        let rp = try r.int(0, 65535)
        let level = try o16(0)
        let st = try r.bit()
        let gun = try r.bit()
        let range = try r.int(0, 65535)
        let type = try r.int(0, 255)
        let tl = try o16(1)
        let start = try o31(2)
        let end = try o31(3)
        let cur = try r.int(0, 65535)
        let volt = try r.int(0, 65535)
        let pile = try p[4] ? r.ia5(0, 64) : nil
        let sup = try p[5] ? r.ia5(0, 64) : nil
        let wc = try o16(6)
        let wv = try o16(7)
        let ms = try o16(8)
        let pu = try o16(9)
        let md = try o16(10)
        let pd = try o16(11)
        let sec = try o16(12)
        let phase = try p[13] ? r.int(0, 255) : nil
        let dur = try o31(14)
        let lce = try o16(15)
        let cap = try o16(16)
        let fota = try p[17] ? r.int(0, 255) : nil
        let mileage = try r.int(0, i31)
        // extendedData1...4 follow; not used.
        return ChargeFrame(
            statusTime: time, realtimePower: rp, powerLevelPrc: level, charging: st, gunConnected: gun, fuelRange: range,
            chargingType: type, timeLevelPrc: tl, startTime: start, endTime: end, current: cur, voltage: volt,
            pileId: pile, pileSupplier: sup, workingCurrent: wc, workingVoltage: wv, mileageSinceCharge: ms,
            powerUsageSinceCharge: pu, mileageOfDay: md, powerUsageOfDay: pd, staticConsumption: sec, phase: phase,
            duration: dur, lastChargeEndingPower: lce, totalCapacity: cap, fotaLowestVoltage: fota, mileage: mileage
        )
    }
}
