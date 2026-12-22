import SwiftUI

struct AlertsView: View {
    @Environment(AppModel.self) private var model
    @State private var alerts: [AlertItem] = []
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var triggeredOnly = true

    var body: some View {
        List {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
            ForEach(visibleAlerts) { alert in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(alert.name).font(.headline)
                        Spacer()
                        StatusBadge(text: alert.severity.capitalized, color: color(for: alert.severity))
                    }
                    if !alert.groupPath.isEmpty {
                        Text(alert.groupPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(alert.shortReason.isEmpty ? alert.reason : alert.shortReason)
                        .font(.subheadline)
                    HStack {
                        StatusBadge(text: alert.triggered ? "Triggered" : "Clear", color: alert.triggered ? .red : .green)
                        if !alert.triggeredMachineIDs.isEmpty {
                            Text("\(alert.triggeredMachineIDs.count) machine\(alert.triggeredMachineIDs.count == 1 ? "" : "s")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Alerts")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Toggle("Triggered", isOn: $triggeredOnly)
                    .toggleStyle(.button)
            }
        }
        .overlay {
            if isLoading && alerts.isEmpty {
                ProgressView("Loading alerts…")
            } else if !isLoading && visibleAlerts.isEmpty {
                EmptyStateView(title: "No alerts", systemImage: "checkmark.seal", message: "No SimpleHelp alerts match the current filter.")
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private var visibleAlerts: [AlertItem] {
        let items = triggeredOnly ? alerts.filter(\.triggered) : alerts
        return items.sorted { lhs, rhs in
            if lhs.triggered != rhs.triggered { return lhs.triggered && !rhs.triggered }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private func color(for severity: String) -> Color {
        switch severity.lowercased() {
        case "critical": return .red
        case "severe": return .orange
        case "warning": return .yellow
        default: return .cyan
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            alerts = try await model.apiClient.listAlerts()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [HistoryEntry] = []
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var search = ""

    var body: some View {
        List(filtered) { entry in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entry.subject).font(.headline)
                    Spacer()
                    StatusBadge(text: entry.type.isEmpty ? "Session" : entry.type, color: .cyan)
                }
                Text([entry.technicianName, entry.mode, TimeFormat.absolute(milliseconds: entry.start)]
                    .filter { !$0.isEmpty && $0 != "—" }
                    .joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Duration \(TimeFormat.duration(milliseconds: entry.duration))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
        .navigationTitle("History")
        .searchable(text: $search, prompt: "Search sessions")
        .overlay {
            if isLoading && entries.isEmpty {
                ProgressView("Loading history…")
            } else if !isLoading && filtered.isEmpty {
                EmptyStateView(title: "No history", systemImage: "clock", message: "No historical sessions were returned.")
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private var filtered: [HistoryEntry] {
        guard !search.isEmpty else { return entries }
        let needle = search.lowercased()
        return entries.filter {
            [$0.subject, $0.technicianName, $0.technicianUsername, $0.type, $0.mode, $0.sessionID]
                .joined(separator: " ")
                .lowercased()
                .contains(needle)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            entries = try await model.apiClient.listHistory(maxResults: 80)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
