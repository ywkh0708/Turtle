import AppKit
import SwiftUI

/// Owns the always-on-top desktop panel that mirrors the Pomodoro timer.
/// The panel is resizable and remembers its size/position across launches.
@MainActor
@Observable
final class FloatingTimerController {
    private var panel: NSPanel?
    private let timer: TimerController
    private let autosaveName = "TurtleFloatingTimer"

    init(timer: TimerController) {
        self.timer = timer
    }

    var isShown: Bool { panel != nil }

    func toggle() { isShown ? hide() : show() }

    func show() {
        guard panel == nil else {
            panel?.orderFrontRegardless()
            return
        }

        let root = FloatingTimerView(onClose: { [weak self] in self?.hide() })
            .environment(timer)
        let hosting = NSHostingController(rootView: root)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 180),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = hosting
        panel.minSize = NSSize(width: 150, height: 120)

        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        // Remember size/position across launches; place top-right on first run.
        panel.setFrameAutosaveName(autosaveName)
        if UserDefaults.standard.string(forKey: "NSWindow Frame \(autosaveName)") == nil,
           let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setContentSize(NSSize(width: 260, height: 180))
            panel.setFrameOrigin(NSPoint(x: visible.maxX - 280, y: visible.maxY - 210))
        }

        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}
