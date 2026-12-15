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

// Central, declarative catalog of every feature the rule engine exposes:
// which condition kinds exist, which operators each one accepts, what kind of
// value it takes, and which actions exist with their parameters.
//
// This is the single source of truth. The rule editor UI reads it to build its
// pickers and value editors, and the engine references the same parameter keys
// — so adding a condition, operator, or action means editing this file (plus
// the matching `case` in `ConditionEvaluator`/`ActionExecutor`), instead of
// keeping several scattered lists in sync by hand. `RuleSchemaTests` enforces
// that the engine actually handles everything declared here.

import Foundation

// MARK: - Operators

public extension Operator {
    /// Human-readable label shown in the rule editor.
    var label: String {
        switch self {
        case .isTrue: return L10n.string("operator_true")
        case .isFalse: return L10n.string("operator_false")
        case .is: return L10n.string("operator_is")
        case .isNot: return L10n.string("operator_is_not")
        case .contains: return L10n.string("operator_contains")
        case .doesNotContain: return L10n.string("operator_does_not_contain")
        case .startsWith: return L10n.string("operator_starts_with")
        case .endsWith: return L10n.string("operator_ends_with")
        case .matchesRegex: return L10n.string("operator_matches_regex")
        case .greaterThan: return L10n.string("operator_greater_than")
        case .lessThan: return L10n.string("operator_less_than")
        case .before: return L10n.string("operator_is_before")
        case .after: return L10n.string("operator_is_after")
        case .olderThan: return L10n.string("operator_is_not_in_the_last")
        case .withinLast: return L10n.string("operator_is_within_the_last")
        }
    }

    /// True for operators whose value is a relative duration ("7 days") rather
    /// than an absolute date.
    var usesRelativeDateValue: Bool {
        self == .olderThan || self == .withinLast
    }
}

// MARK: - Condition value kinds

/// The abstract shape of a condition's value. The UI maps each case to a
/// concrete editor; the `regex` and relative-date editors are selected from the
/// operator (see `RuleSchema.valueKind(for:operator:)`), everything else from
/// the condition kind.
public enum ConditionValueKind: Sendable, Equatable {
    /// The operator itself specifies the condition; no value editor is needed.
    case none
    case text
    case regex
    case size
    case absoluteDate
    case relativeDate
    case fileKind
    case colorLabel
    /// Free text combined with a suggestion list (e.g. installed apps) —
    /// still a plain string value underneath, just with autocomplete.
    case appPicker
}

// MARK: - Condition kinds

public extension ConditionKind {
    var label: String {
        switch self {
        case .name: return L10n.string("condition_name")
        case .comment: return L10n.string("condition_comment")
        case .locked: return L10n.string("locked")
        case .screenshot: return L10n.string("condition_screenshot")
        case .extension_: return L10n.string("extension")
        case .kind: return L10n.string("condition_kind")
        case .sizeBytes: return L10n.string("condition_size")
        case .tags: return L10n.string("tags")
        case .colorLabel: return L10n.string("condition_color_label")
        case .contents: return L10n.string("condition_contents")
        case .createdAt: return L10n.string("condition_date_created")
        case .dateModified: return L10n.string("condition_date_modified")
        case .dateAdded: return L10n.string("condition_date_added")
        case .dateLastOpened: return L10n.string("condition_date_last_opened")
        case .downloadedFromWebsite: return L10n.string("condition_downloaded_from_website")
        case .downloadedWithApp: return L10n.string("condition_downloaded_with_app")
        case .rawWhereFromMetadata: return L10n.string("condition_raw_where_from_metadata")
        }
    }

    /// Operators offered for this condition, in display order. This is also the
    /// exact set the evaluator is expected to handle for the kind — enforced by
    /// `RuleSchemaTests`.
    var validOperators: [Operator] {
        switch self {
        case .locked, .screenshot:
            return [.isTrue, .isFalse]
        case .createdAt, .dateModified, .dateAdded, .dateLastOpened:
            return [.before, .after, .olderThan, .withinLast]
        case .sizeBytes:
            return [.is, .isNot, .greaterThan, .lessThan]
        case .kind, .colorLabel:
            return [.is, .isNot]
        case .name, .comment, .extension_, .tags, .contents,
             .downloadedFromWebsite, .rawWhereFromMetadata:
            return [.is, .isNot, .contains, .doesNotContain, .startsWith, .endsWith, .matchesRegex]
        case .downloadedWithApp:
            return [.is]
        }
    }

    var defaultOperator: Operator {
        validOperators.first ?? .is
    }

