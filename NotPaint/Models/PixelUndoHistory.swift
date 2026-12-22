import Foundation

/// Undo/redo history for an RGBA8 bitmap that stores only the pixels each step changed.
///
/// `record` is called *before* a mutation and saves a full copy of the canvas. That copy is
/// compacted the next time history is touched: it is diffed against the canvas as it is by then
/// (the state after the mutation) and shrunk to the bounding rectangle of the pixels that differ.
/// A brush stroke on a large canvas therefore costs a few kilobytes instead of a full copy.
/// Steps that change the canvas size (crop, paste-expand) keep a full copy.
///
/// Total memory is capped by `byteBudget` as well as `maxLevels`; the oldest steps go first.
struct PixelUndoHistory {
    enum Entry {
        /// Complete canvas state (used when the canvas size differs, or before compaction).
        case full(width: Int, height: Int, pixels: [UInt8])
        /// Pixels for a rectangle of a same-sized canvas. An empty rect is a step with no visible change.
        case patch(x: Int, y: Int, width: Int, height: Int, pixels: [UInt8])

        var byteCount: Int {
            switch self {
            case .full(_, _, let pixels): return pixels.count
            case .patch(_, _, _, _, let pixels): return pixels.count
            }
        }
    }

    var maxLevels: Int
    var byteBudget: Int

    private(set) var undoStack: [Entry] = []
    private(set) var redoStack: [Entry] = []

