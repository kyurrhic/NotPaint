import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let document = PaintDocument()

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { BitmapCanvas.canOpenFile(at: $0) }) ?? urls.first else { return }
        NSApp.activate(ignoringOtherApps: true)
        document.openImage(at: url)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        document.confirmSaveOrDiscardIfNeeded() ? .terminateNow : .terminateCancel
    }
}

@main
struct NotPaintApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private var document: PaintDocument { appDelegate.document }

    var body: some Scene {
        Window("NotPaint", id: "main") {
            ContentView(document: document)
        }
        .defaultSize(width: 1120, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New") {
                    document.newDocument()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Open…") {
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
                    document.save()
                }
                .keyboardShortcut("s", modifiers: .command)

                Button("Save As…") {
                    document.saveAs()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
                       textView.undoManager?.canUndo == true {
                        textView.undoManager?.undo()
                    } else {
                        document.undo()
                    }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!document.canUndo)

                Button("Redo") {
                    if let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
                       textView.undoManager?.canRedo == true {
                        textView.undoManager?.redo()
                    } else {
                        document.redo()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!document.canRedo)

                Divider()

                Button("Clear Canvas") {
                    document.clearCanvas()
                }
            }

            CommandGroup(replacing: .pasteboard) {
                Button("Cut") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                    } else {
                        document.cutSelectionToClipboard()
                    }
                }
                .keyboardShortcut("x", modifiers: .command)
                .disabled(!(NSApp.keyWindow?.firstResponder is NSTextView) && !document.hasSelection)

                Button("Copy") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                    } else {
                        document.copyCanvasToClipboard()
                    }
                }
                .keyboardShortcut("c", modifiers: .command)

                Button("Paste") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                    } else {
                        document.pasteImageFromClipboard()
                    }
                }
                .keyboardShortcut("v", modifiers: .command)

                Button("Delete Selection") {
                    document.deleteSelection()
                }
                .disabled(!document.hasSelection)

                Divider()

                Button("Select All") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    } else {
                        document.selectAll()
                    }
                }
                .keyboardShortcut("a", modifiers: .command)

                Button("Crop to Selection") {
                    document.cropToSelection()
                }
                .disabled(!document.hasSelection)

                Divider()

                Button("Invert Colors") {
                    document.invertColors()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("Flip Horizontal") {
                    document.flipHorizontal()
                }

                Button("Flip Vertical") {
                    document.flipVertical()
                }
            }

            CommandGroup(before: .toolbar) {
                Button("Zoom In") {
                    document.zoomIn()
                }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(document.zoomScale >= PaintDocument.maxZoom - 0.001)

                Button("Zoom Out") {
                    document.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(document.zoomScale <= PaintDocument.minZoom + 0.001)

                Button("Actual Size (100%)") {
                    document.resetZoom()
                }
                .keyboardShortcut("0", modifiers: .command)

                Button("Zoom to Canvas") {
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
