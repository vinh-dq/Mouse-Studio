import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import MouseStudio

/// Desktops that behave as macOS was seen to: a held window comes along with an arrow press, never with a flick.
private final class FakeDesktops: DesktopSystem, @unchecked Sendable {
    var ids = [[1, 2, 3, 4]]
    var visible = [3]
    var fullScreen: Set<Int> = []
    var windows: [CGWindowID: [Int]] = [7: [3]]
    var held: CGWindowID?
    var log: [String] = []
    var canHold = true
    var arrowShortcutsOn = true
    var flickWorks = true
    var assignWorks = true
    var arrowsWork = true
    /// Changes of desktop (by either way) that macOS drops, counted from the first.
    var dropped: Set<Int> = []
    private var changes = 0

    func layout() -> [[SpaceColumnInfo]] {
        var number = 0
        return ids.enumerated().map { display, list in
            list.map { id in
                if !fullScreen.contains(id) { number += 1 }
                return SpaceColumnInfo(key: SpaceKey(display: display + 1, id: id), number: fullScreen.contains(id) ? nil : number, isVisible: visible[display] == id)
            }
        }
    }
    func spaces(of windowID: CGWindowID) -> [Int] { windows[windowID] ?? [] }
    func hold(_ windowID: CGWindowID) { held = windowID; log.append("hold") }
    func release(_ windowID: CGWindowID) { held = nil; log.append("release") }
    /// The display the pointer is on, which the shortcuts act on.
    var pointer = 0
    var carryWorks = true
    var assignIsLate = false
    private var late: Int?
    private func step(_ right: Bool) {
        if !covered.contains(pointer) { seenMoving = true }
        guard let index = ids[pointer].firstIndex(of: visible[pointer]) else { return }
        visible[pointer] = ids[pointer][min(ids[pointer].count - 1, max(0, index + (right ? 1 : -1)))]
    }
    func pressArrow(right: Bool) {
        log.append(right ? "arrow>" : "arrow<")
        changes += 1
        guard arrowsWork, !dropped.contains(changes) else { return }
        step(right)
        if let held { windows[held] = [visible[pointer]] }
    }
    func flick(right: Bool) -> Bool {
        guard flickWorks else { return false }
        log.append(right ? "flick>" : "flick<")
        changes += 1
        if !dropped.contains(changes) { step(right) }
        return true
    }
    func assign(pid: pid_t, space: Int) -> Bool {
        log.append("assign \(space)")
        if assignWorks, space != 0 {
            if assignIsLate { late = space } else { windows[7] = [space] }
        }
        // The late one lands as the assignment is ended.
        if space == 0, let late { windows[7] = [late] }
        return true
    }
    func point(toDisplay index: Int) -> () -> Void {
        log.append("point \(index)")
        let before = pointer
        pointer = index
        return { [self] in pointer = before; log.append("point back") }
    }
    func stay(onDisplay index: Int) { pointer = index }
    /// Only a window on screen can be set down on another display.
    func carry(_ item: WindowItem, toDisplay index: Int) -> Bool {
        log.append("carry \(index)")
        guard carryWorks, let on = windows[7]?.first, visible.contains(on) else { return false }
        windows[7] = [visible[index]]
        return true
    }
    /// What is done between covering and uncovering is not seen.
    var covered: Set<Int> = []
    var seenMoving = false
    func cover(display index: Int) { covered.insert(index) }
    func uncover() { covered = [] }
    func pause(_ seconds: TimeInterval) {}
}

private func item(space: SpaceKey? = SpaceKey(display: 1, id: 3), minimized: Bool = false) -> WindowItem {
    WindowItem(id: "w", pid: 42, windowID: 7, appName: "Notes", bundleID: "com.apple.Notes", title: "Plan",
               isMinimized: minimized, isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil, spaceKey: space)
}

private func key(_ id: Int, display: Int = 1) -> SpaceKey { SpaceKey(display: display, id: id) }

