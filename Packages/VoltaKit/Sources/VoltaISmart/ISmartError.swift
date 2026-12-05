import Foundation

/// Everything the MG client can fail with. Each case maps to a specific message on screen.
public enum ISmartError: Error, Equatable, Sendable {
    /// No saved MG login.
    case notSignedIn
    /// MG rejected the login (bad password, unregistered, daily limit). Never retried automatically.
    case loginRejected(String)
    /// Multi-factor login is on for the account; Volta can't receive MG's SMS code.
    case mfaRequired(String)
    /// The session was taken (the MG app signed in) or expired; the saved login is still good.
    case signedOut
    /// Too many logins this hour; try again at `retryAt`.
    case throttled(retryAt: Date)
    /// A command was sent but its outcome is unknown. Must never be replayed automatically.
    case commandIndeterminate(String)
    /// MG said the control PIN is wrong. Never retried.
    case wrongPin
    case invalidPin
    case invalidPhone
    /// MG answered with a result code Volta doesn't know.
    case serverResult(label: String, result: Int, message: String?)
    /// Any other MG failure, with a readable message.
    case server(String)

    /// Text to show on screen.
    public var userMessage: String {
        switch self {
        case .notSignedIn: "Not signed in to MG i-SMART"
        case let .loginRejected(m): m
        case .mfaRequired:
            "MG wants an SMS code for this account, and Volta can't receive it yet. In the MG app, turn off "
                + "multi-factor login in the security settings, then sign in here again."
        case .signedOut: "Signed out by another app"
        case .throttled: "Signed in too often this hour"
        case let .commandIndeterminate(m): m
        case .wrongPin: "MG says that PIN is wrong"
        case .invalidPin: "The control PIN is 4 digits"
        case .invalidPhone: "Use the 10 digit India mobile number"
        case let .serverResult(label, result, message):
            if let message { "MG: \(message) (code \(result))" } else {
                "MG's server couldn't get the car's \(label.lowercased()) (code \(result)). Try again in a minute."
            }
        case let .server(m): m
        }
    }
}

/// MG's rejection text when the account has multi-factor login on.
func mfaRequired(_ message: String) -> Bool {
    message.range(of: #"multi[\s-]?factor|\bmfa\b"#, options: [.regularExpression, .caseInsensitive]) != nil
}

/// The gateway says the session is gone: code 7, or another code with a message like "Login is invalid".
func sessionInvalid(_ message: String?) -> Bool {
    guard let m = message?.lowercased() else { return false }
    return (m.contains("login") && m.contains("invalid")) || m.contains("login again")
        || (m.contains("token") && (m.contains("invalid") || m.contains("expired")))
}
