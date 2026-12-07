import AppKit
import XCTest
import OilFindCore
@testable import OilFindApp

final class LauncherTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OilFindLauncher-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func preferences() throws -> UserDefaults {
        let suite = "OilFindLauncher-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func event(_ key: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                         context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
    }

    private func waitFor(_ condition: @escaping () -> Bool, line: UInt = #line) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 4), .completed, line: line)
    }

    func testLauncherUsesOnlyFourCategoriesForMouseAndKeyboard() throws {
        _ = NSApplication.shared
        let root = try fixture(), defaults = try preferences(), pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let launcher = Launcher(directory: root.appendingPathComponent("state"), pasteboard: pasteboard, defaults: defaults, home: root)
        let controller = SearchViewController(snapshot: true, preferences: defaults, launcher: launcher)
        let navigation = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? LauncherNavigation }.first)
        let categories = try XCTUnwrap(navigation.subviews.compactMap { $0 as? NSSegmentedControl }.first)
        XCTAssertEqual(categories.segmentCount, 4)
        XCTAssertEqual((0..<4).map { categories.label(forSegment: $0) },
                       ["finder", "applications", "clipboard", "favorites"].map { L10n.text("launcher." + $0) })
        XCTAssertEqual(categories.selectedSegment, 0)

        controller.searchField.text = "report kind:doc"
        controller.startSearch()
        XCTAssertFalse(controller.filters.isHidden)
        XCTAssertEqual(controller.filters.subviews.count, 1)
        controller.filters.select(1)
        XCTAssertNil(controller.filters.options.kind)
        XCTAssertFalse(controller.handleKey(event("5", code: 23, flags: .command)))

        XCTAssertTrue(controller.handleKey(event("\t", code: 48)))
        XCTAssertEqual(launcher.category, .applications)
        XCTAssertTrue(controller.handleKey(event("\t", code: 48, flags: .shift)))
        XCTAssertEqual(launcher.category, .finder)
        XCTAssertEqual(controller.searchField.text, "report kind:doc")
        XCTAssertTrue(controller.handleKey(event("4", code: 21, flags: .command)))
        XCTAssertEqual(launcher.category, .favorites)
        XCTAssertTrue(controller.handleKey(event("\t", code: 48, flags: .control)))
        XCTAssertEqual(launcher.category, .finder)

        categories.selectedSegment = LauncherCategory.clipboard.rawValue
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(categories.action), to: categories.target, from: categories))
        XCTAssertEqual(launcher.category, .clipboard)
    }

    func testFinderHomeAndFolderNavigationPreserveIndexedSyntax() throws {
        _ = NSApplication.shared
        let root = try fixture()
        let home = root.appendingPathComponent("Home", isDirectory: true)
        let folder = home.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let report = folder.appendingPathComponent("Café Report.txt")
        let photo = folder.appendingPathComponent("Report.png")
        try Data().write(to: report)
        try Data().write(to: photo)
        let defaults = try preferences(), pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let launcher = Launcher(directory: root.appendingPathComponent("state"), pasteboard: pasteboard, defaults: defaults, home: home)
        let controller = SearchViewController(snapshot: true, preferences: defaults, launcher: launcher)
        controller.pasteboard = pasteboard
        let config = IndexConfig(rootPath: home.path, indexSystemDirs: true)
        let store = IndexStore(scan: try XCTUnwrap(Scanner(config: config, threads: 1).run()), config: config)
        controller.additionalSources = { [SearchSource(id: "startup", displayName: "", isOnline: true, store: store)] }
        _ = controller.view
        controller.panelWillShow()
        waitFor { controller.results.result?.index(additionalID: "launcher-file:" + folder.standardizedFileURL.path) != nil }
        let homeResult = try XCTUnwrap(controller.results.result)
        controller.results.select(try XCTUnwrap(homeResult.index(additionalID: "launcher-file:" + folder.standardizedFileURL.path)))
        XCTAssertTrue(controller.handleKey(event("\r", code: 36, flags: .option)))
        waitFor { controller.results.result?.count == 2 }
        controller.searchField.text = "cafe REPORT"
        controller.startSearch()
        waitFor { controller.results.selectedAdditional?.id == "launcher-file:" + report.standardizedFileURL.path && controller.results.result?.count == 1 }
        XCTAssertTrue(controller.handleKey(event("c", code: 8, flags: [.command, .option])))
        XCTAssertEqual(pasteboard.string(forType: .string), report.standardizedFileURL.path)
        XCTAssertTrue(controller.handleKey(event("c", code: 8, flags: [.command, .shift])))
        XCTAssertEqual(pasteboard.string(forType: .string), report.lastPathComponent)
        XCTAssertTrue(controller.handleKey(event("", code: 123, flags: .option)))
        XCTAssertNil(launcher.folder)
        controller.searchField.text = "Report ext:txt"
        controller.startSearch()
        waitFor { controller.results.selectedItem?.name == report.lastPathComponent }
        XCTAssertEqual(controller.results.result?.count, 1)
        XCTAssertEqual(controller.results.result?.isLauncher, false)
    }

    func testApplicationsAndFavoritesKeyboardActions() throws {
        _ = NSApplication.shared
        let root = try fixture(), defaults = try preferences(), pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let app = root.appendingPathComponent("Fixture Editor.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let data = root.appendingPathComponent("state", isDirectory: true)
        let launcher = Launcher(directory: data, pasteboard: pasteboard, defaults: defaults, home: root, applicationRoots: [root])
        let controller = SearchViewController(snapshot: true, preferences: defaults, launcher: launcher)
        _ = controller.view
        var opened: URL?
        controller.openURL = { opened = $0; return true }
        XCTAssertTrue(controller.handleKey(event("2", code: 19, flags: .control)))
        controller.searchField.text = "fixture editor"
        controller.startSearch()
        waitFor { controller.results.selectedAdditional?.id == "launcher-file:" + app.standardizedFileURL.path }
        XCTAssertTrue(controller.handleKey(event("\r", code: 36)))
        XCTAssertEqual(opened?.path, app.standardizedFileURL.path)
        XCTAssertTrue(controller.handleKey(event("d", code: 2, flags: .command)))
        XCTAssertEqual(LauncherFavorites(directory: data).paths, [app.standardizedFileURL.path])
        XCTAssertTrue(controller.handleKey(event("4", code: 21, flags: .control)))
        XCTAssertEqual(controller.searchField.text, "")
        waitFor { controller.results.result?.count == 1 }
        XCTAssertTrue(controller.handleKey(event("d", code: 2, flags: .command)))
        waitFor { controller.results.result?.count == 0 }
        XCTAssertTrue(LauncherFavorites(directory: data).paths.isEmpty)
        XCTAssertTrue(controller.handleKey(event("2", code: 19, flags: .control)))
        XCTAssertEqual(controller.searchField.text, "fixture editor")
    }

    func testClipboardCapturePrivacyReplayDeletionAndPersistence() throws {
        _ = NSApplication.shared
        let root = try fixture(), defaults = try preferences(), pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(directory: root.appendingPathComponent("state"), pasteboard: pasteboard, defaults: defaults)
        func copy(_ text: String, concealed: Bool = false) {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if concealed { item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
            history.poll()
        }
        copy("sample")
        let originalID = try XCTUnwrap(history.entries.first?.id)
        copy("concealed", concealed: true)
        history.setRecording(false)
        copy("paused")
        history.setRecording(true)
        history.poll()
        XCTAssertEqual(history.entries.map(\.id), [originalID])
        copy("another entry")
        XCTAssertTrue(history.copy(originalID))
        XCTAssertEqual(pasteboard.string(forType: .string), "sample")
        XCTAssertEqual(history.entries.first?.id, originalID)
        history.stop()
        let restored = ClipboardHistory(directory: root.appendingPathComponent("state"), pasteboard: pasteboard, defaults: defaults)
        XCTAssertEqual(restored.entries, history.entries)
        restored.remove(originalID)
        XCTAssertEqual(restored.entries.count, 1)
        restored.clear()
        restored.stop()
        XCTAssertTrue(ClipboardHistory(directory: root.appendingPathComponent("state"), pasteboard: pasteboard, defaults: defaults).entries.isEmpty)
    }

    func testClipboardFilteringPreviewCopyAndDeleteInPanel() throws {
        _ = NSApplication.shared
        let root = try fixture(), defaults = try preferences(), pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let launcher = Launcher(directory: root.appendingPathComponent("state"), pasteboard: pasteboard, defaults: defaults, home: root)
        defer { launcher.clipboard.stop() }
        launcher.clipboard.record(.text("Meeting agenda\nLine two"))
        launcher.clipboard.record(.text("Another item"))
        let controller = SearchViewController(snapshot: true, preferences: defaults, launcher: launcher)
        _ = controller.view
        XCTAssertTrue(controller.handleKey(event("3", code: 20, flags: .control)))
        controller.searchField.text = "line agenda"
        controller.startSearch()
        waitFor { controller.results.result?.count == 1 }
        XCTAssertTrue(controller.handleKey(event("y", code: 16, flags: .command)))
        XCTAssertEqual(controller.view.subviews.compactMap { $0 as? LauncherClipboardPreview }.first?.isHidden, false)
        XCTAssertTrue(controller.handleKey(event("\u{1b}", code: 53)))
        XCTAssertEqual(controller.view.subviews.compactMap { $0 as? LauncherClipboardPreview }.first?.isHidden, true)
        XCTAssertTrue(controller.handleKey(event("\r", code: 36)))
        XCTAssertEqual(pasteboard.string(forType: .string), "Meeting agenda\nLine two")
        XCTAssertTrue(controller.handleKey(event("\u{7f}", code: 51, flags: .command)))
        waitFor { controller.results.result?.count == 0 }
        XCTAssertEqual(launcher.clipboard.entries.first?.payload, .text("Another item"))
    }

    func testBoundedClipboardAndLargeCatalogFilteringPerformance() {
        var history = ClipboardEntries()
        for i in 0..<250 { history.record(.text("Entry \(i)")) }
        XCTAssertEqual(history.entries.count, ClipboardEntries.maximumEntries)
        XCTAssertFalse(history.record(.image(Data(count: ClipboardEntries.maximumItemBytes + 1), type: "public.png")))
        for i in 1...8 { history.record(.image(Data(repeating: UInt8(i), count: ClipboardEntries.maximumItemBytes), type: "public.png")) }
        XCTAssertEqual(history.entries.count, 4)
        let names = (0..<20_000).map { "Résumé \($0).txt" }
        let terms = LauncherFilter.terms("resume 19999")
        measure {
            XCTAssertEqual(names.filter { LauncherFilter.matches(terms, in: [$0]) }, ["Résumé 19999.txt"])
        }
    }
}
