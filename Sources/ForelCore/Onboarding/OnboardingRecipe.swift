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

/// Ready-made rules offered by the welcome flow, each solving one everyday
/// chore. They only use Free features and the two folders Free watches
/// (Downloads and the screenshot folder, usually the Desktop), so a new user
/// gets a working setup without hitting a limit.
public enum OnboardingRecipe: String, CaseIterable, Identifiable, Sendable {
    case invoices
    case screenshots
    case downloadsByKind = "downloads_by_kind"

    public var id: String { rawValue }

    /// Words that mark an invoice or a receipt, in the languages Forel is
    /// translated into. One pattern for every language: the documents a user
    /// receives don't follow the app's language. Accented letters are written
    /// both composed and decomposed, the form file names come back in.
    public static let invoiceTextPattern = #"(?i)\b(invoice|receipt|facture|re(?:\x{00E7}|c\x{0327})u|factura|recibo|rechnung|quittung)\b"#

    /// The name macOS gives screenshots, in the same languages, older
    /// "Screen Shot" included. Both apostrophes, as French macOS uses "’".
    public static let screenshotNamePattern = #"^(Screenshot|Screen Shot|Capture d['\x{2019}](?:\x{00E9}|e\x{0301})cran|Captura de pantalla|Bildschirmfoto)"#

    /// Where screenshots are saved when the user changed it in the
    /// Screenshot app (Options > Save to), `nil` for the default (Desktop).
    /// Recent macOS keeps screenshots and recordings apart
    /// (`location-screenshot`); older versions only have `location`.
    public static func systemScreenshotLocation(
        preferences: UserDefaults? = UserDefaults(suiteName: "com.apple.screencapture")
    ) -> String? {
        for key in ["location-screenshot", "location"] {
            guard let location = preferences?.string(forKey: key),
                  !location.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let path = ((location as NSString).expandingTildeInPath as NSString).standardizingPath
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return path
            }
        }
        return nil
    }

    /// The folder the recipe watches.
    public func sourceFolder(home: String = NSHomeDirectory(), screenshotLocation: String? = nil) -> String {
        switch self {
        case .invoices, .downloadsByKind:
            return (home as NSString).appendingPathComponent("Downloads")
        case .screenshots:
            return screenshotLocation ?? (home as NSString).appendingPathComponent("Desktop")
        }
    }

    /// Where matching files go unless the user picks another folder. Names
    /// stay in English: they end up on disk. Screenshots saved to a folder
    /// of the user's own are filed by month inside it; from the Desktop,
    /// they go to Pictures.
    public func defaultDestination(home: String = NSHomeDirectory(), screenshotLocation: String? = nil) -> String {
        switch self {
        case .invoices:
            return destination(in: (home as NSString).appendingPathComponent("Documents/Invoices"))
        case .screenshots:
            let desktop = (home as NSString).appendingPathComponent("Desktop")
            if let screenshotLocation, (screenshotLocation as NSString).standardizingPath != desktop {
                return destination(in: screenshotLocation)
            }
            return destination(in: (home as NSString).appendingPathComponent("Pictures/Screenshots"))
        case .downloadsByKind:
            return destination(in: (home as NSString).appendingPathComponent("Downloads"))
        }
    }

    /// The destination when the user picks `folder`: files keep being
    /// grouped the recipe's way inside it (by year, month, or kind).
    public func destination(in folder: String) -> String {
        (folder as NSString).appendingPathComponent(destinationSubfolder)
    }

    /// The folder the recipe picks: `destination` without its grouping.
    public func baseFolder(of destination: String) -> String {
        guard (destination as NSString).lastPathComponent == destinationSubfolder else { return destination }
        return (destination as NSString).deletingLastPathComponent
    }

    private var destinationSubfolder: String {
        switch self {
        case .invoices: return "{year}"
        case .screenshots: return "{year}-{month}"
        case .downloadsByKind: return "{kind}"
        }
    }

    /// The name the created rule gets, in the app's language. It is the
    /// user's from then on and can be renamed.
    public var ruleName: String {
        switch self {
        case .invoices: return L10n.string("onboarding_rule_invoices")
        case .screenshots: return L10n.string("onboarding_rule_screenshots")
        case .downloadsByKind: return L10n.string("onboarding_rule_downloads_by_kind")
        }
    }

    /// `downloadsByKind` takes every file, so it must come after the other
    /// recipes sharing its folder, or it would file their files first.
    public var isCatchAll: Bool { self == .downloadsByKind }

    /// The rule, enabled, for the current folder only.
    public func makeRule(folderId: String, destination: String, name: String? = nil) -> Rule {
        let ruleId = UUID().uuidString
        let conditions: [Condition]
        switch self {
        case .invoices:
            conditions = [
                Condition(ruleId: ruleId, kind: .kind, operator: .is, value: "pdf"),
                Condition(ruleId: ruleId, kind: .contents, operator: .matchesRegex, value: Self.invoiceTextPattern),
            ]
        case .screenshots:
            conditions = [
                Condition(ruleId: ruleId, kind: .kind, operator: .is, value: "image"),
                Condition(ruleId: ruleId, kind: .name, operator: .matchesRegex, value: Self.screenshotNamePattern),
            ]
        case .downloadsByKind:
            // Folders stay, among them the ones this rule files into.
            conditions = [
                Condition(ruleId: ruleId, kind: .kind, operator: .isNot, value: "folder"),
            ]
        }
        let action = Action(
            ruleId: ruleId,
            kind: .moveToFolder,
            params: .object([ActionParam.destination: .string(destination)]),
            position: 0
        )
        return Rule(
            id: ruleId,
            folderId: folderId,
            name: name ?? ruleName,
            enabled: true,
            conditionMatch: .all,
            recursionDepth: 0,
            conditions: conditions,
            actions: [action]
        )
    }

    /// `rules`' ids in an order where every catch-all recipe rule comes
    /// after the other rules of the folder, the rest keeping their order.
    /// `nil` when the order is already right.
    public static func orderPuttingCatchAllLast(_ rules: [Rule], catchAllIds: Set<String>) -> [String]? {
        let ids = rules.map(\.id)
        let ordered = ids.filter { !catchAllIds.contains($0) } + ids.filter { catchAllIds.contains($0) }
        return ordered == ids ? nil : ordered
    }
}