private func failure(_ desktops: FakeDesktops, to target: SpaceKey, onlyWindow: Bool = false) -> WindowMoveFailure? {
    do throws(WindowMoveFailure) {
        try WindowMover(system: desktops).move(item(), to: target, onlyWindow: onlyWindow)
        return nil
    } catch {
        return error
    }
}

@Suite("Moving a window to another desktop")
struct WindowMoverTests {
    @Test func holdsTheWindowOneStepAtATimeThenComesBack() {
        let desktops = FakeDesktops()
        #expect(failure(desktops, to: key(1)) == nil)
        #expect(desktops.windows[7] == [1])
        #expect(desktops.visible == [3])
        #expect(desktops.log == ["point 0", "hold", "arrow<", "arrow<", "release", "flick>", "flick>", "point back"])
    }

    @Test func aWindowOnAnotherDesktopIsFetchedFromThere() {
        let desktops = FakeDesktops()
        desktops.windows[7] = [1]
        #expect(failure(desktops, to: key(4)) == nil)
        #expect(desktops.windows[7] == [4])
        #expect(desktops.visible == [3])
        #expect(desktops.log.prefix(4) == ["point 0", "flick<", "flick<", "hold"])
    }

    @Test func arrowsAreUsedWhenSwipesCannotBe() {
        let desktops = FakeDesktops()
        desktops.flickWorks = false
        #expect(failure(desktops, to: key(2)) == nil)
        #expect(desktops.visible == [3])
        #expect(desktops.log.contains("arrow>"))
    }

    @Test func theOnlyWindowOfAnAppIsAssignedWithoutShowingAnything() {
        let desktops = FakeDesktops()
        #expect(failure(desktops, to: key(1), onlyWindow: true) == nil)
        #expect(desktops.log == ["assign 1", "assign 0"])
        #expect(desktops.visible == [3])
    }

    @Test func anAssignmentThatDoesNothingIsEndedAndTheWindowHeldInstead() {
        let desktops = FakeDesktops()
        desktops.assignWorks = false
        #expect(failure(desktops, to: key(2), onlyWindow: true) == nil)
        #expect(desktops.log.prefix(2) == ["assign 2", "assign 0"])
        #expect(desktops.log.contains("hold"))
        #expect(desktops.windows[7] == [2])
    }

    @Test func onePressThatMacOSDropsWhileHoldingIsMadeAgain() {
        let desktops = FakeDesktops()
        desktops.dropped = [2]
        #expect(failure(desktops, to: key(1)) == nil)
        #expect(desktops.windows[7] == [1])
    }

    @Test func aMoveThatStopsHalfWayTakesTheWindowBack() {
        // The first press carries it one desktop on; the next two are dropped.
        let desktops = FakeDesktops()
        desktops.dropped = [2, 3]
        #expect(failure(desktops, to: key(1)) == .didNotMove)
        #expect(desktops.windows[7] == [3])
        #expect(desktops.visible == [3])
        #expect(desktops.held == nil)
    }

    @Test func aShortcutThatDoesNothingStillLetsGoOfTheWindow() {
        let desktops = FakeDesktops()
        desktops.arrowsWork = false
        #expect(failure(desktops, to: key(2)) == .didNotMove)
        #expect(desktops.held == nil)
        #expect(desktops.log.filter { $0 == "release" }.count == 1)
        #expect(desktops.visible == [3])
    }

    @Test func aChangeOfDesktopThatMacOSDropsIsAskedAgainUntilYouAreBack() {
        // Changes 1 and 2 carry the window; 3 is the first step back, and it and the arrow tried after it are dropped.
        let desktops = FakeDesktops()
        desktops.dropped = [3, 4]
        #expect(failure(desktops, to: key(1)) == nil)
        #expect(desktops.windows[7] == [1])
        #expect(desktops.visible == [3])
    }

    @Test func aDesktopThatSlippedAfterwardsIsTurnedBackAndOthersAreLeft() {
        let desktops = FakeDesktops()
        let mover = WindowMover(system: desktops)
        let before = mover.showing()
        mover.bringBack(before)
        #expect(desktops.log.isEmpty)
        desktops.visible = [2]
        mover.bringBack(before)
        #expect(desktops.visible == [3])
    }

