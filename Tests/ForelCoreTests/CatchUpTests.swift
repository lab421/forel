import Foundation
import Testing
@testable import ForelCore

/// Files that arrive while Forel isn't running get their rules at the next
/// launch; files that were there before stay put.
@Suite struct CatchUpTests {
    private struct Setup {
        let dir = TempDir()
        let input: String
        let output: String
        let db: Database
        let coordinator: WatcherCoordinator

        init(action: ActionKind = .moveToFolder) throws {
            input = dir.dir("Input")
            output = dir.dir("Output")
            let folder = WatchedFolder(path: input)
            var rule = makeRule(folderId: folder.id, name: "Text files")
            rule.conditions = [makeCondition(.extension_, .is, "txt", ruleId: rule.id)]
            rule.actions = [makeAction(action, .object([ActionParam.destination: .string(output)]), ruleId: rule.id)]
            db = try Database(path: dir.path + "/rules.db")
            try db.insertFolder(folder)
            try db.insertRule(rule)
            coordinator = WatcherCoordinator(db: db, settleInterval: 0.01)
        }

        /// The moment Forel stopped: files created before it were already
        /// there. Dates added are whole seconds, so it sits past a second
        /// boundary.
        func stopForel() -> Date {
            Thread.sleep(forTimeInterval: 1.1)
            let stopped = Date()
            Thread.sleep(forTimeInterval: 1.1)
            return stopped
        }
    }

    @Test func runsTheRulesOnFilesThatArrivedWhileForelWasStopped() throws {
        let setup = try Setup()
        let before = setup.dir.file("Input/before.txt", contents: "old")
        let stopped = setup.stopForel()
        let during = setup.dir.file("Input/during.txt", contents: "new")

        setup.coordinator.catchUp(watchedFolders: [setup.input], arrivedAfter: stopped)
        setup.coordinator.waitForPendingEvents()

        #expect(FileManager.default.fileExists(atPath: before))
        #expect(!FileManager.default.fileExists(atPath: during))
        #expect(FileManager.default.fileExists(atPath: setup.output + "/during.txt"))
        #expect(try setup.db.listHistory().map(\.originalPath) == [during])
    }

    @Test func leavesFilesTheWatcherAlreadyHandled() throws {
        let setup = try Setup(action: .copyToFolder)
        let stopped = setup.stopForel()
        let file = setup.dir.file("Input/report.txt", contents: "report")
        // The watcher copied it before Forel was stopped.
        setup.coordinator.enqueue(event: .pathArrived(file))
        setup.coordinator.waitForPendingEvents()

        setup.coordinator.catchUp(watchedFolders: [setup.input], arrivedAfter: stopped)
        setup.coordinator.waitForPendingEvents()

        #expect(try setup.db.listHistory().count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: setup.output) == ["report.txt"])
    }

    @Test func arrivalUsesTheDateAddedOrElseTheCreationDate() throws {
        let dir = TempDir()
        let file = dir.file("note.txt", contents: "x")
        #expect(WatcherCoordinator.arrived(file, after: Date().addingTimeInterval(-60)))
        #expect(!WatcherCoordinator.arrived(file, after: Date().addingTimeInterval(60)))
        #expect(!WatcherCoordinator.arrived(dir.path + "/missing", after: .distantPast))
    }
}
