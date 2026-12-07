import Foundation

enum LauncherCategory: Int, CaseIterable {
    case finder, applications, clipboard, favorites

    var key: String {
        switch self {
        case .finder: return "finder"
        case .applications: return "applications"
        case .clipboard: return "clipboard"
        case .favorites: return "favorites"
        }
    }
}

enum LauncherFilter {
    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ terms: [String], in fields: [String]) -> Bool {
        terms.allSatisfy { term in fields.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil } }
    }
}

struct LauncherFile {
    let url: URL
    let name: String
    let modified: Date
    let isFolder: Bool

    static let resourceKeys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .localizedNameKey, .contentModificationDateKey]

    init(_ url: URL) {
        self.url = url.standardizedFileURL
        let values = try? url.resourceValues(forKeys: Self.resourceKeys)
        name = values?.localizedName ?? self.url.lastPathComponent
        modified = values?.contentModificationDate ?? .distantPast
        isFolder = values?.isDirectory == true && values?.isPackage != true && !Self.isApplication(url)
    }

    var isApplication: Bool { Self.isApplication(url) }
    private static func isApplication(_ url: URL) -> Bool {
        url.pathExtension.caseInsensitiveCompare("app") == .orderedSame
    }
}

enum LauncherCatalog {
    static func finderHome(_ home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [LauncherFile] {
        let manager = FileManager.default
        let common = [home] + ["Desktop", "Documents", "Downloads", "Pictures", "Music", "Movies"].map { home.appendingPathComponent($0, isDirectory: true) }
        let shortcuts = (common + [URL(fileURLWithPath: "/Applications", isDirectory: true)]).filter { manager.fileExists(atPath: $0.path) }
        let recentRoots = ["Desktop", "Documents", "Downloads"].map { home.appendingPathComponent($0, isDirectory: true) } + [home]
        let reserved = Set(shortcuts.map(\.path))
        let recent = recentRoots.flatMap { rawContents(of: $0) }
            .filter { !reserved.contains($0.path) && $0.lastPathComponent != "Library" }
            .map(LauncherFile.init).sorted { $0.modified > $1.modified }
        return shortcuts.map(LauncherFile.init) + Array(recent.prefix(32))
    }

    private static func rawContents(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(LauncherFile.resourceKeys), options: .skipsHiddenFiles)) ?? []
    }

    static func contents(of directory: URL) -> [LauncherFile] {
        rawContents(of: directory).map(LauncherFile.init).sorted {
            if $0.isFolder != $1.isFolder { return $0.isFolder }
            return nameOrder($0, $1)
        }
    }

    static func applications(in roots: [URL], running: [URL] = []) -> [LauncherFile] {
        let manager = FileManager.default
        var paths: Set<String> = []
        var files: [LauncherFile] = []
        func add(_ url: URL) {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            var directory: ObjCBool = false
            guard manager.fileExists(atPath: path, isDirectory: &directory), directory.boolValue,
                  url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
                  paths.insert(path).inserted else { return }
            files.append(LauncherFile(url))
        }
        for root in roots {
            guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: Array(LauncherFile.resourceKeys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator where url.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
                enumerator.skipDescendants()
                add(url)
            }
        }
        running.forEach(add)
        return files.sorted(by: nameOrder)
    }

    private static func nameOrder(_ lhs: LauncherFile, _ rhs: LauncherFile) -> Bool {
        let order = lhs.name.localizedStandardCompare(rhs.name)
        return order == .orderedSame ? lhs.url.path < rhs.url.path : order == .orderedAscending
    }
}

struct LauncherLocalFile {
    let url: URL

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Oil Find/Launcher", isDirectory: true)
    }

    func load<Value: Decodable>(_ type: Value.Type, fallback: Value) -> Value {
        guard let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(type, from: data) else { return fallback }
        return value
    }

    func save<Value: Encodable>(_ value: Value) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}

final class LauncherFavorites {
    private let file: LauncherLocalFile
    private(set) var paths: [String]

    init(directory: URL) {
        file = LauncherLocalFile(url: directory.appendingPathComponent("favorites.json"))
        var seen: Set<String> = []
        paths = file.load([String].self, fallback: []).filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }

    func contains(_ url: URL) -> Bool { paths.contains(url.standardizedFileURL.path) }

    func toggle(_ url: URL) throws {
        let path = url.standardizedFileURL.path
        var next = paths
        if let index = next.firstIndex(of: path) { next.remove(at: index) }
        else { next.insert(path, at: 0) }
        try file.save(next)
        paths = next
    }
}
