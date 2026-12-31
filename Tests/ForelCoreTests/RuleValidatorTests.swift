import Testing
import Foundation
@testable import ForelCore

@Suite struct RuleValidatorTests {
    // MARK: - Conditions

    @Test func validConditionProducesNoIssues() {
        let conditions = [makeCondition(.extension_, .is, "pdf")]
        #expect(RuleValidator.validate(conditions).isEmpty)
    }

    @Test(arguments: [ConditionKind.name, .comment, .extension_])
    func literalTextConditionsAcceptSpacesButRejectEmptyValues(kind: ConditionKind) {
        #expect(RuleValidator.validate([makeCondition(kind, .contains, " ")]).isEmpty)
        #expect(RuleValidator.validate([makeCondition(kind, .contains, "\u{00A0}")]).isEmpty)
        let emptyCondition = makeCondition(kind, .contains, "")
        #expect(RuleValidator.validate([emptyCondition]) == [.init(message: "Condition value cannot be empty")])
    }

    @Test(arguments: [" ", "   ", "my file", "\u{00A0}", "★", "+"])
    func nameContainsAcceptsAndMatchesLiteralText(value: String) {
        let condition = makeCondition(.name, .contains, value)
        let dir = TempDir()
        let matchingFile = dir.file("before\(value)after.txt")
        let otherFile = dir.file("before_after.txt")
        #expect(RuleValidator.validate([condition]).isEmpty)
        #expect(ConditionEvaluator.evaluate(condition, path: matchingFile))
        #expect(!ConditionEvaluator.evaluate(condition, path: otherFile))
    }

    @Test(arguments: [ConditionKind.contents, .tags, .downloadedFromWebsite, .rawWhereFromMetadata])
    func conditionsThatRequireNonWhitespaceRejectSpaces(kind: ConditionKind) {
        for value in [" ", "\u{00A0}"] {
            let conditions = [makeCondition(kind, .contains, value)]
            #expect(RuleValidator.validate(conditions) == [.init(message: "Condition value cannot be empty")])
        }
    }

    @Test func conditionWithInvalidRegexReportsIssue() {
        let conditions = [makeCondition(.name, .matchesRegex, "[invalid")]
        #expect(RuleValidator.validate(conditions) == [.init(message: "Regex pattern is invalid")])
    }

    @Test func conditionWithValidRegexProducesNoIssues() {
        let conditions = [makeCondition(.name, .matchesRegex, "^file\\d+\\.txt$")]
        #expect(RuleValidator.validate(conditions).isEmpty)
    }

    @Test(arguments: ["0 minutes", "0 hours", "00 days", "minutes"])
    func relativeDurationBelowOneReportsIssue(value: String) {
        for op in [Operator.olderThan, .withinLast] {
            let conditions = [makeCondition(.dateModified, op, value)]
            #expect(RuleValidator.validate(conditions) == [.init(message: "Duration must be at least 1")])
        }
    }

    @Test(arguments: ["1 minutes", "5 minutes", "1 hours", "30 days"])
    func relativeDurationOfAtLeastOneProducesNoIssues(value: String) {
        for op in [Operator.olderThan, .withinLast] {
            #expect(RuleValidator.validate([makeCondition(.dateModified, op, value)]).isEmpty)
        }
    }

    @Test func absoluteDatesAreNotCheckedAsDurations() {
        #expect(RuleValidator.validate([makeCondition(.dateModified, .before, "2026-01-01")]).isEmpty)
    }

    @Test func multipleInvalidConditionsReportAllIssues() {
        let conditions = [
            makeCondition(.extension_, .is, ""),
            makeCondition(.name, .matchesRegex, "[invalid"),
        ]
        let issues = RuleValidator.validate(conditions)
        #expect(issues.count == 2)
    }

    @Test func syncFoldersWithoutDestinationReportsIssue() {
        for params: JSONValue in [.object([:]), .object([ActionParam.destination: .string(" ")])] {
            #expect(RuleValidator.validate([makeAction(.syncFolders, params)]) == [.init(message: "Destination path cannot be empty")])
        }
    }

    // MARK: - Actions

