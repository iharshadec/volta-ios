// Ported from volta-android (core/ismart/MgIsmartClient.kt), itself a port of mg-ismart-india-client by
// John Lazarus (MIT): one session, logins only when the server says the session is invalid, a guard against login
// tug-of-war, polled status/charge frames, PIN-verified commands.

import Foundation

public struct Credentials: Equatable, Sendable {
    public let phone: String
    public let password: String

    public init(phone: String, password: String) {
        self.phone = phone
        self.password = password
    }
}

/// Persists the session so restarts and background work don't log in again.
public protocol SessionStore: AnyObject {
    func load() -> Session?
    func save(_ session: Session?)
}

/// Remembers recent logins so the 3-per-hour limit survives restarts.
public protocol LoginHistoryStore: AnyObject {
    func load() -> [Date]
    func save(_ logins: [Date])
}

public final class InMemorySessionStore: SessionStore {
    private var session: Session?
    public init(_ session: Session? = nil) { self.session = session }
    public func load() -> Session? { session }
    public func save(_ session: Session?) { self.session = session }
}

public final class InMemoryLoginHistory: LoginHistoryStore {
    private var logins: [Date] = []
    public init() {}
    public func load() -> [Date] { logins }
    public func save(_ logins: [Date]) { self.logins = logins }
}

/// How the client reaches the network; tests swap in a stub.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 40
        config.timeoutIntervalForResource = 120
        config.urlCache = nil
        config.httpCookieStorage = nil
        session = URLSession(configuration: config)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ISmartError.server("MG server sent no HTTP response") }
        return (data, http)
    }
}

/// One status read: the full status, plus the charging frame when it came.
public struct Reading: Codable, Equatable, Sendable {
    public var snapshot: VehicleSnapshot
    public var charge: ChargeStatus?

    public init(snapshot: VehicleSnapshot, charge: ChargeStatus?) {
        self.snapshot = snapshot
        self.charge = charge
    }
}

/// Serialises async work: one MG request sequence at a time (actors alone are re-entrant across `await`).
actor AsyncGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func leave() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

