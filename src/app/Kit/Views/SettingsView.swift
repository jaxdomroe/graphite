import AppKit
import SwiftUI

/// Preferences for the whole app.
struct SettingsView: View {
    let app: AppModel

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Agent for New Graphs") {
                Picker("Model", selection: $settings.defaultModel) {
                    ForEach(AgentOptions.models, id: \.id) { Text($0.title).tag($0.id) }
                }
                Picker("Effort", selection: $settings.defaultEffort) {
                    ForEach(AgentOptions.efforts, id: \.id) { Text($0.title).tag($0.id) }
                }
                Picker("Access", selection: $settings.defaultPermission) {
                    ForEach(AgentOptions.permissions, id: \.id) { Text($0.title).tag($0.id) }
                }
            }
            Section("Agent Runtime") {
                LabeledContent("Node.js") {
                    HStack(spacing: 6) {
                        TextField("Node.js", text: $settings.nodePath, prompt: Text("Automatic"))
                            .labelsHidden()
                        Button("Choose…") { chooseNode(settings) }
                    }
                }
                Toggle("Show the agent’s thinking", isOn: $settings.showThinking)
            }
            Section("Storage") {
                LabeledContent("Graphs for folders and unsaved graphs") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([app.paths.workspaces])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 440)
    }

    private func chooseNode(_ settings: AppSettings) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: "/usr/local/bin")
        if panel.runModal() == .OK, let url = panel.url { settings.nodePath = url.path }
    }
}

/// Every shortcut, grouped the way the menus are.
struct ShortcutsView: View {
    private struct Entry: Identifiable {
        let id = UUID()
        let title: String
        let keys: String
    }

    private var groups: [(String, [Entry])] {
        var out: [(String, [Entry])] = []
        for group in CommandGroup.allCases {
            let entries = Command.allCases.filter { $0.info.group == group }.compactMap { c -> Entry? in
                guard let s = c.info.shortcut else { return nil }
                return Entry(title: c.title.replacingOccurrences(of: "…", with: ""), keys: s.display)
            }
            if !entries.isEmpty { out.append((group.rawValue, entries)) }
        }
        out.append(("Canvas", [
            Entry(title: "New card in an empty cell", keys: "Double-click"),
            Entry(title: "Edit a card", keys: "Double-click"),
            Entry(title: "Link two cards", keys: "⇧ Drag"),
            Entry(title: "Add to selection", keys: "⌘ Click"),
            Entry(title: "Select cards in an area", keys: "Drag"),
            Entry(title: "Select the next card", keys: "← → ↑ ↓"),
            Entry(title: "Rename the selected card", keys: "Type"),
            Entry(title: "Pan", keys: "Space Drag"),
            Entry(title: "Zoom", keys: "⌘ Scroll"),
            Entry(title: "Next field while editing", keys: "⇥"),
            Entry(title: "Finish editing", keys: "⎋ or ⌘↩"),
        ]))
        return out
    }

    var body: some View {
        List {
            ForEach(groups, id: \.0) { title, entries in
                Section(title) {
                    ForEach(entries) { entry in
                        HStack {
                            Text(entry.title)
                            Spacer()
                            Text(entry.keys)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 480)
    }
}
