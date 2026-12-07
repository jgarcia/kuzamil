import KuzamilCore
import Testing

struct KeyTests {
    @Test func arrowsAndControlNAndPMoveTheSelection() {
        #expect(Launcher.Key(keyCode: 126, modifiers: []) == .up)
        #expect(Launcher.Key(keyCode: 125, modifiers: []) == .down)
        #expect(Launcher.Key(keyCode: 45, modifiers: [.control]) == .down) // ⌃N
        #expect(Launcher.Key(keyCode: 35, modifiers: [.control]) == .up) // ⌃P
    }

    @Test func commandDigitsAreNumberKeys() {
        #expect(Launcher.Key(keyCode: 18, modifiers: [.command]) == .number(1))
        #expect(Launcher.Key(keyCode: 23, modifiers: [.command]) == .number(5))
        #expect(Launcher.Key(keyCode: 22, modifiers: [.command]) == .number(6))
        #expect(Launcher.Key(keyCode: 25, modifiers: [.command]) == .number(9))
    }

    @Test func digitsWithoutCommandOrWithOtherModifiersAreJustTyping() {
        #expect(Launcher.Key(keyCode: 18, modifiers: []) == nil)
        #expect(Launcher.Key(keyCode: 18, modifiers: [.command, .shift]) == nil)
        #expect(Launcher.Key(keyCode: 29, modifiers: [.command]) == nil) // ⌘0
    }

    @Test func returnWithModifiersPicksTheSameModifierAsHolding() {
        #expect(Launcher.Key(keyCode: 36, modifiers: []) == .enter(nil))
        #expect(Launcher.Key(keyCode: 36, modifiers: [.option]) == .enter(.option))
        #expect(Launcher.Key(keyCode: 36, modifiers: [.shift, .command]) == .enter(.command))
        #expect(Modifier.held(in: [.shift, .command]) == .command)
        #expect(Modifier.held(in: [.control]) == .control)
        #expect(Modifier.held(in: []) == nil)
    }

    @Test func nAndPWithoutControlAreJustTyping() {
        #expect(Launcher.Key(keyCode: 45, modifiers: []) == nil)
        #expect(Launcher.Key(keyCode: 35, modifiers: [.command]) == nil)
    }

    @Test func tabAndDeleteAreScopeKeys() {
        #expect(Launcher.Key(keyCode: 48, modifiers: []) == .tab)
        #expect(Launcher.Key(keyCode: 51, modifiers: []) == .deleteBackward)
        #expect(Launcher.Key(keyCode: 51, modifiers: [.option]) == nil) // ⌥⌫ deletes a word in the field
    }
}