    init(maxLevels: Int = 30, byteBudget: Int = 512 * 1024 * 1024) {
        self.maxLevels = maxLevels
        self.byteBudget = byteBudget
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var byteCount: Int { (undoStack + redoStack).reduce(0) { $0 + $1.byteCount } }

    mutating func removeAll() {
        undoStack.removeAll()
        redoStack.removeAll()
    }

    /// Saves the current state as an undo step. Call before changing the canvas.
    mutating func record(width: Int, height: Int, pixels: [UInt8]) {
        compactTop(width: width, height: height, pixels: pixels)
        undoStack.append(.full(width: width, height: height, pixels: pixels))
        redoStack.removeAll()
        trim(evictRedoFirst: false)
    }

    /// Compacts the newest undo step against the post-mutation canvas pixels so large canvases
    /// don't retain a full uncompressed snapshot between edits.
    mutating func compactLatest(width: Int, height: Int, pixels: [UInt8]) {
        compactTop(width: width, height: height, pixels: pixels)
        trim(evictRedoFirst: false)
    }

    /// Drops the newest undo step without applying it (e.g. when a tentative edit is cancelled
    /// without changing the canvas).
    mutating func discardLatest() {
        _ = undoStack.popLast()
    }

    /// Restores the previous step into the given canvas state. Returns false if there is none.
    mutating func undo(width: inout Int, height: inout Int, pixels: inout [UInt8]) -> Bool {
        guard let entry = undoStack.popLast() else { return false }
        let inverse = Self.apply(entry, width: &width, height: &height, pixels: &pixels)
        redoStack.append(inverse)
        trim(evictRedoFirst: true)
        return true
    }

    /// Re-applies the most recently undone step. Returns false if there is none.
    mutating func redo(width: inout Int, height: inout Int, pixels: inout [UInt8]) -> Bool {
        guard let entry = redoStack.popLast() else { return false }
        let inverse = Self.apply(entry, width: &width, height: &height, pixels: &pixels)
        undoStack.append(inverse)
        trim(evictRedoFirst: false)
        return true
    }

    // MARK: - Internals

    /// Shrinks the newest undo step to the rectangle that differs from the current canvas.
    private mutating func compactTop(width: Int, height: Int, pixels: [UInt8]) {
        guard case let .full(w, h, before)? = undoStack.last, w == width, h == height else { return }
        undoStack[undoStack.count - 1] = Self.patch(of: before, comparedTo: pixels, width: w, height: h)
    }

    private mutating func trim(evictRedoFirst: Bool) {
        while undoStack.count > maxLevels {
            undoStack.removeFirst()
        }

        // If the newest undo entry is a pending uncompacted `.full` snapshot that alone exceeds
        // `byteBudget` (e.g. a 12k+ canvas), budget the remaining entries separately so older
        // compacted patches aren't wiped out before this step gets compacted.
        let pendingOversizedFull: Bool
        if case .full = undoStack.last, let lastBytes = undoStack.last?.byteCount, lastBytes > byteBudget {
            pendingOversizedFull = true
        } else {
            pendingOversizedFull = false
        }

        func budgetedByteCount() -> Int {
            if pendingOversizedFull, let lastBytes = undoStack.last?.byteCount {
                return byteCount - lastBytes
            }
            return byteCount
        }

        if evictRedoFirst {
            while budgetedByteCount() > byteBudget, !redoStack.isEmpty, undoStack.count + redoStack.count > 1 {
                redoStack.removeFirst()
            }
            while budgetedByteCount() > byteBudget, undoStack.count > 1 {
                undoStack.removeFirst()
            }
        } else {
            // Drop the oldest steps until we are within budget, always keeping the newest step
            // so the last action can still be undone even on a huge canvas.
            while budgetedByteCount() > byteBudget, undoStack.count > 1 {
                undoStack.removeFirst()
            }
            while budgetedByteCount() > byteBudget, !redoStack.isEmpty, undoStack.count + redoStack.count > 1 {
                redoStack.removeFirst()
            }
        }
    }

    /// Writes `entry` into the canvas and returns the entry that would reverse it.
    private static func apply(
        _ entry: Entry,
        width: inout Int,
        height: inout Int,
        pixels: inout [UInt8]
    ) -> Entry {
        switch entry {
        case let .full(w, h, saved):
            let inverse: Entry
            if w == width && h == height {
                inverse = patch(of: pixels, comparedTo: saved, width: w, height: h)
            } else {
                inverse = .full(width: width, height: height, pixels: pixels)
            }
            width = w
            height = h
            pixels = saved
            return inverse

        case let .patch(x, y, w, h, saved):
            let current = copyRect(from: pixels, canvasWidth: width, x: x, y: y, width: w, height: h)
            writeRect(saved, into: &pixels, canvasWidth: width, x: x, y: y, width: w, height: h)
            return .patch(x: x, y: y, width: w, height: h, pixels: current)
        }
    }

    /// A patch holding `source`'s pixels over the area where it differs from `other`.
    static func patch(of source: [UInt8], comparedTo other: [UInt8], width: Int, height: Int) -> Entry {
        guard let r = diffBounds(source, other, width: width, height: height) else {
            return .patch(x: 0, y: 0, width: 0, height: 0, pixels: [])
        }
        let pixels = copyRect(from: source, canvasWidth: width, x: r.x, y: r.y, width: r.width, height: r.height)
        return .patch(x: r.x, y: r.y, width: r.width, height: r.height, pixels: pixels)
    }

    /// Bounding rectangle of pixels that differ between two same-sized RGBA8 buffers, or nil if equal.
    static func diffBounds(
        _ a: [UInt8],
        _ b: [UInt8],
        width: Int,
        height: Int
    ) -> (x: Int, y: Int, width: Int, height: Int)? {
        guard width > 0, height > 0 else { return nil }
        precondition(a.count == b.count && a.count == width * height * 4)
        let rowBytes = width * 4
        var minX = width, maxX = -1, minY = height, maxY = -1

        a.withUnsafeBytes { ra in
            b.withUnsafeBytes { rb in
                guard let baseA = ra.baseAddress, let baseB = rb.baseAddress else { return }
                for y in 0..<height {
                    let rowByteOffset = y * rowBytes
                    // Fast path: identical rows are skipped with a single memcmp.
                    if memcmp(baseA + rowByteOffset, baseB + rowByteOffset, rowBytes) == 0 {
                        continue
                    }
                    minY = min(minY, y)
                    maxY = y
                    var left = 0
                    while left < width,
                          ra.loadUnaligned(fromByteOffset: rowByteOffset + left * 4, as: UInt32.self)
                            == rb.loadUnaligned(fromByteOffset: rowByteOffset + left * 4, as: UInt32.self) {
                        left += 1
                    }
                    var right = width - 1
                    while right > left,
                          ra.loadUnaligned(fromByteOffset: rowByteOffset + right * 4, as: UInt32.self)
                            == rb.loadUnaligned(fromByteOffset: rowByteOffset + right * 4, as: UInt32.self) {
                        right -= 1
                    }
                    minX = min(minX, left)
                    maxX = max(maxX, right)
                }
            }
        }

        guard maxY >= 0 else { return nil }
        return (minX, minY, maxX - minX + 1, maxY - minY + 1)
    }

    static func copyRect(from pixels: [UInt8], canvasWidth: Int, x: Int, y: Int, width: Int, height: Int) -> [UInt8] {
        guard width > 0, height > 0 else { return [] }
        let rowBytes = width * 4
        var out = [UInt8](repeating: 0, count: rowBytes * height)
        for row in 0..<height {
            let src = ((y + row) * canvasWidth + x) * 4
            out.replaceSubrange(row * rowBytes..<(row + 1) * rowBytes, with: pixels[src..<(src + rowBytes)])
        }
        return out
    }

    static func writeRect(_ rect: [UInt8], into pixels: inout [UInt8], canvasWidth: Int, x: Int, y: Int, width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        let rowBytes = width * 4
        for row in 0..<height {
            let dst = ((y + row) * canvasWidth + x) * 4
            pixels.replaceSubrange(dst..<(dst + rowBytes), with: rect[row * rowBytes..<(row + 1) * rowBytes])
        }
    }
}
