import Foundation
import Testing
@testable import ForelCore

@Suite struct DestinationTokenTests {
    private func setCreationDate(_ path: String, hour: Int, minute: Int) throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: hour, minute: minute)))
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: path)
    }

    private func plannedTarget(_ kind: ActionKind, _ destination: String, path: String) throws -> String? {
        let action = makeAction(kind, .object([ActionParam.destination: .string(destination)]))
        return try ActionExecutor.plan(action, path: path).targetPath
    }

    @Test(arguments: [
        ("report.pdf", "pdf", "PDF"),
        ("Photo.JPG", "jpg", "Image"),
        ("clip.mov", "mov", "Movie"),
        ("backup.tar.gz", "gz", "Archive"),
        ("notes.pages", "pages", "Document"),
        ("README", "No Extension", "Document"),
    ], [ActionKind.moveToFolder, .copyToFolder])
    func extensionAndKindNameTheFolder(file: (name: String, ext: String, kind: String), action: ActionKind) throws {
        let dir = TempDir()
        let path = dir.file(file.name, contents: "x")
        let target = try plannedTarget(action, dir.path + "/Sorted/{kind}/{extension}", path: path)
        #expect(target == dir.path + "/Sorted/\(file.kind)/\(file.ext)/\(file.name)")
        #expect(!FileManager.default.fileExists(atPath: dir.path + "/Sorted"))
    }

    /// `{kind}` and `{extension}` name folders on disk: they stay in English
    /// whatever the app's language, or a rule would start filing into new
    /// folders after a language change.
    @Test func folderNamesNeverFollowTheAppLanguage() {
        #expect(FileKindCatalog.all.map(\.folderName) == [
            "Image", "Movie", "Music", "PDF", "Text", "Document", "Presentation",
            "Archive", "Disk Image", "Folder", "Application",
        ])
        #expect(ActionExecutor.noExtensionFolderName == "No Extension")
    }

    @Test func folderUsesTheFolderKind() throws {
        let dir = TempDir()
        let folder = dir.dir("Project")
        let target = try plannedTarget(.moveToFolder, dir.path + "/Sorted/{kind}/{extension}", path: folder)
        #expect(target == dir.path + "/Sorted/Folder/No Extension/Project")
    }

    @Test(arguments: [(9, 5, "09h05"), (0, 0, "00h00"), (23, 59, "23h59")])
    func hourAndMinuteAreZeroPaddedOn24Hours(time: (hour: Int, minute: Int, expected: String)) throws {
        let dir = TempDir()
        let path = dir.file("scan.pdf", contents: "x")
        try setCreationDate(path, hour: time.hour, minute: time.minute)
        let target = try plannedTarget(.moveToFolder, dir.path + "/{year}-{month}-{day} {hour}h{minute}", path: path)
        #expect(target == dir.path + "/2026-03-07 \(time.expected)/scan.pdf")
    }

    @Test(arguments: ["preview", "manual", "watcher"], [ActionKind.moveToFolder, .copyToFolder])
    func persistedTokensResolveTheSameOnEveryExecutionPath(execution: String, kind: ActionKind) throws {
        let dir = TempDir()
        let input = dir.dir("Input")
        let output = dir.dir("Sorted")
        let path = dir.file("Input/Invoice.PDF", contents: "invoice")
        try setCreationDate(path, hour: 8, minute: 30)
        let destination = output + "/{kind}/{extension}/{hour}h{minute}"
        let expected = output + "/PDF/pdf/08h30/Invoice.PDF"
        let folder = WatchedFolder(path: input)
        var rule = makeRule(folderId: folder.id, name: "Sort by type")
        rule.conditions = [makeCondition(.kind, .is, "pdf", ruleId: rule.id)]
        rule.actions = [makeAction(kind, .object([ActionParam.destination: .string(destination)]), ruleId: rule.id)]
        let databasePath = dir.path + "/rules.db"
        do {
            let saved = try Database(path: databasePath)
            try saved.insertFolder(folder)
            try saved.insertRule(rule)
        }
        let db = try Database(path: databasePath)
        let rules = try db.executionRules(folderID: folder.id, isPro: false)
        #expect(rules.first?.actions == rule.actions)
        if execution == "preview" {
            let entries = RuleEngine.walkEntries(root: input, maxDepth: RuleEngine.maxRuleDepth(rules))
            let previews = entries.compactMap {
                RuleEngine.previewFile(path: $0.path, depth: $0.depth, rules: rules, root: input, isPro: false)
            }
            let preview = try #require(previews.first)
            #expect(previews.count == 1)
            #expect(preview.rules[0].actions[0].targetPath == expected)
            #expect(preview.rules[0].actions[0].status == .wouldRun)
            #expect(FileManager.default.fileExists(atPath: path))
            #expect(try FileManager.default.contentsOfDirectory(atPath: output).isEmpty)
        } else {
            let history: [HistoryEntry]
            if execution == "manual" {
                history = RuleEngine.walkEntries(root: input, maxDepth: RuleEngine.maxRuleDepth(rules)).flatMap {
                    RuleEngine.run(path: $0.path, depth: $0.depth, rules: rules, batchId: "tokens", root: input, isPro: false).history
                }
            } else {
                let coordinator = WatcherCoordinator(db: db, settleInterval: 0.01)
                coordinator.enqueue(event: .pathArrived(path))
                coordinator.waitForPendingEvents()
                history = try db.listHistory()
            }
            #expect(history.map(\.status) == [.applied])
            #expect(history.first?.resultPath == expected)
            #expect(try String(contentsOfFile: expected, encoding: .utf8) == "invoice")
            #expect(FileManager.default.fileExists(atPath: path) == (kind == .copyToFolder))
        }
    }

    // MARK: - {folder}

    private func exportRule(_ kind: ActionKind, folderId: String) -> Rule {
        var rule = makeRule(folderId: folderId, name: "Exports", recursionDepth: 1)
        rule.conditions = [makeCondition(.extension_, .is, "pdf", ruleId: rule.id)]
        rule.actions = [makeAction(kind, .object([ActionParam.destination: .string("{folder}/Exports")]), ruleId: rule.id)]
        return rule
    }

    /// `{folder}` is the watched folder, even for a file in one of its
    /// subfolders, on every execution path.
    @Test(arguments: ["preview", "manual", "watcher"], [ActionKind.moveToFolder, .copyToFolder])
    func folderIsTheWatchedFolderOnEveryExecutionPath(execution: String, kind: ActionKind) throws {
        let dir = TempDir()
        let project = dir.dir("Project")
        _ = dir.dir("Project/Working")
        let top = dir.file("Project/cover.pdf", contents: "cover")
        let nested = dir.file("Project/Working/draft.pdf", contents: "draft")
        let folder = WatchedFolder(path: project)
        let rule = exportRule(kind, folderId: folder.id)
        let db = try Database(path: dir.path + "/rules.db")
        try db.insertFolder(folder)
        try db.insertRule(rule)
        let rules = try db.executionRules(folderID: folder.id, isPro: false)
        let exports = project + "/Exports"

        switch execution {
        case "preview":
            let targets = [top, nested].compactMap {
                RuleEngine.previewFile(path: $0, depth: RuleEngine.pathDepth(root: project, path: $0)!, rules: rules, root: project, isPro: false)?
                    .rules[0].actions[0].targetPath
            }
            #expect(targets == [exports + "/cover.pdf", exports + "/draft.pdf"])
            #expect(!FileManager.default.fileExists(atPath: exports))
        case "manual":
            for path in [top, nested] {
                _ = RuleEngine.run(path: path, depth: RuleEngine.pathDepth(root: project, path: path)!, rules: rules,
                                   batchId: "folder", root: project, isPro: false)
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: exports).sorted() == ["cover.pdf", "draft.pdf"])
        default:
            let coordinator = WatcherCoordinator(db: db, settleInterval: 0.01)
            coordinator.enqueue(event: .pathArrived(top))
            coordinator.enqueue(event: .pathArrived(nested))
            coordinator.waitForPendingEvents()
            #expect(try db.listHistory().map(\.status) == [.applied, .applied])
            #expect(try FileManager.default.contentsOfDirectory(atPath: exports).sorted() == ["cover.pdf", "draft.pdf"])
        }
    }

    /// The point of `{folder}`: the same rule in two project folders files
    /// into each project's own Exports folder.
    @Test func aCopiedRuleFilesIntoItsOwnFolder() throws {
        let dir = TempDir()
        let first = dir.dir("Project A")
        let second = dir.dir("Project B")
        let a = dir.file("Project A/a.pdf", contents: "a")
        let b = dir.file("Project B/b.pdf", contents: "b")
        let rule = exportRule(.moveToFolder, folderId: "any")

        _ = RuleEngine.run(path: a, depth: 0, rules: [rule], batchId: "a", root: first)
        _ = RuleEngine.run(path: b, depth: 0, rules: [rule], batchId: "b", root: second)

        #expect(FileManager.default.fileExists(atPath: first + "/Exports/a.pdf"))
        #expect(FileManager.default.fileExists(atPath: second + "/Exports/b.pdf"))
    }

    /// Without a watched folder, `{folder}` can't be resolved: the action
    /// fails instead of creating a folder literally named "{folder}".
    @Test(arguments: [ActionKind.moveToFolder, .copyToFolder])
    func folderWithoutAWatchedFolderFailsAndCreatesNothing(kind: ActionKind) throws {
        let dir = TempDir()
        let path = dir.file("report.pdf", contents: "x")
        let action = makeAction(kind, .object([ActionParam.destination: .string("{folder}/Exports")]))

        #expect(throws: ActionError.self) { try ActionExecutor.execute(action, path: path) }
        #expect(FileManager.default.fileExists(atPath: path))
        #expect(!FileManager.default.fileExists(atPath: FileManager.default.currentDirectoryPath + "/{folder}"))
    }

    @Test func folderSitsBesideTheOtherTokens() throws {
        let dir = TempDir()
        let path = dir.file("Invoice.PDF", contents: "x")
        try setCreationDate(path, hour: 8, minute: 30)
        let action = makeAction(.moveToFolder, .object([ActionParam.destination: .string("{folder}/Sorted/{kind}/{year}")]))

        #expect(try ActionExecutor.plan(action, path: path, root: dir.path).targetPath == dir.path + "/Sorted/PDF/2026/Invoice.PDF")
    }
}
