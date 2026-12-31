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

@Suite struct FolderRunTests {
    private let archive = TempDir()
    private let db: Database

    init() throws { db = try Database(path: ":memory:") }

    private func moveRule() -> Rule {
        makeRule(name: "Archive", conditions: [makeCondition(.extension_, .is, "txt")],
                 actions: [makeAction(.moveToFolder, .object(["destination": .string(archive.path)]))])
    }

    private func source(files: Int) -> TempDir {
        let dir = TempDir()
        for number in 1...files { _ = dir.file("\(number).txt") }
        return dir
    }

    private func fileCount(_ dir: TempDir) throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).count
    }

    @Test func aFullRunCountsEveryItem() throws {
        let dir = source(files: 3)
        let run = FolderRun()
        #expect(run.progress == .init(completed: 0, total: nil))
        var seen: [FolderRun.Progress] = []
        run.onItemCompleted = { seen.append(run.progress) }
        let result = run.run(folder: dir.path, rules: [moveRule()], usage: MonthlyFileUsageStore(), isPro: true, db: db)
        #expect(seen == (1...3).map { .init(completed: $0, total: 3) })
        #expect(result.progress == .init(completed: 3, total: 3))
        #expect(!result.stopped)
        #expect(result.history.count == 3)
        #expect(try fileCount(archive) == 3)
    }

    @Test func eachFileIsInTheHistoryAsSoonAsItIsDone() throws {
        let dir = source(files: 3)
        let run = FolderRun()
        var saved: [Int] = []
        run.onItemCompleted = { saved.append((try? db.withLock { try $0.listHistory().count }) ?? -1) }
        let result = run.run(folder: dir.path, rules: [moveRule()], usage: MonthlyFileUsageStore(), isPro: true, db: db)
        #expect(saved == [1, 2, 3])
        let history = try db.listHistory()
        #expect(Set(history.map(\.id)) == Set(result.history.map(\.id)))
        #expect(Set(history.map(\.batchId)).count == 1)
    }

    @Test func stopKeepsWhatWasDoneAndLeavesTheRest() throws {
        let dir = source(files: 5)
        let run = FolderRun()
        run.onItemCompleted = { if run.progress.completed == 2 { run.stop() } }
        let result = run.run(folder: dir.path, rules: [moveRule()], usage: MonthlyFileUsageStore(), isPro: true, db: db)
        #expect(result.stopped)
        #expect(run.isStopping)
        #expect(result.progress == .init(completed: 2, total: 5))
        #expect(result.history.count == 2)
        #expect(try fileCount(archive) == 2)
        #expect(try fileCount(dir) == 3)
    }

    @Test func stoppingBeforeTheFolderIsListedTouchesNothing() throws {
        let dir = source(files: 2)
        let run = FolderRun()
        run.stop()
        let result = run.run(folder: dir.path, rules: [moveRule()], usage: MonthlyFileUsageStore(), isPro: true, db: db)
        #expect(result.stopped)
        #expect(result.progress == .init(completed: 0, total: nil))
        #expect(result.history.isEmpty)
        #expect(try fileCount(dir) == 2)
    }

    @Test func aStoppedRunRemovesNoSyncedCopy() throws {
        let dir = source(files: 1)
        let copy = archive.path + "/gone.txt"
        try writeSyncCopy("x", to: copy, from: dir.path + "/gone.txt")
        let rule = makeRule(name: "Sync", conditions: [makeCondition(.extension_, .is, "txt")], actions: [
            makeAction(.syncFolders, .object([
                ActionParam.destination: .string(archive.path),
                ActionParam.syncDeletePolicy: .string(SyncDeletePolicy.delete.rawValue),
            ])),
        ])
        let stopped = FolderRun()
        stopped.onItemCompleted = { stopped.stop() }
        _ = stopped.run(folder: dir.path, rules: [rule], usage: MonthlyFileUsageStore(), isPro: true, db: db)
        #expect(FileManager.default.fileExists(atPath: copy))

        _ = FolderRun().run(folder: dir.path, rules: [rule], usage: MonthlyFileUsageStore(), isPro: true, db: db)
        #expect(!FileManager.default.fileExists(atPath: copy))
    }

    @Test func theFreeLimitEndsTheRun() {
        let dir = source(files: 2)
        let usage = MonthlyFileUsageStore()
        let filler = source(files: FreePlan.monthlyFileLimit)
        #expect(!FolderRun().run(folder: filler.path, rules: [moveRule()], usage: usage, isPro: false, db: db).limitReached)
        let result = FolderRun().run(folder: dir.path, rules: [moveRule()], usage: usage, isPro: false, db: db)
        #expect(result.limitReached)
        #expect(!result.stopped)
        #expect(result.progress.completed == 0)
    }
}