    @Test func moveToFolderWithValidDestinationProducesNoIssues() {
        let actions = [makeAction(.moveToFolder, .object(["destination": .string("/some/path")]))]
        #expect(RuleValidator.validate(actions).isEmpty)
    }

    @Test func moveToFolderWithEmptyDestinationReportsIssue() {
        let actions = [makeAction(.moveToFolder, .object(["destination": .string("")]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "Destination path cannot be empty")])
    }

    @Test func moveToFolderWithMissingDestinationReportsIssue() {
        let actions = [makeAction(.moveToFolder, .object([:]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "Destination path cannot be empty")])
    }

    @Test func copyToFolderWithValidDestinationProducesNoIssues() {
        let actions = [makeAction(.copyToFolder, .object(["destination": .string("/some/path")]))]
        #expect(RuleValidator.validate(actions).isEmpty)
    }

    @Test func copyToFolderWithEmptyDestinationReportsIssue() {
        let actions = [makeAction(.copyToFolder, .object(["destination": .string("")]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "Destination path cannot be empty")])
    }

    @Test func renameWithValidPatternProducesNoIssues() {
        let actions = [makeAction(.rename, .object(["pattern": .string("{name}")]))]
        #expect(RuleValidator.validate(actions).isEmpty)
    }

    @Test func renameWithEmptyPatternReportsIssue() {
        let actions = [makeAction(.rename, .object(["pattern": .string("")]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "Rename pattern cannot be empty")])
    }

    @Test func renameWithMissingPatternReportsIssue() {
        let actions = [makeAction(.rename, .object([:]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "Rename pattern cannot be empty")])
    }

    @Test func addTagWithValidTagProducesNoIssues() {
        let actions = [makeAction(.addTag, .object([ActionParam.tags: .stringArray(["Project"])]))]
        #expect(RuleValidator.validate(actions).isEmpty)
    }

    @Test func addTagWithEmptyTagsReportsIssue() {
        let actions = [makeAction(.addTag, .object([ActionParam.tags: .stringArray([])]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "At least one tag is required")])
    }

    @Test func addTagWithMissingTagsReportsIssue() {
        let actions = [makeAction(.addTag, .object([:]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "At least one tag is required")])
    }

    @Test func addTagWithOnlyBlankTagsReportsIssue() {
        let actions = [makeAction(.addTag, .object([ActionParam.tags: .stringArray(["  "])]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "At least one tag is required")])
    }

    @Test func removeTagWithMissingTagsReportsIssue() {
        let actions = [makeAction(.removeTag, .object([:]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "At least one tag is required")])
    }

    @Test func openApplicationWithValidApplicationProducesNoIssues() {
        let actions = [makeAction(.openApplication, .object([ActionParam.applicationPath: .string("/Applications/TextEdit.app")]))]
        #expect(RuleValidator.validate(actions).isEmpty)
    }

    @Test func openApplicationWithMissingApplicationReportsIssue() {
        let actions = [makeAction(.openApplication, .object([:]))]
        #expect(RuleValidator.validate(actions) == [.init(message: "Application cannot be empty")])
    }

    @Test func unrelatedActionProducesNoIssues() {
        let actions = [makeAction(.moveToTrash, .object([:]))]
        #expect(RuleValidator.validate(actions).isEmpty)
    }

    @Test func multipleInvalidActionsReportAllIssues() {
        let actions = [
            makeAction(.moveToFolder, .object(["destination": .string("")])),
            makeAction(.rename, .object(["pattern": .string("")])),
            makeAction(.addTag, .object([ActionParam.tags: .stringArray([])])),
            makeAction(.openApplication, .object([ActionParam.applicationPath: .string("  ")])),
        ]
        let issues = RuleValidator.validate(actions)
        #expect(issues.count == 4)
    }

    @Test func mixedValidAndInvalidActionReportsOnlyInvalid() {
        let actions = [
            makeAction(.moveToFolder, .object(["destination": .string("/valid")])),
            makeAction(.rename, .object(["pattern": .string("")])),
        ]
        #expect(RuleValidator.validate(actions) == [.init(message: "Rename pattern cannot be empty")])
    }
}
