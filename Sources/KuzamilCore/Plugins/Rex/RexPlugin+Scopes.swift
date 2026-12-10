import Foundation

// MARK: The tabs and panes Scopes

extension RexPlugin {
    /// A session's ⌘↩: a Scope listing its tabs.
    static let tabsOfSession = Command(
        id: "tabs", name: "Tabs", icon: .symbol(name: "rectangle.stack"), placeholder: "Search tabs…",
        parameters: [sessionParameter], appearsAtRoot: false, kind: .entersScope
    )
    /// A tab's ⌘↩: a Scope listing its panes.
    static let panesOfTab = Command(
        id: "panes", name: "Panes", icon: .symbol(name: "rectangle.split.2x1"), placeholder: "Search panes…",
        parameters: [sessionParameter, tabParameter], appearsAtRoot: false, kind: .entersScope
    )

    /// ↩ on a pane: selects the pane's session and focuses the pane.
    static let focusPane = Action(id: "focus-pane", label: "Focus Pane")

    /// ⌘↩ on a session.
    func showTabs(of result: Result) -> Outcome {
        .enterScope(ScopeTarget(
            pluginID: id, commandID: Self.tabsOfSession.id, parameters: [Self.sessionParameter: result.id],
            parameterText: result.title
        ))
    }

    /// ⌘↩ on a tab.
    func showPanes(of result: Result) async -> Outcome {
        guard let target = await state.jumpTarget(of: result.id), let tab = target.tab else { return .stayOpen }
        return .enterScope(ScopeTarget(
            pluginID: id, commandID: Self.panesOfTab.id,
            parameters: [Self.sessionParameter: target.session, Self.tabParameter: tab], parameterText: result.title
        ))
    }

    /// The session's tabs, after the Remote Control note if picking one can't work.
    func tabsResults(_ parameters: [String: String], snapshot: RexSnapshot) async -> [Result] {
        guard let session = snapshot.sessions.first(where: { $0.id == parameters[Self.sessionParameter] }) else { return [] }
        return await remoteControlNote() + session.tabs.map { Self.tabResult($0, in: session) }
    }

    /// The tab's panes, asking Rex for each one's title and cwd, after the Remote Control note if
    /// picking one can't work.
    func panesResults(_ parameters: [String: String], snapshot: RexSnapshot) async -> [Result] {
        guard let session = snapshot.sessions.first(where: { $0.id == parameters[Self.sessionParameter] }),
              let tab = session.tabs.first(where: { $0.id == parameters[Self.tabParameter] })
        else { return [] }
        let rex: any RexRunner = session.host.map { OnHost(runner: runner, host: $0) } ?? runner
        guard let panes = try? await RexSnapshot.loadPanes(of: tab, session: session.id, using: rex) else {
            return [Self.notFoundResult]
        }
        await state.setPanes(panes.map(\.id), of: session.id)
        return await remoteControlNote() + zip(tab.panes, panes).map { ref, pane in
            Self.paneResult(pane, label: ref.label, host: session.host)
        }
    }

    private static func paneResult(_ pane: RexSnapshot.Pane, label: String, host: String?) -> Result {
        let cwd = pane.cwd.map { abbreviatingHome($0, home: pane.home) }
        return Result(
            id: pane.id,
            title: pane.title ?? label,
            subtitle: cwd.map { naming(host, $0) } ?? host,
            icon: .symbol(name: "rectangle.split.2x1"),
            actions: .available(primary: focusPane)
        )
    }
}
