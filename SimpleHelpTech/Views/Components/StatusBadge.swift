import SwiftUI
import UIKit

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

struct OnlineBadge: View {
    let online: Bool

    var body: some View {
        StatusBadge(text: online ? "Online" : "Offline", color: online ? .green : .secondary)
    }
}

struct MetricGauge: View {
    let title: String
    let value: Int?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(value.map { "\($0)%" } ?? "—")
                    .font(.headline.monospacedDigit())
            }
            ProgressView(value: Double(value ?? 0), total: 100)
                .tint(tint)
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct EmptyStateView: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        ContentUnavailableView(title, systemImage: systemImage, description: Text(message))
    }
}

struct ThumbnailView: View {
    let image: UIImage?
    var size: CGFloat = 56

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.06))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "desktopcomputer")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size * 0.68)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
