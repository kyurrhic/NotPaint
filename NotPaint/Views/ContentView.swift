import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var document: PaintDocument
    @State private var brushSizeText: String = "4"
    @FocusState private var isBrushSizeFieldFocused: Bool

    private let brushPresets: [CGFloat] = [1, 3, 6, 12, 20]
    private let maxBrushSize: CGFloat = 200

    private let drawingToolsRow1: [PaintTool] = [.pencil, .fill]
    private let drawingToolsRow2: [PaintTool] = [.eraser, .colorPicker]
    private let shapeTools: [PaintTool] = [.line, .rectangle, .ellipse]

    private var sliderBrushSizeBinding: Binding<CGFloat> {
        Binding(
            get: { min(max(document.brushSize, 1), 32) },
            set: { newValue in
                document.brushSize = newValue
                brushSizeText = "\(Int(newValue))"
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if document.showToolbar {
                topRibbon
                    .onDrop(of: [.fileURL, .image], isTargeted: nil, perform: handleDrop(providers:))
                Divider()
            }

            CanvasWorkspaceRepresentable(
                document: document,
                revision: document.canvasRevision,
                zoomScale: document.zoomScale,
                showGridlines: document.showGridlines,
                showRulers: document.showRulers,
                zoomToFitRequestID: document.zoomToFitRequestID,
                cancelInteractionID: document.cancelInteractionID
            )

            if document.showStatusBar {
                Divider()
                // Separate view so cursor-position updates only re-render the status bar,
                // not the whole window (which would force a full canvas redraw per mouse move).
                StatusBarView(document: document)
                    .onDrop(of: [.fileURL, .image], isTargeted: nil, perform: handleDrop(providers:))
            }
        }
        .frame(minWidth: 1120, minHeight: 600)
        .navigationTitle(document.windowTitle)
        .background(WindowCloseGuard())
        .onAppear {
            brushSizeText = "\(Int(document.brushSize))"
        }
        .onChange(of: document.brushSize) { _, newValue in
            if !isBrushSizeFieldFocused {
                brushSizeText = "\(Int(newValue))"
            }
        }
        .onChange(of: isBrushSizeFieldFocused) { _, focused in
            if !focused {
                commitBrushSizeText()
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        if !fileProviders.isEmpty {
            let group = DispatchGroup()
            let lock = NSLock()
            var urls: [URL] = []

            for provider in fileProviders {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let directURL = item as? URL {
                        url = directURL
                    } else if let nsURL = item as? NSURL {
                        url = nsURL as URL
                    } else {
                        url = nil
                    }
                    if let url {
                        lock.lock()
                        urls.append(url)
                        lock.unlock()
                    }
                }
            }

            group.notify(queue: .main) {
                if let validURL = urls.first(where: { BitmapCanvas.canOpenFile(at: $0) }) {
                    document.openImage(at: validURL)
                } else if let invalidURL = urls.first {
                    document.showUnsupportedFileAlert(for: invalidURL)
                }
            }
            return true
        }

        if let imageProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            let preferredID = BitmapCanvas.supportedOpenTypes
                .map(\.identifier)
                .first(where: { imageProvider.hasItemConformingToTypeIdentifier($0) })
                ?? UTType.image.identifier
            imageProvider.loadDataRepresentation(forTypeIdentifier: preferredID) { data, _ in
                if let data, !data.isEmpty {
                    DispatchQueue.main.async {
                        document.openDroppedImage(data: data)
                    }
                    return
                }
                if imageProvider.canLoadObject(ofClass: NSImage.self) {
                    _ = imageProvider.loadObject(ofClass: NSImage.self) { object, _ in
                        guard let nsImage = object as? NSImage,
                              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                            DispatchQueue.main.async {
                                document.openDroppedImage(data: Data())
                            }
                            return
                        }
                        DispatchQueue.main.async {
                            document.openDroppedImage(cgImage: cgImage)
                        }
                    }
                } else {
                    DispatchQueue.main.async {
                        document.openDroppedImage(data: Data())
                    }
                }
            }
            return true
        }

        return false
    }

    private func commitBrushSizeText() {
        let digits = brushSizeText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(digits) {
            let clamped = min(max(parsed, 1), Int(maxBrushSize))
            document.brushSize = CGFloat(clamped)
            brushSizeText = "\(clamped)"
        } else {
            brushSizeText = "\(Int(document.brushSize))"
        }
    }

    // MARK: - Classic MSPaint Native macOS Ribbon

    private var topRibbon: some View {
        HStack(alignment: .center, spacing: 10) {
            clipboardSection
            ribbonDivider
            imageSection
            ribbonDivider
            toolsSection
            ribbonDivider
            shapesSection
            ribbonDivider
            sizeSection
            ribbonDivider
            stabilizerSection
            ribbonDivider
            colorsSection
            ribbonDivider
            historySection
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var ribbonDivider: some View {
        Divider()
            .frame(height: 62)
    }

    private func ribbonSection<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 4) {
            content()
                .frame(height: 50)
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    // 1. Clipboard (Paste + Cut / Copy)
    private var clipboardSection: some View {
        ribbonSection(title: "Clipboard") {
            HStack(spacing: 6) {
                Button {
                    document.pasteImageFromClipboard()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 18))
                        Text("Paste")
                            .font(.system(size: 10))
                    }
                    .frame(width: 42, height: 48)
                }
                .buttonStyle(.bordered)
                .help("Paste Image (⌘V)")

                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        document.cutSelectionToClipboard()
                    } label: {
                        Label("Cut", systemImage: "scissors")
                            .font(.caption)
                            .frame(width: 56, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .disabled(!document.hasSelection)
                    .help("Cut Selection (⌘X)")

                    Button {
                        document.copyCanvasToClipboard()
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.caption)
                            .frame(width: 56, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .help("Copy Selection or Canvas (⌘C)")
                }
            }
        }
    }

    // 2. Image (Select + Crop / Transform / Clear)
    private var imageSection: some View {
        ribbonSection(title: "Image") {
            HStack(spacing: 6) {
                let isSelectActive = document.selectedTool == .select
                Button {
                    document.selectedTool = .select
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "rectangle.dashed")
                            .font(.system(size: 18))
                        Text("Select")
                            .font(.system(size: 10))
                    }
                    .frame(width: 44, height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isSelectActive ? Color.accentColor.opacity(0.2) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isSelectActive ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Rectangular Selection")

                VStack(alignment: .leading, spacing: 3) {
                    Button {
                        document.cropToSelection()
                    } label: {
                        Label("Crop", systemImage: "crop")
                            .font(.caption)
                            .frame(width: 72, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .disabled(!document.hasSelection)
                    .help("Crop Canvas to Selection")

                    Menu {
                        Button("Invert Colors") {
                            document.invertColors()
                        }
                        Divider()
                        Button("Flip Horizontal") {
                            document.flipHorizontal()
                        }
                        Button("Flip Vertical") {
                            document.flipVertical()
                        }
                    } label: {
                        Label("Flip/Inv", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption)
                            .frame(width: 72, alignment: .leading)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Invert Colors or Flip Selection / Canvas")

                    Button {
                        document.clearCanvas()
                    } label: {
                        Label("Clear", systemImage: "trash")
                            .font(.caption)
                            .frame(width: 72, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .help("Clear Canvas")
                }
            }
        }
    }

    // 3. Tools (Classic 2-row grid)
    private var toolsSection: some View {
        ribbonSection(title: "Tools") {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(drawingToolsRow1) { tool in
                        toolButton(for: tool, width: 26, height: 22)
                    }
                }
                HStack(spacing: 4) {
                    ForEach(drawingToolsRow2) { tool in
                        toolButton(for: tool, width: 26, height: 22)
                    }
                }
            }
        }
    }

    // 4. Shapes (2-row shape tools + 2x2 live fill swatches)
    private var shapesSection: some View {
        ribbonSection(title: "Shapes") {
            HStack(spacing: 8) {
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        toolButton(for: .line, width: 26, height: 22)
                        toolButton(for: .rectangle, width: 26, height: 22)
                    }
                    HStack(spacing: 4) {
                        toolButton(for: .ellipse, width: 26, height: 22)
                        Spacer()
                            .frame(width: 26, height: 22)
                    }
                }

                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        shapeFillButton(for: .outline)
                        shapeFillButton(for: .fillAndOutline)
                    }
                    HStack(spacing: 4) {
                        shapeFillButton(for: .invertedFillAndOutline)
                        shapeFillButton(for: .solidFill)
                    }
                }
                .opacity(document.selectedTool.supportsShapeFill ? 1.0 : 0.45)
            }
        }
    }

    // 5. Size (2 rows: Slider + exact px field on top, quick presets on bottom)
    private var sizeSection: some View {
        ribbonSection(title: "Size") {
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    Slider(value: sliderBrushSizeBinding, in: 1...32, step: 1)
                        .controlSize(.small)
                        .frame(width: 78)

                    TextField("Size", text: $brushSizeText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(.caption, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 40)
                        .focused($isBrushSizeFieldFocused)
                        .onSubmit {
                            commitBrushSizeText()
                            isBrushSizeFieldFocused = false
                        }
                        .onChange(of: brushSizeText) { _, newText in
                            if let parsed = Int(newText.trimmingCharacters(in: .whitespaces)) {
                                let clamped = min(max(parsed, 1), Int(maxBrushSize))
                                document.brushSize = CGFloat(clamped)
                            }
                        }
                        .help("Enter exact brush size (1–\(Int(maxBrushSize)) px)")

                    Text("px")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 3) {
                    ForEach(brushPresets, id: \.self) { size in
                        Button {
                            document.brushSize = size
                            brushSizeText = "\(Int(size))"
                            isBrushSizeFieldFocused = false
                        } label: {
                            Text("\(Int(size))")
                                .font(.system(size: 10, design: .monospaced))
                                .frame(width: 22, height: 18)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint(Int(document.brushSize) == Int(size) ? .accentColor : nil)
                        .help("Set size to \(Int(size)) px")
                    }
                }
            }
        }
    }

    // 5b. Smooth (ibisPaint-style real-time brush stabilizer)
    private var stabilizerSection: some View {
        let isEnabled = document.stabilizerLevel > 0
        let sliderBinding = Binding<Double>(
            get: { Double(document.stabilizerLevel) },
            set: { document.stabilizerLevel = Int(round($0)) }
        )

        return ribbonSection(title: "Smooth") {
            VStack(spacing: 5) {
                Button {
                    document.toggleStabilizer()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "scribble.variable")
                            .font(.system(size: 11))
                        Text(isEnabled ? "Lv \(document.stabilizerLevel)" : "Off")
                            .font(.system(size: 10, design: .monospaced))
                    }
                    .frame(width: 66, height: 20)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(isEnabled ? Color.accentColor.opacity(0.2) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(isEnabled ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("Toggle ibisPaint-style Brush Stabilizer (0 = Classic MSPaint, 1–10 = Smooth Bézier)")

                Slider(value: sliderBinding, in: 0...10, step: 1)
                    .controlSize(.mini)
                    .frame(width: 72)
                    .help("Stabilizer Strength: \(isEnabled ? "Level \(document.stabilizerLevel)" : "Off")")
            }
        }
    }

    // 6. Colors (Stacked Color 1 / Color 2 + 2-row palette + system ColorPicker)
    private var colorsSection: some View {
        ribbonSection(title: "Colors") {
            HStack(spacing: 8) {
                VStack(spacing: 4) {
                    compactColorSlotButton(
                        title: "Color 1",
                        color: Color(nsColor: document.primaryColor),
                        isActive: document.activeColorSlot == .primary,
                        helpText: "Color 1 (Primary — Left-click / Outline)"
                    ) {
                        document.activeColorSlot = .primary
                    }

                    compactColorSlotButton(
                        title: "Color 2",
                        color: Color(nsColor: document.secondaryColor),
                        isActive: document.activeColorSlot == .secondary,
                        helpText: "Color 2 (Secondary — Right-click / Shape Fill)"
                    ) {
                        document.activeColorSlot = .secondary
                    }
                }

                VStack(spacing: 3) {
                    paletteRow(PaletteColor.classicRow1)
                    paletteRow(PaletteColor.classicRow2)
                }

                VStack(spacing: 4) {
                    Button {
                        document.swapColors()
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10))
                            .frame(width: 24, height: 20)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Swap Color 1 and Color 2")

                    ColorPicker("", selection: $document.activeSwiftUIColor, supportsOpacity: false)
                        .labelsHidden()
                        .help("Edit Colors (System Color Picker)")
                }
            }
        }
    }

    // 7. History (Undo / Redo)
    private var historySection: some View {
        ribbonSection(title: "History") {
            VStack(spacing: 4) {
                Button {
                    document.undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .font(.caption)
                        .frame(width: 58, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!document.canUndo)
                .help("Undo (⌘Z)")

                Button {
                    document.redo()
                } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                        .font(.caption)
                        .frame(width: 58, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!document.canRedo)
                .help("Redo (⇧⌘Z)")
            }
        }
    }

    // MARK: - Toolbar Button Helpers

    private func toolButton(for tool: PaintTool, width: CGFloat = 26, height: CGFloat = 24) -> some View {
        let isSelected = document.selectedTool == tool
        return Button {
            document.selectedTool = tool
        } label: {
            Image(systemName: tool.systemImage)
                .font(.system(size: 13))
                .frame(width: width, height: height)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(tool.label)
    }

    private func shapeFillButton(for mode: ShapeFillMode) -> some View {
        let isSelected = document.shapeFillMode == mode
        let c1 = Color(nsColor: document.primaryColor)
        let c2 = Color(nsColor: document.secondaryColor)

        return Button {
            document.shapeFillMode = mode
        } label: {
            shapeFillPreviewIcon(for: mode, primary: c1, secondary: c2)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(mode.label)
    }

    @ViewBuilder
    private func shapeFillPreviewIcon(for mode: ShapeFillMode, primary: Color, secondary: Color) -> some View {
        switch mode {
        case .outline:
            Rectangle()
                .stroke(primary, lineWidth: 2)
                .frame(width: 13, height: 13)
        case .fillAndOutline:
            Rectangle()
                .fill(secondary)
                .overlay(Rectangle().stroke(primary, lineWidth: 2))
                .frame(width: 13, height: 13)
        case .invertedFillAndOutline:
            Rectangle()
                .fill(primary)
                .overlay(Rectangle().stroke(secondary, lineWidth: 2))
                .frame(width: 13, height: 13)
        case .solidFill:
            Rectangle()
                .fill(primary)
                .frame(width: 13, height: 13)
        }
    }

    private func compactColorSlotButton(
        title: String,
        color: Color,
        isActive: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(color)
                    .frame(width: 18, height: 16)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(Color.primary.opacity(0.35), lineWidth: 1)
                    )
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(isActive ? .primary : .secondary)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isActive ? Color.accentColor.opacity(0.2) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(isActive ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private func paletteRow(_ colors: [PaletteColor]) -> some View {
        HStack(spacing: 3) {
            ForEach(colors) { swatch in
                Button {
                    document.activeColor = swatch.nsColor
                } label: {
                    Rectangle()
                        .fill(swatch.color)
                        .frame(width: 18, height: 18)
                        .overlay(
                            Rectangle()
                                .stroke(Color.primary.opacity(0.35), lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
                .help(swatch.name)
            }
        }
    }
}

// MARK: - Status Bar

private struct StatusBarView: View {
    @Bindable var document: PaintDocument

    /// Logarithmic zoom slider: 0.0 -> 12.5%, 0.5 -> 100%, 1.0 -> 800% (classic MSPaint layout).
    private var zoomSliderBinding: Binding<Double> {
        Binding(
            get: { (log2(Double(document.zoomScale)) / 6.0) + 0.5 },
            set: { newValue in
                let scale = pow(2.0, (newValue - 0.5) * 6.0)
                document.setZoom(CGFloat(scale))
            }
        )
    }

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: document.selectedTool.systemImage)
                    .font(.caption)
                Text(document.selectedTool.label)
                    .font(.caption)
                if document.selectedTool.isShapeTool {
                    Text("(Hold Shift to constrain)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()
                .frame(height: 12)

            if let pt = document.cursorPoint {
                Text("\(Int(pt.x)), \(Int(pt.y)) px")
                    .font(.system(.caption, design: .monospaced))
                    .frame(minWidth: 90, alignment: .leading)
            } else {
                Text("—")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 90, alignment: .leading)
            }

            if let sel = document.selectionRect, sel.width >= 1, sel.height >= 1 {
                Divider()
                    .frame(height: 12)
                Text("Selection: \(Int(sel.width)) × \(Int(sel.height)) px")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                ForEach(CanvasBackground.allCases) { bg in
                    Button {
                        document.canvasBackground = bg
                    } label: {
                        if document.canvasBackground == bg {
                            Label(bg.label, systemImage: "checkmark")
                        } else {
                            Text(bg.label)
                        }
                    }
                }
            } label: {
                Text("BG: \(document.canvasBackground.label)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Default Canvas Background (White, Black, or Transparent)")

            Divider()
                .frame(height: 12)

            Text("\(document.canvasWidth) × \(document.canvasHeight) px")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)

            Divider()
                .frame(height: 12)

            // Classic MSPaint bottom-right zoom controls
            HStack(spacing: 6) {
                Button {
                    document.resetZoom()
                } label: {
                    Text(document.zoomPercentageText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 44, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .help("Click to reset zoom to 100% (⌘0)")

                Button {
                    document.zoomOut()
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .disabled(document.zoomScale <= PaintDocument.minZoom + 0.001)
                .help("Zoom Out (⌘-)")

                Slider(value: zoomSliderBinding, in: 0.0...1.0)
                    .controlSize(.mini)
                    .frame(width: 105)
                    .help("Zoom (\(document.zoomPercentageText))")

                Button {
                    document.zoomIn()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .disabled(document.zoomScale >= PaintDocument.maxZoom - 0.001)
                .help("Zoom In (⌘+)")

                Button("Fit") {
                    document.zoomToFit()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Zoom to Canvas (⇧⌘0)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}
