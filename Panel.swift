import AppKit
import SwiftUI

/// Borderless window for the panel. NSPopover would be less code, but macOS
/// 26 renders popovers as glass and tints what sits on them — Higgsfield's
/// graphite would turn into a blue-grey smear.
final class FloatingPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: HF.panelWidth, height: 420),
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    // Borderless windows refuse key status by default; the pill switch and
    // Esc need it.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Shows, anchors and dismisses the panel.
final class PanelController: NSObject, NSWindowDelegate {
    private let panel = FloatingPanel()
    private var monitors: [Any] = []
    private var topLeft = NSPoint.zero
    private var lastClosed = Date.distantPast

    /// Returns true when it consumed Esc (e.g. by closing the account menu).
    var onEscape: (() -> Bool)?
    var onClose: (() -> Void)?

    var isVisible: Bool { panel.isVisible }

    /// A click on the status item while the panel is open can arrive after
    /// the outside-click handling already closed it; without this grace
    /// period that same click would reopen it at once.
    var closedJustNow: Bool { Date().timeIntervalSince(lastClosed) < 0.3 }

    override init() {
        super.init()
        panel.delegate = self
    }

    func show<Content: View>(_ content: Content, below anchor: NSRect?) {
        let hosting = NSHostingView(rootView: content)
        panel.contentView = hosting
        let size = hosting.fittingSize
        topLeft = Self.topLeft(for: size, below: anchor)
        panel.setContentSize(size)
        panel.setFrameTopLeftPoint(topLeft)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        let panel = self.panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = 1
        }
        startMonitors()
    }

    func close() {
        guard panel.isVisible else { return }
        stopMonitors()
        lastClosed = Date()
        panel.orderOut(nil)
        // Drop the SwiftUI tree so the next open starts fresh and the ring
        // animates in again.
        panel.contentView = nil
        onClose?()
    }

    /// Centred under the anchor, kept on screen with a margin. Without an
    /// anchor: top right of the main screen, where status items live.
    static func topLeft(for size: NSSize, below anchor: NSRect?) -> NSPoint {
        let screen = anchor.flatMap { a in
            NSScreen.screens.first { $0.frame.contains(NSPoint(x: a.midX, y: a.midY)) }
        } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let margin: CGFloat = 8
        let gap: CGFloat = 6
        let centreX = anchor?.midX ?? (visible.maxX - size.width / 2 - margin)
        let x = min(max(centreX - size.width / 2, visible.minX + margin), visible.maxX - size.width - margin)
        let top = min(anchor?.minY ?? visible.maxY, visible.maxY) - gap
        return NSPoint(x: x, y: top)
    }

    // MARK: NSWindowDelegate

    /// SwiftUI resizes the window from its bottom edge; pin the top so the
    /// panel grows down from the menu bar instead of up into it.
    func windowDidResize(_ notification: Notification) {
        guard panel.isVisible else { return }
        panel.setFrameTopLeftPoint(topLeft)
        panel.invalidateShadow()
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    // MARK: Monitors

    private func startMonitors() {
        stopMonitors()
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            self?.close()
        }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, self.panel.isKeyWindow, event.keyCode == 53 else { return event } // 53 = Esc
            if self.onEscape?() != true { self.close() }
            return nil
        }) {
            monitors.append(m)
        }
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}
