// Forel - A native macOS file-automation app
// Copyright (C) 2026  Lab421
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import Testing
import Foundation
import CoreText
@testable import ForelCore

@Suite struct OnboardingRecipeTests {
    /// A fake home with Downloads and Desktop, and the recipe rules on them,
    /// in the order the welcome flow installs them.
    private struct Setup {
        let home = TempDir()
        let downloads: String
        let desktop: String
        let invoices: Rule
        let screenshots: Rule
        let byKind: Rule

        init() {
            downloads = home.dir("Downloads")
            desktop = home.dir("Desktop")
            invoices = OnboardingRecipe.invoices.makeRule(folderId: "downloads", destination: OnboardingRecipe.invoices.defaultDestination(home: home.path))
            screenshots = OnboardingRecipe.screenshots.makeRule(folderId: "desktop", destination: OnboardingRecipe.screenshots.defaultDestination(home: home.path))
            byKind = OnboardingRecipe.downloadsByKind.makeRule(folderId: "downloads", destination: OnboardingRecipe.downloadsByKind.defaultDestination(home: home.path))
        }

        var downloadRules: [Rule] { [invoices, byKind] }

        func path(_ relative: String) -> String {
            (home.path as NSString).appendingPathComponent(relative)
        }

        /// The `{year}` / `{month}` folders the files land in, from their
        /// creation date like the destination tokens.
        func dated(_ file: String, _ format: (DateComponents) -> String) -> String {
            let created = (try? FileManager.default.attributesOfItem(atPath: file)[.creationDate] as? Date) ?? Date()
            return format(Calendar.current.dateComponents([.year, .month], from: created))
        }

        /// A downloaded invoice, a zip, a folder, and a screenshot.
        func populate() -> (invoice: String, zip: String, folder: String, screenshot: String) {
            let invoice = (downloads as NSString).appendingPathComponent("order-1234.pdf")
            makeTextPDF(at: invoice, text: "Invoice total 1234 EUR")
            let zip = home.file("Downloads/photos.zip", contents: "zip")
            let folder = home.dir("Downloads/Project")
            let screenshot = home.file("Desktop/Capture d’écran 2026-11-28 à 10.00.00.png", contents: "png")
            return (invoice, zip, folder, screenshot)
        }
    }

    @Test func everyRecipeIsAValidFreeRule() throws {
        let setup = Setup()
        for rule in [setup.invoices, setup.screenshots, setup.byKind] {
            #expect(RuleValidator.validate(rule.conditions).isEmpty)
            #expect(RuleValidator.validate(rule.actions).isEmpty)
            #expect(FreePlan.requiredFeature(for: rule) == nil)
            #expect(rule.enabled)
            #expect(rule.recursionDepth == 0)
            #expect(rule.conditions.allSatisfy { $0.ruleId == rule.id })
            #expect(rule.actions.allSatisfy { $0.ruleId == rule.id })
        }
    }

    @Test func recipesFitTheFreeFolderAllowanceAndRoundTrip() throws {
        let setup = Setup()
        let db = try Database(path: ":memory:")
        let downloads = WatchedFolder(path: setup.downloads)
        let desktop = WatchedFolder(path: setup.desktop)
        try db.insertFolder(downloads, isPro: false)
        try db.insertFolder(desktop, isPro: false)
        let rules = [
            OnboardingRecipe.invoices.makeRule(folderId: downloads.id, destination: OnboardingRecipe.invoices.defaultDestination(home: setup.home.path)),
            OnboardingRecipe.downloadsByKind.makeRule(folderId: downloads.id, destination: OnboardingRecipe.downloadsByKind.defaultDestination(home: setup.home.path)),
            OnboardingRecipe.screenshots.makeRule(folderId: desktop.id, destination: OnboardingRecipe.screenshots.defaultDestination(home: setup.home.path)),
        ]
        for rule in rules { try db.insertRule(rule, isPro: false) }

        let stored = try db.executionRules(folderID: downloads.id, isPro: false)
        #expect(stored.map(\.id) == [rules[0].id, rules[1].id])
        #expect(stored[0].conditions == rules[0].conditions)
        #expect(stored[0].actions == rules[0].actions)
        #expect(try db.executionRules(folderID: desktop.id, isPro: false).map(\.id) == [rules[2].id])
    }

