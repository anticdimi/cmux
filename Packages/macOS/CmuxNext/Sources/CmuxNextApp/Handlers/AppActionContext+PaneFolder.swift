import CmuxNextActions

extension AppActionContext {
    /// The pane Open Files as Pane and Open Find as Pane take their folder from, for the palette, the CLI
    /// (`cmux pane open-files-as [--target P] [--path DIR]`) and MCP alike: the one the run names, else the
    /// active window's focused one. The inner nil means no pane. The outer nil means the run named a pane
    /// no window shows: it was refused.
    func openAsPaneSource(_ invocation: ActionInvocation) -> PaneController?? {
        guard namesPane(invocation) else { return .some(services.windows.active?.focusedPane) }
        guard let pane = paneController(invocation) else { return nil }
        return .some(pane)
    }
}
