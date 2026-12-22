import SwiftUI

struct SupportQueueView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.consoleTick
        List(model.console.customers) { customer in
            VStack(alignment: .leading, spacing: 6) {
                Text(customer.displayName).font(.headline)
                Text([customer.os, customer.username, customer.hostname].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Connect") {
                    model.openSession(targetID: customer.customerID, title: customer.displayName)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 4)
        }
        .navigationTitle("Support Queue")
        .refreshable { await model.console.reloadQueue() }
        .overlay {
            if model.console.customers.isEmpty {
                ContentUnavailableView("Queue is empty", systemImage: "checkmark.circle", description: Text("No customers are waiting."))
            }
        }
    }
}

struct ActiveSessionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.consoleTick
        List {
            if !model.localSessions.isEmpty {
                Section("Remote Access") {
                    ForEach(model.localSessions) { session in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(session.title).font(.headline)
                            Text(session.status).font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button("Open") {
                                    model.openSession(targetID: session.targetID, title: session.title)
                                }
                                .buttonStyle(.borderedProminent)
                                Button("End", role: .destructive) {
                                    model.endLocalSession(session)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section("Support") {
                ForEach(model.console.sessions) { session in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(session.customer?.displayName ?? session.sessionID).font(.headline)
                        Text(session.sessionID).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            if let customerID = session.customer?.customerID {
                                Button("Open") {
                                    model.openSession(targetID: customerID, title: session.customer?.displayName ?? "Session")
                                }
                                .buttonStyle(.bordered)
                            }
                            Button("End", role: .destructive) {
                                Task { await model.console.endSupportSession(session.sessionID) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Active Sessions")
        .refreshable { await model.console.reloadSessions() }
        .overlay {
            if model.localSessions.isEmpty && model.console.sessions.isEmpty {
                ContentUnavailableView("No active sessions", systemImage: "rectangle.on.rectangle", description: Text("Remote sessions will appear here."))
            }
        }
    }
}
