import Foundation
import Testing
@testable import ForelCore

/// Enabling, disabling, and deleting several selected rules at once.
@Suite struct RuleBulkEditTests {
    private struct Setup {
        let db: Database
        let dir: TempDir
        let destinationDir: TempDir
        let folder: WatchedFolder
        let rules: [Rule]
    }

    /// A watched folder with three "move PDFs" rules.
    private func setUp() throws -> Setup {
        let db = try Database(path: ":memory:")
        let dir = TempDir()
        let destinationDir = TempDir()
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        for index in 0..<3 {
            var rule = makeRule(folderId: folder.id, name: "Rule \(index)", recursionDepth: 0)
            rule.conditions = [makeCondition(.extension_, .is, "pdf", ruleId: rule.id)]
            rule.actions = [makeAction(
                .moveToFolder, .object([ActionParam.destination: .string(destinationDir.path)]), ruleId: rule.id
            )]
            try db.insertRule(rule)
        }
        return Setup(db: db, dir: dir, destinationDir: destinationDir, folder: folder,
                     rules: try db.listRules(folderId: folder.id))
    }

    @Test func disablingAndEnablingOnlyChangesTheSelectedRules() throws {
        let setup = try setUp()
        let selected: Set<String> = [setup.rules[0].id, setup.rules[2].id]

        try setup.db.toggleRules(selected, enabled: false)
        var stored = try setup.db.listRules(folderId: setup.folder.id)
        #expect(stored.map(\.enabled) == [false, true, false])
        // Nothing else about the rules changes.
        #expect(stored.map(\.name) == setup.rules.map(\.name))
        #expect(stored.map(\.priority) == setup.rules.map(\.priority))
        #expect(stored.map(\.conditions) == setup.rules.map(\.conditions))
        #expect(stored.map(\.actions) == setup.rules.map(\.actions))

        try setup.db.toggleRules(selected, enabled: true)
        stored = try setup.db.listRules(folderId: setup.folder.id)
        #expect(stored == setup.rules)
    }

    /// Dry Run, Run Now, and the watcher all take their rules from
    /// `executionRules`, so disabled rules must leave it.
    @Test func disabledRulesStopRunningOnEveryPath() throws {
        let setup = try setUp()
        try setup.db.toggleRules(Set(setup.rules.map(\.id)), enabled: false)
        let file = setup.dir.file("invoice.pdf", contents: "pdf")

        let rules = try setup.db.executionRules(folderID: setup.folder.id, isPro: true)
        #expect(rules.isEmpty)
        // Dry Run and Run Now, even if handed every saved rule directly.
        let saved = try setup.db.listRules(folderId: setup.folder.id)
        #expect(RuleEngine.previewFile(path: file, depth: 0, rules: saved) == nil)
        #expect(RuleEngine.run(path: file, depth: 0, rules: saved, batchId: "b").history.isEmpty)

        // The watcher.
        let coordinator = WatcherCoordinator(db: setup.db, settleInterval: 0.05)
        coordinator.enqueue(event: .pathArrived(file))
        coordinator.waitForPendingEvents()
        #expect(FileManager.default.fileExists(atPath: file))
        #expect(try setup.db.listHistory().isEmpty)

        // Enabled again, the first rule moves the file.
        try setup.db.toggleRules([setup.rules[0].id], enabled: true)
        #expect(try setup.db.executionRules(folderID: setup.folder.id, isPro: true).map(\.id) == [setup.rules[0].id])
        coordinator.enqueue(event: .pathArrived(file))
        coordinator.waitForPendingEvents()
        #expect(!FileManager.default.fileExists(atPath: file))
        #expect(try FileManager.default.contentsOfDirectory(atPath: setup.destinationDir.path) == ["invoice.pdf"])
    }

    @Test func deletingRemovesOnlyTheSelectedRulesWithTheirConditionsAndActions() throws {
        let setup = try setUp()
        let deleted: Set<String> = [setup.rules[0].id, setup.rules[1].id]

        try setup.db.deleteRules(deleted)

        #expect(try setup.db.listRules(folderId: setup.folder.id) == [setup.rules[2]])
        for table in ["conditions", "actions"] {
            let stmt = try setup.db.statement("SELECT COUNT(*) FROM \(table)")
            _ = try stmt.step()
            #expect(stmt.columnInt64(0) == 1)
        }
        // An empty selection changes nothing.
        try setup.db.deleteRules([])
        try setup.db.toggleRules([], enabled: false)
        #expect(try setup.db.listRules(folderId: setup.folder.id) == [setup.rules[2]])
    }
}
