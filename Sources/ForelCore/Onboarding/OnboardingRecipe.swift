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
/// chore Mac users most often automate. They only use Free features and the
/// two folders Free watches (Downloads and the screenshot folder, usually the
/// Desktop), so a new user gets a working setup without hitting a limit.
public enum OnboardingRecipe: String, CaseIterable, Identifiable, Sendable {
    // The order the welcome flow lists them in.
    case downloadsByKind = "downloads_by_kind"
    case invoices
    case screenshots
    case archivesAndInstallers = "archives_and_installers"

    public var id: String { rawValue }

    /// Words that mark an invoice or a receipt, in the languages Forel is
    /// translated into. One pattern for every language: the documents a user
    /// receives don't follow the app's language. Accented letters are written
    /// both composed and decomposed, the form file names come back in.
    public static let invoiceTextPattern = #"(?i)\b(invoice|receipt|facture|re(?:\x{00E7}|c\x{0327})u|factura|recibo|rechnung|quittung)\b"#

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
        case .invoices, .downloadsByKind, .archivesAndInstallers:
            return (home as NSString).appendingPathComponent("Downloads")
        case .screenshots:
            return screenshotLocation ?? (home as NSString).appendingPathComponent("Desktop")
        }
    }

    /// Where matching files go unless the user picks another folder. Names
    /// stay in English: they end up on disk. Screenshots saved to a folder
    /// of the user's own are filed by month inside it; from the Desktop,
    /// they go to Pictures. Apps from disk images go to Applications.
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
        case .archivesAndInstallers:
            return "/Applications"
        }
    }

    /// The destination when the user picks `folder`: files keep being
    /// grouped the recipe's way inside it (by year, month, or kind).
    public func destination(in folder: String) -> String {
        guard let destinationSubfolder else { return folder }
        return (folder as NSString).appendingPathComponent(destinationSubfolder)
    }

    /// The folder the recipe picks: `destination` without its grouping.
    public func baseFolder(of destination: String) -> String {
        guard let destinationSubfolder, (destination as NSString).lastPathComponent == destinationSubfolder else { return destination }
        return (destination as NSString).deletingLastPathComponent
    }

    private var destinationSubfolder: String? {
        switch self {
        case .invoices: return "{year}"
        case .screenshots: return "{year}-{month}"
        case .downloadsByKind: return "{kind}"
        case .archivesAndInstallers: return nil
        }
    }

    /// Renamed invoices start with the day they arrived: "2026-11-28 order-1234.pdf".
    public static let invoiceRenamePattern = "{date_created} {name}"

    /// `downloadsByKind` takes every file, so it must come after the other
    /// recipes sharing its folder, or it would file their files first.
    public var isCatchAll: Bool { self == .downloadsByKind }

    /// The recipe's rules, enabled, for the current folder only. Names are in
    /// the app's language; they are the user's from then on.
    public func makeRules(folderId: String, destination: String) -> [Rule] {
        switch self {
        case .invoices:
            return [Self.rule(folderId: folderId, name: L10n.string("onboarding_rule_invoices"), conditions: { id in [
                Condition(ruleId: id, kind: .kind, operator: .is, value: "pdf"),
                Condition(ruleId: id, kind: .contents, operator: .matchesRegex, value: Self.invoiceTextPattern),
            ] }, actions: { id in [
                Action(ruleId: id, kind: .rename, params: .object([ActionParam.pattern: .string(Self.invoiceRenamePattern)]), position: 0),
                Action(ruleId: id, kind: .moveToFolder, params: .object([ActionParam.destination: .string(destination)]), position: 1),
            ] })]
        case .screenshots:
            return [Self.rule(folderId: folderId, name: L10n.string("onboarding_rule_screenshots"), conditions: { id in [
                // Images only: screen recordings carry the same mark.
                Condition(ruleId: id, kind: .kind, operator: .is, value: "image"),
                Condition(ruleId: id, kind: .screenshot, operator: .isTrue, value: ""),
            ] }, actions: { id in [
                Action(ruleId: id, kind: .moveToFolder, params: .object([ActionParam.destination: .string(destination)]), position: 0),
            ] })]
        case .downloadsByKind:
            // Folders stay, among them the ones this rule files into.
            return [Self.rule(folderId: folderId, name: L10n.string("onboarding_rule_downloads_by_kind"), conditions: { id in [
                Condition(ruleId: id, kind: .kind, operator: .isNot, value: "folder"),
            ] }, actions: { id in [
                Action(ruleId: id, kind: .moveToFolder, params: .object([ActionParam.destination: .string(destination)]), position: 0),
            ] })]
        case .archivesAndInstallers:
            // Uncompress moves the archive to the Trash once its contents are
            // out. An empty install folder means Applications.
            let installFolder = destination == "/Applications" ? "" : destination
            return [
                Self.rule(folderId: folderId, name: L10n.string("onboarding_rule_unzip_archives"), conditions: { id in [
                    Condition(ruleId: id, kind: .extension_, operator: .is, value: "zip"),
                ] }, actions: { id in [
                    Action(ruleId: id, kind: .uncompress, params: .object([:]), position: 0),
                ] }),
                Self.rule(folderId: folderId, name: L10n.string("onboarding_rule_install_disk_images"), conditions: { id in [
                    Condition(ruleId: id, kind: .extension_, operator: .is, value: "dmg"),
                ] }, actions: { id in [
                    Action(ruleId: id, kind: .installDiskImage, params: .object([
                        ActionParam.destination: .string(installFolder),
                        ActionParam.deleteDiskImageAfterInstall: .bool(true),
                    ]), position: 0),
                ] }),
            ]
        }
    }

    private static func rule(
        folderId: String,
        name: String,
        conditions: (String) -> [Condition],
        actions: (String) -> [Action]
    ) -> Rule {
        let id = UUID().uuidString
        return Rule(
            id: id,
            folderId: folderId,
            name: name,
            enabled: true,
            conditionMatch: .all,
            recursionDepth: 0,
            conditions: conditions(id),
            actions: actions(id)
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
        /// The folder the file (or, for a disk image, its app) would land
        /// in, `nil` when the action couldn't be planned.
        public let destinationFolder: String?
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
                        destinationFolder: destinationFolder(of: first.actions)
                    ))
                }
                return true
            })
            result.checked += checked
        }
        return result
    }

    /// Where a file ends up after `actions`: the folder of the last planned
    /// file, or the install folder itself for a disk image.
    static func destinationFolder(of actions: [ActionPreview]) -> String? {
        guard let last = actions.last(where: { $0.targetPath != nil }), let target = last.targetPath else { return nil }
        return last.kind == .installDiskImage ? target : (target as NSString).deletingLastPathComponent
    }
}
