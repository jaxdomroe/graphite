import Foundation
import GraphiteCore
import Observation

/// A graph the Home screen lists.
public struct Project: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case file    // saved by the person
        case folder  // belongs to a folder; stored in the app's workspace store
        case unsaved // never saved; kept in autosave
    }

    public struct Thumb: Equatable, Sendable {
        public var cells: [(cell: Cell, rgb: UInt32, status: CardStatus)]
        public var links: [(from: Cell, to: Cell)]

        public static func == (a: Thumb, b: Thumb) -> Bool {
            a.cells.count == b.cells.count && a.links.count == b.links.count
                && zip(a.cells, b.cells).allSatisfy { $0.cell == $1.cell && $0.rgb == $1.rgb && $0.status == $1.status }
        }
    }

    public let url: URL
    public let kind: Kind
    public var title: String
    public var folder: String
    public var modified: Date
    public var cardCount: Int
    public var linkCount: Int
    public var doneCount: Int
    public var thumb: Thumb

    public var id: URL { url }

    /// Where the graph lives, for display.
    public var location: String {
        switch kind {
        case .file: return abbreviate(url.deletingLastPathComponent().path)
        case .folder: return abbreviate(folder)
        case .unsaved: return "Not saved"
        }
    }

    private func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

/// Every graph the person has: saved files they opened, graphs for folders,
/// and unsaved graphs kept in autosave.
@Observable
public final class ProjectLibrary {
    public private(set) var projects: [Project] = []
    public private(set) var loading = false

    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private var knownFiles: [String] = []
    @ObservationIgnored private var cache: [URL: (Date, Project)] = [:]
    @ObservationIgnored private let queue = DispatchQueue(label: "graphite.library", qos: .userInitiated)
    @ObservationIgnored private var generation = 0

    public init(paths: AppPaths) {
        self.paths = paths
        if let data = try? Data(contentsOf: paths.libraryFile),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            knownFiles = list
        }
    }

    /// Remembers a saved graph file so Home lists it.
    public func remember(_ url: URL) {
        let path = url.standardizedFileURL.path
        knownFiles.removeAll { $0 == path }
        knownFiles.insert(path, at: 0)
        persist()
    }

    public func forget(_ url: URL) {
        knownFiles.removeAll { $0 == url.standardizedFileURL.path }
        persist()
        projects.removeAll { $0.url.standardizedFileURL == url.standardizedFileURL }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(knownFiles) { try? data.write(to: paths.libraryFile, options: .atomic) }
    }

    /// Rescans in the background and publishes the result on the main queue.
    public func refresh(completion: (() -> Void)? = nil) {
        generation += 1
        let gen = generation
        loading = true
        let sources = candidates()
        let cached = cache
        queue.async { [weak self] in
            var found: [Project] = []
            var nextCache: [URL: (Date, Project)] = [:]
            for (url, kind) in sources {
                guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate else { continue }
                if let hit = cached[url], hit.0 == modified {
                    found.append(hit.1)
                    nextCache[url] = hit
                    continue
                }
                guard let project = Self.summarize(url, kind: kind, modified: modified) else { continue }
                found.append(project)
                nextCache[url] = (modified, project)
            }
            found.sort { $0.modified > $1.modified }
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                self.cache = nextCache
                if self.projects != found { self.projects = found }
                self.loading = false
                completion?()
            }
        }
    }

    private func candidates() -> [(URL, Project.Kind)] {
        var out: [(URL, Project.Kind)] = []
        var seen = Set<String>()
        let fm = FileManager.default
        for path in knownFiles where fm.fileExists(atPath: path) && seen.insert(path).inserted {
            out.append((URL(fileURLWithPath: path), .file))
        }
        for (dir, kind) in [(paths.workspaces, Project.Kind.folder), (paths.autosave, .unsaved)] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for url in items where url.pathExtension == "graphite" && seen.insert(url.path).inserted {
                out.append((url, kind))
            }
        }
        return out
    }

    static func summarize(_ url: URL, kind: Project.Kind, modified: Date) -> Project? {
        var error: UnsafeMutablePointer<CChar>?
        guard let h = gr_document_open(url.path, &error) else {
            gr_free(error)
            return nil
        }
        defer { gr_document_free(h) }
        var cells: [(cell: Cell, rgb: UInt32, status: CardStatus)] = []
        var byID: [CardID: Cell] = [:]
        var done = 0
        let count = gr_document_card_count(h)
        for i in 0..<count {
            let c = Card(gr_document_card_at(h, i))
            cells.append((c.cell, c.rgb, c.status))
            byID[c.id] = c.cell
            if c.status == .done { done += 1 }
        }
        var links: [(from: Cell, to: Cell)] = []
        for i in 0..<gr_document_edge_count(h) {
            let e = gr_document_edge_at(h, i)
            if let a = byID[e.from], let b = byID[e.to] { links.append((a, b)) }
        }
        let folder = String(cString: gr_document_folder(h))
        var title = String(cString: gr_document_title(h))
        if title.isEmpty {
            switch kind {
            case .file: title = url.deletingPathExtension().lastPathComponent
            case .folder: title = URL(fileURLWithPath: folder).lastPathComponent
            case .unsaved: title = "Untitled"
            }
        }
        return Project(url: url, kind: kind, title: title, folder: folder, modified: modified, cardCount: count,
                       linkCount: links.count, doneCount: done, thumb: .init(cells: cells, links: links))
    }
}
