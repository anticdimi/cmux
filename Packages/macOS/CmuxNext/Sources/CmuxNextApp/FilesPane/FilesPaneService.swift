import AppKit
import CmuxNextActions
import CmuxNextDaemonService
import CmuxNextFiles
import CmuxNextIcons
import CmuxNextPages

extension InternalPageID {
    /// Standalone Files tabs (`files.open`, `palette.openFilesPane`, Reveal in cmux Files).
    nonisolated static let filesPane = InternalPageID(rawValue: "files-pane")
}

/// Owns standalone Files tabs (`files.open`, `palette.openFilesPane`, Home folder open, and Reveal),
/// rendering each tab with the web Files page (`cmux-page://cmux.files/`) backed by ``FileTreePageProvider``.
@MainActor
final class FilesPaneService: InternalPageProvider {
    private struct Tab {
        var folder: URL
        var initialFile: String?
        var page: PageWebView?
    }

    private weak var services: AppServices?
    private var tabs: [String: Tab] = [:]
    /// Shared directory lister kept for ``FileExplorerService``.
    let directoryLister = DirectoryLister(outOfProcess: .forThisBuild())
    /// The folder the next new tab opens on (``open(folder:focus:)``); home when nil.
    private var pendingFolder: URL?
    /// The item the next new tab opens immediately (``reveal(_:focus:)``).
    private var pendingSelection: URL?

    init(services: AppServices) {
        self.services = services
    }

    var page: InternalPageID { .filesPane }
    var title: String { FileTreeStrings.title }
    var symbol: String { "folder" }
    var icon: IconName? { .folder }

    func title(for key: String) -> String {
        guard let folder = tabs[key]?.folder else { return title }
        return folder.path == "/" ? "/" : FolderDisplayName().name(of: folder)
    }

    func route(for key: String) -> String? { tabs[key]?.folder.standardizedFileURL.path }

    func restore(_ route: String, for key: String) {
        guard tabs[key] == nil, route.hasPrefix("/") else { return }
        tabs[key] = Tab(folder: URL(fileURLWithPath: route, isDirectory: true).standardizedFileURL)
    }

    /// Opens the folder `path` names, else `pane`'s: on the pane's machine when that is another one (a chat there: its
    /// own folder), in the tree the chat header's Files opens (``FileTreePageService``), else in a Files tab of this Mac's.
    func open(from pane: PaneController?, path: String? = nil, focus: Bool) throws {
        guard let services, let pane else { return try open(folder: PaneFolderOpening(path: path).localFolder(under: nil), focus: focus) }
        let machine = pane.daemon, link = services.agentGit.link(for: machine), diffs = services.viewers.diffPages
        let onMachine = diffs.readsOnPaneMachine(link, selected: pane.selectedTab), folder = ViewerService.folder(of: pane)
        let onThisMac = machine.isLocal || services.machines.server(machine.machineID)?.reach.isThisMac == true
        // A chat this Mac runs in another machine's pane opens home: the pane's folders are the machine's.
        if onThisMac || !onMachine && diffs.gitLink(for: pane.selectedTab)?.isLocal == true {
            let local = PaneFolderOpening(path: path, paneFolder: onThisMac ? folder : nil).localFolder(under: services.fileExplorers.folder(of: pane))
            return try open(folder: local, focus: focus)
        }
        guard onMachine else { throw ActionFailure(message: WorkspaceVerbStrings.machineNotConnected) }
        let there = try PaneFolderOpening(path: path, paneFolder: pane.selectedTab.flatMap { services.agentTabs.terminalFolder(of: $0.id, on: machine) } ?? folder)
            .machineFolder(on: machine, name: services.machines.machineName(machine.machineID), relativePath: MiscHandlerStrings.pathNotAbsolute)
        services.viewers.fileTrees.openInPane(folder: there, in: pane, link: link, machine: machine, focus: focus)
    }

    /// Opens a new Files tab on `folder` of this Mac after the active window's focused tab;
    /// `focus` false for automation (no focus change).
    func open(folder: URL, focus: Bool) throws {
        guard let services, let window = services.windows.active else { throw ActionFailure(message: RefusalStrings.noWindowOpen) }
        pendingFolder = folder.standardizedFileURL
        guard services.pages.openNew(.filesPane, in: window, focus: focus) != nil else {
            pendingFolder = nil
            throw ActionFailure(message: RefusalStrings.noWindowOpen)
        }
    }

    /// Opens a new Files tab on `item`'s folder and opens `item` inside it. A folder opens on itself.
    func reveal(_ item: URL, focus: Bool) throws {
        let isFolder = FileOpenKind(url: item) == .folder
        pendingSelection = isFolder ? nil : item
        do {
            try open(folder: isFolder ? item : item.deletingLastPathComponent(), focus: focus)
        } catch {
            pendingSelection = nil
            throw error
        }
    }

    // MARK: InternalPageProvider

    func makeView(for key: String, in window: WindowController?) -> NSView {
        guard let services else { return NSView() }
        var tab = tabs[key] ?? Tab(folder: (pendingFolder ?? FileManager.default.homeDirectoryForCurrentUser).standardizedFileURL)
        pendingFolder = nil
        if let selection = pendingSelection {
            pendingSelection = nil
            switch FileOpenKind(url: selection) {
            case .markdown, .web, .preview, .editor:
                tab.initialFile = selection.lastPathComponent
            case .folder, .app, .other, .none:
                break
            }
        }
        services.viewers.recents.record(tab.folder, as: .folder)
        guard let page = services.viewers.fileTrees.makePage(
            folder: tab.folder, onMachine: false, machine: nil, link: nil,
            initialFile: tab.initialFile, key: key,
            onFolderChanged: { [weak self] next in self?.tabs[key]?.folder = next },
            onOpen: { [weak self] file in
                guard let self else { return FileTreeStrings.unavailable }
                return self.openFile(file, from: key)
            }
        ) else {
            tabs[key] = tab
            return NSView()
        }
        tab.page = page
        tabs[key] = tab
        return page
    }

    func tabClosed(_ key: String) {
        tabs.removeValue(forKey: key)?.page?.close()
    }

    private func openFile(_ file: URL, from key: String) -> String? {
        guard let services else { return FileTreeStrings.unavailable }
        return services.viewers.fileOpener.open(file, in: services.paneController(showingTab: key))
    }
}
