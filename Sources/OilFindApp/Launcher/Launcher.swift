import AppKit
import OilFindCore

enum LauncherItem {
    case file(LauncherFile)
    case clipboard(ClipboardEntry)

    var id: String {
        switch self {
        case .file(let file): return "launcher-file:" + file.url.path
        case .clipboard(let entry): return "launcher-clipboard:" + entry.id.uuidString
        }
    }

    func matches(_ terms: [String]) -> Bool {
        guard !terms.isEmpty else { return true }
        switch self {
        case .file(let file):
            return LauncherFilter.matches(terms, in: [file.name, file.url.path])
        case .clipboard(let entry):
            switch entry.payload {
            case .text(let text): return LauncherFilter.matches(terms, in: [text])
            case .files(let urls): return LauncherFilter.matches(terms, in: urls.map(\.path))
            case .image: return LauncherFilter.matches(terms, in: [L10n.text("launcher.image"), "PNG", "TIFF"])
            }
        }
    }

    func displayItem() -> AdditionalSearchItem {
        switch self {
        case .file(let file):
            let location = file.isApplication ? L10n.text("meta.app") : file.isFolder ? L10n.text("meta.folder") : ""
            let path = Presentation.abbreviate(path: file.url.path, home: NSHomeDirectory())
            return AdditionalSearchItem(launcher: self, title: file.name, detail: path, location: location,
                                        modified: file.modified, symbol: file.isFolder ? "folder" : "doc")
        case .clipboard(let entry):
            let title: String, detail: String, symbol: String
            switch entry.payload {
            case .text(let text):
                title = String(text.prefix(180)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                detail = L10n.text("launcher.text"); symbol = "doc.on.clipboard"
            case .files(let urls):
                title = String(urls.map(\.lastPathComponent).joined(separator: ", ").prefix(180))
                detail = String((urls.first?.path ?? "").prefix(240)); symbol = "doc.on.doc"
            case .image:
                title = L10n.text("launcher.image"); detail = ""; symbol = "photo"
            }
            let format = ByteCountFormatter.string(fromByteCount: Int64(entry.payload.byteCount), countStyle: .file)
            return AdditionalSearchItem(launcher: self, title: title.isEmpty ? detail : title, detail: detail, location: format,
                                        modified: entry.copiedAt, symbol: symbol)
        }
    }
}

final class Launcher {
    let favorites: LauncherFavorites
    let clipboard: ClipboardHistory
    private let home: URL
    private let applicationRoots: [URL]
    private let queue = DispatchQueue(label: "com.oiloil.find.launcher.catalog", qos: .userInitiated)
    private var folderCache: (url: URL, files: [LauncherFile])?
    private var applicationCache: [LauncherFile]?
    private var homeCache: [LauncherFile]?
    private var favoritesCache: (paths: [String], files: [LauncherFile])?
    private(set) var category: LauncherCategory = .finder
    private(set) var folder: URL?
    private var folderTrail: [URL] = []
    private var queryByCategory: [LauncherCategory: String] = [:]

    init(directory: URL = LauncherLocalFile.directory, pasteboard: NSPasteboard = .general, defaults: UserDefaults = .standard,
         home: URL = FileManager.default.homeDirectoryForCurrentUser, applicationRoots: [URL]? = nil) {
        self.home = home
        self.applicationRoots = applicationRoots ?? [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]
        favorites = LauncherFavorites(directory: directory)
        clipboard = ClipboardHistory(directory: directory, pasteboard: pasteboard, defaults: defaults)
    }

    func select(_ next: LauncherCategory, currentQuery: String) -> String {
        queryByCategory[category] = currentQuery
        category = next
        return queryByCategory[next] ?? ""
    }

    func browse(_ url: URL) {
        let url = url.standardizedFileURL
        guard folder != url else { return }
        if let folder { folderTrail.append(folder) }
        folder = url
        folderCache = nil
    }

    func goBack() {
        folder = folderTrail.popLast()
        folderCache = nil
    }

    func goHome() {
        folder = nil
        folderTrail.removeAll()
        folderCache = nil
    }

    func invalidateCatalog() {
        homeCache = nil
        folderCache = nil
        applicationCache = nil
        favoritesCache = nil
    }

    func fetch(query: String, sources: [SearchSource], isCurrent: @escaping () -> Bool, completion: @escaping ([LauncherItem]) -> Void) {
        let category = category, folder = folder, paths = favorites.paths
        let entries = category == .clipboard ? clipboard.entries : []
        let terms = LauncherFilter.terms(query)
        let load: () -> [LauncherFile]
        let cache: (([LauncherFile]) -> Void)?
        switch category {
        case .finder:
            if let folder {
                let cached = folderCache.flatMap { $0.url == folder ? $0.files : nil }
                load = { cached ?? LauncherCatalog.contents(of: folder) }
                cache = cached == nil ? { [weak self] in self?.folderCache = (folder, $0) } : nil
            } else {
                let cached = homeCache
                load = { [home] in cached ?? LauncherCatalog.finderHome(home) }
                cache = cached == nil ? { [weak self] in self?.homeCache = $0 } : nil
            }
        case .applications:
            let cached = applicationCache
            let running = cached == nil ? NSWorkspace.shared.runningApplications.compactMap(\.bundleURL) : []
            let roots = applicationRoots
            load = {
                if let cached { return cached }
                let appQuery = Query.parse("kind:app")
                let indexed = sources.filter(\.isOnline).flatMap { source -> [URL] in
                    guard let result = Searcher.search(appQuery, in: source.store, isCancelled: { !isCurrent() }) else { return [] }
                    return source.store.read {
                        result.items.filter(source.store.isLive).map { URL(fileURLWithPath: source.store.path($0)) }
                    }
                }
                return LauncherCatalog.applications(in: roots, running: running + indexed)
            }
            cache = cached == nil ? { [weak self] in self?.applicationCache = $0 } : nil
        case .favorites:
            let cached = favoritesCache.flatMap { $0.paths == paths ? $0.files : nil }
            load = { cached ?? paths.map { LauncherFile(URL(fileURLWithPath: $0)) } }
            cache = cached == nil ? { [weak self] in self?.favoritesCache = (paths, $0) } : nil
        case .clipboard:
            load = { [] }
            cache = nil
        }
        queue.async {
            guard isCurrent() else { return }
            let files = load()
            let candidates = category == .clipboard ? entries.map(LauncherItem.clipboard) : files.map(LauncherItem.file)
            var rows: [LauncherItem] = []
            rows.reserveCapacity(candidates.count)
            for candidate in candidates {
                guard isCurrent() else { return }
                if candidate.matches(terms) { rows.append(candidate) }
            }
            let filtered = rows
            DispatchQueue.main.async {
                guard isCurrent() else { return }
                cache?(files)
                completion(filtered)
            }
        }
    }
}
