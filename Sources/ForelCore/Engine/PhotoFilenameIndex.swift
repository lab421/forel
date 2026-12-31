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

/// Remembers the original filenames of the assets in a Photos library, so that
/// looking for a duplicate reads each asset's resources once rather than for
/// every imported file: reading them takes about a millisecond per asset.
///
/// Every lookup is given the library's current assets, so deleted ones are
/// forgotten, and new or modified ones are read (again).
final class PhotoFilenameIndex: @unchecked Sendable {
    struct Asset {
        let id: String
        let modified: Date?
    }

    private struct Entry {
        let modified: Date?
        let filenames: [String]
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    /// Positions in `assets` of those with a resource named `filename`.
    /// `readFilenames` is called with the position of each asset not known yet.
    func positions(named filename: String, in assets: [Asset], readFilenames: (Int) -> [String]) -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        var current: [String: Entry] = [:]
        current.reserveCapacity(assets.count)
        var matches: [Int] = []
        for (position, asset) in assets.enumerated() {
            let entry: Entry
            if let known = entries[asset.id], known.modified == asset.modified {
                entry = known
            } else {
                entry = Entry(modified: asset.modified, filenames: readFilenames(position))
            }
            // No filename may mean Photos isn't done with the asset: read it
            // again next time.
            if !entry.filenames.isEmpty { current[asset.id] = entry }
            if entry.filenames.contains(filename) { matches.append(position) }
        }
        entries = current
        return matches
    }
}
