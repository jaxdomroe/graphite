import AppKit
import Foundation
import GraphiteCore
import Observation
import UniformTypeIdentifiers

public enum PaletteMode: Sendable { case commands, cards }

/// What the canvas offers the rest of the app.
@MainActor
public protocol CanvasControlling: AnyObject {
    func show(_ doc: DocumentModel?)
    func zoom(by factor: CGFloat)
    func zoomToFit()
    func actualSize()
    func zoomToSelection()
    func reveal(_ id: CardID)
    func beginEditing(_ id: CardID)
    func endEditing()
    func focus()
    func saveViewState()
    var editingCard: CardID? { get }
    /// The cell under the pointer, for pasting where the person is looking.
    var pointerCell: Cell? { get }
    var visibleCenterCell: Cell { get }
    var zoomLevel: CGFloat { get }
}

/// The application: open documents, the Home screen, commands and
/// everything that touches files. One per process.
@MainActor
@Observable
public final class AppModel {
    public let paths: AppPaths
    public let settings = AppSettings()
    public let library: ProjectLibrary

    public private(set) var documents: [DocumentModel] = []
    public private(set) var activeIndex = 0
    public var showingHome = false
    /// Height of the top bar, matched to where the window's buttons sit.
    public var topBarHeight: CGFloat = 32
    public var palette: PaletteMode?
    public private(set) var statusMessage: String?
    /// Increments to ask the agent composer to take focus.
    public private(set) var composerFocusRequest = 0
    public var zoomLevel: CGFloat = 1
    public var fullScreen = false

    @ObservationIgnored public weak var canvas: CanvasControlling?
    @ObservationIgnored public var resourceDirectory = Bundle.main.resourcePath ?? ""
    @ObservationIgnored public var presentSettings: (() -> Void)?
    @ObservationIgnored public var presentShortcuts: (() -> Void)?
    @ObservationIgnored public var windowProvider: (() -> NSWindow?)?
    /// Builds the in-window menus of the top bar ("File", "Edit", …).
    @ObservationIgnored public var menuProvider: ((String) -> NSMenu?)?
    @ObservationIgnored private var autosaveTimer: Timer?
    @ObservationIgnored private var messageTimer: Timer?

    public init(paths: AppPaths = .standard()) {
        self.paths = paths
        paths.prepare()
        library = ProjectLibrary(paths: paths)
        settings.load(from: paths.settingsFile)
        // Scripted runs can supply their own agent runtime (see docs/DEVELOPMENT.md).
        if let dir = ProcessInfo.processInfo.environment["GRAPHITE_RESOURCE_DIR"], !dir.isEmpty {
            resourceDirectory = dir
        }
    }

    // MARK: - Lifecycle

