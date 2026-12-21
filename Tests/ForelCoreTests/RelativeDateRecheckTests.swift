import Foundation
import Testing
@testable import ForelCore

/// "Date modified is not in the last 5 minutes" starts matching a file with
/// nothing happening to it. The watcher checks those rules again from time
/// to time and runs them once, without running the file's other rules again.
@Suite struct RelativeDateRecheckTests {
    private static func setModified(_ path: String, minutesAgo: Double) {
        try! FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-minutesAgo * 60)], ofItemAtPath: path
        )
    }

    private static func olderThan5Minutes(ruleId: String = "rule") -> Condition {
        makeCondition(.dateModified, .olderThan, "5 minutes", ruleId: ruleId)
    }

    // MARK: - Which rule became due

    @Test func aRuleIsDueWhenTimeMadeItMatchBetweenTwoChecks() {
        let dir = TempDir()
        let file = dir.file("report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 10)
        let rule = makeRule(name: "Old", conditions: [Self.olderThan5Minutes()])
        let now = Date()

        // 30 minutes ago the file was 20 minutes from being old enough.
        #expect(RelativeDateRecheck.becameDue(rule, path: file, depth: 0, since: now.addingTimeInterval(-30 * 60), until: now, allowOCR: false))
        // 2 minutes ago it was already old enough: it matched back then.
        #expect(!RelativeDateRecheck.becameDue(rule, path: file, depth: 0, since: now.addingTimeInterval(-2 * 60), until: now, allowOCR: false))
    }

    @Test func aFileThatIsNotOldEnoughYetIsNotDue() {
        let dir = TempDir()
        let file = dir.file("report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 1)
        let rule = makeRule(name: "Old", conditions: [Self.olderThan5Minutes()])
        let now = Date()

        #expect(!RelativeDateRecheck.becameDue(rule, path: file, depth: 0, since: now.addingTimeInterval(-30 * 60), until: now, allowOCR: false))
    }

    @Test func otherConditionsMustStillMatch() {
        let dir = TempDir()
        let file = dir.file("report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 10)
        let rule = makeRule(name: "Old PDFs", conditions: [
            Self.olderThan5Minutes(),
            makeCondition(.extension_, .is, "pdf"),
        ])
        let now = Date()

        #expect(!RelativeDateRecheck.becameDue(rule, path: file, depth: 0, since: now.addingTimeInterval(-30 * 60), until: now, allowOCR: false))
    }

    @Test func anAnyRuleThatAlreadyMatchedForAnotherReasonIsNotDue() {
        let dir = TempDir()
        let file = dir.file("report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 10)
        let now = Date()
        let since = now.addingTimeInterval(-30 * 60)

        let alreadyMatched = makeRule(name: "Text or old", conditionMatch: .any, conditions: [
            makeCondition(.extension_, .is, "txt"),
            Self.olderThan5Minutes(),
        ])
        #expect(!RelativeDateRecheck.becameDue(alreadyMatched, path: file, depth: 0, since: since, until: now, allowOCR: false))

        let matchedOnlyNow = makeRule(name: "PDF or old", conditionMatch: .any, conditions: [
            makeCondition(.extension_, .is, "pdf"),
            Self.olderThan5Minutes(),
        ])
        #expect(RelativeDateRecheck.becameDue(matchedOnlyNow, path: file, depth: 0, since: since, until: now, allowOCR: false))
    }

    @Test func onlyIsNotInTheLastWaitsForTime() {
        #expect(RelativeDateRecheck.waitsForTime(makeRule(name: "a", conditions: [Self.olderThan5Minutes()])))
        // "In the last…" only stops matching as time passes.
        #expect(!RelativeDateRecheck.waitsForTime(makeRule(name: "b", conditions: [
            makeCondition(.dateModified, .withinLast, "5 minutes"),
        ])))
        #expect(!RelativeDateRecheck.waitsForTime(makeRule(name: "c", conditions: [
            makeCondition(.dateModified, .before, "2026-01-01"),
        ])))
        #expect(!RelativeDateRecheck.waitsForTime(makeRule(name: "d", enabled: false, conditions: [Self.olderThan5Minutes()])))
    }

    // MARK: - The watcher

    private struct Setup {
        let dir = TempDir()
        let input: String
        let old: String
        let copies: String
        let db: Database
        let coordinator: WatcherCoordinator

        /// Two rules: one that moves files once they're old, and one that
        /// copies every text file, which must not run again.
        init() throws {
            input = dir.dir("Input")
            old = dir.dir("Old")
            copies = dir.dir("Copies")
            let folder = WatchedFolder(path: input)
            var copy = makeRule(folderId: folder.id, name: "Copy text files")
            copy.conditions = [makeCondition(.extension_, .is, "txt", ruleId: copy.id)]
            copy.actions = [makeAction(.copyToFolder, .object([ActionParam.destination: .string(copies)]), ruleId: copy.id)]
            var move = makeRule(folderId: folder.id, name: "Old files")
            move.conditions = [makeCondition(.dateModified, .olderThan, "5 minutes", ruleId: move.id)]
            move.actions = [makeAction(.moveToFolder, .object([ActionParam.destination: .string(old)]), ruleId: move.id)]
            db = try Database(path: dir.path + "/rules.db")
            try db.insertFolder(folder)
            try db.insertRule(copy)
            try db.insertRule(move)
            coordinator = WatcherCoordinator(db: db, settleInterval: 0.01)
            coordinator.setProAccess(true)
            coordinator.add(input)
        }

        func recheck(since: Date, until: Date = Date(), arrivedAfter: Date? = nil) {
            coordinator.recheckRelativeDates(spans: [input: since], until: until, arrivedAfter: arrivedAfter)
            coordinator.waitForPendingEvents()
        }
    }

    @Test func runsOnlyTheRuleThatBecameDue() throws {
        let setup = try Setup()
        let file = setup.dir.file("Input/report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 10)

        setup.recheck(since: Date().addingTimeInterval(-30 * 60))

        #expect(FileManager.default.fileExists(atPath: setup.old + "/report.txt"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: setup.copies).isEmpty)
        #expect(try setup.db.listHistory().map(\.ruleName) == ["Old files"])
    }

    @Test func leavesFilesThatWereAlreadyOldOrAreNotOldYet() throws {
        let setup = try Setup()
        let alreadyOld = setup.dir.file("Input/already.txt", contents: "x")
        Self.setModified(alreadyOld, minutesAgo: 2 * 24 * 60)
        let recent = setup.dir.file("Input/recent.txt", contents: "x")
        Self.setModified(recent, minutesAgo: 1)

        setup.recheck(since: Date().addingTimeInterval(-30 * 60))

        #expect(FileManager.default.fileExists(atPath: alreadyOld))
        #expect(FileManager.default.fileExists(atPath: recent))
        #expect(try setup.db.listHistory().isEmpty)
    }

    @Test func runsTheDueRuleOnlyOnce() throws {
        let setup = try Setup()
        // A rule that leaves the file where it is: tag it once it's old.
        let folder = try #require(try setup.db.listFolders().first)
        for rule in try setup.db.listRules(folderId: folder.id) { try setup.db.deleteRule(rule.id) }
        var tag = makeRule(folderId: folder.id, name: "Tag old files")
        tag.conditions = [makeCondition(.dateModified, .olderThan, "5 minutes", ruleId: tag.id)]
        tag.actions = [makeAction(.addTag, .object([ActionParam.tags: .stringArray(["Old"])]), ruleId: tag.id)]
        try setup.db.insertRule(tag)
        let file = setup.dir.file("Input/report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 10)

        let first = Date()
        setup.recheck(since: first.addingTimeInterval(-30 * 60), until: first)
        setup.recheck(since: first, until: first.addingTimeInterval(30 * 60))

        #expect(try setup.db.listHistory().map(\.ruleName) == ["Tag old files"])
    }

    @Test func leavesFilesTheCatchUpHandles() throws {
        let setup = try Setup()
        Thread.sleep(forTimeInterval: 1.1)
        let restarted = Date()
        Thread.sleep(forTimeInterval: 1.1)
        let file = setup.dir.file("Input/report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 10)

        setup.recheck(since: Date().addingTimeInterval(-30 * 60), arrivedAfter: restarted)

        #expect(FileManager.default.fileExists(atPath: file))
        #expect(try setup.db.listHistory().isEmpty)
    }

    @Test func leavesFoldersThatAreNotWatched() throws {
        let setup = try Setup()
        let file = setup.dir.file("Input/report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 10)
        setup.coordinator.remove(setup.input)

        setup.recheck(since: Date().addingTimeInterval(-30 * 60))

        #expect(FileManager.default.fileExists(atPath: file))
    }

    @Test func atTheFreePlanLimitTheFileIsNotQueuedForAFullRunLater() throws {
        let dir = TempDir()
        let input = dir.dir("Input")
        let copies = dir.dir("Copies")
        let old = dir.dir("Old")
        let folder = WatchedFolder(path: input)
        var copy = makeRule(folderId: folder.id, name: "Copy text files")
        copy.conditions = [makeCondition(.extension_, .is, "txt", ruleId: copy.id)]
        copy.actions = [makeAction(.copyToFolder, .object([ActionParam.destination: .string(copies)]), ruleId: copy.id)]
        var move = makeRule(folderId: folder.id, name: "Old files")
        move.conditions = [makeCondition(.dateModified, .olderThan, "5 minutes", ruleId: move.id)]
        move.actions = [makeAction(.moveToFolder, .object([ActionParam.destination: .string(old)]), ruleId: move.id)]
        let db = try Database(path: dir.path + "/rules.db")
        try db.insertFolder(folder)
        try db.insertRule(copy)
        try db.insertRule(move)
        let suite = "forel.tests.recheck.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        defaults.set(FreePlan.monthlyFileLimit, forKey: "free.monthlyFileUsage.\(MonthlyFileUsage(at: now).month)")
        let usage = MonthlyFileUsageStore(preferences: defaults)
        let coordinator = WatcherCoordinator(db: db, monthlyUsage: usage, settleInterval: 0.01, now: { now })
        coordinator.add(input)
        let file = dir.file("Input/report.txt", contents: "x")
        Self.setModified(file, minutesAgo: 10)

        coordinator.recheckRelativeDates(spans: [input: now.addingTimeInterval(-30 * 60)], until: now)
        coordinator.waitForPendingEvents()

        #expect(FileManager.default.fileExists(atPath: file))
        // A queued file would get all its rules, the copy included, next month.
        #expect(usage.quotaPendingFiles().isEmpty)
    }

    // MARK: - Checkpoints

    @Test func aFolderSeenForTheFirstTimeStartsNow() {
        var checkpoints = RelativeDateCheckpoints()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let later = start.addingTimeInterval(1800)

        let first = checkpoints.advance(roots: ["/A"], to: start, isAvailable: { _ in true })
        let second = checkpoints.advance(roots: ["/A", "/B"], to: later, isAvailable: { _ in true })

        #expect(first.isEmpty)
        #expect(second == ["/A": start])
        #expect(checkpoints.checkedAt == ["/A": later, "/B": later])
    }

    @Test func anUnavailableFolderKeepsItsCheckpointAndAnUnwatchedOneIsForgotten() {
        var checkpoints = RelativeDateCheckpoints(checkedAt: ["/Disk": Date(timeIntervalSince1970: 10), "/Gone": Date(timeIntervalSince1970: 10)])

        let spans = checkpoints.advance(roots: ["/Disk"], to: Date(timeIntervalSince1970: 20), isAvailable: { _ in false })

        #expect(spans.isEmpty)
        #expect(checkpoints.checkedAt == ["/Disk": Date(timeIntervalSince1970: 10)])
        let forgot = checkpoints.forgetAll(except: [])
        let forgotAgain = checkpoints.forgetAll(except: [])
        #expect(forgot)
        #expect(checkpoints.checkedAt.isEmpty)
        #expect(!forgotAgain)
    }

    @Test func checkpointsSurviveARelaunch() {
        let checkpoints = RelativeDateCheckpoints(checkedAt: ["/Users/me/Downloads": Date(timeIntervalSince1970: 1_700_000_000)])

        #expect(RelativeDateCheckpoints(encoded: checkpoints.encoded) == checkpoints)
        #expect(RelativeDateCheckpoints(encoded: nil) == RelativeDateCheckpoints())
        #expect(RelativeDateCheckpoints(encoded: "not json") == RelativeDateCheckpoints())
    }
}
