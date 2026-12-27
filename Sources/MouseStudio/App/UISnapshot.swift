#if DEBUG
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Debug only: draws the settings window, one tab after another, into PNG files, then quits. Lets the layout be checked
/// without Screen Recording permission. Run: MS_SNAPSHOT_DIR=/some/folder .build/debug/MouseStudio
enum UISnapshot {
    /// The Find Windows guide as a looping GIF for the README, drawn frame by frame:
    /// MS_GUIDE_GIF=/some/file.gif <a debug build of the app> (add `-AppleLanguages "(vi)"` for Vietnamese).
    @MainActor
    static func guide(into path: String) {
        let period = 3.2, fps = 12.0, scenes = 6
        let frames = Int(period * fps) * scenes
        let url = URL(fileURLWithPath: path) as CFURL
        guard let gif = CGImageDestinationCreateWithURL(url, UTType.gif.identifier as CFString, frames, nil) else { exit(1) }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in 0..<frames {
            let view = FinderGuide(windowsShortcut: "⌥⇥", tabsShortcut: nil, pictures: true, tabs: true, moves: true, edits: true)
                .environment(\.guideFrozenAt, Double(frame) / (period * fps))
                .frame(width: 560)
                .padding(10)
                .background(Color.white)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1.5
            guard let image = renderer.cgImage else { exit(1) }
            CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary)
        }
        exit(CGImageDestinationFinalize(gif) ? 0 : 1)
    }

    @MainActor
    static func run(into dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let tabs = AppTab.allCases
        func step(_ index: Int) {
            guard index < tabs.count else { NSApp.terminate(nil); return }
            UserDefaults.standard.set(tabs[index].rawValue, forKey: "selectedTab")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                if let window = NSApp.windows.first(where: { $0.title.isEmpty == false && $0.contentView != nil && $0.isVisible }),
                   let frame = window.contentView?.superview {
                    let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)!
                    frame.cacheDisplay(in: frame.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(index)-\(tabs[index].rawValue).png"))
                }
                if index == 0, let root = NSApp.windows.first(where: { $0.title.isEmpty == false && $0.isVisible })?.contentView?.superview {
                    var lines: [String] = []
                    func walk(_ v: NSView, _ depth: Int) {
                        let name = String(describing: type(of: v))
                        var extra = ""
                        if let t = v as? NSTableView { extra = " rows=\(t.numberOfRows) frame=\(t.frame)" }
                        if depth < 14, name.contains("Table") || name.contains("Outline") || name.contains("Sidebar") || name.contains("Glass") || name.contains("Split") || name.contains("Scroll") { lines.append(String(repeating: " ", count: depth) + name + " " + NSStringFromRect(v.frame) + extra) }
                        v.subviews.forEach { walk($0, depth + 1) }
                    }
                    walk(root, 0)
                    try? lines.joined(separator: "\n").write(toFile: "\(dir)/hierarchy.txt", atomically: true, encoding: .utf8)
                    func firstTable(_ v: NSView) -> NSView? { if v is NSTableView { return v }; for c in v.subviews { if let f = firstTable(c) { return f } }; return nil }
                    if let table = firstTable(root), let rep = table.bitmapImageRepForCachingDisplay(in: table.bounds) {
                        table.cacheDisplay(in: table.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/sidebar-table.png"))
                    }
                }
                step(index + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { step(0) }
    }
}
#endif