/// How many files already in the user's folders the chosen recipes would
/// file, shown before they are turned on.
public struct OnboardingPreviewResult: Equatable, Sendable {
    /// A file a recipe would take, and where it would go.
    public struct Match: Identifiable, Equatable, Sendable {
        public let path: String
        public let name: String
        public let recipe: OnboardingRecipe
        /// Where the file would land, `nil` when the move couldn't be planned.
        public let destination: String?
        public var id: String { path }
    }

    public var counts: [OnboardingRecipe: Int] = [:]
    /// A few of each recipe's matches, in folder order: a preview, not the
    /// whole list, which can be very long.
    public var matches: [Match] = []
    /// Items looked at, across every folder.
    public var checked = 0
    /// Folders that couldn't be read (access denied).
    public var unreadableFolders: [String] = []
    /// `false` when the scan stopped before the end of a folder.
    public var isComplete = true

    public var total: Int { counts.values.reduce(0, +) }

    public init() {}
}

public enum OnboardingPreview {
    /// Evaluates the recipe rules of each folder together, the way they will
    /// run, so a file two recipes would take counts once, for the first.
    /// `rulesByFolder` maps a folder path to its rules, in run order, with
    /// the recipe each one comes from.
    public static func scan(
        rulesByFolder: [(folder: String, rules: [(recipe: OnboardingRecipe, rule: Rule)])],
        isPro: Bool,
        scanLimit: Int = 5_000,
        keepPerRecipe: Int = 3,
        isCancelled: () -> Bool = { false }
    ) -> OnboardingPreviewResult {
        var result = OnboardingPreviewResult()
        for entry in rulesByFolder {
            guard FileManager.default.isReadableFile(atPath: entry.folder),
                  (try? FileManager.default.contentsOfDirectory(atPath: entry.folder)) != nil else {
                result.unreadableFolders.append(entry.folder)
                continue
            }
            let rules = entry.rules.map(\.rule)
            let recipeByRule = Dictionary(uniqueKeysWithValues: entry.rules.map { ($0.rule.id, $0.recipe) })
            var checked = 0
            RuleEngine.forEachEntry(root: entry.folder, maxDepth: RuleEngine.maxRuleDepth(rules), while: { item in
                if checked >= scanLimit || isCancelled() {
                    result.isComplete = false
                    return false
                }
                checked += 1
                guard let preview = RuleEngine.previewFile(path: item.path, depth: item.depth, rules: rules, root: entry.folder, isPro: isPro),
                      let first = preview.rules.first,
                      let recipe = recipeByRule[first.ruleId] else { return true }
                result.counts[recipe, default: 0] += 1
                if result.matches.lazy.filter({ $0.recipe == recipe }).count < keepPerRecipe {
                    result.matches.append(OnboardingPreviewResult.Match(
                        path: preview.path,
                        name: preview.name,
                        recipe: recipe,
                        destination: first.actions.first?.targetPath
                    ))
                }
                return true
            })
            result.checked += checked
        }
        return result
    }
}
