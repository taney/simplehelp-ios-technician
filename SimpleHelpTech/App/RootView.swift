import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.isLocked {
                LockView()
            } else if model.isAuthenticated {
                ConsoleShellView()
            } else {
                LoginView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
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
            Image(systemName: "lock.shield")
                .font(.system(size: 46))
            Text("SimpleHelp Technician")
                .font(.title2.weight(.semibold))
            Text("Unlock with \(model.biometrics.biometryName())")
                .foregroundStyle(.secondary)
            Button("Unlock") {
                Task { await model.unlock() }
            }
            .buttonStyle(.borderedProminent)
        }
        .task { await model.unlock() }
    }
}
