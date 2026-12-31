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

import Foundation
import Testing
@testable import ForelCore

@Suite struct WatchingProgressTests {
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int?] = []
        func add(_ value: Int?) { lock.withLock { values.append(value) } }
        var all: [Int?] { lock.withLock { values } }
    }

    /// A watched folder tagging its text files, and what the progress was
    /// each time a file was processed.
    private func makeCoordinator(_ dir: TempDir) throws -> (WatcherCoordinator, Seen) {
        let db = try Database(path: ":memory:")
        let folder = WatchedFolder(path: dir.path)
        try db.insertFolder(folder)
        var rule = makeRule(folderId: folder.id, name: "tag", recursionDepth: nil)
        rule.conditions = [makeCondition(.extension_, .is, "txt", ruleId: rule.id)]
        rule.actions = [makeAction(.addTag, .object(["tags": .array([.string("a")])]), ruleId: rule.id)]
        try db.insertRule(rule)
        let coordinator = WatcherCoordinator(db: db, settleInterval: 0.3)
        let seen = Seen()
        coordinator.onRuleMatched = { [weak coordinator] _, _ in seen.add(coordinator?.progress?.remaining) }
        return (coordinator, seen)
    }

    @Test func countsDownTheFilesThatArrived() throws {
        let dir = TempDir()
        let (coordinator, seen) = try makeCoordinator(dir)
        let files = (1...3).map { dir.file("\($0).txt") }
        #expect(coordinator.progress == nil)
        for file in files { coordinator.enqueue(event: .pathArrived(file)) }
        coordinator.waitForPendingEvents()
        #expect(seen.all == [3, 2, 1])
        #expect(coordinator.progress == nil)
    }

    @Test func aFolderThatArrivedHasNoCount() throws {
        let dir = TempDir()
        let (coordinator, seen) = try makeCoordinator(dir)
        _ = dir.dir("New")
        _ = dir.file("New/1.txt")
        _ = dir.file("New/2.txt")
        coordinator.enqueue(event: .pathArrived(dir.path + "/New"))
        coordinator.waitForPendingEvents()
        #expect(seen.all == [nil, nil])
        #expect(coordinator.progress == nil)
    }

    @Test func aFileStillBeingWrittenIsNotWork() {
        let tracker = WatchingProgressTracker()
        // Waiting files alone don't start it.
        tracker.update(ready: 2)
        #expect(tracker.current == nil)
        tracker.update(ready: 1, isRunning: true)
        let since = tracker.current?.since
        #expect(tracker.current?.remaining == 2)
        tracker.update(ready: 1, isRunning: false)
        #expect(tracker.current?.remaining == 1)
        #expect(tracker.current?.since == since)
        // The last one turns out to be still written.
        tracker.update(ready: 0)
        #expect(tracker.current == nil)
    }

    @Test func removingTheFolderEndsIt() throws {
        let dir = TempDir()
        let (coordinator, _) = try makeCoordinator(dir)
        for number in 1...3 { coordinator.enqueue(event: .pathArrived(dir.file("\(number).txt"))) }
        coordinator.remove(dir.path)
        coordinator.waitForPendingEvents()
        #expect(coordinator.progress == nil)
    }
}
