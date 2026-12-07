import KuzamilCore
import Testing

struct KeyTests {
    @Test func arrowsAndControlNAndPMoveTheSelection() {
        #expect(Launcher.Key(keyCode: 126, modifiers: []) == .up)
        #expect(Launcher.Key(keyCode: 125, modifiers: []) == .down)
        #expect(Launcher.Key(keyCode: 45, modifiers: [.control]) == .down) // ⌃N
        #expect(Launcher.Key(keyCode: 35, modifiers: [.control]) == .up) // ⌃P
    }

    @Test func nAndPWithoutControlAreJustTyping() {
        #expect(Launcher.Key(keyCode: 45, modifiers: []) == nil)
        #expect(Launcher.Key(keyCode: 35, modifiers: [.command]) == nil)
    }
}
