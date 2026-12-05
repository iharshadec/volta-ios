import SwiftUI
import VoltaISmart

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var phone = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var busy = false
    @State private var problem: SignInProblem?
    @FocusState private var focus: Field?

    private enum Field { case phone, password }

    private var passwordIsAscii: Bool { password.unicodeScalars.allSatisfy { $0.value < 128 } }
    private var canSubmit: Bool { !busy && phone.count == 10 && password.count >= 6 && passwordIsAscii }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let problem {
                    Note(kind: .error, title: problem.title, text: problem.body)
                }
                fields
                if !passwordIsAscii {
                    Note(kind: .error, text: "Use only letters, numbers and standard symbols.")
                }
                PrimaryButton(
                    title: busy ? "Signing in…" : (problem == nil ? "Continue" : "Try again"),
                    busy: busy,
                    enabled: canSubmit,
                    id: "signin.continue",
                    action: submit
                )
                if problem?.title == "MG rejected the sign-in" {
                    Text("Forgot it? Reset it in the MG i-SMART app, then sign in here. Volta never retries a rejected password.")
                        .font(VFont.bodySmall).foregroundStyle(VC.muted)
                } else {
                    Note(
                        kind: .caution,
                        text: "Signing in here signs the official MG app out. Only one can be signed in at a time, and wrong passwords count against MG's daily limit."
                    )
                }
                Text("Your password goes to MG only and is kept encrypted on this phone.")
                    .font(VFont.bodySmall).foregroundStyle(VC.dim)
                Text("Volta is an independent project. It is not made by, endorsed by or affiliated with MG Motor India or SAIC.")
                    .font(VFont.bodySmall).foregroundStyle(VC.dim)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if problem == nil, let image = CarArt.image(model: .windsor, shot: .lights) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
            }
            Text("VOLTA")
                .font(VFont.bold(28, relativeTo: .largeTitle))
                .tracking(10)
                .foregroundStyle(VC.gold)
            Text("Your MG EV, live on your phone")
                .font(VFont.body).foregroundStyle(VC.textSoft)
        }
    }

    private var fields: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("+91").font(VFont.body).foregroundStyle(VC.muted)
                TextField("Mobile number", text: $phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .focused($focus, equals: .phone)
                    .accessibilityIdentifier("signin.phone")
                    .onChange(of: phone) { _, new in
                        var digits = new.filter { $0.isASCII && $0.isNumber }
                        if digits.count > 10, digits.hasPrefix("91") { digits = String(digits.dropFirst(2)) }
                        let trimmed = String(digits.prefix(10))
                        if trimmed != new { phone = trimmed }
                    }
            }
            .fieldStyle()

            HStack(spacing: 8) {
                Group {
                    if showPassword {
                        TextField("MG i-SMART password", text: $password)
                            .accessibilityIdentifier("signin.password")
                    } else {
                        SecureField("MG i-SMART password", text: $password)
                            .accessibilityIdentifier("signin.password")
                    }
                }
                // DM Sans has no "●", which iOS draws for hidden characters: the system font keeps the dots visible.
                .font(.system(size: 17))
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .password)
                .submitLabel(.go)
                .onSubmit { if canSubmit { submit() } }
                Button(showPassword ? "Hide" : "Show") { showPassword.toggle() }
                    .font(VFont.semibold(13)).foregroundStyle(VC.gold)
            }
            .fieldStyle(error: problem?.title == "MG rejected the sign-in")
        }
    }

    private func submit() {
        focus = nil
        busy = true
        Task {
            let result = await model.signIn(phone: phone, password: password)
            busy = false
            problem = result
            if result?.title == "MG rejected the sign-in" { password = "" }
        }
    }
}

private extension View {
    func fieldStyle(error: Bool = false) -> some View {
        font(VFont.regular(17))
            .foregroundStyle(VC.text)
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VC.surface))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(error ? VC.amber : VC.borderStrong, lineWidth: 1)
            )
    }
}