public actor ISmartClient {
    public static let userAgent = "CER_IKE_01/2.3.0 (iPad; iOS 26.3; Scale/2.00)"
    public static let statusAttempts = 10
    public static let commandAttempts = 15
    public static let maxLoginsPerHour = 3

    private let transport: HTTPTransport
    private let credentials: @Sendable () -> Credentials?
    private let sessions: SessionStore
    private let loginHistory: LoginHistoryStore
    private let deviceIdPrefix: String
    private let now: @Sendable () -> Date
    private let tapLoginURL: URL
    private let tapStatusURL: URL
    private let gatewayBase: String
    private let pollDelay: UInt64
    private let commandDelay: UInt64
    private let loginRetryDelay: UInt64
    private let gate = AsyncGate()

    public private(set) var vin: String?

    public init(
        transport: HTTPTransport = URLSessionTransport(),
        credentials: @escaping @Sendable () -> Credentials?,
        sessions: SessionStore,
        loginHistory: LoginHistoryStore = InMemoryLoginHistory(),
        deviceIdPrefix: String = "volta-ios-",
        now: @escaping @Sendable () -> Date = { Date() },
        tapLoginURL: URL = URL(string: "https://iov-tap.mgindia.co.in/TAP.Web/ota.mp")!,
        tapStatusURL: URL = URL(string: "https://iov-tap.mgindia.co.in/TAP.Web/ota.mpv21")!,
        gatewayBase: String = "https://iov-gateway.mgindia.co.in/api.app/v1",
        pollDelayMs: UInt64 = 1500,
        commandDelayMs: UInt64 = 2000,
        loginRetryDelayMs: UInt64 = 1500
    ) {
        self.transport = transport
        self.credentials = credentials
        self.sessions = sessions
        self.loginHistory = loginHistory
        self.deviceIdPrefix = deviceIdPrefix
        self.now = now
        self.tapLoginURL = tapLoginURL
        self.tapStatusURL = tapStatusURL
        self.gatewayBase = gatewayBase
        pollDelay = pollDelayMs * 1_000_000
        commandDelay = commandDelayMs * 1_000_000
        loginRetryDelay = loginRetryDelayMs * 1_000_000
    }

    private var nowS: Int { Int(now().timeIntervalSince1970) }

    private func serialized<T>(_ body: () async throws -> T) async throws -> T {
        await gate.enter()
        do {
            let result = try await body()
            await gate.leave()
            return result
        } catch {
            await gate.leave()
            throw error
        }
    }

    private func sleep(_ nanos: UInt64) async throws {
        if nanos > 0 { try await Task.sleep(nanoseconds: nanos) }
    }

    // MARK: Transport

    private func postTap(_ url: URL, _ body: String) async throws -> String {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(body.utf8)
        req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue("en-US;q=1", forHTTPHeaderField: "Accept-Language")
        req.setValue(MgCrypto.tapSignature(body), forHTTPHeaderField: "APP-SIGNATURE")
        req.setValue("1", forHTTPHeaderField: "SIGNATURE")
        let (data, res) = try await transport.send(req)
        guard (200..<300).contains(res.statusCode) else { throw ISmartError.server("MG server error: HTTP \(res.statusCode)") }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Session

    /// Logs in explicitly (first sign-in or Reconnect). Resets the tug-of-war guard.
    @discardableResult
    public func signIn() async throws -> Session {
        try await serialized {
            loginHistory.save([])
            return try await loginLocked()
        }
    }

    public func signOut() {
        sessions.save(nil)
        vin = nil
    }

    func setVinForTesting(_ vin: String) { self.vin = vin }

    /// When the login guard lets the next login through, or nil if one is allowed now.
    public func nextLoginAllowedAt() -> Date? {
        let t = now()
        let recent = loginHistory.load().filter { t.timeIntervalSince($0) <= 3600 }.sorted()
        return recent.count >= Self.maxLoginsPerHour ? recent[0].addingTimeInterval(3600) : nil
    }

    private func loginLocked() async throws -> Session {
        guard let creds = credentials() else { throw ISmartError.notSignedIn }
        let t = now()
        var recent = loginHistory.load().filter { t.timeIntervalSince($0) <= 3600 }.sorted()
        if recent.count >= Self.maxLoginsPerHour {
            throw ISmartError.throttled(retryAt: recent[0].addingTimeInterval(3600))
        }
        recent.append(t)
        loginHistory.save(recent)
        var last: Error?
        for attempt in 0..<3 {
            do {
                let body = try LoginFrame.build(
                    phone: creds.phone,
                    password: creds.password,
                    deviceId: MgCrypto.deviceId(phone: creds.phone, prefix: deviceIdPrefix),
                    nowS: nowS
                )
                let raw = try await postTap(tapLoginURL, body)
                switch try LoginFrame.decode(raw) {
                case let .ok(session):
                    sessions.save(session)
                    return session
                case let .rejected(message):
                    throw mfaRequired(message) ? ISmartError.mfaRequired(message) : ISmartError.loginRejected(message)
                }
            } catch let e as ISmartError {
                switch e {
                case .loginRejected, .mfaRequired, .invalidPhone:
                    throw e // each POST counts against MG's daily quota
                default:
                    last = e
                }
            } catch {
                last = error
            }
            if attempt < 2 { try await sleep(loginRetryDelay) }
        }
        if let urlError = last as? URLError { throw urlError }
        let reason = (last as? ISmartError)?.userMessage ?? last.map { "\($0)" } ?? "unknown"
        throw ISmartError.server("Login failed: \(reason)")
    }

    private func session() async throws -> Session {
        if let s = sessions.load() { return s }
        return try await loginLocked()
    }

    // MARK: Gateway (REST)

    private func gatewayGet(_ path: String, retry: Bool = true) async throws -> [String: Any] {
        let s = try await session()
        guard let url = URL(string: gatewayBase + path) else { throw ISmartError.server("Bad gateway URL") }
        let ts = String(Int64(now().timeIntervalSince1970 * 1000))
        let ct = "application/json"
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(ct, forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "APP-CONTENT-ENCRYPTED")
        req.setValue("en-us", forHTTPHeaderField: "APP-LANGUAGE-TYPE")
        req.setValue(s.token, forHTTPHeaderField: "APP-LOGIN-TOKEN")
        req.setValue(s.uid, forHTTPHeaderField: "APP-USER-ID")
        req.setValue(ts, forHTTPHeaderField: "APP-SEND-DATE")
        req.setValue(MgCrypto.gatewaySignature(path: path, timestamp: ts, contentType: ct), forHTTPHeaderField: "APP-VERIFICATION-STRING")
        req.setValue(ct, forHTTPHeaderField: "ORIGINAL-CONTENT-TYPE")
        let (data, res) = try await transport.send(req)
        guard (200..<300).contains(res.statusCode) else { throw ISmartError.server("MG gateway error: HTTP \(res.statusCode)") }
        let sendDate = res.value(forHTTPHeaderField: "APP-SEND-DATE") ?? ""
        let origType = res.value(forHTTPHeaderField: "ORIGINAL-CONTENT-TYPE") ?? ct
        let plain = try MgCrypto.decryptGatewayBody(String(decoding: data, as: UTF8.self), timestamp: sendDate, contentType: origType)
        guard let parsed = try JSONSerialization.jsonObject(with: Data(plain.utf8)) as? [String: Any] else {
            throw ISmartError.server("MG gateway sent an unreadable answer")
        }
        let code = (parsed["code"] as? NSNumber)?.intValue
        let message = parsed["message"] as? String
        if code == 7 || (code != nil && code != 0 && sessionInvalid(message)) {
            guard retry else { throw ISmartError.server("MG session stays invalid after login") }
            sessions.save(nil)
            _ = try await loginLocked()
            return try await gatewayGet(path, retry: false)
        }
        if let code, code != 0 { throw ISmartError.server(message ?? "MG gateway error \(code)") }
        return parsed
    }

    public func vehicles() async throws -> [Vehicle] {
        try await serialized { try await vehiclesLocked() }
    }

    private func vehiclesLocked() async throws -> [Vehicle] {
        let data = try await gatewayGet("/vehicle/userVinList")
        let list = Self.vehicleObjects(data)
        let vehicles: [Vehicle] = list.compactMap { o in
            let vinValue = ["vin", "VIN", "vinNo", "vehicleVin"].lazy.compactMap { o[$0] as? String }.first
            guard let vin = vinValue else { return nil }
            return Vehicle(
                vin: vin,
                series: o["series"] as? String,
                model: o["modelName"] as? String,
                colorName: o["colorName"] as? String,
                isSubAccount: (o["isSubaccount"] as? Bool) ?? false
            )
        }
        if vin == nil || !vehicles.contains(where: { $0.vin == vin }) { vin = vehicles.first?.vin }
        return vehicles
    }

    static func vehicleObjects(_ element: Any?) -> [[String: Any]] {
        if let array = element as? [Any] { return array.compactMap { $0 as? [String: Any] } }
        if let object = element as? [String: Any] {
            for key in ["list", "vehicleList", "vehicles", "vinList", "result"] {
                if let array = object[key] as? [Any] { return array.compactMap { $0 as? [String: Any] } }
            }
            return vehicleObjects(object["data"])
        }
        return []
    }

    // MARK: Status

    /// Full status, then (optionally) the charging frame, each polled to completion as the MG app does.
    public func read(includeCharge: Bool = true) async throws -> Reading {
        try await serialized {
            if vin == nil { _ = try await vehiclesLocked() }
            guard let v = vin else { throw ISmartError.server("No vehicle on this MG account") }
            let statusApp = try await poll(label: "Status", vin: v, unavailable: []) { vin, s, ev, t in
                try Tap.statusRequest(uid: s.uid, token: s.token, vin: vin, eventId: ev, nowS: t)
            }
            guard let statusApp else {
                throw ISmartError.server("The car did not answer (it may be in a weak signal area)")
            }
            let status = try Tap.decodeStatusApp(statusApp)
            var charge: ChargeStatus?
            if includeCharge {
                do {
                    let app = try await poll(label: "Charge", vin: v, unavailable: [5], tolerateFraming: true) { vin, s, ev, t in
                        try Tap.chargeRequest(uid: s.uid, token: s.token, vin: vin, eventId: ev, nowS: t)
                    }
                    charge = app.flatMap { Tap.decodeChargeAppOrNil($0) }.map { ChargeStatus.from($0) }
                } catch ISmartError.serverResult {
                    charge = nil // the status has already arrived; only the charging figures are lost
                }
            }
            return Reading(snapshot: VehicleSnapshot.fromStatus(status), charge: charge)
        }
    }

    /// Polls one request until its app payload arrives; nil = not available. Re-logs in at most once.
    private func poll(
        label: String,
        vin: String,
        unavailable: Set<Int>,
        tolerateFraming: Bool = false,
        frame: (String, Session, Int, Int) throws -> String
    ) async throws -> [UInt8]? {
        loginLoop: for loginAttempt in 0..<2 {
            var eventId = 0
            for attempt in 0..<Self.statusAttempts {
                let s = try await session()
                let res: Tap.V21Response
                do {
                    let body = try frame(vin, s, eventId, nowS)
                    let raw = try await postTap(tapStatusURL, body)
                    res = try Tap.decodeV21(raw)
                } catch is TapFormatError {
                    guard tolerateFraming else { throw ISmartError.server("\(label) response could not be read") }
                    try await sleep(pollDelay)
                    continue
                }
                let d = res.dispatcher
                if let dv = d.vin, dv != vin { throw ISmartError.server("\(label) response is for a different vehicle") }
                let result = d.result ?? 0
                if result == 2 {
                    guard loginAttempt == 0 else { throw ISmartError.server("\(label): session invalid") }
                    sessions.save(nil)
                    _ = try await loginLocked()
                    continue loginLoop
                } else if unavailable.contains(result) {
                    return nil
                } else if ![0, 4, 6].contains(result) {
                    throw ISmartError.serverResult(label: label, result: result, message: d.errorText)
                }
                if let app = res.app { return app }
                eventId = d.eventId ?? eventId
                if attempt < Self.statusAttempts - 1 { try await sleep(pollDelay) }
            }
            return nil
        }
        return nil
    }

    // MARK: Commands

    /// Checks `pinHash` with MG, the same check every command starts with, without sending anything to the car.
    public func checkPin(_ pinHash: String) async throws {
        try await serialized {
            if vin == nil { _ = try await vehiclesLocked() }
            guard let v = vin else { throw ISmartError.server("No vehicle on this MG account") }
            try await verifyPin(vin: v, pinHash: pinHash)
        }
    }

    /// Sends `command` after PIN verification. Lock/unlock/windows that never report completion are verified
    /// from a fresh status. Never call this without the owner's on-screen confirmation and device authentication.
    public func command(_ command: RemoteCommand, pinHash: String) async throws {
        let startedAt = nowS
        do {
            try await serialized {
                if vin == nil { _ = try await vehiclesLocked() }
                guard let v = vin else { throw ISmartError.server("No vehicle on this MG account") }
                try await verifyPin(vin: v, pinHash: pinHash)
                try await sendCommand(vin: v, command: command)
            }
        } catch let ISmartError.commandIndeterminate(message) where message.contains("did not complete") {
            let check: ((VehicleSnapshot) -> Bool)?
            switch command {
            case .lock, .unlock:
                check = { $0.locked == (command == .lock) }
            case .windowsOpen, .windowsClose:
                let open = command == .windowsOpen
                check = { ($0.driverWindowOpen ?? !open) == open && ($0.passengerWindowOpen ?? !open) == open }
            default:
                check = nil
            }
            if let check, let snap = try? await read(includeCharge: false).snapshot,
               snap.statusTime > startedAt, check(snap) {
                return
            }
            throw ISmartError.commandIndeterminate(message)
        }
    }

    private func verifyPin(vin: String, pinHash: String) async throws {
        for loginAttempt in 0..<2 {
            let s = try await session()
            let d: Tap.DispatcherV11
            do {
                let body = try Tap.pinRequest(uid: s.uid, token: s.token, vin: vin, pinHash: pinHash, nowS: nowS)
                let raw = try await postTap(tapLoginURL, body)
                d = try Tap.decodePinResponse(raw)
            } catch is TapFormatError {
                throw ISmartError.server("PIN response could not be read")
            }
            if let dv = d.vin, dv != vin { throw ISmartError.server("PIN response is for a different vehicle") }
            switch d.result ?? 0 {
            case 0:
                return
            case 2:
                guard loginAttempt == 0 else { throw ISmartError.server("PIN check: session invalid") }
                sessions.save(nil)
                _ = try await loginLocked()
            default:
                throw ISmartError.wrongPin
            }
        }
    }

    private func sendCommand(vin: String, command: RemoteCommand) async throws {
        let s = try await session()
        let params = command.params.map { ($0.0, [UInt8(truncatingIfNeeded: $0.1)]) }
        let label = command.label
        var eventId = 0
        for attempt in 0..<Self.commandAttempts {
            let body = try Tap.controlRequest(
                uid: s.uid, token: s.token, vin: vin, eventId: eventId, type: command.type, params: params, nowS: nowS
            )
            let raw: String
            do {
                raw = try await postTap(tapStatusURL, body)
            } catch {
                throw ISmartError.commandIndeterminate("\(label) was sent but the car didn't confirm. Check the status before trying again.")
            }
            let res: Tap.V21Response
            do {
                res = try Tap.decodeV21(raw)
            } catch {
                throw ISmartError.commandIndeterminate("\(label): response could not be read")
            }
            let result = res.dispatcher.result ?? 0
            guard [0, 4, 6].contains(result) else {
                throw ISmartError.commandIndeterminate("\(label): completion unknown (result \(result))")
            }
            if let dv = res.dispatcher.vin, dv != vin {
                throw ISmartError.commandIndeterminate("\(label): response for a different vehicle")
            }
            if let app = res.app {
                let c = try Tap.decodeControlApp(app)
                guard c.reqType == command.type else {
                    throw ISmartError.commandIndeterminate("\(label): response type mismatch")
                }
                switch c.reqStatus {
                case 2: return
                case 1: break
                default:
                    let reason = c.failureType.map { ", reason \($0)" } ?? ""
                    throw ISmartError.server("\(label) failed (status \(c.reqStatus)\(reason))")
                }
            }
            guard let next = res.dispatcher.eventId else {
                throw ISmartError.commandIndeterminate("\(label): completion unknown (no polling cursor)")
            }
            eventId = next
            if attempt < Self.commandAttempts - 1 { try await sleep(commandDelay) }
        }
        throw ISmartError.commandIndeterminate("\(label) did not complete")
    }
}
