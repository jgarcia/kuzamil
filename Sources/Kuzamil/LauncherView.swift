import AppKit
import KuzamilCore
import SwiftUI

/// Renders the Launcher engine: a search field and the Results under it. Drawn inside the
/// Reveal's black shape, below its band.
struct LauncherView: View {
    static let width: CGFloat = Origin.openWidth
    static let fieldHeight: CGFloat = 52
    static let rowHeight: CGFloat = 52
    static let breadcrumbHeight: CGFloat = 22
    static let maxVisibleRows = 7

    /// What the content's height depends on.
    struct Layout: Equatable {
        var rows = 0
        /// Inside a Scope, a breadcrumb line sits under the field.
        var hasBreadcrumb = false
    }

    /// The content's height below the band; the Reveal adds the band above it.
    static func height(_ layout: Layout) -> CGFloat {
        fieldHeight + (layout.hasBreadcrumb ? breadcrumbHeight : 0)
            + CGFloat(min(layout.rows, maxVisibleRows)) * rowHeight + (layout.rows > 0 ? 8 : 0)
    }

    let launcher: Launcher
    let focus: FocusRequest
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ResultIcon(icon: launcher.fieldIcon)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                TextField(launcher.placeholder, text: Binding(get: { launcher.query }, set: { launcher.setQuery($0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($fieldFocused)
            }
            .padding(.horizontal, 16)
            .frame(height: Self.fieldHeight)

            if !launcher.breadcrumb.isEmpty {
                Breadcrumb(titles: launcher.breadcrumb)
            }

            if !launcher.results.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(launcher.results) { item in
                                let isSelected = item.id == launcher.selection
                                ResultRow(
                                    item: item,
                                    pluginName: launcher.pluginName(of: item),
                                    isSelected: isSelected,
                                    actionHint: isSelected ? launcher.actionHint : nil,
                                    keycap: launcher.keycaps[item.id]
                                )
                                .id(item.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    let held = LauncherWindowController.modifiers(NSEvent.modifierFlags)
                                    launcher.click(item.id, modifier: Modifier.held(in: held))
                                }
                            }
                        }
                    }
                    // No anchor: scroll only as far as needed to keep the selection in view.
                    .onChange(of: launcher.selection) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .frame(width: Self.width, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onChange(of: focus.token, initial: true) { fieldFocused = true }
    }
}

/// The Scope stack under the field ("Files › Run in Rex"), with how to back out.
private struct Breadcrumb: View {
    let titles: [String]

    var body: some View {
        HStack(spacing: 6) {
            Text(titles.joined(separator: " › "))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 8)
            Text("esc back")
                .foregroundStyle(.white.opacity(0.3))
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.white.opacity(0.55))
        .padding(.horizontal, 18)
        .frame(height: LauncherView.breadcrumbHeight, alignment: .top)
    }
}

private struct ResultRow: View {
    let item: LauncherResult
    let pluginName: String?
    let isSelected: Bool
    let actionHint: ActionHint?
    /// The ⌘-number shown while ⌘ is held, if this row has one.
    let keycap: Int?

    var body: some View {
        HStack(spacing: 12) {
            ResultIcon(icon: item.result.icon)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.result.title)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                if let subtitle = item.result.subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let badge = item.result.badge {
                BadgeLabel(badge: badge)
            }
            if let actionHint {
                ActionHintView(hint: actionHint)
            } else if !isSelected, let pluginName {
                Text(pluginName)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.3))
                    .lineLimit(1)
            }
            if let keycap {
                Text("⌘\(keycap)").keycap().foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: LauncherView.rowHeight)
        .background(isSelected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 6)
        .opacity(item.result.isInformational ? 0.7 : 1)
    }
}

/// What ↩ would do on the selected row: "Go to tab ↩" plus faint glyphs for the modifiers with
/// Actions, the held modifier's Action ("Reveal in Finder ⌘↩"), or "no ⌥ Action".
private struct ActionHintView: View {
    let hint: ActionHint

    var body: some View {
        Group {
            switch hint {
            case let .action(label, key, modifiersWithActions):
                HStack(spacing: 6) {
                    Text(label).foregroundStyle(.white.opacity(0.9))
                    Text(key).keycap()
                    if !modifiersWithActions.isEmpty {
                        Text(modifiersWithActions.map(\.symbol).joined()).foregroundStyle(.white.opacity(0.35))
                    }
                }
            case let .noAction(modifier):
                Text("no \(modifier.symbol) Action").foregroundStyle(.white.opacity(0.35))
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
    }
}

extension Text {
    func keycap() -> some View {
        font(.system(size: 11, weight: .medium, design: .rounded))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// A small coloured label, such as Claude's state on a Rex tab.
private struct BadgeLabel: View {
    let badge: StateBadge

    var body: some View {
        Text(badge.label)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.18), in: Capsule())
    }

    private var color: Color {
        switch badge.tone {
        case .working: .orange
        case .blocked: .yellow
        case .done: .green
        case .neutral: .secondary
        }
    }
}

private struct ResultIcon: View {
    let icon: Icon?

    var body: some View {
        switch icon {
        case let .fileIcon(path):
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
        case let .image(path):
            if let image = NSImage(contentsOfFile: path) { Image(nsImage: image).resizable() } else { Color.clear }
        case let .symbol(name):
            Image(systemName: name).resizable().scaledToFit().padding(4)
        case nil:
            Color.clear
        }
    }
}