    @Test func nothingIsTouchedWhenTheMoveCannotBeMade() {
        let off = FakeDesktops()
        off.arrowShortcutsOn = false
        #expect(failure(off, to: key(1)) == .shortcutsOff)
        #expect(off.log.isEmpty)

        let full = FakeDesktops()
        full.fullScreen = [4]
        #expect(failure(full, to: key(4)) == .fullScreen)
        #expect(full.log.isEmpty)

        let everywhere = FakeDesktops()
        everywhere.windows[7] = [1, 2]
        #expect(failure(everywhere, to: key(1)) == .onAllDesktops)

        let gone = FakeDesktops()
        gone.windows = [:]
        #expect(failure(gone, to: key(1)) == .minimizedOrHidden)

        let old = FakeDesktops()
        old.canHold = false
        #expect(failure(old, to: key(1)) == .unsupported)
        #expect(old.log.isEmpty)
    }

    @Test func droppingOnTheDesktopItIsOnDoesNothing() {
        let desktops = FakeDesktops()
        #expect(failure(desktops, to: key(3)) == nil)
        #expect(desktops.log.isEmpty)
    }

    private func twoDisplays() -> FakeDesktops {
        let desktops = FakeDesktops()
        desktops.ids = [[1, 2, 3], [8, 9]]
        desktops.visible = [3, 8]
        return desktops
    }

    @Test func theDesktopAnotherDisplayShowsNeedsOnlyTheWindowSetDownThere() {
        let desktops = twoDisplays()
        #expect(failure(desktops, to: key(8, display: 2)) == nil)
        #expect(desktops.windows[7] == [8])
        #expect(desktops.log == ["carry 1"])
    }

    @Test func aHiddenDesktopOfAnotherDisplayIsTurnedToBeforeTheWindowCrosses() {
        let desktops = twoDisplays()
        #expect(failure(desktops, to: key(9, display: 2)) == nil)
        #expect(desktops.windows[7] == [9])
        #expect(desktops.visible == [3, 8])
        #expect(desktops.pointer == 0)
        #expect(!desktops.log.contains("hold"))
        #expect(desktops.log == ["point 1", "flick>", "carry 1", "point 1", "flick<", "point back", "point back"])
    }

    @Test func bothDisplaysAreTurnedWhenNeitherShowsWhatIsNeeded() {
        let desktops = twoDisplays()
        desktops.windows[7] = [1]
        #expect(failure(desktops, to: key(9, display: 2)) == nil)
        #expect(desktops.windows[7] == [9])
        #expect(desktops.visible == [3, 8])
        #expect(desktops.log.prefix(6) == ["point 0", "flick<", "flick<", "point 1", "flick>", "carry 1"])
    }

    @Test func aWindowComesBackFromTheOtherDisplayToAHiddenDesktop() {
        let desktops = twoDisplays()
        desktops.windows[7] = [8]
        #expect(failure(desktops, to: key(1)) == nil)
        #expect(desktops.windows[7] == [1])
        #expect(desktops.visible == [3, 8])
    }

    @Test func aWindowThatWillNotCrossStaysWhereItWasAndSoDoYou() {
        let desktops = twoDisplays()
        desktops.windows[7] = [1]
        desktops.carryWorks = false
        #expect(failure(desktops, to: key(9, display: 2)) == .didNotMove)
        #expect(desktops.windows[7] == [1])
        #expect(desktops.visible == [3, 8])
    }

    @Test func aFullScreenAppOnTheOtherDisplayIsTurnedAwayFrom() {
        let desktops = twoDisplays()
        desktops.fullScreen = [8]
        #expect(failure(desktops, to: key(9, display: 2)) == nil)
        #expect(desktops.windows[7] == [9])
        #expect(desktops.visible == [3, 8])
    }

    @Test func anAssignmentThatLandsLateIsNotDoneAgainByHolding() {
        let desktops = FakeDesktops()
        desktops.assignIsLate = true
        #expect(failure(desktops, to: key(1), onlyWindow: true) == nil)
        #expect(desktops.log == ["assign 1", "assign 0"])
    }

