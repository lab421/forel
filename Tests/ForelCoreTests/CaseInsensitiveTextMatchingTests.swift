import Foundation
import SQLite3
import Testing
@testable import ForelCore

/// Text conditions ignore case, like Finder: "invoice" finds "Invoice".
/// Match Case compares the text exactly, as every condition did before.
@Suite struct CaseInsensitiveTextMatchingTests {
    private func condition(_ kind: ConditionKind, _ op: Operator, _ value: String, matchCase: Bool = false) -> Condition {
        var condition = makeCondition(kind, op, value)
        condition.matchCase = matchCase
        return condition
    }

    @Test func nameConditionsIgnoreCaseUnlessMatchCaseIsOn() {
        let dir = TempDir()
        let file = dir.file("Invoice-Café.PDF", contents: "x")
        func matches(_ op: Operator, _ value: String, matchCase: Bool = false) -> Bool {
            ConditionEvaluator.evaluate(condition(.name, op, value, matchCase: matchCase), path: file)
        }
        #expect(matches(.contains, "invoice"))
        #expect(matches(.contains, "CAFÉ"))
        #expect(!matches(.doesNotContain, "INVOICE"))
        #expect(matches(.startsWith, "INVOICE-"))
        #expect(matches(.endsWith, "café"))
        #expect(matches(.is, "invoice-café"))
        #expect(matches(.is, "invoice-café.pdf"))
        #expect(!matches(.isNot, "INVOICE-CAFÉ"))
        #expect(matches(.matchesRegex, "^invoice"))
        // Accents still count.
        #expect(!matches(.contains, "cafe"))

        // Match Case: only the exact capital letters match.
        #expect(!matches(.contains, "invoice", matchCase: true))
        #expect(matches(.contains, "Invoice", matchCase: true))
        #expect(matches(.doesNotContain, "INVOICE", matchCase: true))
        #expect(!matches(.startsWith, "INVOICE-", matchCase: true))
        #expect(!matches(.endsWith, "café", matchCase: true))
        #expect(!matches(.is, "invoice-café", matchCase: true))
        #expect(matches(.is, "Invoice-Café.PDF", matchCase: true))
        #expect(matches(.isNot, "INVOICE-CAFÉ", matchCase: true))
        #expect(!matches(.matchesRegex, "^invoice", matchCase: true))
        #expect(matches(.matchesRegex, "(?i)^invoice", matchCase: true))
    }