    @Test func screenshotNamesMatchInEveryLanguage() {
        let setup = Setup()
        let names = [
            "Screenshot 2026-11-28 at 10.00.00.png",
            "Screen Shot 2019-01-01 at 09.00.00.png",
            "Capture d’écran 2026-11-28 à 10.00.00.png",
            "Capture d'écran 2026-11-28 à 10.00.00.png",
            "Captura de pantalla 2026-11-28 a las 10.00.00.png",
            "Bildschirmfoto 2026-11-28 um 10.00.00.png",
        ]
        for name in names {
            let file = setup.home.file("Desktop/\(name)", contents: "png")
            #expect(RuleEngine.previewFile(path: file, depth: 0, rules: [setup.screenshots]) != nil, "\(name)")
        }
        for name in ["photo.png", "Screenshot notes.txt", "My Screenshot.png"] {
            let file = setup.home.file("Desktop/\(name)", contents: "x")
            #expect(RuleEngine.previewFile(path: file, depth: 0, rules: [setup.screenshots]) == nil, "\(name)")
        }
    }

    @Test func invoiceTextMatchesInEveryLanguageButNotOtherPDFs() {
        let setup = Setup()
        for (index, text) in ["Invoice #12", "RECEIPT", "Facture n° 3", "Reçu de paiement", "Factura 7", "Recibo", "Rechnung 2026", "Quittung"].enumerated() {
            let pdf = (setup.downloads as NSString).appendingPathComponent("doc\(index).pdf")
            makeTextPDF(at: pdf, text: text)
            #expect(RuleEngine.previewFile(path: pdf, depth: 0, rules: [setup.invoices]) != nil, "\(text)")
        }
        let other = (setup.downloads as NSString).appendingPathComponent("manual.pdf")
        makeTextPDF(at: other, text: "User manual, chapter one")
        #expect(RuleEngine.previewFile(path: other, depth: 0, rules: [setup.invoices]) == nil)
    }

    // MARK: - The three execution paths

    @Test func dryRunPlansTheSameDestinations() throws {
        let setup = Setup()
        let files = setup.populate()

        let invoicePreview = try #require(RuleEngine.previewFile(path: files.invoice, depth: 0, rules: setup.downloadRules, root: setup.downloads, isPro: false))
        #expect(invoicePreview.rules.map(\.ruleId) == [setup.invoices.id])
        let year = setup.dated(files.invoice) { "\($0.year!)" }
        #expect(invoicePreview.rules[0].actions.first?.targetPath == setup.path("Documents/Invoices/\(year)/order-1234.pdf"))

        let zipPreview = try #require(RuleEngine.previewFile(path: files.zip, depth: 0, rules: setup.downloadRules, root: setup.downloads, isPro: false))
        #expect(zipPreview.rules.map(\.ruleId) == [setup.byKind.id])
        #expect(zipPreview.rules[0].actions.first?.targetPath == setup.path("Downloads/Archive/photos.zip"))

        #expect(RuleEngine.previewFile(path: files.folder, depth: 0, rules: setup.downloadRules, root: setup.downloads, isPro: false) == nil)
        #expect(RuleEngine.previewFile(path: files.screenshot, depth: 0, rules: [setup.screenshots], root: setup.desktop, isPro: false) != nil)
    }

