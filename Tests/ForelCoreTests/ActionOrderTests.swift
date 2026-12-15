import Foundation
import Testing
@testable import ForelCore

/// Reordering a rule's actions in the editor: actions run in their new
/// order, and positions stay unique once saved.
@Suite struct ActionOrderTests {
    private func rule(_ kinds: [String]) -> Rule {
        var rule = makeRule(name: "Order")
        rule.actions = kinds.enumerated().map { index, tag in
            var action = makeAction(.addTag, .object(["tags": .array([.string(tag)])]), position: Int64(index), ruleId: rule.id)
            action.id = tag
            return action
        }
        return rule
    }

    private func order(_ rule: Rule) -> [String] { rule.actions.map(\.id) }

    @Test(arguments: [
        ("C", 0, ["C", "A", "B"]),
        ("A", 3, ["B", "C", "A"]),
        ("A", 2, ["B", "A", "C"]),
        ("C", 1, ["A", "C", "B"]),
    ])
    func movingAnActionPlacesItAtTheDropPoint(id: String, insertionIndex: Int, expected: [String]) {
        var rule = rule(["A", "B", "C"])
        let moved = rule.moveAction(id: id, toInsertionIndex: insertionIndex)
        #expect(moved)
        #expect(order(rule) == expected)
        #expect(rule.actions.map(\.position) == [0, 1, 2])
    }

    /// Dropping an action right above or below itself changes nothing.
    @Test(arguments: [1, 2])
    func droppingAnActionNextToItselfChangesNothing(insertionIndex: Int) {
        var rule = rule(["A", "B", "C"])
        let moved = rule.moveAction(id: "B", toInsertionIndex: insertionIndex)
        #expect(!moved)
        #expect(order(rule) == ["A", "B", "C"])
    }

    @Test func unknownActionChangesNothing() {
        var rule = rule(["A", "B"])
        let moved = rule.moveAction(id: "Z", toInsertionIndex: 0)
        #expect(!moved)
        #expect(order(rule) == ["A", "B"])
    }

    /// Deleting the first action then adding one used to give the new
    /// action the same position as the last one; saving renumbers them.
    @Test func renumberingKeepsPositionsUniqueAfterDeleteAndAdd() {
        var rule = rule(["A", "B", "C"])
        rule.actions.removeFirst()
        var added = makeAction(.addTag, .object(["tags": .array([.string("D")])]), position: Int64(rule.actions.count), ruleId: rule.id)
        added.id = "D"
        rule.actions.append(added)
        #expect(rule.actions.map(\.position) == [1, 2, 2])
        rule.renumberActionPositions()
        #expect(rule.actions.map(\.position) == [0, 1, 2])
        #expect(order(rule) == ["B", "C", "D"])
    }

    @Test func reorderedActionsSaveAndRunInTheNewOrder() throws {
        let dir = TempDir()
        let input = dir.dir("Input")
        let output = dir.dir("Archive")
        let path = dir.file("Input/scan.pdf", contents: "x")
        let folder = WatchedFolder(path: input)
        var rule = makeRule(folderId: folder.id, name: "Rename then move")
        var move = makeAction(.moveToFolder, .object([ActionParam.destination: .string(output)]), position: 0, ruleId: rule.id)
        move.id = "move"
        var rename = makeAction(.rename, .object([ActionParam.pattern: .string("Renamed")]), position: 1, ruleId: rule.id)
        rename.id = "rename"
        rule.actions = [move, rename]
        let moved = rule.moveAction(id: "rename", toInsertionIndex: 0)
        #expect(moved)

        let databasePath = dir.path + "/rules.db"
        do {
            let saved = try Database(path: databasePath)
            try saved.insertFolder(folder)
            try saved.insertRule(rule)
        }
        let db = try Database(path: databasePath)
        let rules = try db.executionRules(folderID: folder.id, isPro: false)
        #expect(rules.first?.actions.map(\.id) == ["rename", "move"])

        let result = RuleEngine.run(path: path, depth: 0, rules: rules, batchId: "order", root: input, isPro: false)
        #expect(result.history.map(\.actionKind) == [.rename, .moveToFolder])
        #expect(result.history.map(\.status) == [.applied, .applied])
        #expect(FileManager.default.fileExists(atPath: output + "/Renamed.pdf"))
    }
}