    @Test func otherTextConditionsFollowMatchCaseToo() throws {
        let dir = TempDir()
        let text = dir.file("note.txt", contents: "Total: 42 EUR, Paid in full")
        #expect(ConditionEvaluator.evaluate(condition(.contents, .contains, "PAID IN FULL"), path: text))
        #expect(!ConditionEvaluator.evaluate(condition(.contents, .doesNotContain, "paid"), path: text))
        #expect(!ConditionEvaluator.evaluate(condition(.contents, .contains, "PAID IN FULL", matchCase: true), path: text))

        let download = dir.file("invoice.pdf", contents: "x")
        try setWhereFroms(download, ["https://Shop.Example.com/invoice.pdf"])
        #expect(ConditionEvaluator.evaluate(condition(.rawWhereFromMetadata, .contains, "shop.example.com"), path: download))
        #expect(!ConditionEvaluator.evaluate(condition(.rawWhereFromMetadata, .doesNotContain, "SHOP"), path: download))
        #expect(ConditionEvaluator.evaluate(condition(.rawWhereFromMetadata, .isNot, "https://other.example.com/"), path: download))
        #expect(!ConditionEvaluator.evaluate(
            condition(.rawWhereFromMetadata, .contains, "shop.example.com", matchCase: true), path: download
        ))
    }

    @Test func onlyTypedTextConditionsOfferMatchCase() {
        #expect(Set(RuleSchema.conditionKinds.filter(\.supportsMatchCase)) == [
            .name, .comment, .contents, .downloadedFromWebsite,
        ])
        // Not offered in the editor anymore, but older rules may still use it.
        #expect(ConditionKind.rawWhereFromMetadata.supportsMatchCase)
        // Extensions ignore case whatever the option says.
        let dir = TempDir()
        let file = dir.file("photo.JPG", contents: "x")
        #expect(ConditionEvaluator.evaluate(condition(.extension_, .is, "jpg", matchCase: true), path: file))
    }

    @Test func matchCaseIsSavedAndCopiedWithTheRule() throws {
        let dir = TempDir()
        let db = try Database(path: dir.path + "/rules.db")
        let source = WatchedFolder(path: dir.dir("Source"))
        let target = WatchedFolder(path: dir.dir("Target"))
        try db.insertFolder(source)
        try db.insertFolder(target)
        var rule = makeRule(folderId: source.id, name: "Invoices")
        var exact = makeCondition(.name, .contains, "Invoice", ruleId: rule.id)
        exact.matchCase = true
        rule.conditions = [exact, makeCondition(.name, .contains, "invoice", ruleId: rule.id)]
        try db.insertRule(rule)

        #expect(try db.listRules(folderId: source.id).first?.conditions.map(\.matchCase) == [true, false])
        let copies = try db.copyRules([rule.id], fromFolderID: source.id, toFolderID: target.id, isPro: false)
        #expect(copies.first?.conditions.map(\.matchCase) == [true, false])
        #expect(try db.listRules(folderId: target.id).first?.conditions.map(\.matchCase) == [true, false])
    }

    /// Rules saved before the update keep matching case, so none of them
    /// starts matching other files.
    @Test func conditionsSavedBeforeTheOptionKeepMatchingCase() throws {
        let dir = TempDir()
        let path = dir.path + "/rules.db"
        let folder = WatchedFolder(path: dir.dir("Input"))
        var rule = makeRule(folderId: folder.id, name: "Invoices")
        rule.conditions = [makeCondition(.name, .contains, "Invoice", ruleId: rule.id)]
        do {
            let db = try Database(path: path)
            try db.insertFolder(folder)
            try db.insertRule(rule)
        }
        // Back to the table of the previous version, then a condition saved
        // by that version, which doesn't know the column.
        var raw: OpaquePointer?
        try #require(sqlite3_open(path, &raw) == SQLITE_OK)
        #expect(sqlite3_exec(raw, """
            ALTER TABLE conditions DROP COLUMN match_case;
            INSERT INTO conditions (id, rule_id, kind, operator, value) VALUES ('old', '\(rule.id)', 'name', 'contains', 'Paid');
            """, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(raw)

        let db = try Database(path: path)
        #expect(try db.userVersion() == 8)
        #expect(try db.listRules(folderId: folder.id).first?.conditions.map(\.matchCase) == [true, true])

        // An older Forel writing to the updated table still gets Match Case.
        try db.exec("INSERT INTO conditions (id, rule_id, kind, operator, value) VALUES ('older', '\(rule.id)', 'name', 'contains', 'Due')")
        #expect(try db.listRules(folderId: folder.id).first?.conditions.map(\.matchCase) == [true, true, true])
        // New conditions still start off.
        var newRule = makeRule(folderId: folder.id, name: "Receipts")
        newRule.conditions = [makeCondition(.name, .contains, "receipt", ruleId: newRule.id)]
        try db.insertRule(newRule)
        #expect(try db.listRules(folderId: folder.id).first { $0.id == newRule.id }?.conditions.map(\.matchCase) == [false])
    }

    @Test(arguments: ["preview", "manual", "watcher"], [false, true])
    func persistedRulesMatchAcrossExecutionPaths(execution: String, matchCase: Bool) throws {
        let dir = TempDir()
        let input = dir.dir("Input")
        let destination = dir.dir("Invoices")
        let invoice = dir.file("Input/Invoice 2026.pdf", contents: "invoice")
        let lowercase = dir.file("Input/invoice-old.pdf", contents: "old invoice")
        _ = dir.file("Input/Notes.pdf", contents: "notes")
        let expected = matchCase ? [invoice] : [invoice, lowercase].sorted()
        let folder = WatchedFolder(path: input)
        var rule = makeRule(folderId: folder.id, name: "Invoices")
        var nameCondition = makeCondition(.name, .contains, "Invoice", ruleId: rule.id)
        nameCondition.matchCase = matchCase
        rule.conditions = [nameCondition]
        rule.actions = [makeAction(.copyToFolder, .object([ActionParam.destination: .string(destination)]), ruleId: rule.id)]
        let databasePath = dir.path + "/rules.db"
        do {
            let saved = try Database(path: databasePath)
            try saved.insertFolder(folder)
            try saved.insertRule(rule)
        }
        let db = try Database(path: databasePath)
        let rules = try db.executionRules(folderID: folder.id, isPro: false)
        #expect(rules.first?.conditions == rule.conditions)
        let entries = RuleEngine.walkEntries(root: input, maxDepth: RuleEngine.maxRuleDepth(rules))
        let expectedNames = expected.map { ($0 as NSString).lastPathComponent }.sorted()
        if execution == "preview" {
            let matches = entries.compactMap {
                RuleEngine.previewFile(path: $0.path, depth: $0.depth, rules: rules, root: input, isPro: false)
            }
            #expect(matches.map(\.path).sorted() == expected)
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination).isEmpty)
        } else {
            let history: [HistoryEntry]
            if execution == "manual" {
                history = entries.flatMap {
                    RuleEngine.run(path: $0.path, depth: $0.depth, rules: rules, batchId: "manual", root: input, isPro: false).history
                }
            } else {
                let coordinator = WatcherCoordinator(db: db, settleInterval: 0.01)
                for entry in entries { coordinator.enqueue(event: .pathArrived(entry.path)) }
                coordinator.waitForPendingEvents()
                history = try db.listHistory()
            }
            #expect(history.allSatisfy { $0.status == .applied })
            #expect(history.map(\.originalPath).sorted() == expected)
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination).sorted() == expectedNames)
        }
    }
}
