import AppKit
import Foundation
import Observation

/// Where the app keeps its own files. Opened folders are never written to:
/// their graphs live in the workspace store here.
public struct AppPaths: Sendable {
    public let data: URL

    public init(data: URL) { self.data = data }

    /// ~/Library/Application Support/Graphite, or GRAPHITE_DATA_DIR when set
    /// (used by scripted runs and tests to keep the person's data untouched).
    public static func standard() -> AppPaths {
        if let custom = ProcessInfo.processInfo.environment["GRAPHITE_DATA_DIR"], !custom.isEmpty {
            return AppPaths(data: URL(fileURLWithPath: custom, isDirectory: true))
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppPaths(data: base.appendingPathComponent("Graphite", isDirectory: true))
    }

    public var workspaces: URL { data.appendingPathComponent("Workspaces", isDirectory: true) }
    public var autosave: URL { data.appendingPathComponent("Autosave", isDirectory: true) }
    public var scratch: URL { data.appendingPathComponent("Scratch", isDirectory: true) }
    public var settingsFile: URL { data.appendingPathComponent("settings.json") }
    public var sessionFile: URL { data.appendingPathComponent("session.json") }
    public var libraryFile: URL { data.appendingPathComponent("library.json") }

    public var isIsolated: Bool { ProcessInfo.processInfo.environment["GRAPHITE_DATA_DIR"] != nil }

    public func prepare() {
        for dir in [data, workspaces, autosave, scratch] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}

public enum AppearanceChoice: String, Codable, CaseIterable, Sendable {
    case system, light, dark

    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

public enum HomeLayout: String, Codable, Sendable { case grid, list }

/// Preferences, saved as JSON in the data folder.
@Observable
public final class AppSettings {
    public var appearance: AppearanceChoice = .system { didSet { changed() } }
    public var defaultModel = "claude-opus-5-5" { didSet { changed() } }
    public var defaultEffort = "" { didSet { changed() } }
    public var defaultPermission = "default" { didSet { changed() } }
    public var nodePath = "" { didSet { changed() } }
    public var showThinking = true { didSet { changed() } }

    public var showOutline = true { didSet { changed() } }
    public var showProperties = true { didSet { changed() } }
    public var showAgent = true { didSet { changed() } }
    public var showHeader = true { didSet { changed() } }
    public var showLinkLabels = true { didSet { changed() } }
    public var outlineWidth: Double = 236 { didSet { changed() } }
    public var dockWidth: Double = 312 { didSet { changed() } }
    /// Share of the right dock given to the properties panel.
    public var propertiesFraction: Double = 0.46 { didSet { changed() } }
    public var homeLayout: HomeLayout = .grid { didSet { changed() } }

    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var pendingSave = false
    @ObservationIgnored public var onAppearanceChange: (() -> Void)?

    public init() {}

    private struct Stored: Codable {
        var appearance: AppearanceChoice?
        var defaultModel: String?
        var defaultEffort: String?
        var defaultPermission: String?
        var nodePath: String?
        var showThinking: Bool?
        var showOutline: Bool?
        var showProperties: Bool?
        var showAgent: Bool?
        var showHeader: Bool?
        var showLinkLabels: Bool?
        var outlineWidth: Double?
        var dockWidth: Double?
        var propertiesFraction: Double?
        var homeLayout: HomeLayout?
    }

    public func load(from url: URL) {
        file = url
        guard let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        loading = true
        defer { loading = false }
        appearance = s.appearance ?? appearance
        defaultModel = s.defaultModel ?? defaultModel
        defaultEffort = s.defaultEffort ?? defaultEffort
        defaultPermission = s.defaultPermission ?? defaultPermission
        nodePath = s.nodePath ?? nodePath
        showThinking = s.showThinking ?? showThinking
        showOutline = s.showOutline ?? showOutline
        showProperties = s.showProperties ?? showProperties
        showAgent = s.showAgent ?? showAgent
        showHeader = s.showHeader ?? showHeader
        showLinkLabels = s.showLinkLabels ?? showLinkLabels
        outlineWidth = s.outlineWidth ?? outlineWidth
        dockWidth = s.dockWidth ?? dockWidth
        propertiesFraction = s.propertiesFraction ?? propertiesFraction
        homeLayout = s.homeLayout ?? homeLayout
    }

    public func save() {
        guard let file else { return }
        let s = Stored(appearance: appearance, defaultModel: defaultModel, defaultEffort: defaultEffort,
                       defaultPermission: defaultPermission, nodePath: nodePath, showThinking: showThinking,
                       showOutline: showOutline, showProperties: showProperties, showAgent: showAgent,
                       showHeader: showHeader, showLinkLabels: showLinkLabels, outlineWidth: outlineWidth,
                       dockWidth: dockWidth, propertiesFraction: propertiesFraction, homeLayout: homeLayout)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(s) { try? data.write(to: file, options: .atomic) }
    }

    private func changed() {
        guard !loading, file != nil else { return }
        onAppearanceChange?()
        // Coalesce bursts (dragging a divider) into one write.
        guard !pendingSave else { return }
        pendingSave = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.pendingSave = false
            self?.save()
        }
    }
}
