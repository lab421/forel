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
@testable import ForelCore

@Suite struct RuleEngineTests {

    @Test func evaluateFileMatchesEnabledRulesWithAllOrAnyConditions() throws {
        let dir = TempDir()
        let file = dir.file("invoice.txt", contents: "paid")
        let rules = [
            makeRule(name: "all matched", conditionMatch: .all, conditions: [
                makeCondition(.name, .contains, "invoice"),
                makeCondition(.extension_, .is, "txt"),
            ]),
            makeRule(name: "any matched", conditionMatch: .any, conditions: [
                makeCondition(.name, .contains, "receipt"),
                makeCondition(.contents, .contains, "paid"),
            ]),
            makeRule(name: "disabled", enabled: false, conditions: [makeCondition(.extension_, .is, "pdf")]),
            makeRule(name: "empty"),
        ]

        let (matched, history) = RuleEngine.run(path: file, depth: 0, rules: rules, batchId: "batch")
        #expect(matched == ["all matched", "any matched", "empty"])
        #expect(history.isEmpty)
    }

    @Test func runIgnoresIncompleteBrowserDownloadsEvenWhenRuleWouldMatch() throws {
        let dir = TempDir()
        let file = dir.file("report.pdf.crdownload", contents: "")
        try setQuarantineAgent(file, agent: "Google Chrome")
        let destination = dir.dir("Documents")
        let rule = makeRule(
            name: "chrome downloads",
            conditions: [makeCondition(.downloadedWithApp, .is, "Google Chrome")],
            actions: [makeAction(.moveToFolder, .object(["destination": .string(destination)]))]
        )

        let (matched, history) = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")

        #expect(matched.isEmpty)
        #expect(history.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file))
        #expect(!FileManager.default.fileExists(atPath: (destination as NSString).appendingPathComponent("report.pdf.crdownload")))
    }

    @Test func previewFileIgnoresIncompleteBrowserDownloadsEvenWhenRuleWouldMatch() throws {
        let dir = TempDir()
        let file = dir.file("report.pdf.crdownload", contents: "")
        try setQuarantineAgent(file, agent: "Google Chrome")
        let rule = makeRule(
            name: "chrome downloads",
            conditions: [makeCondition(.downloadedWithApp, .is, "Google Chrome")]
        )

        #expect(RuleEngine.previewFile(path: file, depth: 0, rules: [rule]) == nil)
    }

    @Test func walkEntriesSkipsIncompleteBrowserDownloadsForFolderRuns() throws {
        let dir = TempDir()
        _ = dir.file("report.pdf.crdownload", contents: "")
        let finished = dir.file("report.pdf", contents: "done")

        #expect(RuleEngine.walkEntries(root: dir.path, maxDepth: 0).map(\.path) == [finished])
    }

    @Test func customFolderIconFileIsIgnoredByRunPreviewAndFolderWalk() throws {
        // "Icon\r" has no extension, so a "Kind is Document" rule would
        // otherwise move it and strip the folder of its custom icon.
        let dir = TempDir()
        let icon = dir.file("Icon\r", contents: "")
        let document = dir.file("notes.docx", contents: "done")
        let destination = dir.dir("Documents")
        let rule = makeRule(
            name: "documents",
            conditions: [makeCondition(.kind, .is, "document")],
            actions: [makeAction(.moveToFolder, .object(["destination": .string(destination)]))]
        )

        #expect(RuleEngine.previewFile(path: icon, depth: 0, rules: [rule]) == nil)
        let walked = RuleEngine.walkEntries(root: dir.path, maxDepth: 0).map(\.path)
        #expect(!walked.contains(icon))
        #expect(walked.contains(document))

        let (matched, history) = RuleEngine.run(path: icon, depth: 0, rules: [rule], batchId: "batch")

        #expect(matched.isEmpty)
        #expect(history.isEmpty)
        #expect(FileManager.default.fileExists(atPath: icon))
    }

    @Test func conditionOrderDoesNotChangeAllOrAnyMatching() throws {
        // `ruleMatches` evaluates cheap conditions before `contents` and
        // short-circuits. Reordering must not change the boolean outcome, so a
        // `contents` condition that disagrees with a cheap one decides `.all`
        // and `.any` exactly as if it were evaluated in declaration order.
        let dir = TempDir()
        let file = dir.file("invoice.txt", contents: "paid")
        let rules = [
            // `.all`: cheap name passes but contents disagrees -> no match,
            // regardless of which condition is listed first.
            makeRule(name: "all contents-gated", conditionMatch: .all, conditions: [
                makeCondition(.contents, .contains, "refunded"),
                makeCondition(.name, .contains, "invoice"),
            ]),
            // `.any`: cheap name fails but contents matches -> match.
            makeRule(name: "any contents-gated", conditionMatch: .any, conditions: [
                makeCondition(.name, .contains, "receipt"),
                makeCondition(.contents, .contains, "paid"),
            ]),
        ]

        let (matched, _) = RuleEngine.run(path: file, depth: 0, rules: rules, batchId: "batch")
        #expect(matched == ["any contents-gated"])
    }