    @Test func runNowFilesInvoicesBeforeSortingByKind() throws {
        let setup = Setup()
        let files = setup.populate()
        let year = setup.dated(files.invoice) { "\($0.year!)" }
        let month = setup.dated(files.screenshot) { "\($0.year!)-\(String(format: "%02d", $0.month!))" }

        for entry in RuleEngine.walkEntries(root: setup.downloads, maxDepth: RuleEngine.maxRuleDepth(setup.downloadRules)) {
            _ = RuleEngine.run(path: entry.path, depth: entry.depth, rules: setup.downloadRules, batchId: "batch", root: setup.downloads, isPro: false)
        }
        for entry in RuleEngine.walkEntries(root: setup.desktop, maxDepth: 0) {
            _ = RuleEngine.run(path: entry.path, depth: entry.depth, rules: [setup.screenshots], batchId: "batch", root: setup.desktop, isPro: false)
        }

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: setup.path("Documents/Invoices/\(year)/order-1234.pdf")))
        #expect(!fm.fileExists(atPath: setup.path("Downloads/PDF")))
        #expect(fm.fileExists(atPath: setup.path("Downloads/Archive/photos.zip")))
        #expect(fm.fileExists(atPath: files.folder))
        #expect(fm.fileExists(atPath: setup.path("Pictures/Screenshots/\(month)/Capture d’écran 2026-11-28 à 10.00.00.png")))

        // A second run leaves the folders the recipe made where they are.
        for entry in RuleEngine.walkEntries(root: setup.downloads, maxDepth: 0) {
            _ = RuleEngine.run(path: entry.path, depth: entry.depth, rules: setup.downloadRules, batchId: "batch2", root: setup.downloads, isPro: false)
        }
        #expect(fm.fileExists(atPath: setup.path("Downloads/Archive/photos.zip")))
    }

    @Test func watcherFilesNewDownloadsTheSameWay() throws {
        let setup = Setup()
        let db = try Database(path: ":memory:")
        let downloads = WatchedFolder(path: setup.downloads)
        try db.insertFolder(downloads)
        var invoices = setup.invoices
        invoices.folderId = downloads.id
        var byKind = setup.byKind
        byKind.folderId = downloads.id
        try db.insertRule(invoices)
        try db.insertRule(byKind)
        let files = setup.populate()
        let year = setup.dated(files.invoice) { "\($0.year!)" }

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: files.invoice)
        coordinator.handle(path: files.zip)
        coordinator.handle(path: files.folder)

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: setup.path("Documents/Invoices/\(year)/order-1234.pdf")))
        #expect(fm.fileExists(atPath: setup.path("Downloads/Archive/photos.zip")))
        #expect(fm.fileExists(atPath: files.folder))
    }

    // MARK: - Preview counts

    @Test func previewCountsEachFileOnceForTheFirstRecipe() throws {
        let setup = Setup()
        _ = setup.populate()
        _ = setup.home.file("Downloads/notes.txt", contents: "hello")

        let result = OnboardingPreview.scan(rulesByFolder: [
            (folder: setup.downloads, rules: [(.invoices, setup.invoices), (.downloadsByKind, setup.byKind)]),
            (folder: setup.desktop, rules: [(.screenshots, setup.screenshots)]),
        ], isPro: false)

        #expect(result.counts[.invoices] == 1)
        #expect(result.counts[.downloadsByKind] == 2)
        #expect(result.counts[.screenshots] == 1)
        #expect(result.total == 4)
        #expect(result.matches.count == 4)
        let invoice = try #require(result.matches.first { $0.recipe == .invoices })
        #expect(invoice.name == "order-1234.pdf")
        let year = setup.dated(invoice.path) { "\($0.year!)" }
        #expect(invoice.destination == setup.path("Documents/Invoices/\(year)/order-1234.pdf"))
        #expect(Set(result.matches.filter { $0.recipe == .downloadsByKind }.map(\.name)) == ["photos.zip", "notes.txt"])

        let capped = OnboardingPreview.scan(rulesByFolder: [
            (folder: setup.downloads, rules: [(.invoices, setup.invoices), (.downloadsByKind, setup.byKind)]),
        ], isPro: false, keepPerRecipe: 1)
        // One file kept per recipe, in folder order.
        #expect(capped.matches.count == 2)
        #expect(Set(capped.matches.map(\.recipe)) == [.invoices, .downloadsByKind])
        #expect(capped.total == 3)
        #expect(result.unreadableFolders.isEmpty)
        #expect(result.isComplete)
        // Nothing moved.
        #expect(FileManager.default.fileExists(atPath: (setup.downloads as NSString).appendingPathComponent("order-1234.pdf")))
    }

    @Test func previewReportsMissingFolders() {
        let setup = Setup()
        let missing = setup.path("Nowhere")
        let result = OnboardingPreview.scan(rulesByFolder: [(folder: missing, rules: [(.screenshots, setup.screenshots)])], isPro: false)
        #expect(result.unreadableFolders == [missing])
        #expect(result.total == 0)
    }

    @Test func catchAllRecipeMovesAfterTheOtherRules() {
        let a = makeRule(name: "a"), b = makeRule(name: "b"), c = makeRule(name: "c")
        #expect(OnboardingRecipe.orderPuttingCatchAllLast([a, b, c], catchAllIds: [a.id]) == [b.id, c.id, a.id])
        #expect(OnboardingRecipe.orderPuttingCatchAllLast([a, b, c], catchAllIds: [c.id]) == nil)
    }

    @Test func aPickedDestinationKeepsTheRecipeGrouping() {
        #expect(OnboardingRecipe.invoices.destination(in: "/Users/me/Taxes") == "/Users/me/Taxes/{year}")
        #expect(OnboardingRecipe.screenshots.destination(in: "/Shots") == "/Shots/{year}-{month}")
        #expect(OnboardingRecipe.invoices.baseFolder(of: "/Users/me/Taxes/{year}") == "/Users/me/Taxes")
        #expect(OnboardingRecipe.invoices.baseFolder(of: "/Users/me/Taxes") == "/Users/me/Taxes")
    }

    @Test func screenshotLocationComesFromTheScreenshotSettings() throws {
        let setup = Setup()
        let custom = setup.home.dir("Documents/Screenshots")
        let suite = "forel-test-\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }

        #expect(OnboardingRecipe.systemScreenshotLocation(preferences: preferences) == nil)
        preferences.set(setup.desktop, forKey: "location")
        #expect(OnboardingRecipe.systemScreenshotLocation(preferences: preferences) == setup.desktop)
        // Recent macOS: the screenshot-only key wins over the shared one.
        preferences.set(custom + "/", forKey: "location-screenshot")
        #expect(OnboardingRecipe.systemScreenshotLocation(preferences: preferences) == custom)
        // A folder that no longer exists falls back to the next key.
        preferences.set(setup.path("Gone"), forKey: "location-screenshot")
        #expect(OnboardingRecipe.systemScreenshotLocation(preferences: preferences) == setup.desktop)
    }

    @Test func screenshotsStayInTheUsersOwnFolder() {
        let setup = Setup()
        let custom = setup.path("Documents/Screenshots")
        #expect(OnboardingRecipe.screenshots.defaultDestination(home: setup.home.path, screenshotLocation: custom) == custom + "/{year}-{month}")
        #expect(OnboardingRecipe.screenshots.defaultDestination(home: setup.home.path, screenshotLocation: setup.desktop) == setup.path("Pictures/Screenshots/{year}-{month}"))
        #expect(OnboardingRecipe.screenshots.defaultDestination(home: setup.home.path) == setup.path("Pictures/Screenshots/{year}-{month}"))
    }

    @Test func screenshotsDefaultToTheDesktop() {
        let setup = Setup()
        #expect(OnboardingRecipe.screenshots.sourceFolder(home: setup.home.path) == setup.desktop)
        #expect(OnboardingRecipe.screenshots.sourceFolder(home: setup.home.path, screenshotLocation: "/tmp/shots") == "/tmp/shots")
        #expect(OnboardingRecipe.invoices.sourceFolder(home: setup.home.path) == setup.downloads)
    }
}

/// Draws `text` into a single-page PDF with a real text layer. Core Text
/// only, no AppKit graphics context: tests run in parallel.
private func makeTextPDF(at path: String, text: String) {
    var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let ctx = CGContext(URL(fileURLWithPath: path) as CFURL, mediaBox: &mediaBox, nil) else { return }
    ctx.beginPDFPage(nil)
    let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
    ctx.textPosition = CGPoint(x: 72, y: 700)
    CTLineDraw(line, ctx)
    ctx.endPDFPage()
    ctx.closePDF()
}
