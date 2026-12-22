import SwiftUI

struct LockView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text("SimpleHelp Technician")
                .font(.title2.weight(.semibold))
            Text("Unlock with \(model.biometrics.biometryName()) to continue.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Unlock") {
                Task { await model.unlock() }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .task {
            await model.unlock()
        }
    }
}
