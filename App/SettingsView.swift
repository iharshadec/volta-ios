import SwiftUI
import VoltaISmart

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    private var maskedPhone: String {
        guard let p = model.phone, p.count == 10 else { return "–" }
        return "+91 \(p.prefix(5)) •••\(p.suffix(2))"
    }

    private var maskedVin: String {
        guard let vin = model.vehicle?.vin, vin.count > 4 else { return "–" }
        return "•••• \(vin.suffix(4))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("MG account") {
                    row("Car", "\(model.identity.displayName) · \(maskedVin)")
                    row("Signed in as", maskedPhone)
                    row("Status", model.link == .connected ? "Connected" : "Needs reconnect")
                    if model.link == .needsReconnect {
                        Button("Reconnect") { Task { await model.reconnect() } }
                    }
                    Button("Sign out", role: .destructive) { confirmSignOut = true }
                }
                Section("About") {
                    row("Version", version)
                    Text("Volta reads your car from MG i-SMART with your own login. There is no Volta server: everything is stored on this phone and deleted when you uninstall.")
                        .font(VFont.bodySmall).foregroundStyle(VC.muted)
                    Text("Volta is an independent project. It is not made by, endorsed by or affiliated with MG Motor India or SAIC. \"MG\" and \"i-SMART\" are their trademarks.")
                        .font(VFont.bodySmall).foregroundStyle(VC.muted)
                    Text("The connection to the car is a port of mg-ismart-india-client by John Lazarus, via volta-android by Irshad M. Thank you.")
                        .font(VFont.bodySmall).foregroundStyle(VC.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .background(VC.surface)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Sign out of MG?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    Task {
                        await model.signOut()
                        dismiss()
                    }
                }
            } message: {
                Text("Your MG login and saved readings are removed from this phone.")
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(VC.textSoft)
            Spacer()
            Text(value).foregroundStyle(VC.text).multilineTextAlignment(.trailing)
        }
        .font(VFont.bodyMedium)
    }
}
