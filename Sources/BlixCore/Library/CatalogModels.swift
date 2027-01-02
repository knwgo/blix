import Foundation

public enum PickFlag: String, Codable, CaseIterable, Sendable {
    case unflagged
    case picked
    case rejected
}

public enum FlagFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case picked
    case unflagged
    case rejected

    public var id: String { rawValue }
}

public struct PhotoRecord: Codable, Equatable, Sendable {
    public var filePath: String
    public var flag: PickFlag
    public var rating: Int
    public var edits: EditParameters
    public var isPrinted: Bool
    public var lastModified: Date

    public init(
        filePath: String,
        flag: PickFlag = .unflagged,
        rating: Int = 0,
        edits: EditParameters = EditParameters(),
        isPrinted: Bool = false,
        lastModified: Date = Date()
    ) {
        self.filePath = filePath
        self.flag = flag
        self.rating = max(0, min(5, rating))
        self.edits = edits
        self.isPrinted = isPrinted
        self.lastModified = lastModified
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.filePath = try c.decode(String.self, forKey: .filePath)
        self.flag = try c.decodeIfPresent(PickFlag.self, forKey: .flag) ?? .unflagged
        self.rating = max(0, min(5, try c.decodeIfPresent(Int.self, forKey: .rating) ?? 0))
        self.edits = try c.decodeIfPresent(EditParameters.self, forKey: .edits) ?? EditParameters()
        self.isPrinted = try c.decodeIfPresent(Bool.self, forKey: .isPrinted) ?? false
        self.lastModified = try c.decodeIfPresent(Date.self, forKey: .lastModified) ?? Date()
    }

    public var hasEdits: Bool {
        edits != EditParameters()
    }
}

public struct LibraryFilter: Equatable, Sendable {
    public var flagFilter: FlagFilter
    public var minRating: Int
    public var searchText: String

    public init(
        flagFilter: FlagFilter = .all,
        minRating: Int = 0,
        searchText: String = ""
    ) {
        self.flagFilter = flagFilter
        self.minRating = minRating
        self.searchText = searchText
    }

    public func matches(_ item: FilmFrame) -> Bool {
        switch flagFilter {
        case .all: break
        case .picked: if item.flag != .picked { return false }
        case .unflagged: if item.flag != .unflagged { return false }
        case .rejected: if item.flag != .rejected { return false }
        }

        if minRating > 0 && item.rating < minRating {
            return false
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty
            && !item.fileName.localizedCaseInsensitiveContains(q)
            && !item.frameCode.localizedCaseInsensitiveContains(q) {
            return false
        }
        return true
    }
}

/// Mutually exclusive Darkroom processing stages across non-rejected frames.
/// Partitions every available frame cleanly (`unedited + editedPendingPrint + printed == availableCount`)
/// and maps 1:1 to the dual-segment Darkroom progress bar.
public enum DarkroomProcessFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case unedited            // !hasEdits && !isPrinted
    case editedPendingPrint  // hasEdits && !isPrinted
    case printed             // isPrinted

    public var id: String { rawValue }
}

/// Pick flag subset valid inside Darkroom (rejected frames are always excluded).
public enum DarkroomFlagFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case picked
    case unflagged

    public var id: String { rawValue }
}

/// Dedicated Darkroom filter decoupled from the Light Table's culling filter.
public struct DarkroomFilter: Equatable, Sendable {
    public var processFilter: DarkroomProcessFilter
    public var flagFilter: DarkroomFlagFilter
    public var minRating: Int

    public init(
        processFilter: DarkroomProcessFilter = .all,
        flagFilter: DarkroomFlagFilter = .all,
        minRating: Int = 0
    ) {
        self.processFilter = processFilter
        self.flagFilter = flagFilter
        self.minRating = max(0, min(5, minRating))
    }

    public var isActive: Bool {
        processFilter != .all || flagFilter != .all || minRating > 0
    }

    public func matches(_ item: FilmFrame) -> Bool {
        guard item.flag != .rejected else { return false }

        switch processFilter {
        case .all:
            break
        case .unedited:
            if item.hasEdits || item.isPrinted { return false }
        case .editedPendingPrint:
            if !item.hasEdits || item.isPrinted { return false }
        case .printed:
            if !item.isPrinted { return false }
        }

        switch flagFilter {
        case .all:
            break
        case .picked:
            if item.flag != .picked { return false }
        case .unflagged:
            if item.flag != .unflagged { return false }
        }

        if minRating > 0 && item.rating < minRating {
            return false
        }
        return true
    }
}

public struct FilmFrame: Identifiable, Sendable {
    public let id: URL
    public let url: URL
    public let fileName: String
    public let frameNumber: Int
    public var flag: PickFlag
    public var rating: Int
    public var hasEdits: Bool
    public var isPrinted: Bool
    public var metadata: RAWMetadata?

    public init(
        url: URL,
        frameNumber: Int,
        flag: PickFlag = .unflagged,
        rating: Int = 0,
        hasEdits: Bool = false,
        isPrinted: Bool = false,
        metadata: RAWMetadata? = nil
    ) {
        self.id = url
        self.url = url
        self.fileName = url.lastPathComponent
        self.frameNumber = frameNumber
        self.flag = flag
        self.rating = rating
        self.hasEdits = hasEdits
        self.isPrinted = isPrinted
        self.metadata = metadata
    }

    /// 35mm-style frame code, e.g. "01A", "12A"
    public var frameCode: String {
        String(format: "%02dA", frameNumber)
    }

    /// Uppercase 35mm rebate secondary stamp for undeveloped/original RAW frames,
    /// e.g. "NEF  ISO 400" (or "NEF  RAW" when EXIF ISO is unavailable).
    public func rawRebateStamp(iso: Int?) -> String {
        let rawExt = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let formatCode = rawExt.isEmpty ? "RAW" : rawExt
        if let iso, iso > 0 {
            return "\(formatCode)  ISO \(iso)"
        }
        return formatCode == "RAW" ? "RAW" : "\(formatCode)  RAW"
    }
}

public struct FilmRoll: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var folderPath: String
    public var addedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        folderPath: String,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.folderPath = folderPath
        self.addedAt = addedAt
    }

    public var folderURL: URL {
        URL(fileURLWithPath: folderPath).standardizedFileURL
    }

    public var isAvailable: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: folderPath, isDirectory: &isDir) && isDir.boolValue
    }
}