    @Test func anAppIsMovedWholeOnlyWhenNoOtherWindowWouldBeDraggedAlong() {
        let here = key(3), there = key(1)
        func can(_ bundleID: String?, listed: [WindowItem] = [item()], shown: [(CGWindowID, SpaceKey?)] = [(CGWindowID(7), key(3))], bound: [String] = []) -> Bool {
            MacDesktopSystem.canMoveApp(7, pid: 42, bundleID: bundleID, to: there, listed: listed, shown: shown, bound: bound)
        }
        func other(on space: SpaceKey?, minimized: Bool = false) -> WindowItem {
            WindowItem(id: "other", pid: 42, windowID: 9, appName: "Notes", bundleID: "com.apple.Notes", title: "Other",
                       isMinimized: minimized, isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil, spaceKey: space)
        }
        #expect(can("com.apple.Notes"))
        #expect(!can(nil))
        #expect(!can("com.apple.finder"))
        #expect(!can("com.apple.Notes", bound: ["com.apple.notes"]))
        #expect(!can("com.apple.Notes", shown: [(CGWindowID(7), here), (CGWindowID(8), here)]))
        #expect(!can("com.apple.Notes", listed: [item(), other(on: here)]))
        #expect(!can("com.apple.Notes", listed: [item(), other(on: nil, minimized: true)]))
        // The others are where the window is going: taking them "along" changes nothing for them.
        #expect(can("com.apple.Notes", listed: [item(), other(on: there)], shown: [(CGWindowID(7), here), (CGWindowID(9), there)]))
    }

    @Test func theDesktopsOnlyChangeUnderCover() {
        for target in [key(1), key(4)] {
            let desktops = FakeDesktops()
            #expect(failure(desktops, to: target) == nil)
            #expect(!desktops.seenMoving && desktops.covered.isEmpty)
        }
        let two = twoDisplays()
        two.windows[7] = [1]
        #expect(failure(two, to: key(9, display: 2)) == nil)
        #expect(!two.seenMoving && two.covered.isEmpty)
        let stuck = FakeDesktops()
        stuck.arrowsWork = false
        #expect(failure(stuck, to: key(2)) == .didNotMove)
        #expect(stuck.covered.isEmpty)
    }

    @Test func theOnlyWindowOfAnAppCrossesDisplaysWithNothingMovingOnScreen() {
        let desktops = twoDisplays()
        #expect(failure(desktops, to: key(9, display: 2), onlyWindow: true) == nil)
        #expect(desktops.log == ["assign 9", "assign 0"])
    }

    @Test func aWindowThatWillNotCrossIsNotChasedAndYouAreBroughtBack() {
        let desktops = twoDisplays()
        desktops.windows[7] = [1]
        desktops.carryWorks = false
        #expect(failure(desktops, to: key(9, display: 2)) == .didNotMove)
        #expect(!desktops.log.contains("hold"))
        #expect(desktops.visible == [3, 8])
    }

    @Test func nothingCrossesWhenTheRestOfTheWayCannotBeMade() {
        let desktops = twoDisplays()
        desktops.arrowShortcutsOn = false
        #expect(failure(desktops, to: key(9, display: 2)) == .shortcutsOff)
        #expect(desktops.log.isEmpty)
    }

    @Test func aWindowKeepsItsRelativePlaceOnAnotherDisplay() {
        let source = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let target = CGRect(x: 1000, y: 0, width: 2000, height: 1000)
        let right = MacDesktopSystem.translate(CGRect(x: 500, y: 0, width: 500, height: 400), from: source, to: target)
        #expect(right == CGRect(x: 2500, y: 0, width: 500, height: 400))
        let tooBig = MacDesktopSystem.translate(CGRect(x: 0, y: 0, width: 1000, height: 800), from: source, to: CGRect(x: 0, y: 0, width: 600, height: 500))
        #expect(tooBig == CGRect(x: 0, y: 0, width: 600, height: 500))
    }
}

