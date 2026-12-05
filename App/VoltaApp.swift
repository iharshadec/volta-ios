import SwiftUI

@main
struct VoltaApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(VC.gold)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.refreshIfStale() }
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            VC.bg.ignoresSafeArea()
            switch model.link {
            case .signedOut:
                SignInView()
                    .transition(.opacity)
            case .connected, .needsReconnect:
                DashboardView()
                    .transition(.opacity)
            }
            if model.link == .needsReconnect, !model.reconnectDismissed {
                ConnectionLostView()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.26), value: model.link)
        .animation(.easeOut(duration: 0.26), value: model.reconnectDismissed)
    }
}
