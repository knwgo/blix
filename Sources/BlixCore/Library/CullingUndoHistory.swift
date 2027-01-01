import Foundation

/// Atomic state mutation recorded by Quick Culling / Compare Mode.
public enum CullUndoOperation: Equatable, Sendable {
    case flag(previous: PickFlag, current: PickFlag)
    case rating(previous: Int, current: Int)
}

/// Snapshot of Compare Mode strip state around a culling decision so eliminating a frame
/// (or picking the sole surviving winner) can be unwound and re-applied symmetrically.
public struct CullCompareSnapshot: Equatable, Sendable {
    public let urlsBefore: [URL]
    public let focusIndexBefore: Int
    public let urlsAfter: [URL]
    public let focusIndexAfter: Int
    public let exitedCompareAutomatically: Bool

    public init(
        urlsBefore: [URL],
        focusIndexBefore: Int,
        urlsAfter: [URL],
        focusIndexAfter: Int,
        exitedCompareAutomatically: Bool
    ) {
        self.urlsBefore = urlsBefore
        self.focusIndexBefore = focusIndexBefore
        self.urlsAfter = urlsAfter
        self.focusIndexAfter = focusIndexAfter
        self.exitedCompareAutomatically = exitedCompareAutomatically
    }

    /// Computes the compare strip URLs & focus index to restore when undoing this action.
    /// Returns `nil` when the user manually exited Compare Mode after the action and should remain
    /// in single-frame mode (restoring only the frame's flag/selection).
    public func resolvedUndoStrip(
        targetURL: URL,
        currentCompareURLs: [URL],
        validURLs: Set<URL>
    ) -> (urls: [URL], focusIndex: Int)? {
        guard validURLs.contains(targetURL) else { return nil }

        if !currentCompareURLs.isEmpty {
            var restored = currentCompareURLs.filter { validURLs.contains($0) }
            if let existingIdx = restored.firstIndex(of: targetURL) {
                return (restored, existingIdx)
            }
            let insertIdx = max(0, min(focusIndexBefore, restored.count))
            restored.insert(targetURL, at: insertIdx)
            return (restored, insertIdx)
        }

        if exitedCompareAutomatically {
            let surviving = urlsBefore.filter { validURLs.contains($0) }
            guard !surviving.isEmpty else { return nil }
            let idx = surviving.firstIndex(of: targetURL)
                ?? max(0, min(focusIndexBefore, surviving.count - 1))
            return (surviving, idx)
        }

        return nil
    }

    /// Computes the compare strip URLs & focus index when redoing this action.
    /// Returns `nil` if Compare Mode should remain closed (or was manually exited).
    public func resolvedRedoStrip(
        targetURL: URL,
        currentCompareURLs: [URL],
        validURLs: Set<URL>
    ) -> (urls: [URL], focusIndex: Int, shouldExitCompare: Bool)? {
        guard !currentCompareURLs.isEmpty else { return nil }

        let wasRemoval = urlsBefore.contains(targetURL) && !urlsAfter.contains(targetURL)
        if exitedCompareAutomatically {
            return ([], 0, true)
        }
        var updated = currentCompareURLs.filter { validURLs.contains($0) }
        if wasRemoval {
            updated.removeAll { $0 == targetURL }
        }
        if updated.isEmpty {
            return ([], 0, true)
        }
        let nextFocus: Int
        if wasRemoval {
            nextFocus = max(0, min(focusIndexAfter, updated.count - 1))
        } else {
            nextFocus = updated.firstIndex(of: targetURL)
                ?? max(0, min(focusIndexAfter, updated.count - 1))
        }
        return (updated, nextFocus, false)
    }

    func pruning(_ removed: Set<URL>) -> CullCompareSnapshot {
        let filteredBefore = urlsBefore.filter { !removed.contains($0) }
        let filteredAfter = urlsAfter.filter { !removed.contains($0) }
        return CullCompareSnapshot(
            urlsBefore: filteredBefore,
            focusIndexBefore: min(focusIndexBefore, max(0, filteredBefore.count - 1)),
            urlsAfter: filteredAfter,
            focusIndexAfter: min(focusIndexAfter, max(0, filteredAfter.count - 1)),
            exitedCompareAutomatically: exitedCompareAutomatically
        )
    }
}