private let layout = [[
    SpaceColumnInfo(key: key(1), number: 1, isVisible: false),
    SpaceColumnInfo(key: key(3), number: 2, isVisible: true),
    SpaceColumnInfo(key: key(4), number: nil, isVisible: false),
]]

@MainActor
private func model(_ items: [WindowItem]) -> FinderModel {
    let model = FinderModel()
    model.spaceLayout = { layout }
    model.canMoveWindows = true
    model.begin(items: items, releaseKey: "⌥", showsPictures: false)
    return model
}

@MainActor
private func count(_ model: FinderModel, _ id: Int) -> Int {
    model.overview.allColumns.first { $0.key?.id == id }?.count ?? 0
}

@Suite("Dragging a card between desktops")
@MainActor
struct CardDragTests {
    @Test func theCardIsShownWhereItIsGoingAtOnceAndGoesBackOnFailure() {
        let model = model([item()])
        model.beginMove(item(), to: key(1))
        #expect(count(model, 1) == 1 && count(model, 3) == 0)
        // A list read while the window is still on its way doesn't pull the card back.
        model.replace(items: [item()])
        #expect(count(model, 1) == 1)
        model.endMove(.didNotMove)
        #expect(count(model, 1) == 0 && count(model, 3) == 1)
        #expect(model.notice == WindowMoveFailure.didNotMove.message)
        #expect(model.moving == nil)
    }

    @Test func theDraggedCardStandsFirstAndTheOthersKeepTheirPlaces() {
        func window(_ n: Int, _ app: String, _ space: SpaceKey) -> WindowItem {
            WindowItem(id: "w\(n)", pid: pid_t(n), windowID: CGWindowID(n), appName: app, bundleID: app, title: app,
                       isMinimized: false, isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil, spaceKey: space)
        }
        let a = window(1, "A", key(1)), b = window(2, "B", key(1)), c = window(3, "C", key(3)), d = window(4, "D", key(3))
        let model = model([c, d, a, b])
        func column(_ id: Int) -> [String] {
            model.overview.allColumns.first { $0.key?.id == id }?.groups.flatMap(\.items).map(\.id) ?? []
        }
        model.beginMove(d, to: key(1))
        #expect(column(1) == ["w4", "w1", "w2"])
        #expect(model.justMoved == "w4")
        #expect(model.selected?.id == "w4")
        model.endMove(nil)
        // A list read afterwards, in another order, moves nothing; a new window goes to the end.
        var moved = d
        moved.spaceKey = key(1)
        model.replace(items: [b, window(5, "E", key(3)), a, moved, c])
        #expect(column(1) == ["w4", "w1", "w2"])
        #expect(column(3) == ["w3", "w5"])
        #expect(model.windowItems.first?.id == "w3")
        // The next opening still has it first, without the mark; once used it goes by the usual order.
        model.clear()
        model.begin(items: [c, a, b, moved], releaseKey: nil, showsPictures: false)
        #expect(column(1) == ["w4", "w1", "w2"])
        #expect(model.justMoved == nil)
        // Still holding the keyboard on a desktop that isn't showing: not used, so it stays first.
        model.clear()
        model.windowRecency.current = 4
        model.begin(items: [c, a, b, moved], releaseKey: nil, showsPictures: false)
        #expect(column(1) == ["w4", "w1", "w2"])
        // In front on a desktop that is showing: the usual order again.
        model.clear()
        model.spaceLayout = { [[SpaceColumnInfo(key: key(1), number: 1, isVisible: true), SpaceColumnInfo(key: key(3), number: 2, isVisible: false)]] }
        model.begin(items: [c, a, b, moved], releaseKey: nil, showsPictures: false)
        #expect(column(1) == ["w1", "w2", "w4"])
    }

    @Test func aMoveThatFailsLeavesNoMark() {
        let model = model([item()])
        model.beginMove(item(), to: key(1))
        model.endMove(.didNotMove)
        #expect(model.justMoved == nil)
    }

