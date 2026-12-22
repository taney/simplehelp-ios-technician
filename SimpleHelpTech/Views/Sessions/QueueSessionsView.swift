import SwiftUI

struct QueueSessionsView: View {
    @Environment(AppModel.self) private var model

    @State private var queued: [Customer] = []
    @State private var supportSessions: [SupportSession] = []
    @State private var accessSessions: [AccessSession] = []
    @State private var errorMessage: String?
    @State private var isLoading = false

    var body: some View {
        List {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }

            Section("Support Queue") {
                if queued.isEmpty {
                    Text("No customers waiting.")
                        .foregroundStyle(.secondary)
                }
                ForEach(queued) { customer in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(customer.displayName).font(.headline)
                            Spacer()
                            StatusBadge(text: TimeFormat.duration(milliseconds: customer.timeInQueue), color: .orange)
                        }
                        Text([customer.os, customer.username, customer.wanIP].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Connect") {
                            model.openSupport(customerID: customer.customerID, title: customer.displayName)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Active Support Sessions") {
                if supportSessions.isEmpty {
                    Text("No active support sessions.")
                        .foregroundStyle(.secondary)
                }
                ForEach(supportSessions) { session in
                    sessionRow(
                        title: session.customer?.displayName ?? session.sessionID,
                        subtitle: technicianLabel(session.technicianDisplayName, session.technicianUsername),
                        elapsed: session.elapsedTime,
                        actionTitle: "Open"
                    ) {
                        if let customerID = session.customer?.customerID {
                            model.openSupport(customerID: customerID, title: session.customer?.displayName ?? "Support Session")
                        } else {
                            model.openConsole()
                        }
                    }
                }
            }

            Section("Active Access Sessions") {
                if accessSessions.isEmpty {
                    Text("No active access sessions.")
                        .foregroundStyle(.secondary)
                }
                ForEach(accessSessions) { session in
                    sessionRow(
                        title: session.machine?.displayName ?? session.sessionID,
                        subtitle: technicianLabel(session.technicianDisplayName, session.technicianUsername),
                        elapsed: session.elapsedTime,
                        actionTitle: "Open"
                    ) {
                        if let machine = session.machine {
                            model.openRemote(machine: machine)
                        } else {
                            model.openConsole()
                        }
                    }
                }
            }
        }
        .navigationTitle("Queue & Sessions")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.openConsole()
                } label: {
                    Image(systemName: "safari")
                }
            }
        }
        .overlay {
            if isLoading && queued.isEmpty && supportSessions.isEmpty && accessSessions.isEmpty {
                ProgressView("Loading sessions…")
            }
        }
        .refreshable { await load() }
        .task {
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                await load(silent: true)
            }
        }
    }

    private func sessionRow(title: String, subtitle: String, elapsed: Int64?, actionTitle: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                StatusBadge(text: TimeFormat.duration(milliseconds: elapsed), color: .cyan)
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }

    private func technicianLabel(_ display: String, _ username: String) -> String {
        if !display.isEmpty { return display }
        if !username.isEmpty { return username }
        return "Technician"
    }

    private func load(silent: Bool = false) async {
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }
        do {
            async let queueTask = model.apiClient.queuedCustomers()
            async let supportTask = model.apiClient.activeSupportSessions()
            async let accessTask = model.apiClient.activeAccessSessions()
            queued = try await queueTask
            supportSessions = try await supportTask
            accessSessions = try await accessTask
            errorMessage = nil
        } catch {
            if !silent {
                errorMessage = error.localizedDescription
            }
        }
    }
}
