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

/// Time passing doesn't touch a file, so the watcher never sees it start
/// matching "Date added is not in the last 30 days". The watcher checks those
/// rules again from time to time; this decides which rule, if any, became
/// due for a file between two checks.
enum RelativeDateRecheck {
    /// The date kinds a relative condition can read.
    private static let dateKinds: Set<ConditionKind> = [.createdAt, .dateModified, .dateAdded, .dateLastOpened]

    /// Whether `condition` can turn true as time passes, with nothing
    /// happening to the file: "is not in the last…". "Is in the last…" only
    /// turns false, and calendar dates never change.
    static func becomesTrueOverTime(_ condition: Condition) -> Bool {
        condition.operator == .olderThan && dateKinds.contains(condition.kind)
    }

    /// Whether checking `rule` again later can find new files.
    static func waitsForTime(_ rule: Rule) -> Bool {
        rule.enabled && rule.conditions.contains(where: becomesTrueOverTime)
    }

    /// Whether `rule` started matching `path` only because time passed
    /// between `since` and `until`: one of its "is not in the last…"
    /// conditions turned true in that span, the rule matches now, and it
    /// didn't match before that condition turned. A rule that already
    /// matched for another reason ran when the file arrived, so it is left
    /// alone.
    static func becameDue(_ rule: Rule, path: String, depth: Int, since: Date, until: Date, allowOCR: Bool) -> Bool {
        let turned = Set(rule.conditions.filter { condition in
            guard becomesTrueOverTime(condition),
                  let date = ConditionEvaluator.fileDate(condition.kind, path: path),
                  let before = ConditionEvaluator.cutoffDate(condition.value, now: since),
                  let after = ConditionEvaluator.cutoffDate(condition.value, now: until)
            else { return false }
            // Not older than the duration at `since`, older at `until`.
            return date >= before && date < after
        }.map(\.id))
        guard !turned.isEmpty,
              RuleEngine.ruleMatches(rule, path: path, depth: depth, allowOCR: allowOCR)
        else { return false }
        // With "All conditions", the rule couldn't match while one of them
        // was still false.
        guard rule.conditionMatch == .any else { return true }
        let before = rule.conditions.map { condition in
            turned.contains(condition.id) ? false : ConditionEvaluator.evaluate(condition, path: path, allowOCR: allowOCR)
        }
        return !RuleEngine.conditionResultsMatch(before, rule.conditionMatch)
    }
}

/// When each watched folder's relative dates were last checked, so the next
/// check only looks at what time changed since. Kept between launches, so a
/// file that became due while Forel was quit gets its rule at the next one.
public struct RelativeDateCheckpoints: Equatable, Sendable {
    public private(set) var checkedAt: [String: Date]

    public init(checkedAt: [String: Date] = [:]) {
        self.checkedAt = checkedAt
    }

    /// Moves the checkpoints of `roots` to `now` and returns, for each root
    /// checked before, when that was: the span to look at. A folder seen for
    /// the first time (newly added, enabled, or watched again after a pause)
    /// starts at `now`, so what it already holds stays put, as it does for
    /// files that arrive while watching is paused. A folder that isn't
    /// available (its disk is disconnected) keeps its checkpoint for later.
    /// Folders no longer watched are forgotten.
    public mutating func advance(roots: Set<String>, to now: Date, isAvailable: (String) -> Bool) -> [String: Date] {
        var spans: [String: Date] = [:]
        var next: [String: Date] = [:]
        for root in roots {
            let previous = checkedAt[root]
            guard isAvailable(root) else {
                if let previous { next[root] = previous }
                continue
            }
            if let previous, previous < now { spans[root] = previous }
            next[root] = max(previous ?? now, now)
        }
        checkedAt = next
        return spans
    }

    /// Forgets the folders that aren't in `roots`; returns whether any was.
    public mutating func forgetAll(except roots: Set<String>) -> Bool {
        let kept = checkedAt.filter { roots.contains($0.key) }
        guard kept.count != checkedAt.count else { return false }
        checkedAt = kept
        return true
    }

    /// Stored as JSON: folder path → seconds since 1970.
    public init(encoded: String?) {
        guard let data = encoded?.data(using: .utf8),
              let seconds = try? JSONDecoder().decode([String: Double].self, from: data)
        else {
            self.init()
            return
        }
        self.init(checkedAt: seconds.mapValues(Date.init(timeIntervalSince1970:)))
    }

    public var encoded: String {
        let seconds = checkedAt.mapValues(\.timeIntervalSince1970)
        guard let data = try? JSONEncoder().encode(seconds) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
