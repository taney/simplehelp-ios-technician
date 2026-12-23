import SwiftUI

struct ShortcutBarView: View {
    @ObservedObject var session: SessionClient
    @Binding var modifiers: StickyModifiers
    @Binding var preferences: ShortcutBarPreferences
    var onCustomize: () -> Void
    var onHide: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    preferences.collapsed.toggle()
                    ShortcutBarStore.save(preferences)
                } label: {
                    Image(systemName: preferences.collapsed ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .padding(8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preferences.collapsed ? "Expand shortcut bar" : "Collapse shortcut bar")

                if preferences.collapsed {
                    Text("Shortcuts")
                        .font(.caption.weight(.semibold))
                    Spacer()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(preferences.visibleItems) { item in
                                shortcutButton(item)
                                    .disabled(session.isViewOnly)
                            }
                        }
                    }
                }

                Button(action: onCustomize) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .padding(8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Customize bottom buttons")

                Button(action: onHide) {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.caption.weight(.semibold))
                        .padding(8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide keyboard")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private func shortcutButton(_ item: ShortcutItem) -> some View {
        if item.isModifier {
            Button(modifierTitle(item)) {
                toggleModifier(item)
            }
            .buttonStyle(.borderedProminent)
            .tint(modifierOn(item) ? Color.accentColor : Color.gray.opacity(0.4))
            .controlSize(.small)
        } else {
            Button(item.title) {
                session.sendShortcut(item, modifiers: modifiers)
                if modifiers.mask != 0, item != .cad {
                    modifiers = StickyModifiers()
                    session.releaseLatchedSuperKey()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func modifierTitle(_ item: ShortcutItem) -> String {
        item == .win ? session.osKind.superKeyLabel : item.title
    }

    private func modifierOn(_ item: ShortcutItem) -> Bool {
        switch item {
        case .ctrl: return modifiers.ctrl
        case .alt: return modifiers.alt
        case .win: return modifiers.meta
        default: return false
        }
    }

    private func toggleModifier(_ item: ShortcutItem) {
        switch item {
        case .ctrl:
            modifiers.ctrl.toggle()
        case .alt:
            modifiers.alt.toggle()
        case .win:
            if modifiers.meta {
                modifiers.meta = false
                session.setSuperKeyLatched(false)
            } else {
                modifiers.meta = true
                session.setSuperKeyLatched(true)
            }
        default:
            break
        }
    }
}

struct ShortcutCustomizeView: View {
    @Binding var preferences: ShortcutBarPreferences
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Choose which buttons appear on the bottom bar. Drag to reorder. This layout is saved separately from the top toolbar.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Shortcuts") {
                    ForEach(preferences.order) { item in
                        Toggle(isOn: Binding(
                            get: { !preferences.hidden.contains(item) },
                            set: { visible in
                                if visible {
                                    preferences.hidden.remove(item)
                                } else {
                                    preferences.hidden.insert(item)
                                }
                                ShortcutBarStore.save(preferences)
                            }
                        )) {
                            Text(item.title)
                        }
                    }
                    .onMove { source, destination in
                        preferences.move(from: source, to: destination)
                        ShortcutBarStore.save(preferences)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Bottom Buttons")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        preferences = .default
                        ShortcutBarStore.save(preferences)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
