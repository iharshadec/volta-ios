import SwiftUI
import UIKit
import VoltaISmart

/// Volta's colour tokens (from the Android design system). Volta is dark-only.
enum VC {
    static let bg = Color(hex: 0x0B0D10)
    static let surface = Color(hex: 0x12161B)
    static let surfaceHigh = Color(hex: 0x1A1F26)
    static let panel = Color(hex: 0x15181C)
    static let panelTrack = Color(hex: 0x1F2227)
    static let border = Color(hex: 0x1F2937)
    static let borderStrong = Color(hex: 0x334155)
    static let text = Color(hex: 0xF1F5F9)
    static let textSoft = Color(hex: 0xCBD5E1)
    static let muted = Color(hex: 0x94A3B8)
    static let dim = Color(hex: 0x64748B)
    static let gold = Color(hex: 0xD6B98A)
    static let goldInk = Color(hex: 0x1A1206)
    static let green = Color(hex: 0x22C55E)
    static let amber = Color(hex: 0xF59E0B)
    static let amberText = Color(hex: 0xFCD9A0)
    static let red = Color(hex: 0xF87171)
    static let blueSoft = Color(hex: 0x60A5FA)
    static let charcoal = Color(hex: 0x292B30)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// DM Sans, bundled as static weights. Sizes follow Dynamic Type.
enum VFont {
    static func regular(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("DMSans-Regular", size: size, relativeTo: style)
    }

    static func medium(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("DMSans-Medium", size: size, relativeTo: style)
    }

    static func semibold(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("DMSans-SemiBold", size: size, relativeTo: style)
    }

    static func bold(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("DMSans-Bold", size: size, relativeTo: style)
    }

    static let headlineLarge = bold(26, relativeTo: .title)
    static let titleMedium = bold(15, relativeTo: .headline)
    static let titleSmall = semibold(13, relativeTo: .subheadline)
    static let body = regular(16, relativeTo: .body)
    static let bodyMedium = regular(14, relativeTo: .callout)
    static let bodySmall = regular(12, relativeTo: .footnote)
    static let labelLarge = bold(15, relativeTo: .headline)
    static let labelSmall = semibold(11, relativeTo: .caption2)
}

/// Volta's number and time formats: "62 %", "7:45 am", "2 h 31 min".
enum Fmt {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.dateFormat = "h:mm a"
        f.amSymbol = "am"
        f.pmSymbol = "pm"
        return f
    }()

    private static let dayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.dateFormat = "EEE h:mm a"
        f.amSymbol = "am"
        f.pmSymbol = "pm"
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.dateFormat = "d MMM"
        return f
    }()

    private static let number: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    static func time(_ d: Date) -> String { timeFormatter.string(from: d) }

    /// "7:45 pm" today, "Mon 7:45 pm" within six days, "3 Dec" otherwise.
    static func when(_ d: Date, now: Date = Date()) -> String {
        if Calendar.current.isDate(d, inSameDayAs: now) { return time(d) }
        if now.timeIntervalSince(d) < 6 * 86400 { return dayTimeFormatter.string(from: d) }
        return dateFormatter.string(from: d)
    }

    static func int(_ v: Double) -> String { number.string(from: NSNumber(value: v.rounded())) ?? "\(Int(v))" }

    static func minutes(_ m: Int) -> String {
        if m < 60 { return "\(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) h" : "\(h) h \(r) min"
    }

    static func ago(_ d: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(d))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60) min ago" }
        if s < 86400 { return "\(s / 3600) h ago" }
        return when(d, now: now)
    }
}

/// Car photos from the Android app: Windsor by default, other models where they exist.
enum CarArt {
    enum Shot: String { case locked, unlocked, charging, lights }

    static func image(model: CarModel, shot: Shot) -> UIImage? {
        let name: String
        switch model {
        case .comet: name = "model_comet_\(shot.rawValue)"
        case .zsEv: name = "model_zs_\(shot.rawValue)"
        case .m9: name = "model_m9_\(shot.rawValue)"
        case .cyberster: name = "model_cyberster_\(shot.rawValue)"
        case .tomahawk: name = "model_tomahawk_\(shot.rawValue)"
        case .windsor, .other: name = "car_\(shot.rawValue)"
        }
        guard let path = Bundle.main.path(forResource: name, ofType: "webp") else { return nil }
        return UIImage(contentsOfFile: path)
    }
}

/// Pressable style: scales to 0.97, no highlight.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.14), value: configuration.isPressed)
    }
}

struct PrimaryButton: View {
    let title: String
    var busy = false
    var enabled = true
    var id: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(VC.goldInk) }
                Text(title).font(VFont.labelLarge)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(VC.goldInk)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(enabled ? VC.gold : VC.gold.opacity(0.4)))
        }
        .buttonStyle(PressScale())
        .disabled(!enabled || busy)
        .accessibilityIdentifier(id ?? title)
    }
}

struct SecondaryButton: View {
    let title: String
    var tint: Color = VC.text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(VFont.labelLarge)
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(tint)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(VC.borderStrong, lineWidth: 1))
        }
        .buttonStyle(PressScale())
    }
}

/// A caution, error or success note.
struct Note: View {
    enum Kind { case caution, error, success }
    let kind: Kind
    var title: String?
    let text: String

    private var color: Color {
        switch kind {
        case .caution: VC.gold
        case .error: VC.amber
        case .success: VC.green
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title).font(VFont.titleMedium).foregroundStyle(kind == .error ? VC.amberText : VC.text)
            }
            Text(text).font(VFont.bodyMedium).foregroundStyle(kind == .error ? VC.amberText : VC.textSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(color.opacity(0.35), lineWidth: 1))
    }
}

extension View {
    func card(_ radius: CGFloat = 20, fill: Color = VC.surface) -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(VC.border, lineWidth: 1))
    }
}