    @Test func aSecondDragDuringAMoveSaysWhyNothingHappens() {
        let model = model([item()])
        model.beginMove(item(), to: key(1))
        model.dragChanged(item(), to: CGPoint(x: 50, y: 50))
        #expect(!model.drag.isActive)
        #expect(model.notice != nil)
    }

    @Test func aMoveThatWorkedStays() {
        let model = model([item()])
        model.beginMove(item(), to: key(1))
        model.endMove(nil)
        #expect(count(model, 1) == 1)
        #expect(model.notice == nil)
    }

    @Test func lettingGoOverADesktopAsksForTheMove() throws {
        let model = model([item()])
        var asked: [SpaceKey] = []
        var started = 0
        model.onMove = { asked.append($1) }
        model.onDragStart = { started += 1 }
        for (index, column) in model.overview.allColumns.enumerated() {
            model.drag.setFrame(CGRect(x: index * 100, y: 0, width: 100, height: 300), of: column.id)
        }
        model.drag.width = 300
        model.dragChanged(item(), to: CGPoint(x: 150, y: 50))
        model.dragChanged(item(), to: CGPoint(x: 50, y: 50))
        model.dragEnded()
        #expect(asked == [key(1)])
        #expect(started == 1)
        #expect(!model.drag.isActive)
    }

    @Test func escPutsTheCardBackAndTheRestOfThatDragIsIgnored() {
        let model = model([item()])
        var asked = 0
        model.onMove = { _, _ in asked += 1 }
        model.drag.setFrame(CGRect(x: 0, y: 0, width: 100, height: 300), of: model.overview.allColumns[0].id)
        model.dragChanged(item(), to: CGPoint(x: 50, y: 50))
        model.drag.cancel()
        model.dragChanged(item(), to: CGPoint(x: 60, y: 50))
        #expect(!model.drag.isActive)
        model.dragEnded()
        #expect(asked == 0)
        // The next drag is heard again.
        model.dragChanged(item(), to: CGPoint(x: 50, y: 50))
        #expect(model.drag.isActive)
    }

    @Test func theEscThatArrivesAfterTheDropDoesNotCloseTheList() {
        let drag = CardDrag()
        drag.begin(item(), at: .zero)
        drag.escapeHeld()
        #expect(!drag.isActive)
        drag.released()
        #expect(drag.takeEscape())
        // The next Esc is an ordinary one.
        #expect(!drag.takeEscape())
        // Nor is one swallowed that comes much later, when the waiting press never arrived.
        drag.begin(item(), at: .zero)
        drag.escapeHeld()
        drag.released(now: Date(timeIntervalSinceNow: -2))
        #expect(!drag.takeEscape())
    }

    @Test func aMinimizedWindowIsNotPickedUp() {
        let minimized = item(space: nil, minimized: true)
        let model = model([minimized])
        model.dragChanged(minimized, to: CGPoint(x: 50, y: 50))
        #expect(!model.drag.isActive)
        #expect(model.notice == WindowMoveFailure.minimizedOrHidden.message)
    }

    @Test func fullScreenColumnsRefuseAndTheOwnColumnDoesNothing() throws {
        let model = model([item()])
        let columns = model.overview.allColumns
        let own = try #require(columns.first { $0.key == key(3) })
        let full = try #require(columns.first { $0.key == key(4) })
        #expect(DropRule.verdict(for: item(), on: own, in: columns) == .nothing)
        #expect(DropRule.verdict(for: item(), on: full, in: columns) == .refuse(.fullScreen))
    }

    @Test func theLeftmostDesktopIsReadFromWhereTheColumnsAre() {
        let drag = CardDrag()
        for (index, id) in ["a", "b", "c", "d"].enumerated() {
            drag.setFrame(CGRect(x: CGFloat(index - 1) * 500 + 12, y: 0, width: 500, height: 300), of: id)
        }
        #expect(drag.leadingIndex(of: ["a", "b", "c", "d"]) == 1)
        #expect(drag.leadingIndex(of: ["x"]) == nil)
    }

