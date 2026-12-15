import Foundation
import Testing
@testable import ForelCore

/// Rename offers the same "If a file already exists" choice as Move and Copy.
@Suite struct RenameConflictTests {
    private func renameAction(_ pattern: String, onConflict: MoveConflictResolution? = nil, ruleId: String = "rule") -> Action {
        var params: [String: JSONValue] = [ActionParam.pattern: .string(pattern)]
        if let onConflict { params[ActionParam.onConflict] = .string(onConflict.rawValue) }
        return makeAction(.rename, .object(params), ruleId: ruleId)
    }

    private func contents(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    /// Rules saved before the option existed keep the file untouched, now
    /// recorded as skipped with the reason instead of failed.
    @Test(arguments: [nil, MoveConflictResolution.skip])
    func skipLeavesBothFilesUntouched(onConflict: MoveConflictResolution?) throws {
        let dir = TempDir()
        let source = dir.file("scan.pdf", contents: "new")
        let existing = dir.file("Report.pdf", contents: "old")
        let rule = makeRule(name: "Rename", actions: [renameAction("Report", onConflict: onConflict)])

        let plan = try ActionExecutor.plan(rule.actions[0], path: source)
        #expect(plan.status == .wouldSkip)
        #expect(plan.finalPath == source)

        let result = RuleEngine.run(path: source, depth: 0, rules: [rule], batchId: "batch")
        #expect(result.history.map(\.status) == [.skipped])
        #expect(result.history.first?.message == L10n.string("skip_file_already_exists", existing))
        #expect(try contents(source) == "new")
        #expect(try contents(existing) == "old")
    }

    @Test func keepBothAddsANumber() throws {
        let dir = TempDir()
        let source = dir.file("scan.pdf", contents: "new")
        let existing = dir.file("Report.pdf", contents: "old")
        _ = dir.file("Report (1).pdf", contents: "older")
        let action = renameAction("Report", onConflict: .rename)
        let expected = dir.path + "/Report (2).pdf"

        #expect(try ActionExecutor.plan(action, path: source).targetPath == expected)
        let applied = try ActionExecutor.execute(action, path: source)
        #expect(applied.newPath == expected)
        #expect(try contents(expected) == "new")
        #expect(try contents(existing) == "old")
        #expect(!FileManager.default.fileExists(atPath: source))
    }

    /// Planned only: executing would send the existing file to the user's
    /// real Trash (the same code path Move's "Replace" uses).
    @Test func replacePlansOverTheExistingFile() throws {
        let dir = TempDir()
        let source = dir.file("scan.pdf", contents: "new")
        let existing = dir.file("Report.pdf", contents: "old")
        let plan = try ActionExecutor.plan(renameAction("Report", onConflict: .replace), path: source)
        #expect(plan.status == .wouldRun)
        #expect(plan.targetPath == existing)
        #expect(plan.description == L10n.string("action_plan_rename_replacing_existing_file", "Report.pdf"))
    }

    /// On a case-insensitive volume the new name finds the file itself:
    /// that is not a conflict, whatever the option says.
    @Test(arguments: [MoveConflictResolution.skip, .rename, .replace])
    func caseOnlyRenameIsNotAConflict(onConflict: MoveConflictResolution) throws {
        let dir = TempDir()
        let source = dir.file("invoice.pdf", contents: "x")
        let action = renameAction("Invoice", onConflict: onConflict)
        let expected = dir.path + "/Invoice.pdf"

        let plan = try ActionExecutor.plan(action, path: source)
        #expect(plan.status == .wouldRun)
        #expect(plan.targetPath == expected)
        _ = try ActionExecutor.execute(action, path: source)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["Invoice.pdf"])
        #expect(try contents(expected) == "x")
    }

    @Test(arguments: ["preview", "manual", "watcher"])
    func keepBothResolvesTheSameOnEveryExecutionPath(execution: String) throws {
        let dir = TempDir()
        let input = dir.dir("Input")
        let path = dir.file("Input/scan.pdf", contents: "new")
        let existing = dir.file("Input/Report.pdf", contents: "old")
        let expected = input + "/Report (1).pdf"
        let folder = WatchedFolder(path: input)
        var rule = makeRule(folderId: folder.id, name: "Rename scans")
        rule.conditions = [makeCondition(.name, .startsWith, "scan", ruleId: rule.id)]
        rule.actions = [renameAction("Report", onConflict: .rename, ruleId: rule.id)]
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
        } else {
            let history: [HistoryEntry]
            if execution == "manual" {
                history = RuleEngine.walkEntries(root: input, maxDepth: RuleEngine.maxRuleDepth(rules)).flatMap {
                    RuleEngine.run(path: $0.path, depth: $0.depth, rules: rules, batchId: "rename-conflict", root: input, isPro: false).history
                }
            } else {
                let coordinator = WatcherCoordinator(db: db, settleInterval: 0.01)
                coordinator.enqueue(event: .pathArrived(path))
                coordinator.waitForPendingEvents()
                history = try db.listHistory()
            }
            #expect(history.map(\.status) == [.applied])
            #expect(history.first?.resultPath == expected)
            #expect(try contents(expected) == "new")
            #expect(!FileManager.default.fileExists(atPath: path))
        }
        #expect(try contents(existing) == "old")
    }
}
