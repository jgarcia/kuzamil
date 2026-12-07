// PROTOTYPE — throwaway. The Launcher's content with three result-list variants (kuzamil #11), and the HUD.
import AppKit
import SwiftUI

struct LauncherView: View {
    @ObservedObject var s: AppState
    var onQueryChange: () -> Void
    var onClickRow: (LResult) -> Void
    @FocusState private var focused: Bool

    static let layoutHeight: CGFloat = 780

    var body: some View {
        // Content is laid out at full size and revealed by the clip, pinned to the top (see #5).
        content
            .opacity(s.contentVisible ? 1 : 0)
            .frame(width: s.width + 2 * s.topR, height: s.height, alignment: .top)
            .background(NotchShape(topRadius: s.topR, bottomRadius: s.bottomR).fill(Color.black))
            .clipShape(NotchShape(topRadius: s.topR, bottomRadius: s.bottomR))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
            .onChange(of: s.focusToken) { focused = true }
            .onChange(of: s.query) { onQueryChange() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: s.topInset)
            field.frame(height: s.barHeight).padding(.horizontal, 20)
            if s.scopeHeaderHeight > 0 { scopeHeader }
            if s.actionPanel, let r = s.selected { actionPanel(r) } else { list }
            if s.footerHeight > 0, let r = s.selected { footer(r) }
            Spacer(minLength: 0)
        }
        .frame(width: s.expandedWidth, height: Self.layoutHeight, alignment: .topLeading)
    }

    // MARK: Field and Scope

    private var magnifier: some View {
        Image(systemName: "magnifyingglass").font(.system(size: 16)).foregroundStyle(.white.opacity(0.6))
    }

    private var field: some View {
        HStack(spacing: 8) {
            switch s.listVariant {
            case .a:
                magnifier
                ForEach(Array(s.stack.enumerated()), id: \.offset) { _, f in
                    HStack(spacing: 5) {
                        IconView(spec: f.kind.icon, size: 14)
                        Text(f.kind.title).lineLimit(1).truncationMode(.middle)
                    }
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                    .layoutPriority(-1)
                }
            case .b:
                if let k = s.scope { IconView(spec: k.icon, size: 20) } else { magnifier }
            case .c:
                if s.scope != nil {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                }
                if let k = s.scope { IconView(spec: k.icon, size: 20) } else { magnifier }
            }
            TextField(s.placeholder, text: $s.query)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .foregroundStyle(.white)
                .focused($focused)
                .frame(minWidth: 140)
            if s.listVariant == .c, let k = s.scope {
                Text(k.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color.white.opacity(0.14), in: Capsule())
                    .layoutPriority(-1)
            }
        }
    }

    private var scopeHeader: some View {
        HStack(spacing: 6) {
            Text(s.stack.map(\.kind.title).joined(separator: "  ›  "))
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(s.escMode == .dismiss ? "⌫ back" : "esc back").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4))
        }
        .padding(.horizontal, 20)
        .frame(height: s.scopeHeaderHeight)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 12) }
    }

    // MARK: List

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(s.list) { r in
                        row(r).id(r.id).contentShape(Rectangle()).onTapGesture { onClickRow(r) }
                    }
                }
            }
            .frame(height: CGFloat(min(s.list.count, Int(s.maxVisible))) * s.rowHeight)
            .onChange(of: s.selID) { if let id = s.selID { proxy.scrollTo(id) } }
        }
    }

    @ViewBuilder private func row(_ r: LResult) -> some View {
        let sel = r.id == s.selID
        Group {
            if r.info { infoRow(r) } else {
                switch s.listVariant {
                case .a: rowA(r, sel)
                case .b: rowB(r, sel)
                case .c: rowC(r, sel)
                }
            }
        }
        .frame(height: s.rowHeight)
        .background(sel ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 6)
    }

    @ViewBuilder private func number(_ r: LResult) -> some View {
        if s.numberKeys, let i = s.list.filter({ !$0.info }).firstIndex(where: { $0.id == r.id }), i < 9 {
            Text("⌘\(i + 1)").keycap().foregroundStyle(.white.opacity(0.5))
        }
    }

    private func rowA(_ r: LResult, _ sel: Bool) -> some View {
        HStack(spacing: 10) {
            IconView(spec: r.icon, size: min(22, s.rowHeight - 10))
            Text(r.title).foregroundStyle(.white).lineLimit(1)
            if !r.subtitle.isEmpty {
                Text(r.subtitle).foregroundStyle(.white.opacity(0.45)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let c = r.claude {
                HStack(spacing: 4) {
                    Circle().fill(c.color).frame(width: 7, height: 7)
                    Text("Claude \(c.rawValue)")
                }.font(.system(size: 11.5)).foregroundStyle(c.color)
            }
            Text(r.kind).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.4))
            number(r)
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12)
    }

    private func rowB(_ r: LResult, _ sel: Bool) -> some View {
        HStack(spacing: 12) {
            IconView(spec: r.icon, size: max(16, min(32, s.rowHeight - 16)))
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.system(size: 14, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                if !r.subtitle.isEmpty {
                    Text(r.subtitle).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let c = r.claude {
                HStack(spacing: 4) { Image(systemName: c.symbol); Text(c.rawValue) }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(c.color)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(c.color.opacity(0.15), in: Capsule())
            }
            if sel { heldActionHint(r) } else {
                Text(r.plugin.rawValue).font(.system(size: 11)).foregroundStyle(.white.opacity(0.3))
            }
            number(r)
        }
        .padding(.horizontal, 12)
    }

    /// Variant B: the selected row names the Action ↩ would perform with the modifier currently held.
    @ViewBuilder private func heldActionHint(_ r: LResult) -> some View {
        let m = s.heldMod
        if let a = r.action(m) {
            HStack(spacing: 6) {
                Text(a.title).foregroundStyle(.white.opacity(0.9))
                Text(m.keyLabel).keycap()
                if m == .none {
                    let others = r.actions.filter { $0.mod != .none }.map(\.mod.rawValue).joined()
                    if !others.isEmpty { Text(others).foregroundStyle(.white.opacity(0.35)) }
                }
            }.font(.system(size: 12))
        } else {
            Text("no \(m.rawValue) Action").font(.system(size: 12)).foregroundStyle(.white.opacity(0.35))
        }
    }

    private func rowC(_ r: LResult, _ sel: Bool) -> some View {
        HStack(spacing: 8) {
            IconView(spec: r.icon, size: min(18, s.rowHeight - 8))
                .overlay(alignment: .bottomTrailing) {
                    if let c = r.claude {
                        Circle().fill(c.color).frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.black, lineWidth: 1.5)).offset(x: 3, y: 3)
                    }
                }
            Text(r.title).font(.system(size: 13)).foregroundStyle(.white).lineLimit(1)
            if !r.subtitle.isEmpty {
                Text(r.subtitle).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.4)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if sel {
                HStack(spacing: 6) {
                    Text("\(r.primary?.title ?? "")").foregroundStyle(.white.opacity(0.6))
                    Text("↩").keycap()
                    if r.actions.count > 1 { Text("⌘K").keycap() }
                }.font(.system(size: 11.5))
            }
            number(r)
        }
        .padding(.horizontal, 12)
    }

    private func infoRow(_ r: LResult) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
            Text(r.title).italic().lineLimit(2)
            Spacer()
        }
        .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.5))
        .padding(.horizontal, 14)
    }

    // MARK: Variant A footer, variant C panel

    private func footer(_ r: LResult) -> some View {
        HStack(spacing: 10) {
            ForEach(r.actions, id: \.mod) { a in
                let held = s.heldMod == a.mod
                let resting = s.heldMod == .none && a.mod == .none
                HStack(spacing: 5) {
                    Text(a.title)
                    Text(a.mod.keyLabel).keycap()
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(held ? 1 : resting ? 0.8 : 0.4))
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(held && a.mod != .none ? Color.white.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 5))
            }
            Spacer()
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: s.footerHeight)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 12) }
    }

    private func actionPanel(_ r: LResult) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Actions · \(r.title)").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                Spacer()
                Text("esc closes").font(.system(size: 11)).foregroundStyle(.white.opacity(0.35))
            }
            .padding(.horizontal, 20)
            .frame(height: s.panelHeaderHeight)
            ForEach(Array(r.actions.enumerated()), id: \.offset) { i, a in
                HStack {
                    Text(a.title).foregroundStyle(.white)
                    Spacer()
                    Text(a.mod.keyLabel).keycap().foregroundStyle(.white.opacity(0.6))
                }
                .font(.system(size: 13))
                .padding(.horizontal, 14)
                .frame(height: s.panelRowHeight)
                .background(i == s.panelSel ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .padding(.horizontal, 6)
            }
        }
    }
}

