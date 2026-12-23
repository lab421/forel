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

@Suite struct WatcherCoordinatorTests {
    private final class SummaryBox: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [WatcherActivitySummary] = []

        func append(_ summary: WatcherActivitySummary) {
            lock.lock()
            values.append(summary)
            lock.unlock()
        }

        func snapshot() -> [WatcherActivitySummary] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }
    }

    private final class SignalCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func increment() {
            lock.lock()
            value += 1
            lock.unlock()
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    private func makeDB() throws -> Database {
        try Database(path: ":memory:")
    }

    @Test func handleTriggersPlanAndExecution() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.txt")
        let destination = dir.dir("Archive")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "archive")
        rule.conditions = [makeCondition(.extension_, .is, "txt", ruleId: rule.id)]
        rule.actions = [makeAction(.moveToFolder, .object(["destination": .string(destination)]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: file)

        let movedPath = (destination as NSString).appendingPathComponent("a.txt")
        #expect(FileManager.default.fileExists(atPath: movedPath))
        #expect(!FileManager.default.fileExists(atPath: file))
        #expect(try db.listHistory().count == 1)
    }

    @Test(arguments: [
        (ConditionKind.name, " ", "my file.txt"),
        (.extension_, "\u{00A0}", "document.a\u{00A0}b"),
    ])
    func savedConditionMatchesSpacesInPreviewAndExecution(kind: ConditionKind, value: String, filename: String) throws {
        let db = try makeDB()
        let source = TempDir()
        let archive = TempDir()
        let folder = WatchedFolder(path: source.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "Archive files matching spaces")
        rule.conditions = [makeCondition(kind, .contains, value, ruleId: rule.id)]
        rule.actions = [makeAction(
            .moveToFolder, .object(["destination": .string(archive.path)]), position: 0, ruleId: rule.id
        )]
        try db.insertRule(rule)
        let rules = try db.listRules(folderId: folder.id)
        let savedRule = try #require(rules.first)
        #expect(savedRule.conditions.first?.value == value)
        #expect(RuleValidator.validate(savedRule.conditions).isEmpty)

        let matchingFile = source.file(filename)
        let otherFile = source.file("other.txt")
        let archivedFile = archive.path + "/" + filename
        let preview = RuleEngine.previewFile(path: matchingFile, depth: 0, rules: rules, root: source.path)
        #expect(preview?.rules.first?.actions.first?.targetPath == archivedFile)
        #expect(RuleEngine.previewFile(path: otherFile, depth: 0, rules: rules, root: source.path) == nil)
        #expect(FileManager.default.fileExists(atPath: matchingFile))

        let usage = MonthlyFileUsageStore()
        let manualHistory = try RuleEngine.walkEntries(root: source.path, maxDepth: RuleEngine.maxRuleDepth(rules))
            .flatMap { entry in
                try usage.runWithFreePlan(path: entry.path, depth: entry.depth, rules: rules, batchId: "manual",
                                         root: source.path, isPro: true).history
            }
        #expect(manualHistory.map(\.originalPath) == [matchingFile])
        #expect(FileManager.default.fileExists(atPath: archivedFile))
        #expect(FileManager.default.fileExists(atPath: otherFile))

        let newFilename = "new-" + filename
        let newMatchingFile = source.file(newFilename)
        let newOtherFile = source.file("new-other.txt")
        let coordinator = WatcherCoordinator(db: db, settleInterval: 0.05)
        coordinator.enqueue(event: .pathArrived(newMatchingFile))
        coordinator.enqueue(event: .pathArrived(newOtherFile))
        coordinator.waitForPendingEvents()
        #expect(try db.listHistory().map(\.originalPath) == [newMatchingFile])
        #expect(FileManager.default.fileExists(atPath: archive.path + "/" + newFilename))
        #expect(FileManager.default.fileExists(atPath: newOtherFile))
    }

    @Test func successiveArrivalsAllRunAfterAnEarlierFileWasMoved() throws {
        let db = try makeDB()
        let dir = TempDir()
        let destination = dir.dir("Network Share")
        let files = ["first.mp3", "second.mp3", "third.mp3"].map { dir.file($0) }
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)

        var rule = makeRule(folderId: folder.id, name: "move mp3 files")
        rule.conditions = [makeCondition(.extension_, .is, "mp3", ruleId: rule.id)]
        rule.actions = [
            makeAction(
                .moveToFolder,
                .object(["destination": .string(destination)]),
                position: 0,
                ruleId: rule.id
            ),
        ]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db, settleInterval: 0.05)
        for file in files {
            coordinator.enqueue(event: .pathArrived(file))
        }
        coordinator.waitForPendingEvents()

        for file in files {
            let destinationPath = (destination as NSString).appendingPathComponent(
                (file as NSString).lastPathComponent
            )
            #expect(FileManager.default.fileExists(atPath: destinationPath))
            #expect(!FileManager.default.fileExists(atPath: file))
        }
        #expect(try db.listHistory().count == files.count)
    }

    @Test func watcherActivityReportsAppliedActionsOnly() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.txt")
        let destination = dir.dir("Archive")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "archive")
        rule.conditions = [makeCondition(.extension_, .is, "txt", ruleId: rule.id)]
        rule.actions = [makeAction(.moveToFolder, .object(["destination": .string(destination)]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        let summaries = SummaryBox()
        coordinator.onActivity = { summary in
            summaries.append(summary)
        }

        coordinator.handle(path: file)

        #expect(summaries.snapshot() == [
            WatcherActivitySummary(actionCount: 1, fileCount: 1, ruleNames: ["archive"])
        ])
    }

    @Test func watcherActivityDoesNotReportSkippedActions() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.txt")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "already there")
        rule.conditions = [makeCondition(.extension_, .is, "txt", ruleId: rule.id)]
        rule.actions = [makeAction(.moveToFolder, .object(["destination": .string(dir.path)]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        let summaries = SummaryBox()
        coordinator.onActivity = { summary in
            summaries.append(summary)
        }

        coordinator.handle(path: file)

        #expect(summaries.snapshot().isEmpty)
        #expect(try db.listHistory().count == 1)
        #expect(try db.listHistory()[0].status == .skipped)
    }

    @Test func handleHonorsCompleteFilenameExclusionsCombinedWithRegex() throws {
        let db = try makeDB()
        let dir = TempDir()
        let excluded = dir.file("Desktop.ini")
        let included = dir.file("report.pdf")
        let destination = dir.dir("Archive")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "archive downloads")
        rule.conditions = [
            makeCondition(.name, .matchesRegex, #"^[^.]"#, ruleId: rule.id),
            makeCondition(.name, .isNot, "Desktop.ini", ruleId: rule.id),
        ]
        rule.actions = [
            makeAction(
                .moveToFolder,
                .object(["destination": .string(destination)]),
                ruleId: rule.id
            ),
        ]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: excluded)
        coordinator.handle(path: included)

        #expect(FileManager.default.fileExists(atPath: excluded))
        #expect(FileManager.default.fileExists(
            atPath: (destination as NSString).appendingPathComponent("report.pdf")
        ))
        #expect(try db.listHistory().count == 1)
    }

    @Test func processingStateIsSetWhileWatcherEventRuns() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.txt")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)

        var rule = makeRule(folderId: folder.id, name: "matching rule")
        rule.conditions = [makeCondition(.extension_, .is, "txt", ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        let callbackStarted = DispatchSemaphore(value: 0)
        let releaseCallback = DispatchSemaphore(value: 0)
        coordinator.onRuleMatched = { _, _ in
            callbackStarted.signal()
            _ = releaseCallback.wait(timeout: .now() + 2)
        }

        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            coordinator.handle(path: file)
            finished.signal()
        }

        #expect(callbackStarted.wait(timeout: .now() + 2) == .success)
        #expect(coordinator.isProcessing(in: dir.path))

        releaseCallback.signal()
        #expect(finished.wait(timeout: .now() + 2) == .success)
        #expect(!coordinator.isProcessing(in: dir.path))
    }

    /// The bug this whole table exists to fix: `copyToFolder` never moves
    /// its source out of scope, so repeated/duplicate FSEvents for the same
    /// untouched file used to keep re-copying — piling up Activity entries
    /// indefinitely under the watcher (Run Now, a single pass, never showed
    /// the problem).
    @Test func repeatedEventsForAnUnchangedSourceDoNotPileUpCopies() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.png")
        let destination = dir.dir("PNGCopies")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "png copy")
        rule.conditions = [makeCondition(.extension_, .is, "png", ruleId: rule.id)]
        rule.actions = [makeAction(.copyToFolder, .object([
            "destination": .string(destination),
            "on_conflict": .string("replace"),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        for _ in 0..<5 {
            coordinator.handle(path: file)
        }

        #expect(try db.listHistory().count == 1)
    }

    @Test func rescanSubtreeProcessesMissedArrivalsAndSkipsUnchangedFiles() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.pdf")
        let destination = dir.dir("PDF")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "pdf copy")
        rule.conditions = [makeCondition(.extension_, .is, "pdf", ruleId: rule.id)]
        rule.actions = [makeAction(.copyToFolder, .object([
            "destination": .string(destination),
            "on_conflict": .string("replace"),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(event: .rescanSubtree(dir.path))
        coordinator.handle(event: .rescanSubtree(dir.path))

        let copiedPath = (destination as NSString).appendingPathComponent("a.pdf")
        #expect(FileManager.default.fileExists(atPath: copiedPath))
        #expect(try db.listHistory().count == 1)
        #expect(FileManager.default.fileExists(atPath: file))
    }

    @Test func rescanSubtreeHonorsRuleDepthAndTemporaryDownloadExclusions() throws {
        let db = try makeDB()
        let dir = TempDir()
        _ = dir.file("ready.pdf")
        _ = dir.file("pending.pdf.crdownload")
        let nested = dir.dir("Nested")
        _ = (nested as NSString).appendingPathComponent("deep.pdf")
        try "deep".write(toFile: (nested as NSString).appendingPathComponent("deep.pdf"), atomically: true, encoding: .utf8)
        let destination = dir.dir("PDF")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "current folder pdf copy", recursionDepth: 0)
        rule.conditions = [makeCondition(.extension_, .is, "pdf", ruleId: rule.id)]
        rule.actions = [makeAction(.copyToFolder, .object([
            "destination": .string(destination),
            "on_conflict": .string("rename"),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(event: .rescanSubtree(dir.path))

        #expect(FileManager.default.fileExists(atPath: (destination as NSString).appendingPathComponent("ready.pdf")))
        #expect(!FileManager.default.fileExists(atPath: (destination as NSString).appendingPathComponent("pending.pdf.crdownload")))
        #expect(!FileManager.default.fileExists(atPath: (destination as NSString).appendingPathComponent("deep.pdf")))
        #expect(try db.listHistory().count == 1)
    }

    @Test func rescanSubtreeFromNestedDirectoryDoesNotEscapeRuleDepth() throws {
        let db = try makeDB()
        let dir = TempDir()
        let nested = dir.dir("Nested")
        let nestedFile = (nested as NSString).appendingPathComponent("deep.pdf")
        try "deep".write(toFile: nestedFile, atomically: true, encoding: .utf8)
        let destination = dir.dir("PDF")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "current folder pdf copy", recursionDepth: 0)
        rule.conditions = [makeCondition(.extension_, .is, "pdf", ruleId: rule.id)]
        rule.actions = [makeAction(.copyToFolder, .object(["destination": .string(destination)]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(event: .rescanSubtree(nested))

        #expect(!FileManager.default.fileExists(atPath: (destination as NSString).appendingPathComponent("deep.pdf")))
        #expect(try db.listHistory().isEmpty)
    }

    /// A duplicate/coalesced FSEvent for the *original* path of a file the
    /// watcher just successfully moved away must not be replanned and fail
    /// with a noisy "doesn't exist" entry — there's nothing left to evaluate.
    @Test func duplicateEventForAnAlreadyMovedAwayPathRecordsNoFailure() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.txt")
        let destination = dir.dir("Archive")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "archive")
        rule.conditions = [makeCondition(.extension_, .is, "txt", ruleId: rule.id)]
        rule.actions = [makeAction(.moveToFolder, .object(["destination": .string(destination)]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: file)
        coordinator.handle(path: file) // duplicate event for the now-vacated path

        let history = try db.listHistory()
        #expect(history.count == 1)
        #expect(history[0].status == .applied)
    }

    /// Regression guard for the inverse bug: a path nothing has evaluated
    /// before — like a file a previous rule just moved here — must still get
    /// its full chance, even though the destination folder is also watched.
    @Test func laterRuleStillAppliesAfterAnEarlierRuleMovedTheFile() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.png")
        let pngDir = dir.dir("PNG")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)

        var moveRule = makeRule(folderId: folder.id, name: "move pngs")
        moveRule.conditions = [makeCondition(.extension_, .is, "png", ruleId: moveRule.id)]
        moveRule.actions = [makeAction(.moveToFolder, .object(["destination": .string(pngDir)]), position: 0, ruleId: moveRule.id)]
        try db.insertRule(moveRule)

        var colorRule = makeRule(folderId: folder.id, name: "color pngs", recursionDepth: 3)
        colorRule.conditions = [makeCondition(.extension_, .is, "png", ruleId: colorRule.id)]
        colorRule.actions = [makeAction(.setColorLabel, .object(["color": .string("Blue")]), position: 0, ruleId: colorRule.id)]
        try db.insertRule(colorRule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: file)

        let movedPath = (pngDir as NSString).appendingPathComponent("a.png")
        #expect(FileManager.default.fileExists(atPath: movedPath))

        // The move's own follow-up FSEvent for the new path.
        coordinator.handle(path: movedPath)

        #expect(FinderTags.currentColorName(movedPath) == "blue")
        #expect(try db.listHistory().contains { $0.actionKind == .setColorLabel && $0.status == .applied })
    }

    @Test func resultEventAfterMoveAndRenameDoesNotRepeatTheSameRule() throws {
        let db = try makeDB()
        let dir = TempDir()
        let file = dir.file("a.png")
        let pngDir = dir.dir("PNG")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)

        var rule = makeRule(folderId: folder.id, name: "move and rename", recursionDepth: 2)
        rule.conditions = [makeCondition(.extension_, .is, "png", ruleId: rule.id)]
        rule.actions = [
            makeAction(.moveToFolder, .object(["destination": .string(pngDir)]), position: 0, ruleId: rule.id),
            makeAction(.rename, .object(["pattern": .string("{name}-moved")]), position: 1, ruleId: rule.id),
        ]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: file)

        let renamedPath = (pngDir as NSString).appendingPathComponent("a-moved.png")
        #expect(FileManager.default.fileExists(atPath: renamedPath))

        coordinator.handle(path: renamedPath)

        let repeatedPath = (pngDir as NSString).appendingPathComponent("a-moved-moved.png")
        #expect(FileManager.default.fileExists(atPath: renamedPath))
        #expect(!FileManager.default.fileExists(atPath: repeatedPath))
        #expect(try db.listHistory().filter { $0.ruleId == rule.id }.count == 2)
    }

    @Test func alreadyInDestinationIsSkippedByTheWatcher() throws {
        let db = try makeDB()
        let dir = TempDir()
        let pdfDir = dir.dir("PDF")
        let existing = (pdfDir as NSString).appendingPathComponent("existing.pdf")
        try "x".write(toFile: existing, atomically: true, encoding: .utf8)

        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sort pdf", recursionDepth: nil)
        rule.conditions = [makeCondition(.extension_, .is, "pdf", ruleId: rule.id)]
        rule.actions = [makeAction(.moveToFolder, .object(["destination": .string(pdfDir)]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(path: existing)

        #expect(FileManager.default.fileExists(atPath: existing))
        let numberedDuplicate = (pdfDir as NSString).appendingPathComponent("existing (1).pdf")
        #expect(!FileManager.default.fileExists(atPath: numberedDuplicate))
    }

}

extension WatcherCoordinatorTests {
    @Test func syncFolderDeletionMovesCounterpartToTrash() throws {
        let db = try makeDB()
        let dir = TempDir()
        let source = dir.dir("Source")
        let target = dir.dir("Target")
        let folder = WatchedFolder(path: source)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sync", recursionDepth: nil)
        rule.actions = [makeAction(.syncFolders, .object([
            ActionParam.destination: .string(target),
            ActionParam.syncDeletePolicy: .string(SyncDeletePolicy.moveToTrash.rawValue),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let deleted = (source as NSString).appendingPathComponent("a.txt")
        let counterpart = (target as NSString).appendingPathComponent("a.txt")
        try writeSyncCopy("other", to: counterpart, from: (source as NSString).appendingPathComponent("a.txt"))

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(event: .pathRemoved(deleted))

        #expect(!FileManager.default.fileExists(atPath: counterpart))
        let history = try db.listHistory()
        #expect(history.count == 1)
        #expect(history[0].actionKind == .syncFolders)
        #expect(history[0].reversible)
    }

    @Test func syncFolderDeletionKeepsCounterpartByDefault() throws {
        let db = try makeDB()
        let dir = TempDir()
        let source = dir.dir("Source")
        let target = dir.dir("Target")
        let folder = WatchedFolder(path: source)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sync", recursionDepth: nil)
        rule.actions = [makeAction(.syncFolders, .object([ActionParam.destination: .string(target)]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)
        let counterpart = (target as NSString).appendingPathComponent("a.txt")
        try writeSyncCopy("other", to: counterpart, from: (source as NSString).appendingPathComponent("a.txt"))

        WatcherCoordinator(db: db).handle(event: .pathRemoved((source as NSString).appendingPathComponent("a.txt")))

        #expect(FileManager.default.fileExists(atPath: counterpart))
        #expect(try db.listHistory().isEmpty)
    }

    @Test func syncFolderDeletionCanDeleteCounterpartPermanently() throws {
        let db = try makeDB()
        let dir = TempDir()
        let source = dir.dir("Source")
        let target = dir.dir("Target")
        let folder = WatchedFolder(path: source)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sync", recursionDepth: nil)
        rule.actions = [makeAction(.syncFolders, .object([
            ActionParam.destination: .string(target),
            ActionParam.syncDeletePolicy: .string(SyncDeletePolicy.delete.rawValue),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)
        let counterpart = (target as NSString).appendingPathComponent("a.txt")
        try writeSyncCopy("other", to: counterpart, from: (source as NSString).appendingPathComponent("a.txt"))

        WatcherCoordinator(db: db).handle(event: .pathRemoved((source as NSString).appendingPathComponent("a.txt")))

        #expect(!FileManager.default.fileExists(atPath: counterpart))
        let history = try db.listHistory()
        #expect(history.map(\.status) == [.applied])
        #expect(history.map(\.reversible) == [false])
    }

    @Test func syncFolderWatchedFolderRenamedAwayKeepsTheMirror() throws {
        let db = try makeDB()
        let dir = TempDir()
        let source = dir.dir("Source")
        let target = dir.dir("Target")
        let folder = WatchedFolder(path: source)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sync", recursionDepth: nil)
        rule.actions = [makeAction(.syncFolders, .object([
            ActionParam.destination: .string(target),
            ActionParam.syncDeletePolicy: .string(SyncDeletePolicy.delete.rawValue),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)
        let counterpart = (target as NSString).appendingPathComponent("a.txt")
        try writeSyncCopy("a", to: counterpart, from: (source as NSString).appendingPathComponent("a.txt"))

        // Renaming the watched folder, or moving it to the Trash, reports it
        // where it used to be.
        try FileManager.default.moveItem(atPath: source, toPath: source + " old")
        WatcherCoordinator(db: db).handle(event: .pathArrived(source))

        #expect(FileManager.default.fileExists(atPath: counterpart))
        #expect(try db.listHistory().isEmpty)
    }

    @Test func syncFolderDeletionRemovesFoldersWithSystemFilesAndPackages() throws {
        let db = try makeDB()
        let dir = TempDir()
        let source = dir.dir("Source")
        let target = dir.dir("Target")
        let folder = WatchedFolder(path: source)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sync", recursionDepth: nil)
        rule.actions = [makeAction(.syncFolders, .object([
            ActionParam.destination: .string(target),
            ActionParam.syncDeletePolicy: .string(SyncDeletePolicy.delete.rawValue),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)
        let sub = (target as NSString).appendingPathComponent("Sub")
        try makeSyncCopyFolder(sub, from: (source as NSString).appendingPathComponent("Sub"))
        try writeSyncCopy("a", to: (sub as NSString).appendingPathComponent("a.txt"), from: (source as NSString).appendingPathComponent("Sub/a.txt"))
        try "finder".write(toFile: (sub as NSString).appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)
        let package = (target as NSString).appendingPathComponent("Notes.rtfd")
        try makeSyncCopyFolder(package, from: (source as NSString).appendingPathComponent("Notes.rtfd"))
        try "hello".write(toFile: (package as NSString).appendingPathComponent("TXT.rtf"), atomically: true, encoding: .utf8)

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(event: .pathRemoved((source as NSString).appendingPathComponent("Sub")))
        coordinator.handle(event: .pathRemoved((source as NSString).appendingPathComponent("Notes.rtfd")))

        #expect(!FileManager.default.fileExists(atPath: sub))
        #expect(!FileManager.default.fileExists(atPath: package))
    }

    @Test func syncFolderPathRenamedAwayIsTreatedAsDeletion() throws {
        let db = try makeDB()
        let dir = TempDir()
        let source = dir.dir("Source")
        let target = dir.dir("Target")
        let folder = WatchedFolder(path: source)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sync", recursionDepth: nil)
        rule.actions = [makeAction(.syncFolders, .object([
            ActionParam.destination: .string(target),
            ActionParam.syncDeletePolicy: .string(SyncDeletePolicy.moveToTrash.rawValue),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        let deleted = (source as NSString).appendingPathComponent("a.txt")
        let counterpart = (target as NSString).appendingPathComponent("a.txt")
        try writeSyncCopy("other", to: counterpart, from: (source as NSString).appendingPathComponent("a.txt"))

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(event: .pathArrived(deleted))

        #expect(!FileManager.default.fileExists(atPath: counterpart))
        let history = try db.listHistory()
        #expect(history.count == 1)
        #expect(history[0].actionKind == .syncFolders)
    }

    @Test func syncFolderRemovalOfARecreatedFileKeepsCounterpart() throws {
        let db = try makeDB()
        let dir = TempDir()
        let source = dir.dir("Source")
        let target = dir.dir("Target")
        let folder = WatchedFolder(path: source)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sync", recursionDepth: nil)
        rule.actions = [makeAction(.syncFolders, .object([
            ActionParam.destination: .string(target),
            ActionParam.syncDeletePolicy: .string(SyncDeletePolicy.moveToTrash.rawValue),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)

        // A safe save removes the file and writes it again at once.
        let saved = (source as NSString).appendingPathComponent("a.txt")
        try "saved".write(toFile: saved, atomically: true, encoding: .utf8)
        let counterpart = (target as NSString).appendingPathComponent("a.txt")
        try writeSyncCopy("other", to: counterpart, from: (source as NSString).appendingPathComponent("a.txt"))

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(event: .pathRemoved(saved))

        #expect(try String(contentsOfFile: counterpart, encoding: .utf8) == "saved")
    }

    @Test func syncFolderDeletionOnlyTrashesFilesTheRuleCovers() throws {
        let db = try makeDB()
        let dir = TempDir()
        let source = dir.dir("Source")
        let target = dir.dir("Target")
        let folder = WatchedFolder(path: source)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "sync pdf", recursionDepth: nil)
        rule.conditions = [makeCondition(.extension_, .is, "pdf", ruleId: rule.id)]
        rule.actions = [makeAction(.syncFolders, .object([
            ActionParam.destination: .string(target),
            ActionParam.syncDeletePolicy: .string(SyncDeletePolicy.moveToTrash.rawValue),
        ]), position: 0, ruleId: rule.id)]
        try db.insertRule(rule)
        let notes = (target as NSString).appendingPathComponent("notes.txt")
        let invoice = (target as NSString).appendingPathComponent("invoice.pdf")
        try writeSyncCopy("notes", to: notes, from: (source as NSString).appendingPathComponent("notes.txt"))
        try writeSyncCopy("pdf", to: invoice, from: (source as NSString).appendingPathComponent("invoice.pdf"))

        let coordinator = WatcherCoordinator(db: db)
        coordinator.handle(event: .pathRemoved((source as NSString).appendingPathComponent("notes.txt")))
        coordinator.handle(event: .pathRemoved((source as NSString).appendingPathComponent("invoice.pdf")))

        #expect(FileManager.default.fileExists(atPath: notes))
        #expect(!FileManager.default.fileExists(atPath: invoice))
    }

    @Test func recordedHistoryIsSignalledForFailuresToo() throws {
        let db = try makeDB()
        let dir = TempDir()
        let moved = dir.file("a.txt")
        let failing = dir.file("b.md")
        let untouched = dir.file("c.jpg")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "archive")
        rule.conditions = [makeCondition(.extension_, .is, "txt", ruleId: rule.id)]
        rule.actions = [makeAction(.moveToFolder, .object(["destination": .string(dir.dir("Archive"))]), position: 0, ruleId: rule.id)]
        var failingRule = makeRule(folderId: folder.id, name: "to system")
        failingRule.conditions = [makeCondition(.extension_, .is, "md", ruleId: failingRule.id)]
        failingRule.actions = [makeAction(.moveToFolder, .object(["destination": .string("/System/ForelNotWritable")]), position: 0, ruleId: failingRule.id)]
        try db.insertRule(rule)
        try db.insertRule(failingRule)

        let coordinator = WatcherCoordinator(db: db)
        let signals = SignalCounter()
        coordinator.onHistoryRecorded = { signals.increment() }

        coordinator.handle(path: moved)
        coordinator.handle(path: failing)
        coordinator.handle(path: untouched)

        // One signal per run that recorded something; none when no rule matched.
        #expect(signals.count == 2)
        #expect(try db.listHistory().map(\.status).filter { $0 == .failed }.count == 1)
    }
}
