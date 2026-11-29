import AppKit
import Foundation
import Testing
@testable import MouseStudio

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var hosts: [String] = []
    func add(_ host: String) { lock.withLock { hosts.append(host) } }
    var all: [String] { lock.withLock { hosts } }
}

private func png() -> Data {
    let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
        NSColor.red.setFill()
        rect.fill()
        return true
    }
    return NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
}

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("favicons-\(UUID().uuidString)", isDirectory: true)
}

/// Waits for something that happens in the background, up to two seconds.
@MainActor
private func wait(until condition: () -> Bool) async {
    for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@Suite("Website logos")
@MainActor
struct FaviconStoreTests {
    @Test func onlyRealSiteNamesAreAsked() {
        #expect(FaviconStore.canFetch(host: "docs.google.com"))
        #expect(FaviconStore.canFetch(host: "GitHub.com"))
        for host in ["localhost", "settings", "192.168.0.2", "nas.local", "printer.lan", "[::1]", ""] {
            #expect(!FaviconStore.canFetch(host: host), "\(host) should not be asked")
        }
    }

    @Test func aLogoIsAskedOnceAndThenKeptOnDisk() async {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let calls = Calls()
        let data = png()
        let first = FaviconStore(directory: folder) { host in calls.add(host); return .found(data) }
        var got: [String] = []
        first.load(["github.com", "github.com", "localhost"]) { host, _ in got.append(host) }
        await wait { !got.isEmpty }
        #expect(got == ["github.com"])
        #expect(calls.all == ["github.com"])

        // A new run of the app finds it in the folder: nothing is asked.
        let second = FaviconStore(directory: folder) { host in calls.add(host); return .failed }
        var again: [String] = []
        second.load(["github.com"]) { host, _ in again.append(host) }
        await wait { !again.isEmpty }
        #expect(again == ["github.com"])
        #expect(calls.all == ["github.com"])
    }

    @Test func aSiteWithoutALogoIsRememberedButAFailureIsNot() async {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let calls = Calls()
        let none = FaviconStore(directory: folder) { host in calls.add(host); return .missing }
        none.load(["nologo.example.com"]) { _, _ in }
        await wait { calls.all.count == 1 }
        try? await Task.sleep(for: .milliseconds(100))   // the marker is written after the answer
        let sameAgain = FaviconStore(directory: folder) { host in calls.add(host); return .missing }
        sameAgain.load(["nologo.example.com"]) { _, _ in }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(calls.all.count == 1)

        let offline = FaviconStore(directory: folder) { host in calls.add(host); return .failed }
        offline.load(["offline.example.com"]) { _, _ in }
        await wait { calls.all.count == 2 }
        try? await Task.sleep(for: .milliseconds(100))
        let retry = FaviconStore(directory: folder) { host in calls.add(host); return .failed }
        retry.load(["offline.example.com"]) { _, _ in }
        await wait { calls.all.count == 3 }
        #expect(calls.all.suffix(2) == ["offline.example.com", "offline.example.com"])
    }
}
