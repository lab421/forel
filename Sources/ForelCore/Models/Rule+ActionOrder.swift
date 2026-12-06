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

/// Ordering of a rule's actions, as the rule editor changes it. Actions run
/// in `position` order, so the editor keeps positions equal to the order the
/// actions are listed in.
extension Rule {
    /// Moves the action `id` so it lands before the action currently at
    /// `insertionIndex` (or last, when `insertionIndex` is the count), then
    /// renumbers positions. Returns false when nothing changed.
    @discardableResult
    public mutating func moveAction(id: String, toInsertionIndex insertionIndex: Int) -> Bool {
        guard let source = actions.firstIndex(where: { $0.id == id }) else { return false }
        let before = actions.map(\.id)
        let action = actions.remove(at: source)
        let target = source < insertionIndex ? insertionIndex - 1 : insertionIndex
        actions.insert(action, at: max(0, min(target, actions.count)))
        renumberActionPositions()
        return actions.map(\.id) != before
    }

    /// Sets each action's position to its index in `actions`, so deleting
    /// and adding actions can't leave two with the same position.
    public mutating func renumberActionPositions() {
        for index in actions.indices {
            actions[index].position = Int64(index)
        }
    }
}