/// A single reversible Quick Culling / Compare Mode action.
public struct CullUndoEntry: Equatable, Sendable {
    public let url: URL
    public let operation: CullUndoOperation
    public let selectedURLAfter: URL?
    public let showedSummaryAfter: Bool
    public let compareSnapshot: CullCompareSnapshot?

    public init(
        url: URL,
        operation: CullUndoOperation,
        selectedURLAfter: URL? = nil,
        showedSummaryAfter: Bool = false,
        compareSnapshot: CullCompareSnapshot? = nil
    ) {
        self.url = url
        self.operation = operation
        self.selectedURLAfter = selectedURLAfter
        self.showedSummaryAfter = showedSummaryAfter
        self.compareSnapshot = compareSnapshot
    }
}

/// Bounded in-memory undo/redo stack for Quick Culling and Compare Mode (scoped per active roll).
public struct CullingUndoHistory: Equatable, Sendable {
    public static let defaultMaxSteps = 50

    public let maxSteps: Int
    private var undoStack: [CullUndoEntry] = []
    private var redoStack: [CullUndoEntry] = []

    public init(maxSteps: Int = CullingUndoHistory.defaultMaxSteps) {
        self.maxSteps = max(1, maxSteps)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }
    public var peekUndo: CullUndoEntry? { undoStack.last }
    public var peekRedo: CullUndoEntry? { redoStack.last }

    /// Records a new culling action onto the undo stack and clears any stale redo branch.
    public mutating func record(_ entry: CullUndoEntry) {
        undoStack.append(entry)
        if undoStack.count > maxSteps {
            undoStack.removeFirst(undoStack.count - maxSteps)
        }
        redoStack.removeAll()
    }

    /// Pops the most recent valid undoable action (skipping any entries whose URL is no longer in `validURLs`)
    /// and pushes it onto the redo stack.
    public mutating func popUndo(validURLs: Set<URL>) -> CullUndoEntry? {
        while let entry = undoStack.popLast() {
            if validURLs.contains(entry.url) {
                redoStack.append(entry)
                if redoStack.count > maxSteps {
                    redoStack.removeFirst(redoStack.count - maxSteps)
                }
                return entry
            }
        }
        return nil
    }

    /// Pops the most recent valid redoable action (skipping any entries whose URL is no longer in `validURLs`)
    /// and pushes it back onto the undo stack.
    public mutating func popRedo(validURLs: Set<URL>) -> CullUndoEntry? {
        while let entry = redoStack.popLast() {
            if validURLs.contains(entry.url) {
                undoStack.append(entry)
                if undoStack.count > maxSteps {
                    undoStack.removeFirst(undoStack.count - maxSteps)
                }
                return entry
            }
        }
        return nil
    }

    /// Drops entries referencing removed/trashed URLs and cleans removed URLs from compare snapshots.
    public mutating func prune(removing removedURLs: Set<URL>) {
        guard !removedURLs.isEmpty else { return }
        undoStack = undoStack.compactMap { entry in
            guard !removedURLs.contains(entry.url) else { return nil }
            let cleanedAfter = entry.selectedURLAfter.flatMap { removedURLs.contains($0) ? nil : $0 }
            let cleanedCompare = entry.compareSnapshot?.pruning(removedURLs)
            return CullUndoEntry(
                url: entry.url,
                operation: entry.operation,
                selectedURLAfter: cleanedAfter,
                showedSummaryAfter: entry.showedSummaryAfter,
                compareSnapshot: cleanedCompare
            )
        }
        redoStack = redoStack.compactMap { entry in
            guard !removedURLs.contains(entry.url) else { return nil }
            let cleanedAfter = entry.selectedURLAfter.flatMap { removedURLs.contains($0) ? nil : $0 }
            let cleanedCompare = entry.compareSnapshot?.pruning(removedURLs)
            return CullUndoEntry(
                url: entry.url,
                operation: entry.operation,
                selectedURLAfter: cleanedAfter,
                showedSummaryAfter: entry.showedSummaryAfter,
                compareSnapshot: cleanedCompare
            )
        }
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
