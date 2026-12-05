import SwiftUI

/// Full-screen gate shown when the MG session is lost. The saved login brings live data back with one tap.
struct ConnectionLostView: View {
    @Environment(AppModel.self) private var model

    private var throttled: Bool {
        if let until = model.throttledUntil { return until > Date() }
        return false
    }

    var body: some View {
        ZStack {
            VC.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    Spacer(minLength: 40)
                    ZStack {
                        Circle().fill(VC.goldInk).frame(width: 84, height: 84)
                        Image(systemName: throttled ? "clock" : "exclamationmark.triangle")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(VC.amber)
                    }
                    Text(throttled ? "Signed in too often this hour" : "Car connection lost")
                        .font(VFont.headlineLarge).foregroundStyle(VC.text)
                        .multilineTextAlignment(.center)
                    Text(bodyText)
                        .font(VFont.body).foregroundStyle(VC.textSoft)
                        .multilineTextAlignment(.center)
                    info
                    if throttled, let until = model.throttledUntil {
                        PrimaryButton(title: "Reconnect at \(Fmt.time(until))", enabled: false) {}
                    } else {
                        PrimaryButton(title: model.refreshing ? "Reconnecting…" : "Reconnect", busy: model.refreshing) {
                            Task { await model.reconnect() }
                        }
                    }
                    SecondaryButton(title: "Keep showing saved readings") {
                        model.reconnectDismissed = true
                    }
                    Button("Sign in with a different account") {
                        Task { await model.signOut() }
                    }
                    .font(VFont.semibold(15)).foregroundStyle(VC.gold)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
    }

    private var bodyText: String {
        if throttled {
            return "Volta and the MG app keep taking the session from each other. To protect your account, Volta waits before signing in again. Close the MG app until then."
        }
        if let message = model.reconnectMessage {
            return "MG didn't accept the saved login: \(message)"
        }
        return "The MG i-SMART app signed in, or the session expired. Your login is saved, so one tap brings live data back."
    }

    @ViewBuilder
    private var info: some View {
        if let readAt = model.readAt {
            VStack(alignment: .leading, spacing: 4) {
                Text("Last reading \(Fmt.ago(readAt))").font(VFont.titleMedium).foregroundStyle(VC.text)
                if let soc = model.socPercent {
                    Text("\(Int(soc.rounded())) % · \(model.reading?.snapshot.locked == true ? "locked" : "unlocked")")
                        .font(VFont.bodyMedium).foregroundStyle(VC.muted)
                }
            }
            .card(18)
        }
    }
}