    @Test func lettingGoOutsideTheDesktopsChangesNothing() {
        let drag = CardDrag()
        drag.width = 300
        drag.height = 400
        drag.setFrame(CGRect(x: 0, y: 0, width: 100, height: 300), of: "a")
        drag.begin(item(), at: CGPoint(x: 50, y: 350))
        #expect(drag.target == "a")   // under a short column is still that column
        drag.move(to: CGPoint(x: 50, y: 450))
        #expect(drag.target == nil)
        #expect(drag.end() == nil)
    }

    @Test func aCancelledDragIsHeldUntilTheButtonIsUp() {
        let drag = CardDrag()
        drag.begin(item(), at: .zero)
        drag.cancel()
        #expect(!drag.isActive && drag.isHeld)
        drag.released()
        #expect(!drag.isHeld)
    }

    @Test func aMoveStillUnderWaySurvivesClosingAndReopeningTheList() {
        let model = model([item()])
        model.beginMove(item(), to: key(1))
        model.clear()
        model.begin(items: [item()], releaseKey: nil, showsPictures: false)
        #expect(model.moving != nil)
        #expect(count(model, 1) == 1)
        model.endMove(.didNotMove)
        #expect(model.moving == nil)
        #expect(count(model, 3) == 1)
    }

    @Test func thePointerAtAnEdgeAsksForTheNextDesktops() {
        let drag = CardDrag()
        drag.width = 900
        drag.begin(item(), at: CGPoint(x: 450, y: 50))
        #expect(drag.edge == 0)
        drag.move(to: CGPoint(x: 880, y: 50))
        #expect(drag.edge == 1)
        drag.move(to: CGPoint(x: 10, y: 50))
        #expect(drag.edge == -1)
    }
}

@Suite("Actions on a window card")
@MainActor
struct CardActionTests {
    private func window(_ n: Int, pid: pid_t, minimized: Bool = false) -> WindowItem {
        WindowItem(id: "w\(n)", pid: pid, windowID: CGWindowID(n), appName: "App\(pid)", bundleID: nil, title: "T\(n)",
                   isMinimized: minimized, isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil, spaceKey: key(1))
    }

    private func opened(_ items: [WindowItem]) -> (FinderModel, () -> [CardAction]) {
        let model = model(items)
        let done = Box()
        model.onCardAction = { action, _ in done.actions.append(action) }
        model.openActions(for: items[0], at: .zero)
        return (model, { done.actions })
    }
    private final class Box { var actions: [CardAction] = [] }

    @Test func oneWindowIsActedOnAtTheFirstClick() {
        let (model, done) = opened([window(1, pid: 1), window(2, pid: 2)])
        model.choose(.close)
        #expect(done() == [.close])
        #expect(model.actionPanel == nil)
    }

    @Test func takingOtherWindowsWithItAsksTwice() {
        let (model, done) = opened([window(1, pid: 1), window(2, pid: 1)])
        model.choose(.quit)
        #expect(done().isEmpty && model.actionPanel?.armed == .quit)
        model.choose(.quit)
        #expect(done() == [.quit])
    }

    @Test func whatDoesNotApplyIsNotDone() {
        let (model, done) = opened([window(1, pid: 1, minimized: true)])
        model.choose(.minimize)
        model.choose(.closeOthers)
        #expect(done().isEmpty && model.actionPanel != nil)
        #expect(model.actionPanel?.focus == .go)   // nothing lit: ↩ goes to the window
        model.moveActionFocus(dx: 1, dy: 0)   // past "Minimize" to "Hide"
        #expect(model.actionPanel?.focus == .hide)
        model.moveActionFocus(dx: 1, dy: 0)
        model.moveActionFocus(dx: 1, dy: 0)   // past "Others", there being none
        #expect(model.actionPanel?.focus == .quit)
    }

    @Test func thePanelGoesWithItsWindowAndWithTheList() {
        let (model, _) = opened([window(1, pid: 1), window(2, pid: 2)])
        model.replace(items: [window(2, pid: 2)])
        #expect(model.actionPanel == nil)
        model.openActions(for: window(2, pid: 2), at: .zero)
        model.clear()
        #expect(model.actionPanel == nil)
    }

