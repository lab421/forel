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

/// What the watcher is working on right now, for the menu bar panel.
public struct WatchingProgress: Equatable, Sendable {
    /// When it started, without a pause since.
    public let since: Date
    /// Files left, the one being processed included. Unknown while going
    /// through a folder, whose files are discovered along the way.
    public let remaining: Int?
}

/// Keeps `WatchingProgress` up to date. Written on the coordinator's queue,
/// read from the main thread, which must not wait for a slow action.
final class WatchingProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var progress: WatchingProgress?
    private var isRunning = false
    private var openFolders = 0

    var current: WatchingProgress? { lock.withLock { progress } }

    /// `ready` is how many files wait for their turn, without those still
    /// being written: a long download isn't work for Forel.
    func update(ready: Int, isRunning: Bool? = nil, openedFolders: Int = 0) {
        lock.withLock {
            self.isRunning = isRunning ?? self.isRunning
            openFolders += openedFolders
            // Only running a file starts it: one that has just arrived may
            // have no rule to run.
            guard self.isRunning || (progress != nil && (ready > 0 || openFolders > 0)) else {
                progress = nil
                return
            }
            progress = WatchingProgress(
                since: progress?.since ?? Date(),
                remaining: openFolders > 0 ? nil : ready + (self.isRunning ? 1 : 0)
            )
        }
    }
}
