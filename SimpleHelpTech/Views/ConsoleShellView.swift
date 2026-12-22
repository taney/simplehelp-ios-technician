import SwiftUI

struct ConsoleShellView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var section: ConsoleSection? = .machines
    @State private var selectedMachine: RemoteMachine?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        let _ = model.consoleTick
        GeometryReader { proxy in
            if proxy.size.width < 700 && horizontalSizeClass == .compact {
                compactTabs
            } else {
                splitLayout
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compactTabs: some View {
        TabView(selection: Binding(
            get: { section ?? .machines },
            set: { section = $0 }
        )) {
            ForEach(ConsoleSection.allCases) { item in
                NavigationStack { sectionView(item) }
                    .tabItem { Label(item.title, systemImage: item.systemImage) }
                    .tag(item)
            }
        }
    }

    private var splitLayout: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $section) {
                ForEach(ConsoleSection.allCases) { item in
                    Label(item.title, systemImage: item.systemImage)
                        .tag(item)
                }
            }
            .navigationTitle("SimpleHelp")
            .safeAreaInset(edge: .bottom) {
                Text(model.console.connectionDetail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        } content: {
            NavigationStack { sectionView(section ?? .machines) }
        } detail: {
            NavigationStack {
                if let selectedMachine {
                    MachineInspectorView(machine: selectedMachine)
                } else {
                    ContentUnavailableView("Select a machine", systemImage: "desktopcomputer", description: Text("Choose a Remote Access machine to inspect or connect."))
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func sectionView(_ item: ConsoleSection) -> some View {
        switch item {
        case .machines:
            MachineBrowserView(selectedMachine: $selectedMachine)
        case .queue:
            SupportQueueView()
        case .sessions:
            ActiveSessionsView()
        case .toolbox:
            ToolboxBrowserView(machineID: nil)
        case .settings:
            SettingsView()
        }
    }
}
