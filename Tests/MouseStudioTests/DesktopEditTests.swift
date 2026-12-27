import Testing
@testable import MouseStudio

@Suite("Desktops added and removed in the list")
struct DesktopEditTests {
    /// `full` are apps that fill the screen; the first desktop is the one showing.
    private func row(_ ids: [Int], full: Set<Int> = [], display: Int = 1, showing: Int? = nil) -> [SpaceColumnInfo] {
        var number = 0
        return ids.map { id in
            if !full.contains(id) { number += 1 }
            return SpaceColumnInfo(key: SpaceKey(display: display, id: id), number: full.contains(id) ? nil : number, isVisible: id == (showing ?? ids[0]))
        }
    }
    private func key(_ id: Int, _ display: Int = 1) -> SpaceKey { SpaceKey(display: display, id: id) }

    @Test("A new desktop shows at once, and keeps its place in the views once it is there")
    func adding() {
        let edit = DesktopEdit(id: -1, kind: .add(display: 0, known: [10, 11]))
        let before = DesktopEdit.apply([edit], to: [row([10, 11])])
        #expect(before.layout[0].map(\.key.id) == [10, 11, -1] && before.layout[0].map(\.number) == [1, 2, 3])
        #expect(before.real.isEmpty)
        let after = DesktopEdit.apply([edit], to: [row([10, 11, 12])])
        #expect(after.layout[0].map(\.key.id) == [10, 11, 12] && after.layout[0].last?.alias == -1)
        #expect(after.real == [-1: key(12)])
    }

    @Test("Two added quickly are told apart")
    func addingTwo() {
        let edits = [-1, -2].map { DesktopEdit(id: $0, kind: .add(display: 0, known: [10])) }
        let half = DesktopEdit.apply(edits, to: [row([10, 11])])
        #expect(half.layout[0].map { $0.alias ?? $0.key.id } == [10, -1, -2])
        let both = DesktopEdit.apply(edits, to: [row([10, 11, 12])])
        #expect(both.layout[0].map { $0.alias ?? $0.key.id } == [10, -1, -2] && both.real == [-1: key(11), -2: key(12)])
    }

    @Test("A removed one is gone at once, the others are numbered anew, and you stand on its neighbour")
    func removing() {
        let edit = DesktopEdit(id: -1, kind: .remove(key(11), target: key(10)))
        let shown = DesktopEdit.apply([edit], to: [row([10, 11, 12], showing: 11), row([20, 21], display: 2)]).layout
        #expect(shown[0].map(\.key.id) == [10, 12] && shown[0].map(\.number) == [1, 2] && shown[0][0].isVisible)
        #expect(shown[1].map(\.number) == [1, 2])
        // The same once macOS has done it.
        #expect(DesktopEdit.apply([edit], to: [row([10, 12])]).layout[0].map(\.key.id) == [10, 12])
    }

    @Test("One added and removed again, before and after it is there")
    func addedThenRemoved() {
        let edits = [DesktopEdit(id: -1, kind: .add(display: 0, known: [10])), DesktopEdit(id: -2, kind: .remove(key(-1), target: key(10)))]
        #expect(DesktopEdit.apply(edits, to: [row([10])]).layout[0].map(\.key.id) == [10])
        #expect(DesktopEdit.apply(edits, to: [row([10, 11])]).layout[0].map(\.key.id) == [10])
        // Removed once it was there, and gone: it must not come back as one still to be added.
        let later = [edits[0], DesktopEdit(id: -2, kind: .remove(key(11), target: key(10)))]
        #expect(DesktopEdit.apply(later, to: [row([10, 11])], made: [-1: key(11)]).layout[0].map(\.key.id) == [10])
        #expect(DesktopEdit.apply(later, to: [row([10])], made: [-1: key(11)]).layout[0].map(\.key.id) == [10])
        // The next one added is not taken for it.
        let again = later + [DesktopEdit(id: -3, kind: .add(display: 0, known: [10]))]
        let result = DesktopEdit.apply(again, to: [row([10, 13])], made: [-1: key(11)])
        #expect(result.layout[0].map { $0.alias ?? $0.key.id } == [10, -3] && result.real[-3] == key(13))
    }

    @Test("The windows go to the left, from the first to the right, never to a full-screen app")
    func neighbours() {
        let desktops = row([10, 11, 90, 12], full: [90])
        #expect(DesktopEdit.neighbour(of: 12, in: desktops)?.key.id == 11)
        #expect(DesktopEdit.neighbour(of: 11, in: desktops)?.key.id == 10)
        #expect(DesktopEdit.neighbour(of: 10, in: desktops)?.key.id == 11)
        #expect(DesktopEdit.neighbour(of: 10, in: row([10, 90], full: [90])) == nil)
    }
}
