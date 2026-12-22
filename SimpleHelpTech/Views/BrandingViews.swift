import SwiftUI

struct HeartPressedLogoCard: View {
    var size: CGFloat = 168

    var body: some View {
        Image("HeartPressedSquareLogo")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
            .accessibilityLabel("Heart Pressed IT")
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
    var body: some View {
        VStack(spacing: 12) {
            HeartPressedLogoCard()
            SimpleHelpPoweredByMark()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }
}

struct SplashView: View {
    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            HeartPressedLogoCard(size: 196)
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