    /// Value editor used for this condition under a "plain" operator, before the
    /// operator-specific overrides for regex and relative dates.
    var baseValueKind: ConditionValueKind {
        switch self {
        case .locked, .screenshot: return .none
        case .kind: return .fileKind
        case .sizeBytes: return .size
        case .colorLabel: return .colorLabel
        case .createdAt, .dateModified, .dateAdded, .dateLastOpened: return .absoluteDate
        case .name, .comment, .extension_, .tags, .contents,
             .downloadedFromWebsite, .rawWhereFromMetadata: return .text
        case .downloadedWithApp: return .appPicker
        }
    }

    /// Conditions that compare text the user types, and so offer Match Case.
    /// Extensions and tags always ignore case.
    var supportsMatchCase: Bool {
        switch self {
        case .name, .comment, .contents, .downloadedFromWebsite, .rawWhereFromMetadata: return true
        default: return false
        }
    }

    /// SF Symbol for the condition in the kind picker.
    var iconSystemName: String {
        switch self {
        case .name: return "doc"
        case .comment: return "text.bubble"
        case .locked: return "lock"
        case .screenshot: return "camera.viewfinder"
        case .extension_: return "puzzlepiece.extension"
        case .kind: return "doc.viewfinder"
        case .sizeBytes: return "externaldrive"
        case .tags: return "tag"
        case .colorLabel: return "paintpalette"
        case .contents: return "text.viewfinder"
        case .createdAt: return "calendar.badge.plus"
        case .dateModified: return "calendar.badge.clock"
        case .dateAdded: return "calendar.day.timeline.left"
        case .dateLastOpened: return "clock.arrow.circlepath"
        case .downloadedFromWebsite: return "globe"
        case .downloadedWithApp: return "macwindow"
        case .rawWhereFromMetadata: return "curlybraces"
        }
    }

    /// Short explanatory note shown as a hoverable info icon next to the row,
    /// for conditions whose behavior isn't obvious from the label alone.
    /// `nil` for everything that doesn't need one — most conditions don't.
    var helpText: String? {
        switch self {
        case .locked:
            return L10n.string("condition_help_matches_locked_checkbox_finders")
        case .screenshot:
            return L10n.string("condition_help_screenshot")
        case .comment:
            return L10n.string("condition_help_matches_finder_comment_shown")
        case .dateLastOpened:
            return L10n.string("condition_help_uses_last_opened_date")
        case .tags:
            return L10n.string("condition_help_matches_finder_tags_shown")
        case .downloadedFromWebsite:
            return L10n.string("condition_help_matches_only_http_https")
        case .downloadedWithApp:
            return L10n.string("condition_help_matches_app_macos_recorded")
        case .rawWhereFromMetadata:
            return L10n.string("condition_help_matches_every_value_files")
        case .contents:
            return L10n.string("condition_help_matches_text_plain_files")
        default:
            return nil
        }
    }
}

// MARK: - File kinds (for the `kind` condition)

public enum FileKindCatalog {
    /// `(value, folderName)` pairs in picker order. `value` matches the
    /// strings `ConditionEvaluator.detectKind` produces. `folderName` is what
    /// the `{kind}` destination token writes to disk: it stays in English
    /// whatever the app's language, so a rule keeps filing into the same
    /// folders when the language changes.
    public static let all: [(value: String, folderName: String)] = [
        ("image", "Image"),
        ("movie", "Movie"),
        ("music", "Music"),
        ("pdf", "PDF"),
        ("text", "Text"),
        ("document", "Document"),
        ("presentation", "Presentation"),
        ("archive", "Archive"),
        ("disk_image", "Disk Image"),
        ("folder", "Folder"),
        ("application", "Application"),
    ]

    /// The file kind's name in the picker, in the app's language.
    public static func label(for value: String) -> String {
        switch value {
        case "image": return L10n.string("kind_image")
        case "movie": return L10n.string("kind_movie")
        case "music": return L10n.string("music")
        case "pdf": return L10n.string("kind_pdf")
        case "text": return L10n.string("kind_text")
        case "document": return L10n.string("kind_document")
        case "presentation": return L10n.string("presentation")
        case "archive": return L10n.string("kind_archive")
        case "disk_image": return L10n.string("kind_disk_image")
        case "folder": return L10n.string("kind_folder")
        case "application": return L10n.string("application")
        default: return value
        }
    }
}

// MARK: - Action parameters

