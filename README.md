# NotPaint

A simple, native macOS bitmap paint application inspired by classic Microsoft Paint (Windows 10 and earlier), built with SwiftUI and AppKit for Apple Silicon Macs.

## Features

- **Pure macOS single-window app** targeting Apple Silicon (`arm64`)
- **Bitmap canvas** (RGBA8 pixel buffer, crisp non-antialiased classic paint rendering, with configurable default background: **White**, **Black**, or **Transparent**)
- **Canvas resizing:** Drag classic Paint-style handles on the right edge, bottom edge, or bottom-right corner with a live dashed outline and pixel size preview (anchored at top-left, fills new space with the canvas background, up to `16384 × 16384` px, fully undoable)
- **Drawing tools:**
  - Rectangular Selection (drag to select, move, arrow-nudge, `Esc` to deselect, `⌘A` Select All, `⌘X`/`⌘C`/`⌘V` Cut/Copy/Paste as movable selection, Delete, Crop to Selection)
  - Canvas resizing: drag the handles on the canvas's right edge, bottom edge or bottom-right corner (undoable; new area uses the background color)
  - Freehand Pencil / Brush
  - Eraser
  - Straight Line (hold `Shift` to snap to 45° angles)
  - Rectangle (`Outline`, `Outline 1 + Fill 2`, `Outline 2 + Fill 1`, `Solid Fill`; hold `Shift` for a square)
  - Ellipse (`Outline`, `Outline 1 + Fill 2`, `Outline 2 + Fill 1`, `Solid Fill`; hold `Shift` for a circle)
  - Fill Bucket (iterative scanline flood fill; left-click uses Color 1, right-click uses Color 2)
  - Color Picker (eyedropper; left-click sets Color 1, right-click sets Color 2)
- **Adjustable brush size** (slider, quick preset buttons, and exact pixel input up to 200 px) — persisted across launches
- **Color 1 & Color 2 (primary & secondary)** with classic 20-color palette, swap button, and native macOS system color picker — persisted across launches
- **Clipboard Copy / Paste** (`⌘C` / `⌘V`) — pasting an image larger than the canvas automatically expands the canvas to fit
- **Inversion & flip options (Edit menu):** Invert Colors (`⇧⌘I`), Flip Horizontal, and Flip Vertical — applies to the active selection or the full canvas
- **Classic View controls:**
  - Smooth cursor-anchored trackpad pinch-to-zoom, bottom-right status bar zoom slider (`12.5%`–`800%`), **Fit / Zoom to Canvas** (`⇧⌘0`), and View menu (`⌘+`, `⌘-`, `⌘0`)
  - Sticky pixel Rulers (`⌘R`), Gridlines (`⌘G`), Status Bar, and Toolbar toggles in the View menu
- **Undo / Redo** (up to 30 levels within a 512 MB budget, storing only changed pixels; `⌘Z` / `⇧⌘Z`)
- **Image file & drag-and-drop support:**
  - New (`⌘N`)
  - Open (`⌘O`) PNG, JPEG/JPG, HEIC/HEIF, TIFF, GIF, BMP, WebP, ICO, and ICNS (with EXIF orientation support)
  - Drag and drop image files or images from browsers/apps directly into the window or onto the Dock icon (and Finder **Open With**)
  - Save (`⌘S`) and Save As (`⇧⌘S`) as PNG, JPEG, TIFF, BMP, GIF, or HEIC

## Requirements

- macOS 14.0 or later on Apple Silicon (M1 or newer)
- Xcode 15 or later

## Build & Run

### Using Xcode

1. Open `NotPaint.xcodeproj` in Xcode.
2. Select the **NotPaint** scheme and **My Mac** as the run destination.
3. Press **⌘R** to build and run.

### Using the Command Line

```bash
xcodebuild -project NotPaint.xcodeproj -scheme NotPaint -configuration Release -arch arm64 build
```

## Running Tests

```bash
xcodebuild test -project NotPaint.xcodeproj -scheme NotPaint
```

Or press **⌘U** in Xcode.

## Project Structure

```text
NotPaint/
├── NotPaintApp.swift              # App entry point, single-window scene, and menu bar commands
├── Models/
│   ├── Tool.swift                 # Tool definitions, backgrounds, and classic 20-color palette
│   ├── BitmapCanvas.swift         # RGBA8 bitmap buffer, drawing primitives, flood fill, PNG I/O
│   ├── PixelUndoHistory.swift     # Undo/redo that stores only changed pixels, with a memory budget
│   ├── ShapeSpec.swift            # Line/rectangle/ellipse drawing shared by preview and canvas
│   └── PaintDocument.swift        # Observable document state, selection, and macOS file dialogs
├── Views/
│   ├── ContentView.swift          # Toolbar ribbon, color palette, status bar
│   ├── CanvasWorkspaceView.swift  # Scroll view, cursor-anchored zoom, ruler layout
│   ├── CanvasResizeHandles.swift  # Edge/corner canvas resize grips and live dimension preview
│   ├── RulerViews.swift           # Sticky pixel rulers
│   ├── CanvasResizeHandles.swift  # Canvas resize grips and size preview
│   ├── CanvasNSView.swift         # Bitmap rendering and mouse/keyboard routing
│   ├── WindowCloseGuard.swift     # Save prompt when the window is closed
│   └── Tools/                     # One handler per tool (selection, freehand, shapes, fill, picker)
├── AppIcon.icon/                  # Layered macOS app icon bundle
└── Assets.xcassets/               # Accent color assets
NotPaintTests/                     # Unit tests for the canvas, undo history, document, and tools
Design/
├── icon.png                       # Source artwork for the app icon
└── scripts/
    └── make_icon_layer.swift      # Helper script to generate icon layer assets
```

## License

See [LICENSE](LICENSE).
