import AppKit
import MetronomeCore
import SwiftUI

/// Dev tool: `METRONOME_SNAPSHOT=/some/dir .build/debug/Metronome` captures the window for every
/// layout during muted playback, plus Settings, to PNGs, then quits. It draws the windows
/// in-process, so it needs no Screen Recording permission, and never touches saved settings.
enum Snapshot {
    private enum SnapshotError: Error { case playbackTimedOut, renderFailed }

    @MainActor static func renderIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["METRONOME_SNAPSHOT"] else { return }
        Task {
            do {
                try await render(to: URL(fileURLWithPath: path))
                exit(0)
            } catch {
                fputs("Snapshot failed: \(error)\n", stderr)
                exit(1)
            }
        }
    }

    @MainActor private static func render(to directory: URL) async throws {
        let suite = "metronome-snapshot"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsView().environment(MetronomeStore(defaults: defaults))
        try await capture(settings, title: "Metronome Settings", to: directory.appendingPathComponent("settings.png"))

        for layout in MetronomeLayout.allCases {
            // Closing the window stops its store's playback, so each layout gets its own.
            let store = MetronomeStore(defaults: defaults)
            store.update { $0.volume = 0 }
            store.toggle()
            let view = MetronomeView(forcedLayout: layout).environment(store)
            try await capture(view, title: "Metronome", to: directory.appendingPathComponent("\(layout.rawValue).png")) {
                store.currentBeat == 1
            }
        }
    }

    @MainActor private static func capture(
        _ view: some View, title: String, to url: URL, when ready: () -> Bool = { true }
    ) async throws {
        let host = NSHostingView(rootView: view)
        let window = SnapshotWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }

        try await Task.sleep(for: .milliseconds(500))
        let deadline = ContinuousClock.now + .seconds(5)
        while !ready() {
            guard ContinuousClock.now < deadline else { throw SnapshotError.playbackTimedOut }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(50))

        guard let frame = host.superview,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(frame.bounds.width) * 2, pixelsHigh: Int(frame.bounds.height) * 2,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw SnapshotError.renderFailed }
        rep.size = frame.bounds.size
        frame.cacheDisplay(in: frame.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw SnapshotError.renderFailed }
        try png.write(to: url)
    }
}

/// Renders text at Retina scale whatever display is attached.
private final class SnapshotWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}
