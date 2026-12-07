import Foundation

struct ClipboardEntry: Codable, Equatable {
    enum Payload: Codable, Equatable {
        case text(String)
        case image(Data, type: String)
        case files([URL])

        var byteCount: Int {
            switch self {
            case .text(let text): return text.utf8.count
            case .image(let data, _): return data.count
            case .files(let urls): return urls.reduce(0) { $0 + $1.absoluteString.utf8.count }
            }
        }
    }

    let id: UUID
    let copiedAt: Date
    let payload: Payload
}

struct ClipboardEntries {
    static let maximumItemBytes = 2 * 1024 * 1024
    static let maximumStoredBytes = 8 * 1024 * 1024
    static let maximumEntries = 200
    private(set) var entries: [ClipboardEntry]

    init(_ entries: [ClipboardEntry] = []) {
        self.entries = Self.bounded(entries)
    }

    @discardableResult
    mutating func record(_ payload: ClipboardEntry.Payload, now: Date = Date()) -> Bool {
        guard payload.byteCount > 0, payload.byteCount <= Self.maximumItemBytes else { return false }
        if entries.first?.payload == payload { return false }
        let previous = entries.first { $0.payload == payload }
        let entry = ClipboardEntry(id: previous?.id ?? UUID(), copiedAt: now, payload: payload)
        entries = Self.bounded([entry] + entries.filter { $0.id != entry.id })
        return true
    }

    mutating func remove(_ id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries.remove(at: index)
        return true
    }

    mutating func clear() -> Bool {
        guard !entries.isEmpty else { return false }
        entries.removeAll()
        return true
    }

    private static func bounded(_ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        var bytes = 0
        var kept: [ClipboardEntry] = []
        for entry in entries {
            let size = entry.payload.byteCount
            guard size > 0, size <= maximumItemBytes else { continue }
            guard kept.count < maximumEntries, bytes + size <= maximumStoredBytes else { break }
            kept.append(entry)
            bytes += size
        }
        return kept
    }
}
