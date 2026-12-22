import SwiftUI
import UIKit

enum BrandingAssets {
    static func splashURL(for serverURL: String) -> URL? {
        guard let base = SettingsStore.normalize(serverURL) else { return nil }
        return base.appending(path: "branding/applet_splash@2x.png")
    }
}

struct HeartPressedLogoCard: View {
    var serverURL: String
    var maxWidth: CGFloat = 320
    @State private var remoteImage: UIImage?

    var body: some View {
        logo
            .resizable()
            .scaledToFit()
            .frame(maxWidth: maxWidth)
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
            .task(id: serverURL) {
                await loadRemoteLogo()
            }
            .accessibilityLabel("Heartpressed IT")
    }

    private var logo: Image {
        if let remoteImage {
            return Image(uiImage: remoteImage)
        }
        return Image("HeartPressedSplashLogo")
    }

    private func loadRemoteLogo() async {
        remoteImage = nil
        guard let url = BrandingAssets.splashURL(for: serverURL) else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = UIImage(data: data) else { return }
            remoteImage = image
        } catch {
            DiagnosticsLog.shared.log("branding", "Remote splash unavailable: \(error.localizedDescription)")
        }
    }
}

struct SimpleHelpPoweredByMark: View {
    var body: some View {
        HStack(spacing: 8) {
            Image("SimpleHelpLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 28, height: 14)
            Text("Powered by SimpleHelp · Technician Console")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct BrandHeaderView: View {
    var serverURL: String

    var body: some View {
        VStack(spacing: 12) {
            HeartPressedLogoCard(serverURL: serverURL)
            SimpleHelpPoweredByMark()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }
}

struct SplashView: View {
    var serverURL: String

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            HeartPressedLogoCard(serverURL: serverURL, maxWidth: 340)
            SimpleHelpPoweredByMark()
            ProgressView()
                .padding(.top, 8)
            Text("Restoring session…")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Text(AppVersion.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color("LaunchBackground").ignoresSafeArea())
    }
}
