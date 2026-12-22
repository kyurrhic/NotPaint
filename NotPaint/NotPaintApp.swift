import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let document = PaintDocument()
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: NSText.didBeginEditingNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.document.isEditingText = true
                }
            }
        )
        observers.append(
            center.addObserver(forName: NSText.didEndEditingNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.document.isEditingText = false
                }
            }
        )
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSApp.activate()
        if let url = urls.first(where: { BitmapCanvas.canOpenFile(at: $0) }) {
            document.openImage(at: url)
        } else if let invalid = urls.first {
            document.showUnsupportedFileAlert(for: invalid)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        document.confirmSaveOrDiscardIfNeeded() ? .terminateNow : .terminateCancel
    }
}

@main
struct NotPaintApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private var document: PaintDocument { appDelegate.document }

    private var activeTextView: NSTextView? {
        NSApp.keyWindow?.firstResponder as? NSTextView
    }

    private var isModalActive: Bool {
        NSApp.modalWindow != nil
    }

    var body: some Scene {
        Window("NotPaint", id: "main") {
            ContentView(document: document)
        }
        .defaultSize(width: 1120, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New") {
                    guard !isModalActive else { return }
                    document.newDocument()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Open…") {
                    guard !isModalActive else { return }
                    document.openImage()
                }
                .keyboardShortcut("o", modifiers: .command)

                Menu("Default Canvas Background") {
                    Picker("Default Canvas Background", selection: Binding(
                        get: { document.canvasBackground },
                        set: { document.canvasBackground = $0 }
                    )) {
                        ForEach(CanvasBackground.allCases) { bg in
                            Text(bg.label).tag(bg)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Divider()

                Button("Save") {
                    guard !isModalActive else { return }
                    document.save()
                }
                .keyboardShortcut("s", modifiers: .command)

                Button("Save As…") {
                    guard !isModalActive else { return }
                    document.saveAs()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    if let textView = activeTextView {
                        textView.undoManager?.undo()
                    } else if !isModalActive {
                        document.undo()
                    }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!document.isEditingText && !document.canUndo)

                Button("Redo") {
                    if let textView = activeTextView {
                        textView.undoManager?.redo()
                    } else if !isModalActive {
                        document.redo()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!document.isEditingText && !document.canRedo)

                Divider()

                Button("Clear Canvas") {
                    guard !isModalActive else { return }
                    document.clearCanvas()
                }
            }

            CommandGroup(replacing: .pasteboard) {
                Button("Cut") {
                    if activeTextView != nil {
                        NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                    } else if !isModalActive {
                        document.cutSelectionToClipboard()
                    }
                }
                .keyboardShortcut("x", modifiers: .command)
                .disabled(!document.isEditingText && !document.hasSelection)

                Button("Copy") {
                    if activeTextView != nil {
                        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                    } else if !isModalActive {
                        document.copyCanvasToClipboard()
                    }
                }
                .keyboardShortcut("c", modifiers: .command)

                Button("Paste") {
                    if activeTextView != nil {
                        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                    } else if !isModalActive {
                        document.pasteImageFromClipboard()
                    }
                }
                .keyboardShortcut("v", modifiers: .command)

                Button("Delete Selection") {
                    guard !isModalActive else { return }
                    document.deleteSelection()
                }
                .disabled(!document.hasSelection)

                Divider()

                Button("Select All") {
                    if activeTextView != nil {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    } else if !isModalActive {
                        document.selectAll()
                    }
                }
                .keyboardShortcut("a", modifiers: .command)

                Button("Crop to Selection") {
                    guard !isModalActive else { return }
                    document.cropToSelection()
                }
                .disabled(!document.hasSelection)

                Divider()

                Button("Invert Colors") {
                    guard !isModalActive else { return }
                    document.invertColors()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("Flip Horizontal") {
                    guard !isModalActive else { return }
                    document.flipHorizontal()
                }

                Button("Flip Vertical") {
                    guard !isModalActive else { return }
                    document.flipVertical()
                }
            }

            CommandGroup(before: .toolbar) {
                Button("Zoom In") {
                    guard !isModalActive else { return }
                    document.zoomIn()
                }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(document.zoomScale >= PaintDocument.maxZoom - 0.001)

                Button("Zoom Out") {
                    guard !isModalActive else { return }
                    document.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(document.zoomScale <= PaintDocument.minZoom + 0.001)

                Button("Actual Size (100%)") {
                    guard !isModalActive else { return }
                    document.resetZoom()
                }
                .keyboardShortcut("0", modifiers: .command)

                Button("Zoom to Canvas") {
                    guard !isModalActive else { return }
                    document.zoomToFit()
                }
                .keyboardShortcut("0", modifiers: [.command, .shift])

                Divider()

                Toggle("Rulers", isOn: Binding(
                    get: { document.showRulers },
                    set: { document.showRulers = $0 }
                ))
                .keyboardShortcut("r", modifiers: .command)

                Toggle("Gridlines", isOn: Binding(
                    get: { document.showGridlines },
                    set: { document.showGridlines = $0 }
                ))
                .keyboardShortcut("g", modifiers: .command)

                Toggle("Status Bar", isOn: Binding(
                    get: { document.showStatusBar },
                    set: { document.showStatusBar = $0 }
                ))

                Toggle("Toolbar", isOn: Binding(
                    get: { document.showToolbar },
                    set: { document.showToolbar = $0 }
                ))

                Divider()
            }
        }
    }
}
