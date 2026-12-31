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

/// A manual run ("Run Now") of a folder's rules on every file in it, which
/// can be watched and stopped from another thread.
public final class FolderRun: @unchecked Sendable {
    public struct Progress: Equatable, Sendable {
        public var completed = 0
        /// Unknown until the folder's content has been listed.
        public var total: Int?
    }

    public struct Result: Sendable {
        public var history: [HistoryEntry] = []
        public var limitReached = false
        public var stopped = false
        public var error: String?
        public var progress = Progress()
    }

    private let lock = NSLock()
    private var currentProgress = Progress()
    private var stopRequested = false
    /// Called after each file, on the run's thread.
    var onItemCompleted: (() -> Void)?

    public init() {}

    public var progress: Progress { lock.withLock { currentProgress } }
    public var isStopping: Bool { lock.withLock { stopRequested } }

    /// Ends the run once the file being processed is done. The files left
    /// stay as they are, and what was done stays in the result.
    public func stop() {
        lock.withLock { stopRequested = true }
    }

    /// Each file's history is saved in `db` as soon as the file is done, so
    /// quitting during a long run doesn't lose what it did, nor its undo.
    public func run(folder: String, rules: [Rule], usage: MonthlyFileUsageStore, isPro: Bool, db: Database) -> Result {
        var entries: [ScopedPath] = []
        RuleEngine.forEachEntry(root: folder, maxDepth: RuleEngine.maxRuleDepth(rules)) { entry -> Bool in
            entries.append(entry)
            return !isStopping
        }
        var result = Result()
        func record(_ history: [HistoryEntry]) {
            guard !history.isEmpty else { return }
            db.withLock { db in try? db.insertHistoryEntries(history) }
            result.history += history
        }
        if !isStopping {
            lock.withLock { currentProgress.total = entries.count }
        }
        let batchId = UUID().uuidString
        for entry in entries {
            if isStopping { break }
            do {
                record(try usage.runWithFreePlan(path: entry.path, depth: entry.depth, rules: rules,
                                                 batchId: batchId, root: folder, isPro: isPro).history)
            } catch FreePlanError.monthlyFileLimit {
                result.limitReached = true
                break
            } catch {
                result.error = error.localizedDescription
                break
            }
            lock.withLock { currentProgress.completed += 1 }
            onItemCompleted?()
        }
        if !result.limitReached, result.error == nil {
            // Sync Folders only removes copies after a full pass.
            if isStopping {
                result.stopped = true
            } else {
                record(RuleEngine.runSyncRemovals(rules: rules, root: folder, path: folder,
                                                  batchId: batchId, isPro: isPro))
            }
        }
        result.progress = progress
        return result
    }
}
