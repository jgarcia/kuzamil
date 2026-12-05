// PROTOTYPE — throwaway. The Launcher content (black shape growing from the Notch) and the HUD.
import AppKit
import Carbon
import SwiftUI

/// Notch silhouette: concave flares at the top corners, rounded bottom corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let tr = topRadius
        let br = max(0, min(bottomRadius, r.height / 2, (r.width - 2 * tr) / 2))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + tr, y: r.minY + tr), control: CGPoint(x: r.minX + tr, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + tr, y: r.maxY - br))
        p.addQuadCurve(to: CGPoint(x: r.minX + tr + br, y: r.maxY), control: CGPoint(x: r.minX + tr, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - tr - br, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - tr, y: r.maxY - br), control: CGPoint(x: r.maxX - tr, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY + tr))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - tr, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct LauncherView: View {
    @ObservedObject var s: AppState
    var onSubmit: () -> Void
    var onEscape: () -> Void
    var onQueryChange: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        // Content is taller than the visible shape; pin it to the top (a plain .frame centres it and
        // pushes the search field and the top flares above the screen edge). The fill takes the frame's exact size.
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
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                TextField("Search apps…", text: $s.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .foregroundStyle(.white)
                    .focused($focused)
                    .onSubmit(onSubmit)
                    .onExitCommand(perform: onEscape)
            }
            .frame(height: s.barHeight)
            .padding(.horizontal, 20)
            ForEach(Array(s.results.enumerated()), id: \.element) { i, name in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.15)).frame(width: 22, height: 22)
                    Text(name).foregroundStyle(.white)
                    Spacer()
                    if i == 0 { Text("↩").foregroundStyle(.white.opacity(0.5)) }
                }
                .padding(.horizontal, 14)
                .frame(height: s.rowHeight)
                .background(i == 0 ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 6)
            }
            Spacer(minLength: 0)
        }
        .frame(width: s.expandedWidth, height: s.expandedHeightForLayout, alignment: .topLeading)
    }
}

extension AppState {
    /// Content is laid out at full size and revealed by the clip, so it never reflows mid-animation.
    var expandedHeightForLayout: CGFloat { topInset + barHeight + 6 * rowHeight + 12 }
}

// MARK: HUD

struct HUDView: View {
    @ObservedObject var s: AppState
    var cycleVariant: (Int) -> Void
    var cycleHotKey: (Int) -> Void
    var cycleOrigin: (Int) -> Void
    var summon: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PROTOTYPE · Reveal from the Notch (kuzamil #5) and from a non-notched top-center Origin (kuzamil #8)").font(.caption.bold()).foregroundStyle(.secondary)
            HStack {
                Button("◀") { cycleVariant(-1) }
                Text("\(s.variant.key) · \(s.variant.name)").font(.callout.bold()).frame(maxWidth: .infinity)
                Button("▶") { cycleVariant(1) }
            }
            HStack {
                Button("◀") { cycleOrigin(-1) }
                Text("Origin \(s.originStyle.key) · \(s.originStyle.name)").font(.callout.bold()).frame(maxWidth: .infinity)
                Button("▶") { cycleOrigin(1) }
            }
            HStack {
                Text("Rest width \(Int(s.restWidth))")
                Slider(value: $s.restWidth, in: 150...300, step: 5).frame(width: 150)
                Text("Rest height \(Int(s.restHeight))")
                Slider(value: $s.restHeight, in: 0...40, step: 1).frame(width: 120)
                Spacer()
            }
            HStack {
                Picker("Click zone", selection: $s.clickZone) { ForEach(ClickZone.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).frame(width: 330)
                Spacer()
                Toggle("Band over menu bar", isOn: $s.bandWhenOpen)
                Toggle("Top flares", isOn: $s.flares)
            }
            Divider()
            HStack {
                Text("Hotkey")
                Button("◀") { cycleHotKey(-1) }
                Text("\(hotKeyChoices[s.hotKeyIndex].label)  \(s.hotKeyStatus)").font(.callout.monospaced())
                Button("▶") { cycleHotKey(1) }
                Spacer()
                Text("Notch")
                Picker("", selection: $s.notchMode) { ForEach(NotchMode.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).frame(width: 170)
            }
            HStack {
                Picker("Window", selection: $s.windowMode) { ForEach(WindowMode.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).frame(width: 290)
                Spacer()
                Toggle("¼× speed", isOn: $s.slowMo)
            }
            HStack {
                Toggle("Hide from recording", isOn: $s.hideFromRecording)
                Toggle("Outline hot zone", isOn: $s.showHotZone)
                Toggle("Dismiss on lost focus", isOn: $s.dismissOnResignKey)
            }
            Divider()
            VStack(alignment: .leading, spacing: 1) {
                ForEach(s.stateLines, id: \.self) { Text($0) }
            }.font(.system(size: 11, design: .monospaced))
            Divider()
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(s.logLines.enumerated()), id: \.offset) { Text($0.element).lineLimit(1) }
            }.font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            HStack {
                Button("Summon in 3 s (to test over other apps)") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: summon)
                }
                Spacer()
                Button("Quit prototype") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 680, height: 590, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange, lineWidth: 2))
    }
}
