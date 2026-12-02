import Foundation
import Testing
@testable import ForelCore

/// Rename patterns accept the same date and kind tokens as destination
/// folders, resolved from the file's creation date.
@Suite struct RenameTokenTests {
    private func setCreationDate(_ path: String, month: Int = 3, hour: Int = 8, minute: Int = 30) throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: month, day: 7, hour: hour, minute: minute)))
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: path)
    }

    private func plannedName(_ pattern: String, path: String) throws -> String? {
        let action = makeAction(.rename, .object([ActionParam.pattern: .string(pattern)]))
        return try ActionExecutor.plan(action, path: path).targetPath.map { ($0 as NSString).lastPathComponent }
    }

    @Test(arguments: [
        ("{year}-{month}-{day} {name}", "2026-03-07 scan.pdf"),
        ("{name} {hour}h{minute}", "scan 08h30.pdf"),
        ("{year} - Q{quarter} - {name}", "2026 - Q1 - scan.pdf"),
        ("{kind} {name}.{extension}", "PDF scan.pdf"),
        ("{name} {unknown}", "scan {unknown}.pdf"),
    ])
    func dateAndKindTokensResolve(pattern: String, expected: String) throws {
        let dir = TempDir()
        let path = dir.file("scan.pdf", contents: "x")
        try setCreationDate(path)
        #expect(try plannedName(pattern, path: path) == expected)
    }

    @Test(arguments: [(1, "1"), (4, "2"), (9, "3"), (12, "4")])
    func quarterFollowsTheCreationMonth(month: (value: Int, quarter: String)) throws {
        let dir = TempDir()
        let path = dir.file("scan.pdf", contents: "x")
        try setCreationDate(path, month: month.value)
        #expect(try plannedName("Q{quarter}", path: path) == "Q\(month.quarter).pdf")
    }

    /// The file's own name is inserted after the tokens are resolved, so
    /// braces in it are kept literally.
    @Test func tokensInTheFileNameAreKept() throws {
        let dir = TempDir()
        let path = dir.file("draft {year}.txt", contents: "x")
        try setCreationDate(path)
        #expect(try plannedName("{year} {name}", path: path) == "2026 draft {year}.txt")
    }

    @Test(arguments: ["preview", "manual", "watcher"])
    func tokensResolveTheSameOnEveryExecutionPath(execution: String) throws {
        let dir = TempDir()
        let input = dir.dir("Input")
        let path = dir.file("Input/Invoice.PDF", contents: "invoice")
        try setCreationDate(path)
        let expected = input + "/2026-03 Q1 PDF Invoice.PDF"
        let folder = WatchedFolder(path: input)
        var rule = makeRule(folderId: folder.id, name: "Date prefix")
        rule.conditions = [makeCondition(.kind, .is, "pdf", ruleId: rule.id)]
        rule.actions = [makeAction(.rename, .object([ActionParam.pattern: .string("{year}-{month} Q{quarter} {kind} {name}")]), ruleId: rule.id)]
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
                    RuleEngine.run(path: $0.path, depth: $0.depth, rules: rules, batchId: "rename-tokens", root: input, isPro: false).history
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
            #expect(!FileManager.default.fileExists(atPath: path))
        }
    }
}