/// Canonical parameter keys stored in an action's `params` JSON. Referenced by
/// both the editor and `ActionExecutor`, so the key exists in one place only.
public enum ActionParam {
    public static let destination = "destination"
    public static let onConflict = "on_conflict"
    public static let syncDeletePolicy = "sync_delete_policy"
    public static let pattern = "pattern"
    public static let archiveName = "archive_name"
    public static let deleteSourceAfterCompression = "delete_source_after_compression"
    public static let tags = "tags"
    public static let color = "color"
    public static let locked = "locked"
    public static let extensionHidden = "extension_hidden"
    public static let script = "script"
    public static let shortcutName = "shortcut_name"
    public static let shortcutInputMode = "shortcut_input_mode"
    public static let applicationPath = "application_path"
    public static let passFileToApplication = "pass_file_to_application"
    public static let cleanFileName = "clean_file_name"
    public static let libraryType = "library_type"
    public static let targetPlaylist = "target_playlist"
    public static let deleteDiskImageAfterInstall = "delete_disk_image_after_install"
    public static let replaceExistingApp = "replace_existing_app"
}

/// The abstract shape of an action parameter; the UI maps it to a concrete editor.
public enum ActionParamKind: Sendable, Equatable {
    case boolean
    case folderPath
    case renamePattern
    case archiveName
    case tags
    case colorLabel
    case script
    case shortcut
    case applicationPath
    case libraryType
    case playlist
}

public struct ActionParamSpec: Sendable, Equatable {
    public let key: String
    public let kind: ActionParamKind

    public init(key: String, kind: ActionParamKind) {
        self.key = key
        self.kind = kind
    }
}

// MARK: - Action kinds

public extension ActionKind {
    var label: String {
        switch self {
        case .moveToFolder: return L10n.string("action_move_to_folder")
        case .copyToFolder: return L10n.string("action_copy_to_folder")
        case .syncFolders: return L10n.string("action_sync_folders")
        case .rename: return L10n.string("action_rename")
        case .moveToTrash: return L10n.string("move_to_trash")
        case .delete: return L10n.string("action_delete")
        case .addTag: return L10n.string("add_tag")
        case .removeTag: return L10n.string("remove_tag")
        case .setColorLabel: return L10n.string("action_set_color_label")
        case .toggleLock: return L10n.string("action_toggle_lock")
        case .toggleExtension: return L10n.string("action_toggle_extension")
        case .runScript: return L10n.string("run_script")
        case .runShortcut: return L10n.string("run_shortcut")
        case .openApplication: return L10n.string("open_application")
        case .importToLibrary: return L10n.string("action_import_to_library")
        case .compress: return L10n.string("action_compress")
        case .uncompress: return L10n.string("action_uncompress")
        case .installDiskImage: return L10n.string("action_install_disk_image")
        }
    }

    /// SF Symbol used to represent the action in the UI (e.g. activity history).
    var iconSystemName: String {
        switch self {
        case .moveToFolder: return "arrow.right.doc.on.clipboard"
        case .copyToFolder: return "doc.on.doc"
        case .syncFolders: return "arrow.triangle.2.circlepath"
        case .rename: return "pencil"
        case .moveToTrash, .delete: return "trash"
        case .addTag, .removeTag: return "tag"
        case .setColorLabel: return "paintpalette"
        case .toggleLock: return "lock"
        case .toggleExtension: return "doc.badge.ellipsis"
        case .runScript: return "terminal"
        case .runShortcut: return "square.stack.3d.up"
        case .openApplication: return "app"
        case .importToLibrary: return "tray.full"
        case .compress: return "archivebox"
        case .uncompress: return "doc.zipper"
        case .installDiskImage: return "externaldrive.badge.plus"
        }
    }

    /// Whether this action kind has an "Options" popover in the rule editor
    /// (e.g. Move/Copy to Folder's conflict resolution, Run Shortcut's input
    /// mode) — used to hide the options button entirely for actions that
    /// have none, instead of showing an empty "No options" popover.
    var hasOptions: Bool {
        switch self {
        case .moveToFolder, .copyToFolder, .syncFolders, .runShortcut, .openApplication, .rename, .importToLibrary, .uncompress, .compress, .installDiskImage:
            return true
        case .addTag, .removeTag, .setColorLabel, .toggleLock, .toggleExtension, .runScript, .moveToTrash, .delete:
            return false
        }
    }