    @Test func allConditionsCombineRegexWithCompleteFilenameExclusionsInPreviewAndRun() throws {
        let dir = TempDir()
        let destination = dir.dir("Processed")
        let excluded = ["Desktop.ini", "Thumbs.db", "$RECYCLE.BIN"]
        let included = dir.file("report.pdf")
        let excludedPaths = excluded.map { dir.file($0) }
        let rule = makeRule(
            name: "move non-system files",
            conditionMatch: .all,
            conditions: [
                makeCondition(.name, .matchesRegex, #"^[^.]"#),
                makeCondition(.name, .isNot, "Desktop.ini"),
                makeCondition(.name, .isNot, "Thumbs.db"),
                makeCondition(.name, .isNot, "$RECYCLE.BIN"),
            ],
            actions: [makeAction(.moveToFolder, .object(["destination": .string(destination)]))]
        )

        #expect(RuleEngine.previewFile(path: included, depth: 0, rules: [rule]) != nil)
        for path in excludedPaths {
            #expect(RuleEngine.previewFile(path: path, depth: 0, rules: [rule]) == nil)
        }

        for path in excludedPaths {
            let result = RuleEngine.run(path: path, depth: 0, rules: [rule], batchId: "excluded")
            #expect(result.matched.isEmpty)
            #expect(result.history.isEmpty)
            #expect(FileManager.default.fileExists(atPath: path))
        }

        let includedResult = RuleEngine.run(path: included, depth: 0, rules: [rule], batchId: "included")
        #expect(includedResult.matched == ["move non-system files"])
        #expect(includedResult.history.count == 1)
        #expect(FileManager.default.fileExists(
            atPath: (destination as NSString).appendingPathComponent("report.pdf")
        ))
    }

    @Test func previewFileHidesAlreadyAppliedActions() throws {
        let dir = TempDir()
        let file = dir.file("photo.jpg", contents: "img")
        var rule = makeRule(name: "label jpgs", conditions: [makeCondition(.extension_, .is, "jpg")])
        rule.actions = [
            makeAction(.setColorLabel, .object(["color": .string("Yellow")]), position: 1),
            makeAction(.addTag, .object(["tags": .stringArray(["Sorted"])]), position: 2),
        ]

        let before = RuleEngine.previewFile(path: file, depth: 0, rules: [rule])
        #expect(before?.rules[0].actions.count == 2)
        #expect(before?.rules[0].actions.map(\.status) == [.wouldRun, .wouldRun])

        let (_, history) = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")
        #expect(history.count == 2)
        #expect(history.allSatisfy { $0.reversible })
        let after = RuleEngine.previewFile(path: file, depth: 0, rules: [rule])
        #expect(after?.rules[0].actions.map(\.status) == [.wouldSkip, .wouldSkip])
    }

    @Test func previewFileReturnsOrderedActionsWithoutExecutingThem() throws {
        let dir = TempDir()
        let file = dir.file("invoice.pdf", contents: "paid")
        let destination = dir.dir("Processed")
        var rule = makeRule(name: "archive invoice", conditions: [makeCondition(.extension_, .is, "pdf")])
        rule.actions = [
            makeAction(.addTag, .object(["tag": .string("Reviewed")]), position: 1),
            makeAction(.moveToFolder, .object(["destination": .string(destination)]), position: 2),
        ]

        let preview = RuleEngine.previewFile(path: file, depth: 0, rules: [rule])
        #expect(preview != nil)
        #expect(FileManager.default.fileExists(atPath: file))
        #expect(!FileManager.default.fileExists(atPath: (destination as NSString).appendingPathComponent("invoice.pdf")))
        #expect(preview?.name == "invoice.pdf")
        #expect(preview?.rules[0].ruleName == "archive invoice")
        #expect(preview?.rules[0].actions.map(\.description) == [
            "Add tag 'Reviewed'",
            "Move to \((destination as NSString).appendingPathComponent("invoice.pdf"))",
        ])
        #expect(preview?.rules[0].actions.map(\.sourcePath) == [file, file])
        #expect(preview?.rules[0].actions[1].targetPath == (destination as NSString).appendingPathComponent("invoice.pdf"))
        #expect(preview?.rules[0].actions.map(\.status) == [.wouldRun, .wouldRun])
    }

    @Test func previewSyncFoldersUpdatesExistingCounterpartWithoutExecuting() throws {
        let dir = TempDir()
        let sourceRoot = dir.dir("Source")
        let targetRoot = dir.dir("Target")
        let source = (sourceRoot as NSString).appendingPathComponent("note.txt")
        let target = (targetRoot as NSString).appendingPathComponent("note.txt")
        try "new".write(toFile: source, atomically: true, encoding: .utf8)
        try "old".write(toFile: target, atomically: true, encoding: .utf8)
        let rule = makeRule(
            name: "sync",
            actions: [makeAction(.syncFolders, .object([
                ActionParam.destination: .string(targetRoot),
                ]))]
        )

        let preview = RuleEngine.previewFile(path: source, depth: 0, rules: [rule], root: sourceRoot)

        #expect(preview?.rules[0].actions[0].kind == .syncFolders)
        #expect(preview?.rules[0].actions[0].targetPath == target)
        #expect(preview?.rules[0].actions[0].status == .wouldRun)
        #expect(try String(contentsOfFile: target, encoding: .utf8) == "old")
        #expect(!FileManager.default.fileExists(atPath: (targetRoot as NSString).appendingPathComponent("note (1).txt")))
    }

    @Test func runSyncFoldersUpdatesExistingCounterpartWithoutDuplicate() throws {
        let dir = TempDir()
        let sourceRoot = dir.dir("Source")
        let targetRoot = dir.dir("Target")
        let source = (sourceRoot as NSString).appendingPathComponent("note.txt")
        let target = (targetRoot as NSString).appendingPathComponent("note.txt")
        try "new".write(toFile: source, atomically: true, encoding: .utf8)
        try "old".write(toFile: target, atomically: true, encoding: .utf8)
        let rule = makeRule(
            name: "sync",
            actions: [makeAction(.syncFolders, .object([
                ActionParam.destination: .string(targetRoot),
                ]))]
        )

        let result = RuleEngine.run(path: source, depth: 0, rules: [rule], batchId: "batch", root: sourceRoot)

        #expect(result.history.count == 1)
        #expect(result.history[0].actionKind == .syncFolders)
        #expect(result.history[0].status == .applied)
        #expect(result.history[0].resultPath == target)
        #expect(try String(contentsOfFile: target, encoding: .utf8) == "new")
        #expect(!FileManager.default.fileExists(atPath: (targetRoot as NSString).appendingPathComponent("note (1).txt")))
    }

    @Test func runSyncFoldersAgainLeavesAnUnchangedCounterpartAlone() throws {
        let dir = TempDir()
        let sourceRoot = dir.dir("Source")
        let targetRoot = dir.dir("Target")
        let source = (sourceRoot as NSString).appendingPathComponent("note.txt")
        let target = (targetRoot as NSString).appendingPathComponent("note.txt")
        try "note".write(toFile: source, atomically: true, encoding: .utf8)
        let rule = makeRule(name: "sync", actions: [makeAction(.syncFolders, .object([ActionParam.destination: .string(targetRoot)]))])

        _ = RuleEngine.run(path: source, depth: 0, rules: [rule], batchId: "first", root: sourceRoot)
        let firstCopy = FileFingerprint.identity(target)
        let second = RuleEngine.run(path: source, depth: 0, rules: [rule], batchId: "second", root: sourceRoot)

        #expect(second.history.map(\.status) == [.skipped])
        #expect(FileFingerprint.identity(target) == firstCopy)
    }

    @Test func runSyncFoldersCopiesAPackageWithItsContents() throws {
        let dir = TempDir()
        let sourceRoot = dir.dir("Source")
        let targetRoot = dir.dir("Target")
        let package = (sourceRoot as NSString).appendingPathComponent("Notes.rtfd")
        try FileManager.default.createDirectory(atPath: package, withIntermediateDirectories: true)
        try "hello".write(toFile: (package as NSString).appendingPathComponent("TXT.rtf"), atomically: true, encoding: .utf8)
        let copied = (targetRoot as NSString).appendingPathComponent("Notes.rtfd/TXT.rtf")
        let rule = makeRule(name: "sync", actions: [makeAction(.syncFolders, .object([ActionParam.destination: .string(targetRoot)]))])

        _ = RuleEngine.run(path: package, depth: 0, rules: [rule], batchId: "first", root: sourceRoot)
        #expect(try String(contentsOfFile: copied, encoding: .utf8) == "hello")
        let second = RuleEngine.run(path: package, depth: 0, rules: [rule], batchId: "second", root: sourceRoot)
        #expect(second.history.map(\.status) == [.skipped])

        try "hello again".write(toFile: (package as NSString).appendingPathComponent("TXT.rtf"), atomically: true, encoding: .utf8)
        let third = RuleEngine.run(path: package, depth: 0, rules: [rule], batchId: "third", root: sourceRoot)
        #expect(third.history.map(\.status) == [.applied])
        #expect(try String(contentsOfFile: copied, encoding: .utf8) == "hello again")
    }

    @Test func previewFileShowsConditionResults() throws {
        let dir = TempDir()
        let file = dir.file("invoice.pdf", contents: "paid")
        let rule = makeRule(
            name: "maybe invoice",
            conditionMatch: .any,
            conditions: [
                makeCondition(.name, .contains, "receipt"),
                makeCondition(.extension_, .is, "pdf"),
            ],
            actions: [makeAction(.addTag, .object(["tag": .string("Reviewed")]))]
        )

        let preview = RuleEngine.previewFile(path: file, depth: 0, rules: [rule])

        #expect(preview?.rules[0].conditions.map(\.matched) == [false, true])
        #expect(preview?.rules[0].conditions.map(\.kind) == [.name, .extension_])
    }

    @Test func previewFileShowsMatchedRulesWithoutActions() throws {
        let dir = TempDir()
        let file = dir.file("invoice.pdf", contents: "paid")
        let rule = makeRule(
            name: "review invoices",
            conditions: [makeCondition(.extension_, .is, "pdf")]
        )

        let preview = RuleEngine.previewFile(path: file, depth: 0, rules: [rule])

        #expect(preview?.name == "invoice.pdf")
        #expect(preview?.rules.map(\.ruleName) == ["review invoices"])
        #expect(preview?.rules[0].conditions.map(\.matched) == [true])
        #expect(preview?.rules[0].actions.isEmpty == true)
    }

    /// `moveToFolder` resolves a same-name conflict itself (default: rename
    /// the incoming file) rather than blocking, so Dry Run shows the actual
    /// destination Run Now/the watcher will use — no `(1)`-suffixed surprise
    /// at execution time that didn't appear in the preview.
    @Test func previewFileResolvesDestinationConflictByRenamingWithoutMutatingFiles() throws {
        let dir = TempDir()
        let file = dir.file("invoice.pdf", contents: "paid")
        let destination = dir.dir("Processed")
        let conflict = (destination as NSString).appendingPathComponent("invoice.pdf")
        try "existing".write(toFile: conflict, atomically: true, encoding: .utf8)
        let rule = makeRule(
            name: "archive invoice",
            actions: [makeAction(.moveToFolder, .object(["destination": .string(destination)]))]
        )

        let preview = RuleEngine.previewFile(path: file, depth: 0, rules: [rule])

        let renamed = (destination as NSString).appendingPathComponent("invoice (1).pdf")
        #expect(preview?.rules[0].actions[0].status == .wouldRun)
        #expect(preview?.rules[0].actions[0].targetPath == renamed)
        #expect(FileManager.default.fileExists(atPath: file))
        #expect(!FileManager.default.fileExists(atPath: renamed))
        #expect((try String(contentsOfFile: conflict, encoding: .utf8)) == "existing")
    }

    @Test func previewFileSkipsAMoveToFolderThatWouldLandInTheSameFolderItsAlreadyIn() throws {
        let dir = TempDir()
        let pdfDir = dir.dir("PDF")
        let existing = (pdfDir as NSString).appendingPathComponent("existing.pdf")
        try "x".write(toFile: existing, atomically: true, encoding: .utf8)
        let rule = makeRule(
            name: "sort pdf",
            actions: [makeAction(.moveToFolder, .object(["destination": .string(pdfDir)]))]
        )

        let preview = RuleEngine.previewFile(path: existing, depth: 0, rules: [rule])

        #expect(preview?.rules[0].actions[0].status == .wouldSkip)
        let numberedDuplicate = (pdfDir as NSString).appendingPathComponent("existing (1).pdf")
        #expect(!FileManager.default.fileExists(atPath: numberedDuplicate))
    }

    @Test func previewFileFollowsSimulatedRenameThroughFollowingRules() throws {
        let dir = TempDir()
        let file = dir.file("draft.pdf", contents: "content")
        let archivedDir = dir.dir("Archived")
        let renameRule = makeRule(
            name: "Rename to final",
            actions: [makeAction(.rename, .object(["pattern": .string("final.pdf")]))]
        )
        let archiveRenamedRule = makeRule(
            name: "Archive final",
            conditions: [makeCondition(.name, .contains, "final")],
            actions: [makeAction(.moveToFolder, .object(["destination": .string(archivedDir)]))]
        )

        let preview = RuleEngine.previewFile(path: file, depth: 0, rules: [renameRule, archiveRenamedRule])
        let renamed = (dir.path as NSString).appendingPathComponent("final.pdf")

        #expect(preview?.rules.map(\.ruleName) == ["Rename to final", "Archive final"])
        #expect(preview?.rules[1].conditions.map(\.matched) == [true])
        #expect(preview?.rules[1].actions[0].sourcePath == renamed)
        #expect(FileManager.default.fileExists(atPath: file))
        #expect(!FileManager.default.fileExists(atPath: renamed))

        let result = RuleEngine.run(
            path: file,
            depth: 0,
            rules: [renameRule, archiveRenamedRule],
            batchId: "batch",
            root: dir.path
        )
        #expect(preview?.rules.map(\.ruleName) == result.matched)
        #expect(preview?.rules.flatMap { $0.actions.map(\.kind) } == result.history.map(\.actionKind))
    }

    @Test func recursionDepthBlocksNestedMatchesButAllowsDirectChildren() throws {
        let dir = TempDir()
        let direct = dir.file("direct.txt", contents: "direct")
        let nestedDir = dir.dir("Nested")
        let nested = (nestedDir as NSString).appendingPathComponent("inside.txt")
        try "nested".write(toFile: nested, atomically: true, encoding: .utf8)

        let shallowRule = makeRule(name: "shallow", conditions: [makeCondition(.name, .contains, "direct")], recursionDepth: 0)

        #expect(RuleEngine.run(path: direct, depth: 0, rules: [shallowRule], batchId: "batch").matched == ["shallow"])
        #expect(RuleEngine.run(path: nested, depth: 1, rules: [shallowRule], batchId: "batch").matched == [])
    }

    @Test func recursionDepthSupportsCurrentFolderLimitedDepthAndAllLevels() throws {
        let ruleCurrent = makeRule(name: "current", recursionDepth: 0)
        let ruleOneLevel = makeRule(name: "one level", recursionDepth: 1)
        let ruleAllLevels = makeRule(name: "all levels", recursionDepth: nil)

        #expect(RuleEngine.run(path: "/tmp/file.txt", depth: 0, rules: [ruleCurrent, ruleOneLevel, ruleAllLevels], batchId: "batch").matched == [
            "current",
            "one level",
            "all levels",
        ])
        #expect(RuleEngine.run(path: "/tmp/Sub/file.txt", depth: 1, rules: [ruleCurrent, ruleOneLevel, ruleAllLevels], batchId: "batch").matched == [
            "one level",
            "all levels",
        ])
        #expect(RuleEngine.run(path: "/tmp/Sub/Deep/file.txt", depth: 2, rules: [ruleCurrent, ruleOneLevel, ruleAllLevels], batchId: "batch").matched == [
            "all levels",
        ])
    }

    @Test func maxRuleDepthIgnoresDisabledRules() throws {
        let currentFolderRule = makeRule(name: "current", enabled: true, recursionDepth: 0)
        let disabledAllLevelsRule = makeRule(name: "disabled all levels", enabled: false, recursionDepth: nil)

        #expect(RuleEngine.maxRuleDepth([currentFolderRule, disabledAllLevelsRule]) == 0)
    }

    @Test func maxRuleDepthFallsBackToCurrentFolderWhenNoRulesAreEnabled() throws {
        let disabledAllLevelsRule = makeRule(name: "disabled all levels", enabled: false, recursionDepth: nil)

        #expect(RuleEngine.maxRuleDepth([disabledAllLevelsRule]) == 0)
    }

    @Test func walkEntriesAtCurrentFolderDepthDoesNotDescendIntoSubfolders() throws {
        let dir = TempDir()
        let direct = dir.file("direct.txt")
        let nestedDir = dir.dir("Nested")
        let nested = (nestedDir as NSString).appendingPathComponent("inside.txt")
        try "nested".write(toFile: nested, atomically: true, encoding: .utf8)

        let entries = RuleEngine.walkEntries(root: dir.path, maxDepth: 0)

        #expect(entries.map(\.path) == [nestedDir, direct].sorted())
        #expect(!entries.contains { $0.path == nested })
        #expect(entries.allSatisfy { $0.depth == 0 })
    }

    /// Shared by Run Now and Dry Run: an app is one item, its contents stay out.
    @Test func walkEntriesListsPackagesWithoutTheirContents() throws {
        let dir = TempDir()
        let app = dir.dir("Some.app")
        _ = dir.dir("Some.app/Contents/Resources")
        try "x".write(toFile: (app as NSString).appendingPathComponent("Contents/Resources/icon.png"), atomically: true, encoding: .utf8)
        let plain = dir.dir("Plain")
        let inside = (plain as NSString).appendingPathComponent("photo.png")
        try "x".write(toFile: inside, atomically: true, encoding: .utf8)

        #expect(RuleEngine.walkEntries(root: dir.path, maxDepth: nil).map(\.path) == [plain, inside, app])
        #expect(RuleEngine.walkEntries(root: app, maxDepth: nil).isEmpty)
    }

    @Test func walkEntriesSkipsMacOSAndOfficeSystemFiles() throws {
        let dir = TempDir()
        let real = dir.file("report.pdf")
        _ = dir.file(".DS_Store")
        _ = dir.file("._report.pdf") // AppleDouble resource fork
        _ = dir.file("~$budget.docx") // Office lock file for an open document

        let entries = RuleEngine.walkEntries(root: dir.path, maxDepth: 0)

        #expect(entries.map(\.path) == [real])
    }

    @Test func evaluateFileExecutesMatchingRulesAndSkipsNonMatchingRules() throws {
        let dir = TempDir()
        let file = dir.file("photo.jpg", contents: "image")
        let matching = makeRule(
            name: "matching image",
            conditions: [
                makeCondition(.extension_, .is, "jpg"),
                makeCondition(.kind, .is, "image"),
            ],
            actions: [makeAction(.addTag, .object(["tags": .stringArray(["Matched"])]))]
        )
        let nonMatching = makeRule(
            name: "non matching pdf",
            conditions: [makeCondition(.kind, .is, "pdf")],
            actions: [makeAction(.addTag, .object(["tags": .stringArray(["Wrong"])]))]
        )

        let result = RuleEngine.run(path: file, depth: 0, rules: [matching, nonMatching], batchId: "batch")

        #expect(result.matched == ["matching image"])
        #expect(result.history.count == 1)
        #expect(FinderTags.read(file) == ["Matched"])
    }

    @Test func evaluateFileRecordsSkippedActions() throws {
        let dir = TempDir()
        let file = dir.file("same.txt", contents: "content")
        let rule = makeRule(
            name: "No-op rename",
            actions: [makeAction(.rename, .object(["pattern": .string("same.txt")]))]
        )

        let result = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")

        #expect(result.history.count == 1)
        #expect(result.history[0].status == .skipped)
        #expect(result.history[0].originalPath == file)
        #expect(result.history[0].resultPath == file)
        #expect(result.history[0].reversible == false)
        #expect(result.history[0].message == "Skipped because the action would not change this file.")
        #expect(FileManager.default.fileExists(atPath: file))
    }

    @Test func evaluateFileRecordsFailedActions() throws {
        let dir = TempDir()
        let file = dir.file("script.txt", contents: "content")
        let rule = makeRule(
            name: "Failing script",
            actions: [makeAction(.runScript, .object(["script": .string("exit 7")]))]
        )

        let result = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")

        #expect(result.history.count == 1)
        #expect(result.history[0].status == .failed)
        #expect(result.history[0].originalPath == file)
        #expect(result.history[0].resultPath == file)
        #expect(result.history[0].reversible == false)
        #expect(result.history[0].message?.contains("script exited with status 7") == true)
        #expect(FileManager.default.fileExists(atPath: file))
    }

    @Test func runSkipsAMoveToFolderThatWouldLandInTheSameFolderItsAlreadyIn() throws {
        let dir = TempDir()
        let pdfDir = dir.dir("PDF")
        let existing = (pdfDir as NSString).appendingPathComponent("existing.pdf")
        try "x".write(toFile: existing, atomically: true, encoding: .utf8)
        let rule = makeRule(
            name: "sort pdf",
            actions: [makeAction(.moveToFolder, .object(["destination": .string(pdfDir)]))]
        )

        let result = RuleEngine.run(path: existing, depth: 0, rules: [rule], batchId: "batch")

        let numberedDuplicate = (pdfDir as NSString).appendingPathComponent("existing (1).pdf")
        #expect(!FileManager.default.fileExists(atPath: numberedDuplicate))
        #expect(FileManager.default.fileExists(atPath: existing))
        #expect(result.history.count == 1)
        #expect(result.history[0].status == .skipped)
    }

    /// A skip that already says why keeps its own message in Activity,
    /// whatever language that message is in.
    @Test func explainedSkipsKeepTheirOwnMessage() throws {
        let dir = TempDir()
        let pdfDir = dir.dir("PDFs")
        let existing = dir.file("PDFs/existing.pdf", contents: "x")
        let inPlace = makeRule(
            name: "already sorted",
            actions: [makeAction(.moveToFolder, .object(["destination": .string(pdfDir)]))]
        )
        let alreadyThere = RuleEngine.run(path: existing, depth: 0, rules: [inPlace], batchId: "batch")
        #expect(alreadyThere.history.map(\.status) == [.skipped])
        #expect(alreadyThere.history.first?.message == "Already in destination")

        let incoming = dir.file("existing.pdf", contents: "y")
        let skipConflicts = makeRule(
            name: "skip duplicates",
            actions: [makeAction(.moveToFolder, .object([
                "destination": .string(pdfDir),
                ActionParam.onConflict: .string(MoveConflictResolution.skip.rawValue),
            ]))]
        )
        let conflict = RuleEngine.run(path: incoming, depth: 0, rules: [skipConflicts], batchId: "batch")
        #expect(conflict.history.map(\.status) == [.skipped])
        #expect(conflict.history.first?.message == "Skip — a file already exists at \(existing)")
    }

    @Test func runResolvesDestinationConflictByRenamingByDefault() throws {
        let dir = TempDir()
        let destination = dir.dir("Archive")
        let existing = (destination as NSString).appendingPathComponent("note.txt")
        try "old".write(toFile: existing, atomically: true, encoding: .utf8)
        let file = dir.file("note.txt", contents: "new")
        let rule = makeRule(
            name: "archive",
            actions: [makeAction(.moveToFolder, .object(["destination": .string(destination)]))]
        )

        let result = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")

        let numbered = (destination as NSString).appendingPathComponent("note (1).txt")
        #expect(result.history.count == 1)
        #expect(result.history[0].status == .applied)
        #expect(result.history[0].resultPath == numbered)
        #expect(try String(contentsOfFile: existing, encoding: .utf8) == "old")
        #expect(try String(contentsOfFile: numbered, encoding: .utf8) == "new")
    }

    @Test func runReplacesExistingFileWhenConfigured() throws {
        let dir = TempDir()
        let destination = dir.dir("Archive")
        let existing = (destination as NSString).appendingPathComponent("note.txt")
        try "old".write(toFile: existing, atomically: true, encoding: .utf8)
        let file = dir.file("note.txt", contents: "new")
        let rule = makeRule(
            name: "archive",
            actions: [makeAction(.moveToFolder, .object([
                "destination": .string(destination),
                "on_conflict": .string("replace"),
            ]))]
        )

        let result = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")

        #expect(result.history.count == 1)
        #expect(result.history[0].status == .applied)
        #expect(result.history[0].resultPath == existing)
        #expect(try String(contentsOfFile: existing, encoding: .utf8) == "new")
    }

    @Test func runSkipOnConflictStopsLaterActionsInTheSameRule() throws {
        let dir = TempDir()
        let destination = dir.dir("Archive")
        let existing = (destination as NSString).appendingPathComponent("note.txt")
        try "old".write(toFile: existing, atomically: true, encoding: .utf8)
        let file = dir.file("note.txt", contents: "new")
        var rule = makeRule(name: "archive then tag")
        rule.actions = [
            makeAction(.moveToFolder, .object([
                "destination": .string(destination),
                "on_conflict": .string("skip"),
            ]), position: 0),
            makeAction(.addTag, .object(["tag": .string("Archived")]), position: 1),
        ]

        let result = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")

        #expect(FileManager.default.fileExists(atPath: file))
        #expect(FinderTags.read(file).isEmpty)
        #expect(result.history.count == 1)
        #expect(result.history[0].status == .skipped)
    }

    @Test func runSkippedCopyDoesNotStopLaterActionsInTheSameRule() throws {
        let dir = TempDir()
        let destination = dir.dir("Backup")
        let existing = (destination as NSString).appendingPathComponent("note.txt")
        try "old".write(toFile: existing, atomically: true, encoding: .utf8)
        let file = dir.file("note.txt", contents: "new")
        var rule = makeRule(name: "backup then tag")
        rule.actions = [
            makeAction(.copyToFolder, .object([
                "destination": .string(destination),
                "on_conflict": .string("skip"),
            ]), position: 0),
            makeAction(.addTag, .object(["tag": .string("Reviewed")]), position: 1),
        ]

        let result = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")

        #expect(result.history.count == 2)
        #expect(result.history[0].status == .skipped)
        #expect(result.history[1].status == .applied)
        #expect(FinderTags.read(file) == ["Reviewed"])
    }

    @Test func previewMoveToFolderContinuesLaterActionsOnMovedPath() throws {
        let dir = TempDir()
        let destination = dir.dir("PDF")
        let file = dir.file("image.png", contents: "image")
        let moved = (destination as NSString).appendingPathComponent("image.png")
        var rule = makeRule(
            name: "move then color",
            conditions: [makeCondition(.extension_, .is, "png")]
        )
        rule.actions = [
            makeAction(.moveToFolder, .object(["destination": .string(destination)]), position: 0),
            makeAction(.setColorLabel, .object(["color": .string("Red")]), position: 1),
        ]

        let preview = RuleEngine.previewFile(path: file, depth: 0, rules: [rule])

        #expect(preview?.rules[0].actions.map(\.kind) == [.moveToFolder, .setColorLabel])
        #expect(preview?.rules[0].actions.map(\.status) == [.wouldRun, .wouldRun])
        #expect(preview?.rules[0].actions[1].sourcePath == moved)
    }

    /// A file moved out of the watched folder is no longer the folder's:
    /// its later rules leave it alone, in Run Now/watching and in Dry Run.
    @Test func laterRulesSkipAFileMovedOutOfTheWatchedFolder() throws {
        let outside = TempDir()
        let root = TempDir()
        let file = root.file("bill.pdf", contents: "pdf")
        let destination = outside.dir("Bills")
        var first = makeRule(name: "bills", conditions: [makeCondition(.extension_, .is, "pdf")])
        first.actions = [makeAction(.moveToFolder, .object(["destination": .string(destination)]), ruleId: first.id)]
        var second = makeRule(name: "everything", conditions: [makeCondition(.kind, .isNot, "folder")])
        second.actions = [makeAction(.moveToFolder, .object(["destination": .string(root.dir("Sorted"))]), ruleId: second.id)]

        let preview = try #require(RuleEngine.previewFile(path: file, depth: 0, rules: [first, second], root: root.path))
        #expect(preview.rules.map(\.ruleId) == [first.id])

        let result = RuleEngine.run(path: file, depth: 0, rules: [first, second], batchId: "batch", root: root.path)
        #expect(result.matched == ["bills"])
        #expect(FileManager.default.fileExists(atPath: (destination as NSString).appendingPathComponent("bill.pdf")))
    }

    @Test func runMoveToFolderContinuesLaterActionsOnMovedPath() throws {
        let dir = TempDir()
        let destination = dir.dir("PDF")
        let file = dir.file("image.png", contents: "image")
        let moved = (destination as NSString).appendingPathComponent("image.png")
        var rule = makeRule(
            name: "move then color",
            conditions: [makeCondition(.extension_, .is, "png")]
        )
        rule.actions = [
            makeAction(.moveToFolder, .object(["destination": .string(destination)]), position: 0),
            makeAction(.setColorLabel, .object(["color": .string("Red")]), position: 1),
        ]

        let result = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")

        #expect(result.history.map(\.actionKind) == [.moveToFolder, .setColorLabel])
        #expect(result.history.allSatisfy { $0.status == .applied })
        #expect(!FileManager.default.fileExists(atPath: file))
        #expect(FileManager.default.fileExists(atPath: moved))
        #expect(FinderTags.currentColorName(moved) == "red")
    }

    @Test func previewUncompressContinuesLaterActionsOnExtractedPath() throws {
        let dir = TempDir()
        let staging = dir.dir("staging")
        try "hello".write(toFile: (staging as NSString).appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let zip = (dir.path as NSString).appendingPathComponent("download.zip")
        try makeZip(in: staging, items: ["report.txt"], destination: zip)
        try FileManager.default.removeItem(atPath: staging)

        let extracted = (dir.path as NSString).appendingPathComponent("report.txt")
        let renamed = (dir.path as NSString).appendingPathComponent("final.txt")
        var rule = makeRule(name: "unzip then rename", conditions: [makeCondition(.kind, .is, "archive")])
        rule.actions = [
            makeAction(.uncompress, .object([:]), position: 0),
            makeAction(.rename, .object(["pattern": .string("final.txt")]), position: 1),
        ]

        let preview = RuleEngine.previewFile(path: zip, depth: 0, rules: [rule])

        #expect(preview?.rules[0].actions.map(\.kind) == [.uncompress, .rename])
        #expect(preview?.rules[0].actions.map(\.status) == [.wouldRun, .wouldRun])
        #expect(preview?.rules[0].actions[1].sourcePath == extracted)
        #expect(preview?.rules[0].actions[1].targetPath == renamed)
        #expect(!FileManager.default.fileExists(atPath: extracted))
    }

    @Test func runUncompressContinuesLaterActionsOnExtractedPath() throws {
        let dir = TempDir()
        let staging = dir.dir("staging")
        try "hello".write(toFile: (staging as NSString).appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let zip = (dir.path as NSString).appendingPathComponent("download.zip")
        try makeZip(in: staging, items: ["report.txt"], destination: zip)
        try FileManager.default.removeItem(atPath: staging)

        let final = (dir.path as NSString).appendingPathComponent("final.txt")
        var rule = makeRule(name: "unzip then rename", conditions: [makeCondition(.kind, .is, "archive")])
        rule.actions = [
            makeAction(.uncompress, .object([:]), position: 0),
            makeAction(.rename, .object(["pattern": .string("final.txt")]), position: 1),
        ]

        let result = RuleEngine.run(path: zip, depth: 0, rules: [rule], batchId: "batch")

        #expect(result.history.map(\.actionKind) == [.uncompress, .rename])
        #expect(result.history.allSatisfy { $0.status == .applied })
        #expect(!FileManager.default.fileExists(atPath: zip))
        #expect(FileManager.default.fileExists(atPath: final))
        #expect(try String(contentsOfFile: final, encoding: .utf8) == "hello")
    }

    @Test func previewUncompressSkipConflictStopsLaterActions() throws {
        let dir = TempDir()
        let existing = dir.file("report.txt", contents: "existing")
        let staging = dir.dir("staging")
        try "new".write(toFile: (staging as NSString).appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let zip = (dir.path as NSString).appendingPathComponent("download.zip")
        try makeZip(in: staging, items: ["report.txt"], destination: zip)
        try FileManager.default.removeItem(atPath: staging)

        var rule = makeRule(name: "skip unzip then rename", conditions: [makeCondition(.kind, .is, "archive")])
        rule.actions = [
            makeAction(.uncompress, .object([ActionParam.onConflict: .string(MoveConflictResolution.skip.rawValue)]), position: 0),
            makeAction(.rename, .object(["pattern": .string("final.txt")]), position: 1),
        ]

        let preview = RuleEngine.previewFile(path: zip, depth: 0, rules: [rule])

        #expect(preview?.rules[0].actions.map(\.kind) == [.uncompress])
        #expect(preview?.rules[0].actions[0].status == .wouldSkip)
        #expect(try String(contentsOfFile: existing, encoding: .utf8) == "existing")
    }

    @Test func runUncompressSkipConflictStopsLaterActions() throws {
        let dir = TempDir()
        let existing = dir.file("report.txt", contents: "existing")
        let staging = dir.dir("staging")
        try "new".write(toFile: (staging as NSString).appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        let zip = (dir.path as NSString).appendingPathComponent("download.zip")
        try makeZip(in: staging, items: ["report.txt"], destination: zip)
        try FileManager.default.removeItem(atPath: staging)
        let wronglyRenamedArchive = (dir.path as NSString).appendingPathComponent("final.txt")

        var rule = makeRule(name: "skip unzip then rename", conditions: [makeCondition(.kind, .is, "archive")])
        rule.actions = [
            makeAction(.uncompress, .object([ActionParam.onConflict: .string(MoveConflictResolution.skip.rawValue)]), position: 0),
            makeAction(.rename, .object(["pattern": .string("final.txt")]), position: 1),
        ]

        let result = RuleEngine.run(path: zip, depth: 0, rules: [rule], batchId: "batch")

        #expect(result.history.map(\.actionKind) == [.uncompress])
        #expect(result.history[0].status == .skipped)
        #expect(FileManager.default.fileExists(atPath: zip))
        #expect(!FileManager.default.fileExists(atPath: wronglyRenamedArchive))
        #expect(try String(contentsOfFile: existing, encoding: .utf8) == "existing")
    }

    @Test func previewRenameAfterSimulatedMoveDoesNotNeedMovedFileToExistYet() throws {
        let dir = TempDir()
        let firstDestination = dir.dir("PDF")
        let secondDestination = dir.dir("DMG")
        let file = dir.file("image.png", contents: "image")
        let secondMoved = (secondDestination as NSString).appendingPathComponent("image.png")
        let renamed = (secondDestination as NSString).appendingPathComponent("image-moved.png")
        var rule = makeRule(
            name: "move twice then rename",
            conditions: [makeCondition(.extension_, .is, "png")]
        )
        rule.actions = [
            makeAction(.moveToFolder, .object(["destination": .string(firstDestination)]), position: 0),
            makeAction(.moveToFolder, .object(["destination": .string(secondDestination)]), position: 1),
            makeAction(.rename, .object(["pattern": .string("{name}-moved")]), position: 2),
        ]

        let preview = RuleEngine.previewFile(path: file, depth: 0, rules: [rule])

        #expect(preview?.rules[0].actions.map(\.kind) == [.moveToFolder, .moveToFolder, .rename])
        #expect(preview?.rules[0].actions.map(\.status) == [.wouldRun, .wouldRun, .wouldRun])
        #expect(preview?.rules[0].actions[2].sourcePath == secondMoved)
        #expect(preview?.rules[0].actions[2].targetPath == renamed)
        #expect(!FileManager.default.fileExists(atPath: secondMoved))
        #expect(!FileManager.default.fileExists(atPath: renamed))
    }

    @Test func copiedFilesContinueThroughFollowingRulesWithoutRepeatingCopyRule() throws {
        let dir = TempDir()
        let file = dir.file("document.pdf", contents: "content")
        let archivedDir = dir.dir("Archived")

        let labelRule = makeRule(
            name: "Change color label",
            actions: [makeAction(.setColorLabel, .object(["color": .string("Blue")]))]
        )
        let copyRule = makeRule(
            name: "Copy",
            actions: [makeAction(.copyToFolder, .object(["destination": .string(dir.path)]))]
        )
        let deleteDuplicateRule = makeRule(
            name: "Delete duplicates",
            conditionMatch: .any,
            conditions: [
                makeCondition(.name, .contains, "(1)"),
                makeCondition(.name, .contains, "(2)"),
            ],
            actions: [makeAction(.moveToFolder, .object(["destination": .string(archivedDir)]))]
        )

        let result = RuleEngine.run(
            path: file,
            depth: 0,
            rules: [labelRule, copyRule, deleteDuplicateRule],
            batchId: "batch",
            root: dir.path
        )

        let duplicate = (dir.path as NSString).appendingPathComponent("document (1).pdf")
        let archivedDuplicate = (archivedDir as NSString).appendingPathComponent("document (1).pdf")

        #expect(result.matched == ["Change color label", "Copy", "Delete duplicates"])
        #expect(result.history.map(\.actionKind) == [.setColorLabel, .copyToFolder, .moveToFolder])
        #expect(result.history[1].resultPath == duplicate)
        #expect(result.history[2].originalPath == duplicate)
        #expect(FileManager.default.fileExists(atPath: file))
        #expect(!FileManager.default.fileExists(atPath: duplicate))
        #expect(FileManager.default.fileExists(atPath: archivedDuplicate))
        #expect(!FileManager.default.fileExists(atPath: (dir.path as NSString).appendingPathComponent("document (2).pdf")))
    }

    @Test func renamedFilesContinueThroughFollowingRulesAtTheirNewName() throws {
        let dir = TempDir()
        let file = dir.file("draft.pdf", contents: "content")
        let archivedDir = dir.dir("Archived")

        let renameRule = makeRule(
            name: "Rename to final",
            actions: [makeAction(.rename, .object(["pattern": .string("final.pdf")]))]
        )
        let archiveRenamedRule = makeRule(
            name: "Archive final",
            conditions: [makeCondition(.name, .contains, "final")],
            actions: [makeAction(.moveToFolder, .object(["destination": .string(archivedDir)]))]
        )
        let shouldNeverMatchOldName = makeRule(
            name: "Would only match the old name",
            conditions: [makeCondition(.name, .contains, "draft")],
            actions: [makeAction(.addTag, .object(["tags": .stringArray(["Stale"])]))]
        )

        let result = RuleEngine.run(
            path: file,
            depth: 0,
            rules: [renameRule, archiveRenamedRule, shouldNeverMatchOldName],
            batchId: "batch",
            root: dir.path
        )

        let renamed = (dir.path as NSString).appendingPathComponent("final.pdf")
        let archived = (archivedDir as NSString).appendingPathComponent("final.pdf")

        #expect(result.matched == ["Rename to final", "Archive final"])
        #expect(result.history.map(\.actionKind) == [.rename, .moveToFolder])
        #expect(result.history[1].originalPath == renamed)
        #expect(!FileManager.default.fileExists(atPath: file))
        #expect(!FileManager.default.fileExists(atPath: renamed))
        #expect(FileManager.default.fileExists(atPath: archived))
    }

    @Test func pathDepthComputesRelativeDepthFromRoot() throws {
        #expect(RuleEngine.pathDepth(root: "/Users/x/Inbox", path: "/Users/x/Inbox/file.txt") == 0)
        #expect(RuleEngine.pathDepth(root: "/Users/x/Inbox", path: "/Users/x/Inbox/Sub/file.txt") == 1)
        #expect(RuleEngine.pathDepth(root: "/Users/x/Inbox", path: "/Users/x/Other/file.txt") == nil)
    }

    @Test(arguments: [ActionKind.moveToFolder, .copyToFolder])
    func unreachableDestinationIsFlaggedInPreviewAndFailsWhenRun(kind: ActionKind) throws {
        let dir = TempDir()
        let file = dir.file("report.pdf", contents: "done")
        // Like a NAS share that isn't mounted: the folder is missing and
        // nothing can be created under /Volumes.
        let volume = "ForelMissingShare-\(UUID().uuidString)"
        let destination = "/Volumes/\(volume)/Inbox"
        let rule = makeRule(
            name: "to nas",
            conditions: [makeCondition(.extension_, .is, "pdf")],
            actions: [makeAction(kind, .object(["destination": .string(destination)]))]
        )

        let preview = try #require(RuleEngine.previewFile(path: file, depth: 0, rules: [rule]))
        let action = try #require(preview.rules.first?.actions.first)
        #expect(action.status == .wouldRun)
        #expect(action.warning?.contains("“\(volume)” isn't connected") == true)

        // The warning only informs: the run still attempts the action, and
        // records the real failure without touching the file. The failure
        // names the missing share rather than a file system error.
        let (_, history) = RuleEngine.run(path: file, depth: 0, rules: [rule], batchId: "batch")
        #expect(history.map(\.status) == [.failed])
        #expect(history.first?.message?.contains("“\(volume)” isn't connected") == true)
        #expect(FileManager.default.fileExists(atPath: file))
        #expect(RunSummary.message(for: history) == "Run complete — 1 action failed")
    }

    @Test func reachableDestinationHasNoWarningEvenBeforeItExists() throws {
        let dir = TempDir()
        let file = dir.file("report.pdf", contents: "done")
        let existing = dir.dir("Documents")
        let notCreatedYet = (dir.path as NSString).appendingPathComponent("Archive/2026/10")

        for destination in [existing, notCreatedYet] {
            let rule = makeRule(
                name: "sort",
                conditions: [makeCondition(.extension_, .is, "pdf")],
                actions: [makeAction(.moveToFolder, .object(["destination": .string(destination)]))]
            )
            let preview = try #require(RuleEngine.previewFile(path: file, depth: 0, rules: [rule]))
            #expect(preview.rules.first?.actions.first?.warning == nil)
        }
    }
}