    @Test func theBarSitsBesideItsCardNeverOnIt() {
        let bounds = CGSize(width: 1500, height: 500)
        let card = CGRect(x: 600, y: 100, width: 220, height: 160)
        #expect(CardActionPanelState.position(for: card, in: bounds) == CGPoint(x: 710, y: 283))
        // No room below: above.
        #expect(CardActionPanelState.position(for: card.offsetBy(dx: 0, dy: 220), in: bounds) == CGPoint(x: 710, y: 297))
        #expect(CardActionPanelState.position(for: CGRect(x: 1480, y: 0, width: 20, height: 20), in: bounds).x == 1274)
    }

    @Test func leavingAButtonLeavesNothingLit() {
        let (model, done) = opened([window(1, pid: 1), window(2, pid: 2)])
        model.pointAtAction(.close)
        model.leaveAction(.close)
        #expect(model.actionPanel?.focus == .go && done().isEmpty)
    }
}

@Suite("The desktop map and the card preview")
@MainActor
struct DesktopMapTests {
    @Test("A second display's desktops stand a divider further on")
    func tileOffsets() {
        let tile = DesktopMap.tile.width + DesktopMap.gap
        let offsets = DesktopMap.offsets(startsDisplay: [false, false, true])
        #expect(offsets == [0, tile, 2 * tile + DesktopMap.divider + DesktopMap.gap])
    }

    @Test("The preview is centred on its card and kept inside the view")
    func previewOrigin() {
        let size = CGSize(width: 300, height: 250), bounds = CGSize(width: 1000, height: 600)
        #expect(CardPreviewLayer.origin(for: CGRect(x: 400, y: 200, width: 200, height: 120), size: size, in: bounds) == CGPoint(x: 350, y: 186))
        #expect(CardPreviewLayer.origin(for: CGRect(x: 0, y: 0, width: 100, height: 80), size: size, in: bounds) == CGPoint(x: 6, y: 6))
        #expect(CardPreviewLayer.origin(for: CGRect(x: 900, y: 550, width: 100, height: 80), size: size, in: bounds) == CGPoint(x: 694, y: 344))
    }
}

@Suite("When the larger picture shows")
@MainActor
struct CardPreviewTests {
    private func window(_ n: Int) -> WindowItem {
        WindowItem(id: "w\(n)", pid: pid_t(n), windowID: CGWindowID(n), appName: "App", bundleID: nil, title: "T\(n)",
                   isMinimized: false, isOnOtherSpace: false, isAppHidden: false, element: nil, size: nil, icon: nil)
    }

    private func opened() -> FinderModel {
        let model = FinderModel()
        model.begin(items: [window(1), window(2), window(3)], releaseKey: nil, showsPictures: false)
        return model
    }

    @Test("Only pointing brings it; the arrow keys and leaving take it away")
    func followsThePointerOnly() {
        let model = opened()
        #expect(model.previewID == nil)
        model.move(1)
        model.moveSide(1)
        model.moveRow(1)
        #expect(model.previewID == nil && model.selected != nil)
        #expect(!model.selectedByPointer)
    }

    @Test("A pointer resting where the bar opens lights no button")
    func restingPointer() {
        let model = opened()
        model.openActions(for: window(1), at: .zero)
        model.pointerMovedOverActions(.close, at: NSEvent.mouseLocation)
        #expect(model.actionPanel?.focus == .go)
        model.pointerMovedOverActions(.close, at: CGPoint(x: NSEvent.mouseLocation.x + 40, y: NSEvent.mouseLocation.y))
        #expect(model.actionPanel?.focus == .close)
    }

    @Test("A card that is already large has none")
    func largeCards() {
        #expect(CardPreviewLayer.isWorthShowing(over: CGRect(x: 0, y: 0, width: 225, height: 160)))
        #expect(!CardPreviewLayer.isWorthShowing(over: CGRect(x: 0, y: 0, width: 440, height: 290)))
    }
}
