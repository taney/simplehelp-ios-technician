import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.isLocked {
                LockView()
            } else if !model.hasAPIToken {
                SetupView()
            } else {
                MainShellView()
            }
        }
        .fullScreenCover(item: Binding(
            get: { model.sessionLaunch },
            set: { model.sessionLaunch = $0 }
        )) { launch in
            SessionContainerView(launch: launch)
                .environment(model)
        }
    }
}