    public func start() {
        gr_agent_prefetch_environment()
        restoreSession()
        showingHome = documents.isEmpty || showingHome
        library.refresh()
        canvas?.show(active)
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autosave() }
        }
    }

    /// Writes everything so the next launch picks up where this one ended.
    public func prepareToQuit() {
        canvas?.endEditing()
        canvas?.saveViewState()
        for doc in documents where doc.fileURL == nil && !doc.isBlank { doc.markDirty() }
        autosave()
        settings.save()
    }

    // MARK: - Documents

    public var active: DocumentModel? {
        guard !showingHome, documents.indices.contains(activeIndex) else { return nil }
        return documents[activeIndex]
    }

    /// The active document even while Home is showing.
    public var current: DocumentModel? { documents.indices.contains(activeIndex) ? documents[activeIndex] : nil }

    public func activate(_ doc: DocumentModel) {
        guard let i = documents.firstIndex(where: { $0 === doc }) else { return }
        canvas?.endEditing()
        canvas?.saveViewState()
        activeIndex = i
        showingHome = false
        canvas?.show(doc)
        saveSession()
    }

    private func add(_ doc: DocumentModel, activate: Bool = true) {
        doc.onAgentEvents = { [weak self] doc, events in self?.handleAgentEvents(doc, events) }
        documents.append(doc)
        if activate { self.activate(doc) }
    }

    private func applyDefaults(_ doc: DocumentModel) {
        doc.setAgent(model: settings.defaultModel, effort: settings.defaultEffort,
                     permission: settings.defaultPermission)
        // Agent defaults are not an edit the person made.
        gr_document_set_dirty(doc.handle, false)
        doc.sync(force: true)
    }

    @discardableResult
    public func newGraph(editFirstCard: Bool = true) -> DocumentModel {
        let doc = DocumentModel()
        applyDefaults(doc)
        add(doc)
        // Every graph starts with one empty card, ready for typing.
        if let first = doc.cards.first {
            doc.selectOnly(first.id)
            if editFirstCard { canvas?.beginEditing(first.id) }
        }
        return doc
    }

    public func open(_ url: URL) {
        if let existing = documents.first(where: { $0.fileURL?.standardizedFileURL == url.standardizedFileURL }) {
            activate(existing)
            return
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            openFolder(url)
            return
        }
        do {
            let doc = try DocumentModel.open(url)
            doc.fileURL = url
            add(doc)
            noteRecent(url)
            library.remember(url)
        } catch {
            alert("Couldn’t open “\(url.lastPathComponent)”", error.localizedDescription)
        }
    }

    /// Opens a graph from the Home screen.
    public func open(_ project: Project) {
        switch project.kind {
        case .file: open(project.url)
        case .folder:
            if FileManager.default.fileExists(atPath: project.folder) {
                openFolder(URL(fileURLWithPath: project.folder))
            } else {
                openStore(project.url)
            }
        case .unsaved: openStore(project.url)
        }
    }

    private func openStore(_ url: URL) {
        if let existing = documents.first(where: { $0.storeURL?.standardizedFileURL == url.standardizedFileURL }) {
            activate(existing)
            return
        }
        guard let doc = try? DocumentModel.open(url) else { return }
        doc.storeURL = url
        add(doc)
    }

    public func workspaceStore(for folder: String) -> URL {
        paths.workspaces.appendingPathComponent(takeString(gr_workspace_file_name(folder)))
    }

    public func openFolder(_ url: URL) {
        let folder = url.standardizedFileURL.path
        if let existing = documents.first(where: { $0.folder == folder && $0.fileURL == nil }) {
            activate(existing)
            return
        }
        // The graph for a folder lives in app data, never inside the folder itself.
        let store = workspaceStore(for: folder)
        if FileManager.default.fileExists(atPath: store.path), let doc = try? DocumentModel.open(store) {
            doc.storeURL = store
            if doc.folder != folder { doc.attachFolder(folder) }
            add(doc)
        } else {
            let doc = DocumentModel(title: url.lastPathComponent)
            applyDefaults(doc)
            doc.attachFolder(folder)
            doc.storeURL = store
            add(doc)
            if let first = doc.cards.first { doc.selectOnly(first.id) }
        }
        noteRecent(url)
    }

    public func close(_ doc: DocumentModel, force: Bool = false) {
        guard let index = documents.firstIndex(where: { $0 === doc }) else { return }
        if doc === active { canvas?.endEditing() }
        // Untitled graphs with no folder exist only in autosave: ask before discarding.
        if !force && doc.fileURL == nil && !doc.hasFolder && !doc.isBlank {
            ask("Save changes to “\(doc.displayTitle)”?", "Your graph will be lost if you don’t save it.",
                ["Save…", "Cancel", "Don’t Save"]) { [weak self] choice in
                guard let self else { return }
                if choice == 0 {
                    self.saveAs(doc) { saved in if saved { self.close(doc, force: true) } }
                } else if choice == 2 {
                    if let store = doc.storeURL { try? FileManager.default.removeItem(at: store) }
                    self.close(doc, force: true)
                }
            }
            return
        }
        if doc.dirty, let target = doc.fileURL ?? doc.storeURL { try? doc.write(to: target) }
        if doc.agent.busy { doc.stopAgent() }
        documents.remove(at: index)
        if documents.isEmpty {
            activeIndex = 0
            showingHome = true
            canvas?.show(nil)
            library.refresh()
        } else {
            activeIndex = min(activeIndex > index ? activeIndex - 1 : activeIndex, documents.count - 1)
            if !showingHome { canvas?.show(documents[activeIndex]) }
        }
        saveSession()
    }

    public func showHome() {
        canvas?.endEditing()
        canvas?.saveViewState()
        autosave()
        showingHome = true
        library.refresh()
        saveSession()
    }

    public func leaveHome() {
        guard showingHome, let doc = current else { return }
        activate(doc)
    }

    // MARK: - Saving

    public func save(_ doc: DocumentModel) {
        if let url = doc.fileURL {
            write(doc, to: url) { self.flash("Saved") }
        } else if doc.hasFolder {
            let store = doc.storeURL ?? workspaceStore(for: doc.folder)
            doc.storeURL = store
            write(doc, to: store) { self.flash("Saved") }
        } else {
            saveAs(doc)
        }
    }

    public func saveAs(_ doc: DocumentModel, completion: ((Bool) -> Void)? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.graphType]
        panel.nameFieldStringValue = doc.displayTitle + ".graphite"
        if let dir = doc.fileURL?.deletingLastPathComponent() { panel.directoryURL = dir }
        present(panel) { [weak self] url in
            guard let self, var url else {
                completion?(false)
                return
            }
            if url.pathExtension != "graphite" { url.appendPathExtension("graphite") }
            let oldStore = doc.hasFolder ? nil : doc.storeURL
            doc.fileURL = url
            doc.setTitle(url.deletingPathExtension().lastPathComponent)
            self.write(doc, to: url) {
                self.noteRecent(url)
                self.library.remember(url)
                // The autosave copy is no longer needed once there is a real file.
                if let oldStore { try? FileManager.default.removeItem(at: oldStore) }
                if !doc.hasFolder { doc.storeURL = nil }
                self.saveSession()
                self.flash("Saved")
            }
            completion?(true)
        }
    }

    private func write(_ doc: DocumentModel, to url: URL, done: (() -> Void)? = nil) {
        do {
            try doc.write(to: url)
            done?()
        } catch {
            alert("Couldn’t save the graph", error.localizedDescription)
        }
    }

    /// Writes edited graphs: saved files in place, the rest to the app's store.
    public func autosave() {
        for doc in documents where doc.dirty {
            if doc.fileURL == nil && doc.storeURL == nil {
                if doc.isBlank { continue }
                doc.storeURL = paths.autosave.appendingPathComponent(UUID().uuidString.lowercased() + ".graphite")
            }
            if let target = doc.fileURL ?? doc.storeURL { try? doc.write(to: target) }
        }
        saveSession()
    }

    // MARK: - Session

    private struct Session: Codable {
        struct Entry: Codable {
            var path: String?
            var store: String?
        }
        var documents: [Entry]
        var active: Int
        var home: Bool?
    }

    public func saveSession() {
        let entries = documents.compactMap { doc -> Session.Entry? in
            if let url = doc.fileURL { return .init(path: url.path) }
            if let url = doc.storeURL { return .init(store: url.path) }
            return nil
        }
        let s = Session(documents: entries, active: activeIndex, home: showingHome)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(s) { try? data.write(to: paths.sessionFile, options: .atomic) }
    }

    private func restoreSession() {
        guard let data = try? Data(contentsOf: paths.sessionFile),
              let s = try? JSONDecoder().decode(Session.self, from: data) else { return }
        for entry in s.documents {
            if let path = entry.path {
                let url = URL(fileURLWithPath: path)
                guard let doc = try? DocumentModel.open(url) else { continue }
                doc.fileURL = url
                add(doc, activate: false)
            } else if let store = entry.store {
                let url = URL(fileURLWithPath: store)
                guard let doc = try? DocumentModel.open(url) else { continue }
                doc.storeURL = url
                add(doc, activate: false)
            }
        }
        activeIndex = min(max(0, s.active), max(0, documents.count - 1))
        showingHome = s.home ?? false
    }

    // MARK: - Messages

    /// A short message in the status bar.
    public func flash(_ text: String) {
        statusMessage = text
        messageTimer?.invalidate()
        messageTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.statusMessage = nil }
        }
    }

    func alert(_ title: String, _ message: String) {
        ask(title, message, ["OK"]) { _ in }
    }

    /// A sheet on the main window; the first button is the default.
    func ask(_ title: String, _ message: String, _ buttons: [String], _ done: @escaping (Int) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        for b in buttons { alert.addButton(withTitle: b) }
        if let window = windowProvider?() {
            alert.beginSheetModal(for: window) { response in
                done(response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
            }
        } else {
            done(alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
        }
    }

    private func present(_ panel: NSSavePanel, _ done: @escaping (URL?) -> Void) {
        if let window = windowProvider?() {
            panel.beginSheetModal(for: window) { done($0 == .OK ? panel.url : nil) }
        } else {
            done(panel.runModal() == .OK ? panel.url : nil)
        }
    }

    public static let graphType = UTType(exportedAs: "app.graphite.graph", conformingTo: .json)

    private func noteRecent(_ url: URL) {
        guard !paths.isIsolated else { return }
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    public func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.graphType]
        panel.allowsMultipleSelection = true
        present(panel) { [weak self] _ in
            for url in panel.urls { self?.open(url) }
        }
    }

    public func chooseFolder(prompt: String = "Open", _ done: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = prompt
        present(panel) { url in if let url { done(url) } }
    }

    public func exportPlan(_ doc: DocumentModel) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = doc.displayTitle + ".md"
        let text = doc.exportMarkdown()
        present(panel) { [weak self] url in
            guard let url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                self?.flash("Exported plan")
            } catch {
                self?.alert("Couldn’t export the plan", error.localizedDescription)
            }
        }
    }

    // MARK: - Home actions

    public func remove(_ project: Project) {
        switch project.kind {
        case .file:
            library.forget(project.url)
        case .folder, .unsaved:
            let what = project.kind == .folder
                ? "The graph for this folder will be deleted. The folder itself is not changed."
                : "This graph was never saved and will be deleted."
            ask("Delete “\(project.title)”?", what, ["Delete", "Cancel"]) { [weak self] choice in
                guard let self, choice == 0 else { return }
                if let doc = self.documents.first(where: { $0.storeURL?.standardizedFileURL == project.url.standardizedFileURL }) {
                    self.close(doc, force: true)
                }
                try? FileManager.default.removeItem(at: project.url)
                self.library.refresh()
            }
        }
    }

    // MARK: - Agent

    var launch: AgentLaunch {
        AgentLaunch(nodePath: settings.nodePath, resourceDir: resourceDirectory, scratchDir: paths.scratch.path,
                    showThinking: settings.showThinking)
    }

    public func runAgent(_ doc: DocumentModel, _ mode: AgentMode, prompt: String = "", scope: [CardID] = []) {
        guard !doc.agent.busy else {
            flash("The agent is already working")
            return
        }
        // Building and mapping happen in a real folder; ask for one first.
        if (mode == .build || mode == .map) && !doc.hasFolder {
            chooseFolder(prompt: mode == .build ? "Build Here" : "Map") { [weak self] url in
                self?.attach(doc, folder: url)
                self?.runAgent(doc, mode, prompt: prompt, scope: scope)
            }
            return
        }
        canvas?.endEditing()
        do {
            try doc.runAgent(mode, prompt: prompt, scope: scope, launch: launch)
        } catch {
            doc.agent.problem = error.localizedDescription
            flash("The agent can’t start")
        }
        settings.showAgent = true
    }

    public func attach(_ doc: DocumentModel, folder url: URL) {
        let folder = url.standardizedFileURL.path
        if doc.fileURL == nil, !doc.hasFolder, let store = doc.storeURL {
            try? FileManager.default.removeItem(at: store) // the untitled autosave moves to the folder's store
        }
        doc.attachFolder(folder)
        if doc.fileURL == nil { doc.storeURL = workspaceStore(for: folder) }
        noteRecent(url)
        saveSession()
    }

    private func handleAgentEvents(_ doc: DocumentModel, _ e: GRAgentEvents) {
        let isActive = doc === active
        if e.follow != 0 && isActive { canvas?.reveal(e.follow) }
        if e.proposalArrived && isActive {
            canvas?.zoomToFit()
            flash("Review the proposed plan")
        }
        if e.finished && !e.stopped && doc.agent.mode == .build {
            flash("Build finished: \(doc.doneCount) of \(doc.cards.count) cards done")
        }
        if e.needsAttention {
            settings.showAgent = true
            if !isActive { flash("“\(doc.displayTitle)” needs your answer") }
        }
    }

    /// Sets the canvas zoom, 1 being actual size.
    public func setZoom(_ level: CGFloat) {
        guard let canvas, canvas.zoomLevel > 0 else { return }
        canvas.zoom(by: level / canvas.zoomLevel)
    }

    public func focusComposer(_ mode: AgentMode? = nil) {
        guard let doc = active else { return }
        if let mode { doc.composerMode = mode }
        settings.showAgent = true
        composerFocusRequest += 1
    }

    /// Takes the plan under review into the graph and shows the result.
    func acceptPlan(replace: Bool) {
        guard let doc = active, doc.reviewing else { return }
        doc.acceptProposal(replace: replace)
        canvas?.zoomToFit()
        canvas?.focus()
    }

    // MARK: - Commands

    public func isEnabled(_ c: Command) -> Bool {
        let doc = active
        let sel = doc?.selection ?? []
        let busy = doc?.agent.busy ?? false
        switch c {
        case .home, .newGraph, .open, .openFolder, .settings, .shortcuts, .about, .commandPalette:
            return true
        case .toggleOutline, .toggleProperties, .toggleAgent, .toggleHeader, .toggleLinkLabels:
            return true
        case .save, .saveAs, .close, .exportPlan, .find, .selectAll, .paste, .newCard, .tidyUp, .compact,
             .insertColumn, .insertRow, .zoomIn, .zoomOut, .zoomToFit, .actualSize, .askAgent, .planWithAI,
             .chooseFolder:
            return doc != nil
        case .revealFolder:
            return doc?.hasFolder ?? false
        case .undo: return doc?.undoTitle != nil
        case .redo: return doc?.redoTitle != nil
        case .cut, .copy, .duplicate, .editCard, .newConnectedCard, .autoCategory, .resetColor, .zoomToSelection,
             .statusTodo, .statusActive, .statusDone, .statusBlocked, .moveLeft, .moveRight, .moveUp, .moveDown:
            if c == .newConnectedCard || c == .editCard { return sel.count == 1 }
            return !sel.isEmpty
        case .delete, .deselect:
            return !sel.isEmpty || doc?.selectedLink != nil
        case .reverseLink:
            return doc?.selectedLink != nil
        case .linkSelected, .unlinkSelected, .tidySelection:
            return sel.count >= 2
        case .nextGraph, .previousGraph:
            return documents.count > 1
        case .build:
            return doc != nil && !busy && !(doc?.reviewing ?? false)
        case .buildSelection:
            return !sel.isEmpty && !busy && !(doc?.reviewing ?? false)
        case .mapFolder:
            return doc != nil && !busy
        case .stopAgent:
            return busy
        case .replaceWithPlan, .addPlanBeside, .discardPlan:
            return (doc?.reviewing ?? false) && !busy
        case .newSession:
            return doc != nil && !busy
        case .resetProgress:
            return doc?.cards.contains { $0.status != .todo } ?? false
        }
    }

    public func isChecked(_ c: Command) -> Bool {
        switch c {
        case .toggleOutline: settings.showOutline
        case .toggleProperties: settings.showProperties
        case .toggleAgent: settings.showAgent
        case .toggleHeader: settings.showHeader
        case .toggleLinkLabels: settings.showLinkLabels
        case .home: showingHome
        default: false
        }
    }

    /// The title a menu item shows, which can depend on state ("Undo Move Card").
    public func menuTitle(_ c: Command) -> String {
        switch c {
        case .undo: active?.undoTitle.map { "Undo \($0)" } ?? "Undo"
        case .redo: active?.redoTitle.map { "Redo \($0)" } ?? "Redo"
        default: c.title
        }
    }

    public func perform(_ c: Command) {
        guard isEnabled(c) else {
            NSSound.beep()
            return
        }
        let doc = active
        let sel = doc?.selection ?? []
        switch c {
        case .home: showingHome ? leaveHome() : showHome()
        case .newGraph: newGraph()
        case .open: chooseFile()
        case .openFolder: chooseFolder { [weak self] in self?.openFolder($0) }
        case .save: doc.map(save)
        case .saveAs: doc.map { saveAs($0) }
        case .close: doc.map { close($0) }
        case .revealFolder:
            if let doc { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: doc.folder)]) }
        case .exportPlan: doc.map(exportPlan)

        case .undo: canvas?.endEditing(); doc?.undo()
        case .redo: canvas?.endEditing(); doc?.redo()
        case .copy: copy()
        case .cut:
            copy()
            doc?.delete(sel)
        case .paste: paste()
        case .duplicate: doc?.duplicate(sel)
        case .delete:
            if let doc {
                if !sel.isEmpty { doc.delete(sel) } else if let l = doc.selectedLink { doc.deleteLink(l) }
            }
        case .selectAll: doc?.selectAll()
        case .deselect: doc?.clearSelection()
        case .find: palette = .cards

        case .newCard:
            if let doc {
                let id = doc.addCard(near: canvas?.pointerCell ?? canvas?.visibleCenterCell ?? Cell(0, 0))
                canvas?.reveal(id)
                canvas?.beginEditing(id)
            }
        case .newConnectedCard:
            if let doc, let from = doc.primarySelection, let id = doc.addConnectedCard(from: from) {
                canvas?.reveal(id)
                canvas?.beginEditing(id)
            }
        case .editCard:
            if let id = doc?.primarySelection {
                canvas?.reveal(id)
                canvas?.beginEditing(id)
            }
        case .linkSelected:
            if let doc, doc.linkChain(sel) == 0 { flash("Those cards are already linked") }
        case .unlinkSelected:
            if let doc, doc.unlinkAmong(sel) == 0 { flash("No links between those cards") }
        case .reverseLink: if let doc, let l = doc.selectedLink { doc.reverseLink(l) }
        case .autoCategory: doc?.setCategory(sel, nil)
        case .resetColor: doc?.setColor(sel, nil)
        case .statusTodo, .statusActive, .statusDone, .statusBlocked: doc?.setStatus(sel, c.status!)

        case .tidyUp: doc?.tidy()
        case .tidySelection: doc?.tidy(sel)
        case .compact: doc?.compact()
        case .insertColumn:
            if let doc { doc.insertColumn(at: doc.primarySelection.flatMap { doc.card($0)?.cell.col } ?? 0) }
        case .insertRow:
            if let doc { doc.insertRow(at: doc.primarySelection.flatMap { doc.card($0)?.cell.row } ?? 0) }
        case .moveLeft: doc?.move(sel, by: Cell(-1, 0), coalesce: "nudge")
        case .moveRight: doc?.move(sel, by: Cell(1, 0), coalesce: "nudge")
        case .moveUp: doc?.move(sel, by: Cell(0, -1), coalesce: "nudge")
        case .moveDown: doc?.move(sel, by: Cell(0, 1), coalesce: "nudge")

        case .zoomIn: canvas?.zoom(by: 1.25)
        case .zoomOut: canvas?.zoom(by: 0.8)
        case .zoomToFit: canvas?.zoomToFit()
        case .actualSize: canvas?.actualSize()
        case .zoomToSelection: canvas?.zoomToSelection()
        case .toggleOutline: settings.showOutline.toggle()
        case .toggleProperties: settings.showProperties.toggle()
        case .toggleAgent: settings.showAgent.toggle()
        case .toggleHeader: settings.showHeader.toggle()
        case .toggleLinkLabels: settings.showLinkLabels.toggle()
        case .commandPalette: palette = palette == nil ? .commands : nil
        case .nextGraph, .previousGraph:
            let step = c == .nextGraph ? 1 : documents.count - 1
            activate(documents[(activeIndex + step) % documents.count])

        case .build: doc.map { runAgent($0, .build) }
        case .buildSelection: doc.map { runAgent($0, .build, scope: sel) }
        case .planWithAI: focusComposer(.plan)
        case .mapFolder: doc.map { runAgent($0, .map) }
        case .askAgent: focusComposer(.chat)
        case .stopAgent: doc?.stopAgent()
        case .chooseFolder:
            if let doc { chooseFolder(prompt: "Choose") { [weak self] in self?.attach(doc, folder: $0) } }
        case .newSession: doc?.newAgentSession()
        case .resetProgress: doc?.resetProgress()
        case .replaceWithPlan: acceptPlan(replace: true)
        case .addPlanBeside: acceptPlan(replace: false)
        case .discardPlan: doc?.declineProposal()

        case .settings: presentSettings?()
        case .shortcuts: presentShortcuts?()
        case .about: NSApp.orderFrontStandardAboutPanel(nil)
        }
    }

    private func copy() {
        guard let doc = active, !doc.selection.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        let text = doc.copy(doc.selection)
        pb.setString(text, forType: .string)
    }

    private func paste() {
        guard let doc = active, let text = NSPasteboard.general.string(forType: .string) else { return }
        let ids = doc.paste(text, at: canvas?.pointerCell)
        if let first = ids.first { canvas?.reveal(first) }
    }
}
