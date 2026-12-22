import SwiftUI

struct MainShellView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var section: AppSection = .machines
    @State private var selectedMachine: Machine?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        if horizontalSizeClass == .compact {
            compactTabs
        } else {
            splitLayout
        }
    }

    private var compactTabs: some View {
        TabView(selection: $section) {
            ForEach(AppSection.allCases) { item in
                NavigationStack {
                    sectionView(item)
                }
                .tabItem {
                    Label(item.title, systemImage: item.systemImage)
                }
                .tag(item)
            }
        }
    }

    private var splitLayout: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(AppSection.allCases, selection: $section) { item in
                Label(item.title, systemImage: item.systemImage)
                    .tag(item)
            }
            .navigationTitle("SimpleHelp")
        } content: {
            NavigationStack {
                sectionView(section)
            }
        } detail: {
            NavigationStack {
                if section == .machines, let selectedMachine {
                    MachineDetailView(machine: selectedMachine)
                } else {
                    EmptyStateView(
                        title: "Select an item",
                        systemImage: "sidebar.right",
                        message: "Choose a machine or open a session from the list."
                    )
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func sectionView(_ item: AppSection) -> some View {
        switch item {
        case .machines:
            MachineListView(selectedMachine: $selectedMachine)
        case .queue:
            QueueSessionsView()
        case .toolbox:
            ToolboxView()
        case .alerts:
            AlertsView()
        case .history:
            HistoryView()
        case .settings:
            SettingsView()
        }
    }
}
