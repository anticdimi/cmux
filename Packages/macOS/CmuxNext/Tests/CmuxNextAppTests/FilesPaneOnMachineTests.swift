import AppKit
import CmuxNextActions
@testable import CmuxNextAgentPane
import CmuxNextDaemonService
import CmuxNextLayout
import CmuxNextRemote
import Foundation
import Testing
@testable import CmuxNextApp
@testable import CmuxNextDaemon

/// Open Files and Open Files as Pane from a pane of another machine (an SSH or Cloud workspace):
/// the tree is that machine's, on the pane's folder there, never the same path on this Mac.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct FilesPaneOnMachineTests {
    private static let folder = "/home/cmux/project"
    private static let served = ["page-tabs-v1", "page-tab-route-v1", "fs-v1"]

    /// ``CloudFileRoutingTests/fixture(localPane:)`` with its terminal in `cwd`, on a daemon that serves
    /// `capabilities` and is connected unless `connected` is false.
    private static func fixture(capabilities: [String] = Self.served, cwd: String? = Self.folder,
                                connected: Bool = true) throws -> CloudFileRoutingTests.Fixture {
        let fixture = try CloudFileRoutingTests.fixture()
        FilesPaneHandlers.bind(into: fixture.services.registry, context: AppActionContext(services: fixture.services))
        let store = fixture.pane.daemon.store
        let identity = DaemonIdentity(capabilities: capabilities, generation: "files-pane-on-machine")
        store.noteHandshake(identity)
        if connected { store.connectionState = .connected(identity) }
        let pane = PaneSnapshot(id: 1, tabs: [TabSnapshot(surface: 1, title: "Cloud terminal", cwd: cwd)])
        let screen = ScreenSnapshot(id: 1, layout: .leaf(1), panes: [pane])
        store.apply(snapshot: DaemonTree(workspaces: [WorkspaceSnapshot(id: 1, key: "cloud-files", name: "Cloud", screens: [screen])]))
        return fixture
    }

    /// Runs `action` as the CLI does and waits for its work: why it refused, the pages the
    /// machine's daemon was asked to hold, and the panes it was asked to hold them in.
    private static func run(_ action: String, path: String? = nil, pane: PaneController? = nil,
                            in fixture: CloudFileRoutingTests.Fixture) async -> (refusal: String?, pages: [String], panes: [UInt64]) {
        let services = fixture.services, machine = fixture.pane.daemon
        var pages: [String] = [], panes: [UInt64] = []
        services.pages.createStoreTab = { pane, daemon, page, route, _, _ in
            #expect(daemon === machine)
            #expect(page != InternalPageID.files.rawValue || route == nil, "a machine's folder must never restore as this Mac's")
            pages.append(page)
            panes.append(pane.rawValue)
            return (PageTabCreated(key: "files-tab", surface: 80), nil)
        }
        var invocation = ActionInvocation(origin: .cli)
        if let path { invocation.arguments["path"] = .string(path) }
        if let pane { invocation.arguments["pane"] = .target(ActionTargetRef(kind: .pane, id: pane.paneKey)) }
        var refusal: String?
        let work = services.registry.capturingWork {
            refusal = services.registry.reportingRefusal {
                _ = services.registry.perform(ActionID(rawValue: action), invocation: invocation)
            }
        }
        for task in work { #expect(await task.value == nil) }
        return (refusal, pages, panes)
    }

    /// The open machine trees' folder names; fails when a tree of this Mac opened.
    private static func machineTrees(_ services: AppServices) -> [String] {
        #expect(services.pages.keys(of: .filesPane).isEmpty, "a tree of this Mac opened from another machine's pane")
        let trees = services.viewers.fileTrees
        return services.pages.keys(of: .files).map { key in
            // A tree of this Mac keeps its folder as its route; a machine's has none.
            #expect(trees.route(for: key) == nil, "the tree reads this Mac")
            return trees.title(for: key)
        }
    }

    @Test(arguments: ["palette.openFilesPane", "files.open"])
    func aMachinesPaneOpensItsOwnFolder(_ action: String) async throws {
        let fixture = try Self.fixture()
        defer { fixture.close() }
        let run = await Self.run(action, in: fixture)
        #expect(run.refusal == nil)
        #expect(run.pages == [InternalPageID.files.rawValue])
        #expect(Self.machineTrees(fixture.services) == ["project"])
    }

    /// A named folder is the machine's too, as Open Diff Viewer's and Open Markdown File's are.
    @Test func aNamedFolderIsTheMachines() async throws {
        let fixture = try Self.fixture()
        defer { fixture.close() }
        let run = await Self.run("palette.openFilesPane", path: "/home/cmux/other", in: fixture)
        #expect(run.refusal == nil)
        #expect(Self.machineTrees(fixture.services) == ["other"])
        // This Mac cannot tell what a relative path or `~` is there.
        let relative = await Self.run("palette.openFilesPane", path: "~/other", in: fixture)
        #expect(relative.refusal == MiscHandlerStrings.pathNotAbsolute("~/other"))
        #expect(Self.machineTrees(fixture.services) == ["other"])
    }

    @Test(arguments: ["palette.openFilesPane", "files.open"])
    func aMachineThatIsOfflineIsRefused(_ action: String) async throws {
        try await Self.expectRefusal(WorkspaceVerbStrings.machineNotConnected, of: action, in: Self.fixture(connected: false))
    }

    @Test(arguments: ["palette.openFilesPane", "files.open"])
    func aMachineThatServesNoFilesIsRefused(_ action: String) async throws {
        try await Self.expectRefusal(RemoteFilePageFiles.remoteNoFiles("Move VM"), of: action,
                                     in: Self.fixture(capabilities: ["page-tabs-v1", "page-tab-route-v1"]))
    }

    @Test(arguments: ["palette.openFilesPane", "files.open"])
    func aPaneThatNamesNoFolderIsRefused(_ action: String) async throws {
        try await Self.expectRefusal(RefusalStrings.noWorkingDirectory, of: action, in: Self.fixture(cwd: nil))
    }

    private actor NoHost: AgentPaneHostProviding {
        func handshake(sessionId: String?) async throws -> AgentPaneHandshake { throw AgentPaneHostError.daemonStopped }
    }

    /// A pane that holds only a chat of the machine opens the chat's folder there, as the chat header's Files does.
    @Test(arguments: ["palette.openFilesPane", "files.open"])
    func aMachinesChatOpensItsOwnFolder(_ action: String) async throws {
        let fixture = try Self.fixture()
        defer { fixture.close() }
        let services = fixture.services, machine = fixture.pane.daemon
        services.agentTabs.localHost = "install:this-mac"
        var chat = TabSnapshot(surface: 1, tabResourceID: "machine-chat", kind: .conversation, title: "Chat there")
        chat.conversation = ConversationTabRef(agentSession: AgentSessionRef(host: "install:move-vm", session: "started"))
        let screen = ScreenSnapshot(id: 1, layout: .leaf(1), panes: [PaneSnapshot(id: 1, tabs: [chat])])
        machine.store.apply(snapshot: DaemonTree(workspaces: [WorkspaceSnapshot(id: 1, key: "cloud-files", name: "Cloud", screens: [screen])]))
        fixture.pane.apply(fixture.pane.snapshot())
        let tab = try #require(fixture.pane.selectedTab)
        let view = try #require(AgentPaneView(model: AgentPaneModel(host: NoHost(), sessionId: "started"), source: .bundled(URL(filePath: "/dev/null"))))
        view.model.handshakeCwd = "/home/cmux/chat"
        let key = services.agentTabs.tabKey(tab.id, machine: machine.machineID)
        services.agentTabs.views[key] = view
        defer { services.agentTabs.views[key] = nil }
        let run = await Self.run(action, in: fixture)
        #expect(run.refusal == nil)
        #expect(run.pages == [InternalPageID.files.rawValue])
        #expect(Self.machineTrees(services) == ["chat"])
    }

    /// A chat this Mac runs, open in a machine's pane, shows this Mac's files: not the pane's terminal folder,
    /// which is a path on the machine.
    @Test(arguments: ["palette.openFilesPane", "files.open"])
    func aChatThisMacRunsKeepsThisMacsFiles(_ action: String) async throws {
        let fixture = try Self.fixture()
        defer { fixture.close() }
        let services = fixture.services
        services.agentTabs.localHost = "install:this-mac"
        var chat = TabSnapshot(surface: 1, tabResourceID: "local-chat", kind: .conversation, title: "Local chat")
        chat.conversation = ConversationTabRef(agentSession: AgentSessionRef(host: "install:this-mac"))
        let terminal = TabSnapshot(surface: 2, title: "Cloud terminal", cwd: Self.folder)
        let screen = ScreenSnapshot(id: 1, layout: .leaf(1), panes: [PaneSnapshot(id: 1, tabs: [chat, terminal])])
        fixture.pane.daemon.store.apply(snapshot: DaemonTree(workspaces: [WorkspaceSnapshot(id: 1, key: "cloud-files", name: "Cloud", screens: [screen])]))
        fixture.pane.apply(fixture.pane.snapshot())
        try #require(services.viewers.diffPages.gitLink(for: fixture.pane.selectedTab)?.isLocal == true)
        try #require(fixture.pane.selectedTab?.agentSession != nil, "the chat is the selected tab")
        let run = await Self.run(action, in: fixture)
        #expect(run.refusal == nil)
        #expect(Self.thisMacsTrees(services) == [FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path])
    }

    /// A Chief server placed on this Mac is a machine of its own, but its folders are this Mac's.
    @Test(arguments: ["palette.openFilesPane", "files.open"])
    func aServerOnThisMacOpensThisMacsFolder(_ action: String) async throws {
        let reaches = try [ServerReach.localChief(homeID: "abcd1234", socket: "/private/tmp/cn-files-pane.sock", name: "Chief"),
                           ServerReach(hostID: "host_filespane1", installID: "inst_filespane2", name: "Mini", route: .unix("/private/tmp/cn-files-pane-2.sock"))]
        for reach in reaches {
            let fixture = try Self.window([Self.pane(1, "/opt/project")]) { try Self.server(reach, services: $0, root: $1) }
            defer { fixture.close() }
            let run = await Self.run(action, in: fixture)
            #expect(run.refusal == nil)
            #expect(Self.thisMacsTrees(fixture.services) == ["/opt/project"])
        }
    }

    /// Another Mac of the account is reached at a socket on this Mac too; its folders are not this Mac's.
    @Test(arguments: ["palette.openFilesPane", "files.open"])
    func anotherMacReachedAtALocalSocketIsAnotherMachine(_ action: String) async throws {
        let reach = try ServerReach.signedInMachine(daemonID: "studio", socket: "/private/tmp/cn-files-pane-3.sock", name: "Studio")
        let fixture = try Self.window([Self.pane(1, "/opt/project")]) { try Self.server(reach, services: $0, root: $1) }
        await Self.expectRefusal(RemoteFilePageFiles.remoteNoFiles("Studio"), of: action, in: fixture)
    }

    /// `cmux pane open-files-as --target P` on a machine's pane opens P's folder there, not the focused pane's.
    @Test func aNamedMachinesPaneOpensItsOwnFolder() async throws {
        let fixture = try Self.window([Self.pane(1, Self.folder), Self.pane(2, "/home/cmux/other")], capabilities: Self.served) { services, root in
            let machine = try CloudFileRoutingTests.remoteMachine(services, root: root)
            services.machines.add(machine)
            return machine.daemon
        }
        defer { fixture.close() }
        let run = await Self.run("palette.openFilesPane", pane: try Self.secondPane(fixture), in: fixture)
        #expect(run.refusal == nil)
        #expect(run.pages == [InternalPageID.files.rawValue])
        #expect(run.panes == [2])
        #expect(Self.machineTrees(fixture.services) == ["other"])
    }

    /// A named pane of this Mac whose selected tab has no folder opens its own terminal's, not the focused pane's.
    @Test func aNamedPaneOfThisMacOpensItsOwnFolder() async throws {
        let fixture = try Self.window([Self.pane(1, "/opt/first"), Self.pane(2, nil, "/opt/second")]) { services, _ in services.daemon }
        defer { fixture.close() }
        let run = await Self.run("palette.openFilesPane", pane: try Self.secondPane(fixture), in: fixture)
        #expect(run.refusal == nil)
        #expect(Self.thisMacsTrees(fixture.services) == ["/opt/second"])
    }

    /// Pane `id` with one terminal in each of `folders`, the first selected.
    private static func pane(_ id: UInt64, _ folders: String?...) -> PaneSnapshot {
        PaneSnapshot(id: PaneID(rawValue: id), tabs: folders.enumerated().map { index, folder in
            TabSnapshot(surface: SurfaceID(rawValue: id * 10 + UInt64(index)), title: "Terminal", cwd: folder)
        })
    }

    /// A window on a workspace of the daemon `machine` adds, `panes` side by side and the first one focused.
    private static func window(_ panes: [PaneSnapshot], capabilities: [String] = ["page-tabs-v1", "page-tab-route-v1"],
                               machine: (AppServices, URL) throws -> DaemonService) throws -> CloudFileRoutingTests.Fixture {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appending(path: "files-pane-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let services = AppServices(environment: AppEnvironment.current([:]))
        services.windows.ordersWindowsIn = false
        let context = AppActionContext(services: services)
        FilePageHandlers.bind(into: services.registry, context: context)
        FilesPaneHandlers.bind(into: services.registry, context: context)
        let store = try machine(services, root).store
        let identity = DaemonIdentity(capabilities: capabilities, generation: "files-pane-window")
        store.noteHandshake(identity)
        store.connectionState = .connected(identity)
        let layout = panes.dropFirst().reduce(LayoutNode.leaf(panes[0].id)) {
            .split(id: nil, resourceID: nil, direction: .right, ratio: 0.5, a: $0, b: .leaf($1.id))
        }
        let screen = ScreenSnapshot(id: 1, layout: layout, panes: panes)
        store.apply(snapshot: DaemonTree(workspaces: [WorkspaceSnapshot(id: 1, key: "files-pane", name: "Files", screens: [screen])]))
        services.windows.registry.provisional["files-pane-window"] = ["files-pane"]
        let controller = services.windows.makeController(for: WindowRegistry.Window(id: "files-pane-window"))
        services.windows.select("files-pane", in: controller.state)
        controller.showWorkspace(requested: controller.state.workspaceID)
        let focused = try #require(controller.focusedPane)
        try #require(focused.pane.handle == panes[0].id)
        return CloudFileRoutingTests.Fixture(services: services, controller: controller, pane: focused, root: root)
    }

    /// The daemon of a paired server the app reaches by `reach`; nothing connects.
    private static func server(_ reach: ServerReach, services: AppServices, root: URL) throws -> DaemonService {
        let session = ServerMachineSession(reach: reach, binary: nil, paths: SSHPaths(root: root), environment: { [:] },
                                           localIdentity: { nil }, mainWork: services.mainWork)
        services.machines.add(session)
        return session.daemon
    }

    private static func secondPane(_ fixture: CloudFileRoutingTests.Fixture) throws -> PaneController {
        try #require(fixture.controller.content?.panes.values.first { $0.pane.handle == PaneID(rawValue: 2) })
    }

    /// The folders of the open trees of this Mac; fails when a machine's tree opened.
    private static func thisMacsTrees(_ services: AppServices) -> [String?] {
        #expect(services.pages.keys(of: .files).isEmpty, "a machine's tree opened")
        return services.pages.keys(of: .filesPane).map { services.viewers.filesPanes.route(for: $0) }
    }

    private static func expectRefusal(_ reason: String, of action: String, in fixture: CloudFileRoutingTests.Fixture) async {
        defer { fixture.close() }
        let run = await Self.run(action, in: fixture)
        #expect(run.refusal == reason)
        #expect(run.pages.isEmpty)
        #expect(Self.machineTrees(fixture.services).isEmpty)
    }
}
