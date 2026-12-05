import Foundation
import Observation
import Security
import VoltaISmart

enum LinkState: Equatable {
    case signedOut
    case connected
    /// The session was lost (another app signed in, the password changed, or too many logins this hour).
    case needsReconnect
}

struct SignInProblem: Equatable {
    let title: String
    let body: String
}

@MainActor
@Observable
final class AppModel {
    private(set) var link: LinkState = .signedOut
    private(set) var vehicle: Vehicle?
    private(set) var reading: Reading?
    private(set) var readAt: Date?
    private(set) var refreshing = false
    private(set) var lastError: String?
    private(set) var reconnectMessage: String?
    private(set) var throttledUntil: Date?
    private(set) var lastAutoRefresh: Date?
    var reconnectDismissed = false

    private let client: ISmartClient

    init() {
        let env = ProcessInfo.processInfo.environment
        var transport: HTTPTransport = URLSessionTransport()
        var pollDelayMs: UInt64 = 1500
        if let scenario = env["VOLTA_UITEST_SCENARIO"].flatMap(DemoServer.Scenario.init(rawValue:)) {
            // UI tests only: start clean and talk to the recorded demo server instead of MG.
            Keychain.clearAll()
            StateCache.clear()
            DefaultsLoginHistory().save([])
            if env["VOLTA_UITEST_SIGNED_IN"] == "1" {
                Keychain.set(.phone, "9876543210")
                Keychain.set(.password, "demo-password")
            }
            if env["VOLTA_UITEST_THROTTLED"] == "1" {
                let now = Date()
                DefaultsLoginHistory().save([now.addingTimeInterval(-1800), now.addingTimeInterval(-900), now.addingTimeInterval(-60)])
            }
            transport = DemoServer(scenario: scenario)
            pollDelayMs = 300
        } else {
            Keychain.wipeIfFreshInstall()
        }
        client = ISmartClient(
            transport: transport,
            credentials: { Keychain.credentials },
            sessions: KeychainSessionStore(),
            loginHistory: DefaultsLoginHistory(),
            pollDelayMs: pollDelayMs
        )
        if Keychain.credentials != nil {
            link = .connected
            if let cached = StateCache.load() {
                vehicle = cached.vehicle
                reading = cached.reading
                readAt = cached.readAt
            }
        }
    }

    // MARK: Derived values

    var identity: CarIdentity { CarIdentity.of(vehicle) }

    var phone: String? { Keychain.get(.phone) }

    /// Battery %: the charging frame's figure when there is one, otherwise the status frame's (non-Windsor cars
    /// report 0 there, meaning "not reported").
    var socPercent: Double? {
        if let soc = reading?.charge?.socPercent { return soc }
        if let soc = reading?.snapshot.socPercent, soc > 0 { return Double(soc) }
        return nil
    }

    var rangeKm: Double? {
        if let r = reading?.charge?.rangeKm, r > 0 { return r }
        return reading?.snapshot.rangeKm
    }

    // MARK: Sign in / out

    func signIn(phone: String, password: String) async -> SignInProblem? {
        let normalized: String
        do {
            normalized = try MgCrypto.normalizePhone(phone)
        } catch {
            return SignInProblem(title: "Sign-in didn't work", body: "Check the mobile number")
        }
        let saved = [Keychain.set(.phone, normalized), Keychain.set(.password, password)]
        if let failure = saved.first(where: { $0 != errSecSuccess }) {
            Keychain.clearMgLogin()
            return SignInProblem(
                title: "Couldn't save your login",
                body: "This iPhone refused to store it securely (Keychain error \(failure)). Nothing was sent to MG."
            )
        }
        do {
            try await client.signIn()
            let vehicles = try await client.vehicles()
            let vin = await client.vin
            vehicle = vehicles.first { $0.vin == vin } ?? vehicles.first
            reconnectMessage = nil
            throttledUntil = nil
            reconnectDismissed = false
            link = .connected
            persist()
            Task { await firstRead() }
            return nil
        } catch {
            Keychain.clearMgLogin()
            await client.signOut()
            return Self.signInProblem(error)
        }
    }