    /// Parameters this action reads from its `params` JSON. Empty for actions
    /// that take none (trash/delete).
    var params: [ActionParamSpec] {
        switch self {
        case .moveToFolder, .copyToFolder, .syncFolders:
            return [ActionParamSpec(key: ActionParam.destination, kind: .folderPath)]
        case .rename:
            return [ActionParamSpec(key: ActionParam.pattern, kind: .renamePattern)]
        case .addTag, .removeTag:
            return [ActionParamSpec(key: ActionParam.tags, kind: .tags)]
        case .setColorLabel:
            return [ActionParamSpec(key: ActionParam.color, kind: .colorLabel)]
        case .toggleLock:
            return [ActionParamSpec(key: ActionParam.locked, kind: .boolean)]
        case .toggleExtension:
            return [ActionParamSpec(key: ActionParam.extensionHidden, kind: .boolean)]
        case .runScript:
            return [ActionParamSpec(key: ActionParam.script, kind: .script)]
        case .runShortcut:
            return [ActionParamSpec(key: ActionParam.shortcutName, kind: .shortcut)]
        case .openApplication:
            return [ActionParamSpec(key: ActionParam.applicationPath, kind: .applicationPath)]
        case .importToLibrary:
            return [ActionParamSpec(key: ActionParam.libraryType, kind: .libraryType),
                    ActionParamSpec(key: ActionParam.targetPlaylist, kind: .playlist)]
        case .compress:
            return [ActionParamSpec(key: ActionParam.archiveName, kind: .archiveName),
                    ActionParamSpec(key: ActionParam.destination, kind: .folderPath)]
        case .installDiskImage:
            return [ActionParamSpec(key: ActionParam.destination, kind: .folderPath),
                    ActionParamSpec(key: ActionParam.deleteDiskImageAfterInstall, kind: .boolean),
                    ActionParamSpec(key: ActionParam.replaceExistingApp, kind: .boolean)]
        case .moveToTrash, .delete, .uncompress:
            return []
        }
    }
}

// MARK: - Catalog entry points

/// A labeled group of condition kinds, for rendering the kind picker as
/// sections (e.g. a "Metadata" group) instead of one flat list.
public struct ConditionKindGroup: Sendable {
    /// `nil` for the default, unlabeled group.
    public let title: String?
    public let kinds: [ConditionKind]

    public init(title: String?, kinds: [ConditionKind]) {
        self.title = title
        self.kinds = kinds
    }
}

/// Same as `ConditionKindGroup` but for action kinds.
public struct ActionKindGroup: Sendable {
    public let title: String?
    public let kinds: [ActionKind]

    public init(title: String?, kinds: [ActionKind]) {
        self.title = title
        self.kinds = kinds
    }
}

/// Convenience lists, in display order, for building UI pickers.
public enum RuleSchema {
    public static let conditionKindGroups: [ConditionKindGroup] = [
        ConditionKindGroup(title: nil, kinds: [
            .name, .extension_, .kind, .sizeBytes, .tags, .colorLabel, .locked, .screenshot, .contents,
            .createdAt, .dateModified, .dateAdded, .dateLastOpened,
        ]),
        ConditionKindGroup(title: L10n.string("condition_metadata"), kinds: [
            .comment, .downloadedFromWebsite, .downloadedWithApp,
        ]),
    ]

    public static let conditionKinds: [ConditionKind] = conditionKindGroups.flatMap(\.kinds)

    public static let actionKindGroups: [ActionKindGroup] = [
        ActionKindGroup(title: nil, kinds: [.moveToFolder, .copyToFolder, .syncFolders, .rename, .compress, .uncompress]),
        ActionKindGroup(title: L10n.string("tags"), kinds: [.addTag, .removeTag, .setColorLabel]),
        ActionKindGroup(title: L10n.string("action_section_finder"), kinds: [.toggleLock, .toggleExtension]),
        ActionKindGroup(title: L10n.string("action_section_automation"), kinds: [.runScript, .runShortcut, .openApplication, .installDiskImage]),
        ActionKindGroup(title: L10n.string("action_section_disposal"), kinds: [.moveToTrash, .delete]),
        ActionKindGroup(title: L10n.string("action_section_library"), kinds: [.importToLibrary]),
    ]

    public static let actionKinds: [ActionKind] = actionKindGroups.flatMap(\.kinds)

    /// Resolves the value editor for a condition, combining the kind's base
    /// value kind with operator-specific overrides (regex / relative date).
    public static func valueKind(for kind: ConditionKind, operator op: Operator) -> ConditionValueKind {
        if op == .matchesRegex { return .regex }
        if kind.baseValueKind == .absoluteDate && op.usesRelativeDateValue { return .relativeDate }
        return kind.baseValueKind
    }
}
