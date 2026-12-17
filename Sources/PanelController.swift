import AppKit
import SwiftUI

/// A borderless panel that can take keyboard input without activating the app.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Lets the first click act on a control, even if the panel is not key yet.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Opens the panel when the pointer rests on the notch and closes it when it leaves.
@MainActor
final class PanelController {
    private let model: Model
    private let panel: NotchPanel
    private var timer: Timer?
    private var insideSince: Date?
    private var outsideSince: Date?
    private var screen: NSScreen?
    private var height: CGFloat = 320
    /// Opened from the menu: stays open until the pointer has been over it once.
    private var waitingForPointer = false
    static let width: CGFloat = 720

    init(model: Model) {
        self.model = model
        panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 320),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        let root = PanelView(model: model) { [weak self] value in
            Task { @MainActor in self?.resize(to: value) }
        }
        panel.contentView = FirstClickHostingView(rootView: root)
        // AirDrop, Mail and the file chooser are normal windows: they would open under a menu-level panel.
        Self.lower = { [weak self] busy in self?.panel.level = busy ? .normal : .popUpMenu }
        model.shelf.onBusy = Self.lower
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.track() }
        }
    }

    private static var lower: ((Bool) -> Void)?

    /// Runs a modal dialog (file chooser) with the panel below it, so the dialog is not hidden.
    static func lowered(_ work: () -> Void) {
        lower?(true)
        NSApp.activate(ignoringOtherApps: true)
        work()
        lower?(false)
    }

    /// Area that opens the panel: the notch, or a thin strip at the top centre of other screens.
    private func hotZone(_ screen: NSScreen) -> NSRect {
        var width: CGFloat = 200
        var height: CGFloat = 4
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            width = screen.frame.width - left.width - right.width
            height = screen.safeAreaInsets.top
        }
        return NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height,
                      width: width, height: height + 2)
    }

    /// The panel starts right under the notch, or under the menu bar, and never covers its icons.
    private func panelTop(_ screen: NSScreen) -> CGFloat {
        let notch = screen.safeAreaInsets.top
        let bar = notch > 0 ? notch : max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
        return screen.frame.maxY - bar
    }

    private func track() {
        let mouse = NSEvent.mouseLocation
        if !panel.isVisible {
            guard let target = NSScreen.screens.first(where: { hotZone($0).contains(mouse) }) else {
                insideSince = nil
                return
            }
            if let since = insideSince {
                if Date().timeIntervalSince(since) >= 0.12 { open(on: target) }
            } else {
                insideSince = Date()
            }
            return
        }
        // The notch sits above the panel, so resting on it counts as inside too.
        let inside = panel.frame.insetBy(dx: -12, dy: -12).contains(mouse)
            || (screen.map { hotZone($0).contains(mouse) } ?? false)
        if inside { waitingForPointer = false }
        // Keep it open while the user is typing in a field of the panel.
        // Field editors count only with text in them; note editors count while focused. Clicking another app ends both.
        let typing = panel.isKeyWindow && ((panel.firstResponder as? NSTextView).map { !$0.isFieldEditor || !$0.string.isEmpty } ?? false)
        if inside || waitingForPointer || model.keepOpen || typing {
            outsideSince = nil
        } else if let since = outsideSince {
            if Date().timeIntervalSince(since) >= 0.35 { close() }
        } else {
            outsideSince = Date()
        }
    }

    func openFromMenu() {
        guard let target = NSScreen.main ?? NSScreen.screens.first else { return }
        waitingForPointer = true
        open(on: target)
    }

    private func open(on target: NSScreen) {
        screen = target
        insideSince = nil
        outsideSince = nil
        model.opened()
        place()
        panel.orderFrontRegardless()
    }

    private func close() {
        panel.orderOut(nil)
        model.closed()
    }

    private func resize(to value: CGFloat) {
        guard value > 0, abs(value - height) > 0.5 else { return }
        height = value
        place()
    }

    private func place() {
        guard let screen else { return }
        panel.setFrame(NSRect(x: screen.frame.midX - Self.width / 2, y: panelTop(screen) - height,
                              width: Self.width, height: height), display: true)
        panel.invalidateShadow()
    }
}