    func signOut() async {
        await client.signOut()
        Keychain.clearMgLogin()
        StateCache.clear()
        vehicle = nil
        reading = nil
        readAt = nil
        lastError = nil
        reconnectMessage = nil
        throttledUntil = nil
        link = .signedOut
    }

    /// One tap to bring live data back with the saved login.
    func reconnect() async {
        if let until = throttledUntil, until > Date() { return }
        refreshing = true
        defer { refreshing = false }
        do {
            try await client.signIn()
            if vehicle == nil {
                let vehicles = try await client.vehicles()
                vehicle = vehicles.first
            }
            link = .connected
            reconnectMessage = nil
            throttledUntil = nil
            reconnectDismissed = false
        } catch {
            handle(error)
            return
        }
        refreshing = false
        await refresh()
    }

    // MARK: Reading the car

    /// Reads the car when the app opens, unless it did so in the last 2 minutes.
    func refreshIfStale() async {
        guard link == .connected else { return }
        if let last = lastAutoRefresh, Date().timeIntervalSince(last) < 120 { return }
        lastAutoRefresh = Date()
        await refresh()
    }

    func refresh() async {
        guard link == .connected, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let r = try await client.read(includeCharge: true)
            apply(r)
            lastError = nil
        } catch {
            handle(error)
        }
    }

    /// Right after sign-in a sleeping car can take a while: try a few times, quietly, before showing an error.
    private func firstRead() async {
        for attempt in 0..<6 {
            guard link == .connected else { return }
            refreshing = true
            do {
                let r = try await client.read(includeCharge: true)
                refreshing = false
                apply(r)
                lastError = nil
                return
            } catch {
                refreshing = false
                if attempt == 5 { handle(error) }
            }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }

    private func apply(_ r: Reading) {
        var merged = r
        // A read without a charging frame keeps the previous charging figures.
        if merged.charge == nil { merged.charge = reading?.charge }
        reading = merged
        readAt = Date()
        persist()
    }

    private func persist() {
        StateCache.save(CachedState(vehicle: vehicle, reading: reading, readAt: readAt))
    }

    private func handle(_ error: Error) {
        switch error {
        case let ISmartError.throttled(retryAt):
            throttledUntil = retryAt
            reconnectMessage = nil
            link = .needsReconnect
        case ISmartError.loginRejected, ISmartError.mfaRequired, ISmartError.notSignedIn:
            reconnectMessage = (error as? ISmartError)?.userMessage
            link = .needsReconnect
        case is URLError:
            lastError = "No connection to MG servers"
        case let e as ISmartError:
            lastError = e.userMessage
        default:
            lastError = error.localizedDescription
        }
    }

    static func signInProblem(_ error: Error) -> SignInProblem {
        switch error {
        case ISmartError.mfaRequired:
            return SignInProblem(
                title: "Multi-factor login is on",
                body: "MG wants an SMS code for this account, and Volta can't receive it yet. In the MG app, turn off "
                    + "multi-factor login in the security settings, then sign in here again."
            )
        case let ISmartError.loginRejected(message):
            return SignInProblem(title: "MG rejected the sign-in", body: message)
        case let ISmartError.throttled(retryAt):
            return SignInProblem(
                title: "Too many sign-ins this hour",
                body: "To protect your account, Volta waits until \(Fmt.time(retryAt)) before trying again."
            )
        case is URLError:
            return SignInProblem(title: "Can't reach MG", body: "Check your connection and try again.")
        case let e as ISmartError:
            return SignInProblem(title: "Sign-in didn't work", body: e.userMessage)
        default:
            return SignInProblem(title: "Sign-in didn't work", body: error.localizedDescription)
        }
    }
}
