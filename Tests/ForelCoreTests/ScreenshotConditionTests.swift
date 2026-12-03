import Foundation
import Testing
@testable import ForelCore

@Suite struct ScreenshotConditionTests {
    @Test func matchesTheMarkMacOSPutsOnScreenshots() throws {
        let dir = TempDir()
        let shot = dir.file("Capture d’écran 2026-12-03 à 10.00.00.png", contents: "png")
        let photo = dir.file("Screenshot 2026-12-03 at 10.00.00.png", contents: "png")
        let unmarked = dir.file("unmarked.png", contents: "png")
        try ScreenCapture.mark(shot)
        try ScreenCapture.mark(unmarked, false)
        #expect(ConditionKind.screenshot.validOperators == [.isTrue, .isFalse])
        #expect(ConditionKind.screenshot.defaultOperator == .isTrue)
        #expect(RuleSchema.conditionKinds.contains(.screenshot))
        for op in ConditionKind.screenshot.validOperators {
            let condition = makeCondition(.screenshot, op, "")
            #expect(RuleSchema.valueKind(for: .screenshot, operator: op) == .none)
            #expect(RuleValidator.validate([condition]).isEmpty)
            #expect(ConditionEvaluator.evaluate(condition, path: shot) == (op == .isTrue))
            // The name doesn't count, only the mark.
            #expect(ConditionEvaluator.evaluate(condition, path: photo) == (op == .isFalse))
            #expect(ConditionEvaluator.evaluate(condition, path: unmarked) == (op == .isFalse))
            #expect(!ConditionEvaluator.evaluate(condition, path: dir.path + "/missing"))
        }
        let invalid = makeCondition(.screenshot, .contains, "true")
        #expect(!RuleValidator.validate([invalid]).isEmpty)
        #expect(!ConditionEvaluator.evaluate(invalid, path: shot))
    }

    @Test(arguments: ["preview", "manual", "watcher"], [Operator.isTrue, .isFalse])
    func persistedRulesMatchAcrossExecutionPaths(execution: String, op: Operator) throws {
        let dir = TempDir()
        let input = dir.dir("Input")
        let destination = dir.dir("Copies")
        let shot = dir.file("Input/shot.png", contents: "screenshot")
        let photo = dir.file("Input/photo.png", contents: "photo")
        try ScreenCapture.mark(shot)
        let expected = op == .isTrue ? shot : photo
        let target = destination + "/" + (expected as NSString).lastPathComponent
        let folder = WatchedFolder(path: input)
        var rule = makeRule(folderId: folder.id, name: "Screenshots")
        rule.conditions = [makeCondition(.screenshot, op, "", ruleId: rule.id)]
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
        if execution == "preview" {
            let matches = entries.compactMap {
                RuleEngine.previewFile(path: $0.path, depth: $0.depth, rules: rules, root: input, isPro: false)
            }
            try #require(matches.count == 1)
            #expect(matches[0].path == expected)
            #expect(matches[0].rules[0].actions[0].targetPath == target)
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
            #expect(history.map(\.status) == [.applied])
            #expect(history.first?.originalPath == expected)
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination) == [(expected as NSString).lastPathComponent])
        }
    }
}
