import AppKit
import SwiftUI

/// Intercepts closing the main window (red button / ⌘W) so unsaved changes get the same
/// Save / Cancel / Don't Save prompt as quitting. NotPaint is a single-window app, so closing
/// the window quits — this also avoids leaving an invisible, unsaved drawing in memory.
struct WindowCloseGuard: NSViewRepresentable {
    func makeNSView(context: Context) -> GuardView { GuardView() }
    func updateNSView(_ nsView: GuardView, context: Context) { nsView.installIfNeeded() }

    final class GuardView: NSView {
        private let proxy = CloseConfirmingDelegate()
        private weak var guardedWindow: NSWindow?
        private var keyObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if guardedWindow !== window {
                restoreOriginalDelegate()
            }
            installIfNeeded()
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
            keyObserver = nil
            guard let window else { return }
            // SwiftUI may reassign the delegate later; re-check whenever the window becomes key.
            keyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.installIfNeeded()
            }
        }

        func installIfNeeded() {
            guard let window, window.delegate !== proxy else { return }
            // Guard against any forwarding cycle if another wrapper already points to `proxy`.
            if let existing = window.delegate as? CloseConfirmingDelegate, existing === proxy {
                return
            }
            proxy.original = window.delegate
            window.delegate = proxy
            guardedWindow = window
        }

        private func restoreOriginalDelegate() {
            if let guardedWindow, guardedWindow.delegate === proxy {
                guardedWindow.delegate = proxy.original
            }
            guardedWindow = nil
        }

        deinit {
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
            let win = guardedWindow
            let p = proxy
            if Thread.isMainThread {
                if let win, win.delegate === p {
                    win.delegate = p.original
                }
            } else {
                DispatchQueue.main.async {
                    if let win, win.delegate === p {
                        win.delegate = p.original
                    }
                }
            }
        }
    }
}

/// Forwards every delegate call to SwiftUI's own window delegate except `windowShouldClose`.
private final class CloseConfirmingDelegate: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Route through app termination: AppDelegate.applicationShouldTerminate shows the
        // save prompt once, and quits only if the user saves or discards.
        NSApp.terminate(nil)
        return false
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let original, original.responds(to: aSelector) { return original }
        return super.forwardingTarget(for: aSelector)
    }
}