extension Text {
    func keycap() -> some View {
        font(.system(size: 11, weight: .medium, design: .rounded))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: HUD

struct HUDView: View {
    @ObservedObject var s: AppState
    var cycleList: (Int) -> Void
    var cycleHotKey: (Int) -> Void
    var summon: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PROTOTYPE · Result list and keyboard model (kuzamil #11)").font(.caption.bold()).foregroundStyle(.secondary)
            HStack {
                Button("◀") { cycleList(-1) }
                Text("\(s.listVariant.key) · \(s.listVariant.name)").font(.callout.bold()).frame(maxWidth: .infinity)
                Button("▶") { cycleList(1) }
            }
            Text("↑↓ or ⌃N ⌃P move · ↩ primary · ⌘↩ ⌥↩ ⌃↩ secondary · Tab enters a Command's Scope · ⌫ on an empty query backs out · ⌘K Actions (C only)")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Row \(Int(s.rowHeight)) pt")
                Slider(value: $s.rowHeight, in: 28...64, step: 2).frame(width: 110)
                Text("Visible rows \(Int(s.maxVisible))")
                Slider(value: $s.maxVisible, in: 3...10, step: 1).frame(width: 100)
                Text("Cap \(Int(s.cap))")
                Slider(value: $s.cap, in: 5...50, step: 5).frame(width: 100)
            }
            HStack {
                Text("Selection when a late batch arrives")
                Picker("", selection: $s.stickiness) { ForEach(Stickiness.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).frame(width: 340)
                Spacer()
            }
            HStack {
                Text("Late batches (Rex, Spotlight) after \(Int(s.lateDelay)) ms")
                Slider(value: $s.lateDelay, in: 0...1500, step: 50).frame(width: 180)
                Spacer()
            }
            HStack {
                Text("Esc")
                Picker("", selection: $s.escMode) { ForEach(EscMode.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).frame(width: 520)
                Spacer()
            }
            HStack {
                Toggle("Wrap ↑↓", isOn: $s.wrap)
                Toggle("⌘1–9 picks", isOn: $s.numberKeys)
                Toggle("Rex Remote Control off", isOn: $s.rexRemoteOff)
                Spacer()
            }
            Divider()
            HStack {
                Text("Hotkey")
                Button("◀") { cycleHotKey(-1) }
                Text("\(hotKeyChoices[s.hotKeyIndex].label)  \(s.hotKeyStatus)").font(.callout.monospaced())
                Button("▶") { cycleHotKey(1) }
                Spacer()
                Toggle("¼× speed", isOn: $s.slowMo)
                Toggle("Dismiss on lost focus", isOn: $s.dismissOnResignKey)
            }
            Divider()
            VStack(alignment: .leading, spacing: 1) {
                ForEach(s.stateLines, id: \.self) { Text($0).lineLimit(1) }
            }.font(.system(size: 11, design: .monospaced))
            Divider()
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(s.logLines.enumerated()), id: \.offset) { Text($0.element).lineLimit(1) }
            }.font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack {
                Button("Summon in 3 s (to test over other apps)") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: summon)
                }
                Spacer()
                Button("Quit prototype") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 720, height: 560, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange, lineWidth: 2))
    }
}
