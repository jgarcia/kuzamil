import AppKit
import KuzamilCore
import SwiftUI

/// Renders the Launcher engine: a search field and the Results under it.
struct LauncherView: View {
    static let width: CGFloat = 560
    static let fieldHeight: CGFloat = 52
    static let rowHeight: CGFloat = 52
    static let maxVisibleRows = 7

    static func height(rows: Int) -> CGFloat {
        fieldHeight + CGFloat(min(rows, maxVisibleRows)) * rowHeight + (rows > 0 ? 8 : 0)
    }

    let launcher: Launcher
    let focus: FocusRequest
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search", text: Binding(get: { launcher.query }, set: { launcher.setQuery($0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($fieldFocused)
            }
            .padding(.horizontal, 16)
            .frame(height: Self.fieldHeight)

            if !launcher.results.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(launcher.results) { item in
                                ResultRow(item: item, isSelected: item.id == launcher.selection)
                                    .id(item.id)
                            }
                        }
                    }
                    .onChange(of: launcher.selection) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .frame(width: Self.width, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onChange(of: focus.token, initial: true) { fieldFocused = true }
    }
}

private struct ResultRow: View {
    let item: LauncherResult
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            ResultIcon(icon: item.result.icon)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.result.title)
                    .font(.system(size: 14))
                    .lineLimit(1)
                if let subtitle = item.result.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            if let badge = item.result.badge {
                BadgeLabel(badge: badge)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: LauncherView.rowHeight)
        .background(isSelected ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 6)
        .opacity(item.result.isInformational ? 0.7 : 1)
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
