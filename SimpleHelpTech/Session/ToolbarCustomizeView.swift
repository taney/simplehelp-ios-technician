import SwiftUI

struct ToolbarCustomizeView: View {
    @Binding var preferences: SessionToolbarPreferences
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Choose which controls appear on the top toolbar. Drag to reorder. This layout is saved separately from the bottom buttons.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Top Toolbar") {
                    ForEach(preferences.order) { item in
                        Toggle(isOn: Binding(
                            get: { !preferences.hidden.contains(item) },
                            set: { visible in
                                if visible {
                                    preferences.hidden.remove(item)
                                } else {
                                    preferences.hidden.insert(item)
                                }
                                SessionToolbarStore.save(preferences)
                            }
                        )) {
                            Text(item.title)
                        }
                    }
                    .onMove { source, destination in
                        preferences.move(from: source, to: destination)
                        SessionToolbarStore.save(preferences)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Top Toolbar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        preferences = .default
                        SessionToolbarStore.save(preferences)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
