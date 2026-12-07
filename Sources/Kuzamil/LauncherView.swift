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
                                ResultRow(
                                    item: item,
                                    pluginName: launcher.pluginName(of: item),
                                    isSelected: item.id == launcher.selection
                                )
                                .id(item.id)
                                .contentShape(Rectangle())
                                .onTapGesture { launcher.click(item.id) }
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
            if !isSelected, let pluginName {
                Text(pluginName)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.3))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: LauncherView.rowHeight)
        .background(isSelected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 6)
        .opacity(item.result.isInformational ? 0.7 : 1)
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
