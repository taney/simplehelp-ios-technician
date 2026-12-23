import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var events: [DiagnosticEvent] = []
    @State private var category = "All"
    @State private var newestFirst = false
    @State private var copyConfirmation = ""
    @State private var confirmClear = false
    @State private var exportURL: URL?
    @State private var counters = DiagnosticsLog.shared.counters()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                actionBar
                filterBar
                logList
            }
            .background(Color(.systemBackground).ignoresSafeArea())
            .navigationTitle("Diagnostic Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(newestFirst ? "Oldest First" : "Newest First") {
                        newestFirst.toggle()
                    }
                }
            }
            .onAppear(perform: refresh)
            .onReceive(Timer.publish(every: 0.75, on: .main, in: .common).autoconnect()) { _ in
                refresh()
            }
            .alert("Clear diagnostic logs?", isPresented: $confirmClear) {
                Button("Cancel", role: .cancel) {}
                Button("Clear Logs", role: .destructive) {
                    DiagnosticsLog.shared.clear()
                    copyConfirmation = ""
                    refresh()
                }
            } message: {
                Text("This removes the saved log from this device.")
            }
        }
    }

    private var visibleEvents: [DiagnosticEvent] {
        let filtered = category == "All" ? events : events.filter { $0.category == category }
        return newestFirst ? filtered.reversed() : filtered
    }

    private var categories: [String] {
        ["All"] + Array(Set(events.map(\.category))).sorted()
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AppVersion.label)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button(action: copyAll) {
                    Text(copyConfirmation.isEmpty ? "Copy All Diagnostic Logs" : copyConfirmation)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .padding(.vertical, 10)
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(.bordered)
                }
            }
            HStack {
                Text("Text \(counters.textIn)/\(counters.textOut) · Binary \(counters.binaryIn) · Tiles \(counters.tiles)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear Logs", role: .destructive) { confirmClear = true }
                    .font(.caption.weight(.semibold))
            }
            if let error = counters.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.self) { item in
                    Button(item) { category = item }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(category == item ? Color.accentColor.opacity(0.18) : Color(.secondarySystemBackground), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private var logList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(visibleEvents) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(DiagnosticFormat.timestamp(event.date))  \(event.severity.rawValue.uppercased())  \(event.category)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(color(for: event.severity))
                            Text(event.details.isEmpty ? event.message : "\(event.message) | \(event.details)")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(event.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    if let last = visibleEvents.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                } label: {
                    Image(systemName: "arrow.down.to.line")
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .padding(16)
                .accessibilityLabel("Jump to latest log line")
            }
        }
    }

    private func refresh() {
        events = DiagnosticsLog.shared.snapshot()
        counters = DiagnosticsLog.shared.counters()
        exportURL = DiagnosticExport.writeTemporaryFile()
        if category != "All", !categories.contains(category) {
            category = "All"
        }
    }

    private func copyAll() {
        let host = UserDefaults.standard.string(forKey: "settings.serverURL") ?? SettingsStore.defaultServerURL
        DiagnosticExport.refreshHeader(serverHost: host)
        let text = DiagnosticsLog.shared.exportText()
        UIPasteboard.general.string = text
        let count = DiagnosticsLog.shared.copyLineCount()
        copyConfirmation = "Copied \(count) lines"
        DiagnosticsLog.shared.log("diagnostics", "Copied \(count) diagnostic lines")
    }

    private func color(for severity: DiagnosticSeverity) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .debug: return .secondary
        case .info: return .secondary
        }
    }
}

enum DiagnosticExport {
    @MainActor
    static func refreshHeader(serverHost: String? = nil) {
        if let serverHost {
            DiagnosticsLog.shared.setServerHost(serverHost)
        }
        let host = serverHost ?? "unknown"
        DiagnosticsLog.shared.updateHeader(DiagnosticDeviceInfo.header(serverHost: host == "unknown" ? currentHostFallback() : host))
    }

    @MainActor
    static func writeTemporaryFile() -> URL? {
        let host = UserDefaults.standard.string(forKey: "settings.serverURL") ?? SettingsStore.defaultServerURL
        refreshHeader(serverHost: host)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SimpleHelpTech-diagnostics.txt")
        do {
            try DiagnosticsLog.shared.exportText().write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            DiagnosticsLog.shared.error("diagnostics", "Could not write export file")
            return nil
        }
    }

    @MainActor
    private static func currentHostFallback() -> String {
        UserDefaults.standard.string(forKey: "settings.serverURL") ?? SettingsStore.defaultServerURL
    }
}
