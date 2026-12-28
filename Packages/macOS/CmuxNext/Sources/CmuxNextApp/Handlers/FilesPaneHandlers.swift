import CmuxNextActions

/// Files pane actions (u2360): `files.open` opens a new Files tab on the focused pane's folder.
/// Open Files as Pane (classic's right sidebar Files tool as a pane) does too, or on the CLI's
/// `--target` or `--path`. From a pane of another machine both open that machine's folder. A user
/// run selects the tab, automation opens it without moving focus.
enum FilesPaneHandlers {
    static func bind(into registry: ActionRegistry, context: AppActionContext) {
        let services = context.services
        services.pages.register(services.viewers.filesPanes)
        registry.bind("files.open", run: { invocation in
            try services.viewers.filesPanes.open(from: services.windows.active?.focusedPane, focus: invocation.allowsViewChange)
        })
        registry.bind("palette.openFilesPane", run: { invocation in
            guard let pane = context.openAsPaneSource(invocation) else { return }
            try services.viewers.filesPanes.open(from: pane, path: invocation["path"]?.stringValue, focus: invocation.allowsViewChange)
        })
    }
}
