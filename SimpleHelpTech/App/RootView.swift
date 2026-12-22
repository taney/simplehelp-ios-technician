import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.isBootstrapping {
                SplashView(serverURL: model.settings.serverURL)
            } else if model.isLocked {
                LockView()
            } else if model.isAuthenticated {
                ConsoleShellView()
            } else {
                LoginView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .task {
            await model.bootstrap()
        }
        .fullScreenCover(item: Binding(
            get: { model.sessionLaunch },
            set: { newValue in
                model.sessionLaunch = newValue
            }
        )) { launch in
            NativeSessionView(launch: launch)
                .environment(model)
        }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 18) {
            HeartPressedLogoCard(serverURL: model.settings.serverURL, maxWidth: 280)
            SimpleHelpPoweredByMark()
            Text("Unlock with \(model.biometrics.biometryName())")
                .foregroundStyle(.secondary)
            Button("Unlock") {
                Task { await model.unlock() }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .task { await model.unlock() }
    }
}
