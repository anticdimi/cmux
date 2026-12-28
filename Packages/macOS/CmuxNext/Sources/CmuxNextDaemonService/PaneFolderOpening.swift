public import CmuxNextDaemon
public import Foundation

/// The folder Open Files and Open Find as Pane open from a pane: the one the run's `path` names, else the pane's.
/// A folder of another machine (an SSH or Cloud workspace) is never read as a path on this Mac:
/// ``machineFolder(on:name:relativePath:)`` gives it or refuses.
public struct PaneFolderOpening {
    private let path: String?
    private let paneFolder: String?

    /// `path` is the run's own (a blank one names nothing); `paneFolder` is the pane's, on the pane's machine.
    public init(path: String?, paneFolder: String? = nil) {
        let path = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.path = path?.isEmpty == false ? path : nil
        self.paneFolder = paneFolder
    }

    /// The folder on this Mac: `path` (`~` expanded, a relative one under `terminalFolder`, else home), else
    /// `terminalFolder`, else the pane's, else home.
    public func localFolder(under terminalFolder: URL?) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let path else { return terminalFolder ?? paneFolder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? home }
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL }
        return (terminalFolder ?? home).appendingPathComponent(expanded, isDirectory: true).standardizedFileURL
    }

    /// The folder on `machine`: `path`, else the pane's. Throws why `machine` (`name`) cannot show it: it is
    /// offline, serves no files, no folder is known, or `path` is not absolute (`relativePath`).
    public func machineFolder(on machine: DaemonService, name: String?, relativePath: (String) -> String) throws(ActionFailure) -> URL {
        guard machine.store.isConnected else { throw ActionFailure(message: WorkspaceVerbStrings.machineNotConnected) }
        guard machine.supports(FileSystemReadRequest.requiredCapability ?? "") else {
            throw ActionFailure(message: RemoteFilePageFiles.remoteNoFiles(name ?? machine.machineID))
        }
        guard let folder = path ?? paneFolder else { throw ActionFailure(message: RefusalStrings.noWorkingDirectory) }
        guard folder.hasPrefix("/") else { throw ActionFailure(message: relativePath(folder)) }
        return URL(fileURLWithPath: folder, isDirectory: true)
    }
}
