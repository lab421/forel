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
import UniformTypeIdentifiers
import ZIPFoundation
#if canImport(AppKit)
import AppKit
#endif
#if canImport(Photos)
import Photos
#endif

public struct ActionError: Error, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Reversal recipe for an executed action. Serialised to JSON and stored in the
/// action history so the change can be undone after the fact. Matches the Rust
/// `Undo` enum's `{"kind": "...", ...}` tagged JSON shape exactly.
public enum Undo: Equatable, Sendable {
    /// File was relocated; undo by moving `to` back to `from`.
    case move(from: String, to: String)
    /// A copy was created; undo by deleting it.
    /// No longer produced by new `copyToFolder` runs (the copy is an
    /// independent file, not something to roll back
    /// Revert, which doesn't cover Copy either). Kept so history entries
    /// already saved with this payload can still be parsed and reverted.
    case copy(copy: String)
    /// Tags were added; undo by removing exactly these.
    case addTags(path: String, tags: [String])
    /// Tags were removed; undo by re-adding exactly these.
    case removeTags(path: String, tags: [String])
    /// Colour label changed; undo by restoring `previous` ("" = none).
    case color(path: String, previous: String)
    case locked(path: String, previous: Bool)
    case extensionHidden(path: String, previous: Bool)
    /// Not reversible (e.g. a script with arbitrary side effects).
    case none

    public var isReversible: Bool {
        if case .none = self { return false }
        return true
    }

    public func toJSON() -> JSONValue {
        switch self {
        case .move(let from, let to):
            return .object(["kind": .string("move"), "from": .string(from), "to": .string(to)])
        case .copy(let copy):
            return .object(["kind": .string("copy"), "copy": .string(copy)])
        case .addTags(let path, let tags):
            return .object(["kind": .string("add_tags"), "path": .string(path), "tags": .stringArray(tags)])
        case .removeTags(let path, let tags):
            return .object(["kind": .string("remove_tags"), "path": .string(path), "tags": .stringArray(tags)])
        case .color(let path, let previous):
            return .object(["kind": .string("color"), "path": .string(path), "previous": .string(previous)])
        case .locked(let path, let previous):
            return .object(["kind": .string("locked"), "path": .string(path), "previous": .bool(previous)])
        case .extensionHidden(let path, let previous):
            return .object(["kind": .string("extension_hidden"), "path": .string(path), "previous": .bool(previous)])
        case .none:
            return .object(["kind": .string("none")])
        }
    }

    public static func fromJSON(_ json: JSONValue) -> Undo {
        guard let kind = json["kind"]?.stringValue else { return .none }
        switch kind {
        case "move":
            return .move(from: json["from"]?.stringValue ?? "", to: json["to"]?.stringValue ?? "")
        case "copy":
            return .copy(copy: json["copy"]?.stringValue ?? "")
        case "add_tags":
            return .addTags(path: json["path"]?.stringValue ?? "", tags: (json["tags"]?.arrayValue ?? []).compactMap(\.stringValue))
        case "remove_tags":
            return .removeTags(path: json["path"]?.stringValue ?? "", tags: (json["tags"]?.arrayValue ?? []).compactMap(\.stringValue))
        case "color":
            return .color(path: json["path"]?.stringValue ?? "", previous: json["previous"]?.stringValue ?? "")
        case "locked", "extension_hidden":
            guard let path = json["path"]?.stringValue, !path.isEmpty,
                  let previous = json["previous"]?.boolValue else { return .none }
            return kind == "locked" ? .locked(path: path, previous: previous) : .extensionHidden(path: path, previous: previous)
        default:
            return .none
        }
    }
}

/// Outcome of executing an action: where the file ended up, plus the
/// information needed to reverse the change later.
public struct Applied {
    public let newPath: String
    public let undo: Undo
    /// Where a copy landed, when this action created one — tracked
    /// separately from `undo` since `copyToFolder` isn't undoable (see
    /// `Undo`) but the rule engine still needs to know the copy exists, to
    /// evaluate it against the rules that follow.
    public let copiedPath: String?

    public init(newPath: String, undo: Undo, copiedPath: String? = nil) {
        self.newPath = newPath
        self.undo = undo
        self.copiedPath = copiedPath
    }
}

/// How `moveToFolder`/`copyToFolder` resolve a destination that already has
/// a file with the same name. `rename` (the default) keeps both files;
/// `replace` keeps only the new one, sending the file it displaces to the
/// Trash rather than deleting it outright; `skip` leaves the source
/// untouched so nothing is moved/copied and no duplicate is created.
public enum MoveConflictResolution: String, CaseIterable, Sendable {
    case rename
    case replace
    case skip

    public var label: String {
        switch self {
        case .rename: return L10n.string("action_plan_rename_the_file")
        case .replace: return L10n.string("action_plan_replace_existing_file")
        case .skip: return L10n.string("action_plan_skip_the_file")
        }
    }
}

public enum ShortcutInputMode: String, CaseIterable, Sendable {
    case matchedFile = "matched_file"
    case none

    public var label: String {
        switch self {
        case .matchedFile: return L10n.string("action_plan_matched_file")
        case .none: return L10n.string("action_plan_no_input")
        }
    }
}

public enum DryRunStatus: String, Codable, Equatable, Sendable {
    case wouldRun = "would_run"
    case wouldSkip = "would_skip"
    case blockedByConflict = "blocked_by_conflict"
    case needsConfirmation = "needs_confirmation"
}

public struct ActionPlan: Equatable, Sendable {
    public let kind: ActionKind
    public let description: String
    public let sourcePath: String
    public let targetPath: String?
    public let status: DryRunStatus
    public let finalPath: String
    public let copiedPath: String?
    public let isTerminal: Bool
    /// Why the action is expected to fail when it runs, if a problem is
    /// already visible while planning (e.g. an unreachable destination).
    /// Only informs the preview: execution still attempts the action, so a
    /// wrong guess here can never block a run that would have worked.
    public let warning: String?
    /// True when `description` already says why the action is skipped
    /// (already in the destination, or set to skip an existing file).
    public let explainsSkip: Bool

    public init(
        kind: ActionKind,
        description: String,
        sourcePath: String,
        targetPath: String?,
        status: DryRunStatus,
        finalPath: String,
        copiedPath: String?,
        isTerminal: Bool,
        warning: String? = nil,
        explainsSkip: Bool = false
    ) {
        self.kind = kind
        self.description = description
        self.sourcePath = sourcePath
        self.targetPath = targetPath
        self.status = status
        self.finalPath = finalPath
        self.copiedPath = copiedPath
        self.isTerminal = isTerminal
        self.warning = warning
        self.explainsSkip = explainsSkip
    }
}

public enum ActionExecutor {
    /// Executes the action on the file at `path`, returning the new path and an
    /// `Undo` describing how to reverse it.
    public static func execute(_ action: Action, path: String, root: String? = nil) throws -> Applied {
        switch action.kind {
        case .moveToFolder:
            let destDir = try resolvedDestination(stringParam(action, ActionParam.destination, "MoveToFolder"), fileAtPath: path, root: root)
            return try moveIntoDir(path: path, destDir: destDir, resolution: conflictResolution(action))
        case .copyToFolder:
            return try copyToFolder(action, path: path, root: root)
        case .syncFolders:
            return try syncFolders(action, path: path, root: root)
        case .rename:
            return try renameFile(action, path: path)
        case .moveToTrash:
            return try moveIntoDir(path: path, destDir: try trashDir())
        case .delete:
            try FileManager.default.removeItem(atPath: path)
            return Applied(newPath: path, undo: .none)
        case .addTag:
            return try applyTags(action, path: path, add: true)
        case .removeTag:
            return try applyTags(action, path: path, add: false)
        case .setColorLabel:
            return try setColor(action, path: path)
        case .toggleLock, .toggleExtension:
            let target = try fileFlagTarget(action)
            let previous = try fileFlag(action.kind, path: path)
            if previous != target { try setFileFlag(action.kind, path: path, value: target) }
            let undo: Undo = action.kind == .toggleLock
                ? .locked(path: path, previous: previous)
                : .extensionHidden(path: path, previous: previous)
            return Applied(newPath: path, undo: undo)
        case .runScript:
            return try runScript(action, path: path)
        case .runShortcut:
            return try runShortcut(action, path: path)
        case .openApplication:
            return try openApplication(action, path: path)
        case .importToLibrary:
            return try importToLibrary(action, path: path)
        case .uncompress:
            return try uncompress(action, path: path)
        case .compress:
            return try compress(action, path: path)
        case .installDiskImage:
            return try installDiskImage(action, path: path)
        }
    }

    private static func fileFlagTarget(_ action: Action) throws -> Bool {
        let key = action.kind == .toggleLock ? ActionParam.locked : ActionParam.extensionHidden
        guard let value = action.params[key]?.boolValue else {
            throw ActionError(L10n.string("requires_true_false_value", action.kind.label))
        }
        return value
    }

    private static func fileFlag(_ kind: ActionKind, path: String) throws -> Bool {
        let url = URL(fileURLWithPath: path)
        let key: URLResourceKey = kind == .toggleLock ? .isUserImmutableKey : .hasHiddenExtensionKey
        let values = try url.resourceValues(forKeys: [key])
        guard let value = kind == .toggleLock ? values.isUserImmutable : values.hasHiddenExtension else {
            throw ActionError(kind == .toggleLock
                ? L10n.string("action_error_cannot_read_locked_state")
                : L10n.string("action_error_cannot_read_extension_visibility"))
        }
        return value
    }

    private static func setFileFlag(_ kind: ActionKind, path: String, value: Bool) throws {
        var url = URL(fileURLWithPath: path)
        var values = URLResourceValues()
        if kind == .toggleLock { values.isUserImmutable = value }
        else { values.hasHiddenExtension = value }
        try url.setResourceValues(values)
        // Some volumes ignore unsupported resource properties without throwing.
        guard try fileFlag(kind, path: path) == value else {
            throw ActionError(kind == .toggleLock
                ? L10n.string("action_error_cannot_change_locked_state")
                : L10n.string("action_error_cannot_change_extension_visibility"))
        }
    }

    static func stringParam(_ action: Action, _ key: String, _ kind: String) throws -> String {
        guard let value = action.params[key]?.stringValue else {
            throw ActionError(L10n.string("action_error_requires_param", kind, key))
        }
        return value
    }

    /// Moves `path` into `destDir` (created if needed). `resolution` decides
    /// what happens if a file with the same name is already there (see
    /// `resolveDestination`). Trash/delete have no user-facing conflict
    /// choice and always use the `.rename` default.
    private static func moveIntoDir(path: String, destDir: String, resolution: MoveConflictResolution = .rename) throws -> Applied {
        try explainingDisconnectedVolume(destDir) {
            try FileManager.default.createDirectory(atPath: destDir, withIntermediateDirectories: true)
            let fileName = (path as NSString).lastPathComponent
            let naiveDest = (destDir as NSString).appendingPathComponent(fileName)
            let dest = try resolveDestination(naiveDest: naiveDest, dir: destDir, fileName: fileName, resolution: resolution)
            try FileManager.default.moveItem(atPath: path, toPath: dest)
            return Applied(newPath: dest, undo: .move(from: path, to: dest))
        }
    }

    /// Folder name `{extension}` resolves to for a file without one. Never
    /// translated: it names a folder on disk, which must not change with the
    /// app's language.
    static let noExtensionFolderName = "No Extension"

    /// The token for the watched folder the file is in, so a rule copied to
    /// another folder files into that folder's own subfolders
    /// (`{folder}/Exports`).
    static let folderToken = "{folder}"

    /// Resolves the tokens a destination template may contain:
    /// - `{folder}`, the watched folder `root` (left as-is without one);
    /// - the date and kind tokens of `substituteFileTokens`;
    /// - `{extension}`, lowercased so `.JPG` and `.jpg` share a folder, or
    ///   "No Extension".
    /// Unknown `{...}` sequences are left as-is. A typed `~` is expanded to
    /// the home folder.
    private static func expandedDestination(_ rawTemplate: String, fileAtPath: String, root: String? = nil) -> String {
        var template = (rawTemplate as NSString).expandingTildeInPath
        guard template.contains("{") else { return template }
        if let root, template.contains(folderToken) {
            template = template.replacingOccurrences(of: folderToken, with: root)
        }
        var result = substituteFileTokens(template, fileAtPath: fileAtPath)
        if result.contains("{extension}") {
            let ext = (fileAtPath as NSString).pathExtension.lowercased()
            result = result.replacingOccurrences(of: "{extension}", with: ext.isEmpty ? noExtensionFolderName : ext)
        }
        return result
    }

    /// `expandedDestination` for an action about to run: `{folder}` must have
    /// a watched folder, or the file would go to a folder literally named
    /// "{folder}" somewhere unexpected.
    private static func resolvedDestination(_ rawTemplate: String, fileAtPath: String, root: String?) throws -> String {
        let destination = expandedDestination(rawTemplate, fileAtPath: fileAtPath, root: root)
        guard !destination.contains(folderToken) else {
            throw ActionError(L10n.string("action_error_folder_token_needs_watched_folder"))
        }
        return destination
    }

    /// Resolves the tokens destination folders and rename patterns share:
    /// - `{year}`, `{month}`, `{day}`, `{hour}`, `{minute}`, `{quarter}` from
    ///   the file's creation date (the date a "sort my downloads by month"
    ///   workflow means; it survives moves);
    /// - `{kind}`, the file's kind in English as the Kind condition names it
    ///   ("Image", "PDF", "Document"…), whatever the app's language.
    private static func substituteFileTokens(_ template: String, fileAtPath: String) -> String {
        guard template.contains("{") else { return template }
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileAtPath)
        let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date) ?? Date()
        var result = substituteDateTokens(template, date: date)
        if result.contains("{kind}") {
            let kind = ConditionEvaluator.detectKind(path: fileAtPath, attrs: attrs ?? [:])
            let folderName = FileKindCatalog.all.first { $0.value == kind }?.folderName ?? kind
            result = result.replacingOccurrences(of: "{kind}", with: folderName)
        }
        return result
    }

    /// Replaces `{year}`, `{month}`, `{day}`, `{hour}`, `{minute}` and
    /// `{quarter}` with `date`'s components, zero-padded except the year and
    /// the quarter (1–4); the hour is 00–23.
    public static func substituteDateTokens(_ template: String, date: Date) -> String {
        guard template.contains("{") else { return template }
        // Gregorian whatever the Mac's region: folder and file names stay "2026/12".
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        var result = template
        if let year = parts.year { result = result.replacingOccurrences(of: "{year}", with: String(year)) }
        if let month = parts.month {
            result = result.replacingOccurrences(of: "{month}", with: String(format: "%02d", month))
            result = result.replacingOccurrences(of: "{quarter}", with: String((month - 1) / 3 + 1))
        }
        if let day = parts.day { result = result.replacingOccurrences(of: "{day}", with: String(format: "%02d", day)) }
        if let hour = parts.hour { result = result.replacingOccurrences(of: "{hour}", with: String(format: "%02d", hour)) }
        if let minute = parts.minute { result = result.replacingOccurrences(of: "{minute}", with: String(format: "%02d", minute)) }
        return result
    }

    /// Runs `body` as is. Only when it fails and the destination is on a disk
    /// or share that isn't mounted, the error says so by name instead of the
    /// file system's message, which can blame the startup disk.
    static func explainingDisconnectedVolume<T>(_ destDir: String, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch {
            if let volume = VolumePaths.unmountedVolume(of: destDir) {
                throw ActionError(volumeNotConnectedMessage(volume))
            }
            throw error
        }
    }

    private static func volumeNotConnectedMessage(_ volume: String) -> String {
        L10n.string("action_plan_isnt_connected_connect_disk", volume)
    }

    private static func copyToFolder(_ action: Action, path: String, root: String?) throws -> Applied {
        let destDir = try resolvedDestination(stringParam(action, ActionParam.destination, "CopyToFolder"), fileAtPath: path, root: root)
        return try explainingDisconnectedVolume(destDir) {
            try FileManager.default.createDirectory(atPath: destDir, withIntermediateDirectories: true)
            let fileName = (path as NSString).lastPathComponent
            let naiveDest = (destDir as NSString).appendingPathComponent(fileName)
            let dest = try resolveDestination(naiveDest: naiveDest, dir: destDir, fileName: fileName, resolution: conflictResolution(action))
            try FileManager.default.copyItem(atPath: path, toPath: dest)
            return Applied(newPath: path, undo: .none, copiedPath: dest)
        }
    }

    private struct ZipExtractionPlan {
        let target: String
        let topLevelItems: [String]
        let usesWrapperFolder: Bool
        let conflicts: Bool
        let resolution: MoveConflictResolution
    }

    private static func uncompress(_ action: Action, path: String) throws -> Applied {
        let plan = try zipExtractionPlan(action, path: path)
        if plan.conflicts, plan.resolution == .skip {
            throw ActionError(L10n.string("skip_file_already_exists", plan.target))
        }

        let fm = FileManager.default
        let archiveURL = URL(fileURLWithPath: path)
        let replacementDir = try fm.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: archiveURL,
            create: true
        ).path
        let tempDir = (replacementDir as NSString).appendingPathComponent(".forel-uncompress-\(UUID().uuidString)")
        try fm.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: replacementDir) }

        // ditto, not ZIPFoundation: ditto merges in-place AppleDouble (`._*`) entries back
        // into extended attributes, while ZIPFoundation writes them out as real files. Those
        // extra files break a signed .app's seal, and macOS then calls the app damaged.
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archiveURL.path, tempDir]
        let dittoErrors = Pipe()
        ditto.standardError = dittoErrors
        do {
            try ditto.run()
        } catch {
            throw ActionError(L10n.string("action_error_could_uncompress_zip_archive", String(describing: error)))
        }
        // Drain stderr before waiting: a full pipe would block ditto and hang waitUntilExit().
        let errorData = dittoErrors.fileHandleForReading.readDataToEndOfFile()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let reason = message.isEmpty ? L10n.string("action_error_ditto_exited_with_status", Int(ditto.terminationStatus)) : message
            throw ActionError(L10n.string("action_error_could_uncompress_zip_archive", reason))
        }

        if plan.conflicts, plan.resolution == .replace {
            _ = try moveIntoDir(path: plan.target, destDir: try trashDir())
        }

        if plan.usesWrapperFolder {
            try fm.createDirectory(atPath: plan.target, withIntermediateDirectories: true)
            for item in plan.topLevelItems {
                let extracted = (tempDir as NSString).appendingPathComponent(item)
                let destination = (plan.target as NSString).appendingPathComponent(item)
                try fm.moveItem(atPath: extracted, toPath: destination)
            }
        } else if let item = plan.topLevelItems.first {
            let extracted = (tempDir as NSString).appendingPathComponent(item)
            try fm.moveItem(atPath: extracted, toPath: plan.target)
        }

        _ = try moveIntoDir(path: path, destDir: try trashDir())
        return Applied(newPath: plan.target, undo: .none)
    }

    /// Creates a ZIP using the configured name and destination. Cleanup only
    /// removes the source after the archive has been written successfully.
    private static func compress(_ action: Action, path: String) throws -> Applied {
        let dir = try compressionDirectory(action, path: path)
        let fileName = try compressArchiveName(action, path: path)
        return try explainingDisconnectedVolume(dir) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let dest = try resolveDestination(
                naiveDest: (dir as NSString).appendingPathComponent(fileName),
                dir: dir, fileName: fileName, resolution: .rename
            )
            do {
                try FileManager.default.zipItem(at: URL(fileURLWithPath: path), to: URL(fileURLWithPath: dest), compressionMethod: .deflate)
            } catch {
                // A failed write can leave an incomplete archive. Keep the
                // source and remove only the new archive we tried to create.
                try? FileManager.default.removeItem(atPath: dest)
                throw ActionError(L10n.string("action_error_could_create_zip_archive", String(describing: error)))
            }
            if deletesSourceAfterCompression(action) {
                do {
                    try FileManager.default.removeItem(atPath: path)
                } catch {
                    throw ActionError(L10n.string("action_error_zip_created_but_source", dest, String(describing: error)))
                }
                return Applied(newPath: dest, undo: .none)
            }
            return Applied(newPath: path, undo: .none, copiedPath: dest)
        }
    }

    public static func deletesSourceAfterCompression(_ action: Action) -> Bool {
        action.params[ActionParam.deleteSourceAfterCompression]?.boolValue == true
    }

    public static func deletesDiskImageAfterInstall(_ action: Action) -> Bool {
        action.params[ActionParam.deleteDiskImageAfterInstall]?.boolValue == true
    }

    public static func replacesExistingApp(_ action: Action) -> Bool {
        action.params[ActionParam.replaceExistingApp]?.boolValue == true
    }

    /// Empty means /Applications. Custom folders must be absolute or start with ~/.
    static func installDirectory(_ action: Action) throws -> String {
        let trimmed = (action.params[ActionParam.destination]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/Applications" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/"), !expanded.contains("\0") else {
            throw ActionError(L10n.string("action_error_install_folder_must_absolute"))
        }
        return (expanded as NSString).standardizingPath
    }

    /// `trashDirectory` defaults to the user's Trash; tests pass their own.
    /// When the image is moved to the Trash, the result points there and can
    /// be undone like Move to Trash (the installed apps stay).
    static func installDiskImage(_ action: Action, path: String, trashDirectory: String? = nil) throws -> Applied {
        guard DiskImageInstaller.isSupported(path) else {
            throw ActionError(L10n.string("action_error_only_disk_images_installed"))
        }
        let destination = try installDirectory(action)
        // `install` unmounts the image before returning, so it is safe to move it next.
        _ = try DiskImageInstaller.install(imagePath: path, into: destination, replaceExisting: replacesExistingApp(action))
        if deletesDiskImageAfterInstall(action) {
            return try moveIntoDir(path: path, destDir: try trashDirectory ?? trashDir())
        }
        return Applied(newPath: path, undo: .none)
    }

    private static func planInstallDiskImage(_ action: Action, path: String) throws -> ActionPlan {
        let destination = try installDirectory(action)
        guard DiskImageInstaller.isSupported(path) else {
            return ActionPlan(
                kind: action.kind,
                description: L10n.string("action_plan_skip_only_disk_images_installed"),
                sourcePath: path,
                targetPath: nil,
                status: .wouldSkip,
                finalPath: path,
                copiedPath: nil,
                isTerminal: true,
                explainsSkip: true
            )
        }
        let replaces = replacesExistingApp(action)
        let trashesImage = deletesDiskImageAfterInstall(action)
        let description = switch (replaces, trashesImage) {
        case (false, false): L10n.string("action_plan_install_disk_image_to", destination)
        case (true, false): L10n.string("action_plan_install_disk_image_replace", destination)
        case (false, true): L10n.string("action_plan_install_disk_image_trash", destination)
        case (true, true): L10n.string("action_plan_install_disk_image_replace_trash", destination)
        }
        var finalPath = path
        if trashesImage {
            finalPath = (try trashDir() as NSString).appendingPathComponent((path as NSString).lastPathComponent)
        }
        return ActionPlan(
            kind: action.kind,
            description: description,
            sourcePath: path,
            targetPath: destination,
            status: .wouldRun,
            finalPath: finalPath,
            copiedPath: nil,
            isTerminal: true,
            warning: L10n.string("action_plan_dry_run_does_not_open_disk_image")
        )
    }

    /// Empty means next to the source. Custom destinations must be absolute;
    /// a relative path must never silently resolve against the app's directory.
    static func archiveDestinationPath(_ value: String) throws -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/"), !expanded.contains("\0") else {
            throw ActionError(L10n.string("action_error_archive_destination_must_absolute"))
        }
        return (expanded as NSString).standardizingPath
    }

    private static func compressionDirectory(_ action: Action, path: String) throws -> String {
        let configured = try archiveDestinationPath(action.params[ActionParam.destination]?.stringValue ?? "")
        let directory = configured.map { expandedDestination($0, fileAtPath: path) }
            ?? (path as NSString).deletingLastPathComponent
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
            let source = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().pathComponents
            let destination = URL(fileURLWithPath: directory).standardizedFileURL.resolvingSymlinksInPath().pathComponents
            guard !destination.starts(with: source) else {
                throw ActionError(L10n.string("action_error_choose_archive_destination_outside"))
            }
        }
        return directory
    }

    private static func compressArchiveName(_ action: Action, path: String) throws -> String {
        let name = (path as NSString).lastPathComponent
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let isFolder = (attributes?[.type] as? FileAttributeType) == .typeDirectory
        return try archiveFileName(
            pattern: action.params[ActionParam.archiveName]?.stringValue ?? "",
            sourceName: isFolder ? name : (name as NSString).deletingPathExtension
        )
    }

    /// Resolves an archive name for execution, validation, and editor previews.
    /// Dates use the local time zone; ZIP is appended when omitted.
    public static func archiveFileName(pattern: String, sourceName: String, at date: Date = Date()) throws -> String {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = trimmed.isEmpty ? "{name}.zip" : trimmed
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        // Insert the source name last so braces in its name stay literal.
        var result = template
            .replacingOccurrences(of: "{current_date}", with: day)
            .replacingOccurrences(of: "{timestamp}", with: formatter.string(from: date))
            .replacingOccurrences(of: "{name}", with: sourceName)
        guard !result.isEmpty, result != ".", result != "..",
              !result.contains("/"), !result.contains("\0"),
              !result.hasSuffix("."), !result.hasSuffix(" ") else {
            throw ActionError(L10n.string("action_error_archive_name_must_filename"))
        }
        if !result.lowercased().hasSuffix(".zip") { result += ".zip" }
        guard result.utf8.count <= 255 else {
            throw ActionError(L10n.string("action_error_archive_name_too_long"))
        }
        return result
    }

    /// Resolves the actual path a move/copy should write to, given the
    /// configured conflict resolution: `.rename` numbers the file instead;
    /// `.replace` sends whatever is already at `naiveDest` to the Trash
    /// first, then returns `naiveDest` itself; `.skip` also returns
    /// `naiveDest` — planning already turns a real conflict under `.skip`
    /// into `wouldSkip` so this is never reached with one in practice, and
    /// if it somehow is, the caller's move/copy call throws instead of
    /// silently overwriting.
    private static func resolveDestination(naiveDest: String, dir: String, fileName: String, resolution: MoveConflictResolution) throws -> String {
        switch resolution {
        case .rename:
            return uniqueDest(dir: dir, fileName: fileName)
        case .replace:
            if FileManager.default.fileExists(atPath: naiveDest) {
                let displaced = uniqueDest(dir: try trashDir(), fileName: fileName)
                try FileManager.default.moveItem(atPath: naiveDest, toPath: displaced)
            }
            return naiveDest
        case .skip:
            return naiveDest
        }
    }

    static func conflictResolution(_ action: Action, default defaultResolution: MoveConflictResolution = .rename) -> MoveConflictResolution {
        guard let raw = action.params[ActionParam.onConflict]?.stringValue else { return defaultResolution }
        return MoveConflictResolution(rawValue: raw) ?? defaultResolution
    }

    private static func renameFile(_ action: Action, path: String) throws -> Applied {
        let pattern = try stringParam(action, ActionParam.pattern, "Rename")
        let newName = try renamedFileName(action, pattern: pattern, path: path)
        let dir = (path as NSString).deletingLastPathComponent
        let naiveDest = (dir as NSString).appendingPathComponent(newName)
        let dest = renameConflicts(path: path, target: naiveDest)
            ? try resolveDestination(naiveDest: naiveDest, dir: dir, fileName: newName, resolution: renameConflictResolution(action))
            : naiveDest
        try FileManager.default.moveItem(atPath: path, toPath: dest)
        return Applied(newPath: dest, undo: .move(from: path, to: dest))
    }

    private static func renamedFileName(_ action: Action, pattern: String, path: String) throws -> String {
        let newName = try applyRenamePattern(pattern, path: path)
        return action.params[ActionParam.cleanFileName]?.boolValue == true ? cleanFileName(newName) : newName
    }

    /// Rename keeps the file untouched by default when its new name is taken,
    /// as it did before the choice existed.
    static func renameConflictResolution(_ action: Action) -> MoveConflictResolution {
        conflictResolution(action, default: .skip)
    }

    /// Whether renaming `path` to `target` would collide with another item.
    /// A case-only rename ("invoice.pdf" → "Invoice.pdf") finds the file
    /// itself on a case-insensitive volume, which is not a conflict.
    private static func renameConflicts(path: String, target: String) -> Bool {
        guard target != path, FileManager.default.fileExists(atPath: target) else { return false }
        return !isSameItem(path, target)
    }

    private static func isSameItem(_ a: String, _ b: String) -> Bool {
        guard let first = try? URL(fileURLWithPath: a).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let second = try? URL(fileURLWithPath: b).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        else { return false }
        return first.isEqual(second)
    }

    /// Adds (`add = true`) or removes Finder tags, capturing exactly the tags
    /// that actually changed so the undo only touches those.
    private static func applyTags(_ action: Action, path: String, add: Bool) throws -> Applied {
        let existing = FinderTags.read(path)
        var changed: [String] = []
        for tag in paramTags(action) {
            let present = existing.contains(tag)
            if present != add && !changed.contains(tag) { changed.append(tag) }
            try FinderTags.apply(path, tag: tag, add: add)
        }
        let undo: Undo = add ? .addTags(path: path, tags: changed) : .removeTags(path: path, tags: changed)
        return Applied(newPath: path, undo: undo)
    }

    private static func setColor(_ action: Action, path: String) throws -> Applied {
        let color = action.params[ActionParam.color]?.stringValue ?? ""
        let previous = FinderTags.currentColorName(path)
        try FinderTags.setColorLabel(path, color: color)
        return Applied(newPath: path, undo: .color(path: path, previous: previous))
    }

    private static let scriptDefaultTimeout: TimeInterval = 60

    private static func runScript(_ action: Action, path: String) throws -> Applied {
        let script = try stringParam(action, ActionParam.script, "RunScript")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script]
        var env = ProcessInfo.processInfo.environment
        env["FOREL_FILE"] = path
        process.environment = env
        try process.run()

        let startTime = Date()
        while process.isRunning && Date().timeIntervalSince(startTime) < scriptDefaultTimeout {
            Thread.sleep(forTimeInterval: 0.01)
        }

        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.1)
            if process.isRunning {
                process.interrupt()
            }
            throw ActionError(L10n.string("action_error_script_timed_out_after", Int(scriptDefaultTimeout)))
        }

        guard process.terminationStatus == 0 else {
            throw ActionError(L10n.string("action_error_script_exited_with_status", Int(process.terminationStatus)))
        }
        return Applied(newPath: path, undo: .none)
    }

    private static func runShortcut(_ action: Action, path: String) throws -> Applied {
        let name = try stringParam(action, ActionParam.shortcutName, "RunShortcut")
        let inputMode = shortcutInputMode(action)
        try ShortcutRunner.run(name: name, input: shortcutInput(mode: inputMode, path: path))
        return Applied(newPath: path, undo: .none)
    }

    private static func openApplication(_ action: Action, path: String) throws -> Applied {
        #if canImport(AppKit)
        let appPath = try stringParam(action, ActionParam.applicationPath, "OpenApplication")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appPath.isEmpty else {
            throw ActionError(L10n.string("action_error_open_application_requires_param", ActionParam.applicationPath))
        }
        guard FileManager.default.fileExists(atPath: appPath) else {
            throw ActionError(L10n.string("action_error_application_not_found_at", appPath))
        }

        let appURL = URL(fileURLWithPath: appPath)
        let configuration = NSWorkspace.OpenConfiguration()
        if passesFileToApplication(action) {
            NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: appURL, configuration: configuration)
        } else {
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        }
        return Applied(newPath: path, undo: .none)
        #else
        throw ActionError("Open Application is not available on this platform")
        #endif
    }

    // MARK: - Import to Library

    private static func importToLibrary(_ action: Action, path: String) throws -> Applied {
        let libraryTypeRaw = action.params[ActionParam.libraryType]?.stringValue ?? LibraryType.music.rawValue
        guard let libraryType = LibraryType(rawValue: libraryTypeRaw) else {
            throw ActionError(L10n.string("action_error_import_library_requires_library"))
        }

        guard canImportToLibrary(path, libraryType: libraryType) else {
            throw ActionError(unsupportedFormatMessage(for: libraryType))
        }

        if let accessMessage = ensureLibraryAccess(libraryType: libraryType, launchIfNeeded: true) {
            throw ActionError(L10n.string("import_to_failed", libraryType.label, accessMessage))
        }

        let playlist = action.params[ActionParam.targetPlaylist]?.stringValue ?? ""

        let resolution = conflictResolution(action, default: .skip)
        if resolution == .skip {
            if try libraryContainsFile(path, libraryType: libraryType, launchIfNeeded: true) {
                throw ActionError(L10n.string("import_skip_file_already_exists", libraryType.label))
            }
        } else if resolution == .replace {
            if try libraryContainsFile(path, libraryType: libraryType, launchIfNeeded: true) {
                try removeFromLibrary(path, libraryType: libraryType)
            }
        }

        try performImport(path: path, libraryType: libraryType, playlist: playlist)
        return Applied(newPath: path, undo: .none)
    }

    static func canImportToLibrary(_ path: String, libraryType: LibraryType) -> Bool {
        guard let typeID = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier,
              let utType = UTType(typeID) else {
            return false
        }
        switch libraryType {
        case .music:
            return utType.conforms(to: .audio)
        case .photos:
            return utType.conforms(to: .image) || utType.conforms(to: .movie)
        case .tv:
            return utType.conforms(to: .movie)
        }
    }

    static func unsupportedFormatMessage(for libraryType: LibraryType) -> String {
        switch libraryType {
        case .music: return L10n.string("action_error_file_format_supported_music")
        case .photos: return L10n.string("action_error_file_format_supported_photos")
        case .tv: return L10n.string("action_error_file_format_supported_tv")
        }
    }

    /// Checks whether the file already exists in the target library.
    ///
    /// For Music/TV this talks to the app over AppleScript. When `launchIfNeeded`
    /// is `false` (Dry Run) and the app isn't already running, it returns `false`
    /// rather than launching the app for a mere preview.
    private static func libraryContainsFile(_ path: String, libraryType: LibraryType, launchIfNeeded: Bool) throws -> Bool {
        switch libraryType {
        case .music:
            return try musicTVLibraryContainsFile(app: "Music", path: path, launchIfNeeded: launchIfNeeded)
        case .photos:
            return photosLibraryContainsFile(path)
        case .tv:
            return try musicTVLibraryContainsFile(app: "TV", path: path, launchIfNeeded: launchIfNeeded)
        }
    }

    /// Size of the file on disk in bytes, used to confirm a library match by
    /// content rather than only by path (Music/TV copy files into their media
    /// folder, so the original path no longer matches once imported).
    static func fileByteSize(_ path: String) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return (attrs[.size] as? NSNumber)?.int64Value
    }

    /// Whether the given app already has a running process, checked via System
    /// Events so we don't launch the app itself just to ask. Shared with
    /// `PermissionsChecker`, which surfaces the same check in Settings.
    static func isAppRunning(_ app: String) -> Bool {
        let script = "tell application \"System Events\" to (exists (process \"\(appleScriptEscapePath(app))\"))"
        return (try? runAppleScript(script)) == "true"
    }

    private static func removeFromLibrary(_ path: String, libraryType: LibraryType) throws {
        switch libraryType {
        case .music:
            try removeFromMusicTVLibrary(app: "Music", path: path)
        case .photos:
            try removeFromPhotosLibrary(path)
        case .tv:
            try removeFromMusicTVLibrary(app: "TV", path: path)
        }
    }

    private static func performImport(path: String, libraryType: LibraryType, playlist: String = "") throws {
        switch libraryType {
        case .music:
            try importViaAppleScript(app: "Music", path: path, playlist: playlist)
        case .photos:
            try importToPhotos(path: path, album: playlist)
        case .tv:
            try importViaAppleScript(app: "TV", path: path, playlist: playlist)
        }
    }

    // MARK: - AppleScript helpers

    @discardableResult
    static func runAppleScript(_ script: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        let errorMsg = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard process.terminationStatus == 0 else {
            throw ActionError(L10n.string("action_error_applescript_failed", errorMsg))
        }
        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func appleScriptEscapePath(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func importViaAppleScript(app: String, path: String, playlist: String = "") throws {
        let escapedPath = appleScriptEscapePath(path)
        let playlistClause: String
        if playlist.isEmpty {
            playlistClause = ""
        } else {
            let escapedPlaylist = appleScriptEscapePath(playlist)
            playlistClause = " to playlist \"\(escapedPlaylist)\""
        }
        let script = """
        tell application "\(app)"
            set theFile to (POSIX file "\(escapedPath)") as alias
            add theFile\(playlistClause)
        end tell
        """
        try runAppleScript(script)
    }

    /// AppleScript fragment that matches tracks by byte size *and* filename —
    /// the fallback for copied imports, where Music relocates the file into its
    /// media folder and the original `location` no longer matches.
    ///
    /// Matching by size alone (the original fix for the location problem)
    /// caused a worse bug: any other track in the user's library that happens
    /// to share that exact byte size makes "already imported" detection stick
    /// forever, even after the real match was deleted from the library. Byte
    /// size collisions between unrelated tracks are common (same bitrate +
    /// duration), so we also compare the destination filename — read via
    /// `POSIX path of (location of t)`, since `whose` clauses can't filter on
    /// a computed string directly. The comparison uses `ends with "/name"`
    /// (with the leading separator) rather than exact equality, since
    /// `location` is the full path Music moved the file to.
    ///
    /// Returns `nil` when the source file's size can't be read.
    static func musicTVSizeAndNameCheck(path: String, onMatch: String) -> String? {
        guard let size = fileByteSize(path) else { return nil }
        let suffix = appleScriptEscapePath("/" + (path as NSString).lastPathComponent)
        return """
            try
                repeat with t in (every track whose size is \(size))
                    try
                        if (POSIX path of (location of t)) ends with "\(suffix)" then \(onMatch)
                    end try
                end repeat
            end try
        """
    }

    private static func musicTVLibraryContainsFile(app: String, path: String, launchIfNeeded: Bool) throws -> Bool {
        if !launchIfNeeded && !isAppRunning(app) { return false }
        let escaped = appleScriptEscapePath(path)
        var script = """
        tell application "\(app)"
            set fileRef to (POSIX file "\(escaped)") as alias
            try
                if (count of (every track whose location is fileRef)) > 0 then return true
            end try
        """
        if let sizeAndNameCheck = musicTVSizeAndNameCheck(path: path, onMatch: "return true") {
            script += "\n" + sizeAndNameCheck
        }
        script += """

            return false
        end tell
        """
        let result = try runAppleScript(script)
        return result == "true"
    }

    private static func removeFromMusicTVLibrary(app: String, path: String) throws {
        let escaped = appleScriptEscapePath(path)
        var script = """
        tell application "\(app)"
            set fileRef to (POSIX file "\(escaped)") as alias
            try
                repeat with t in (every track whose location is fileRef)
                    delete t
                end repeat
            end try
        """
        if let sizeAndNameCheck = musicTVSizeAndNameCheck(path: path, onMatch: "delete t") {
            script += "\n" + sizeAndNameCheck
        }
        script += """

        end tell
        """
        try runAppleScript(script)
    }

    // MARK: - Photos import

    #if canImport(Photos)
    /// Builds the fetch predicate used to narrow assets before matching filename
    /// in code. `mediaType` is one of the few keys PhotoKit allows in a
    /// `PHFetchOptions` predicate — `originalFilename` is not, and using it
    /// crashes with `NSInvalidArgumentException` (`PHQuery
    /// _filterPredicateFromFetchOptionsPredicate:`).
    static func photoFetchPredicate(isVideo: Bool) -> NSPredicate {
        let mediaType: PHAssetMediaType = isVideo ? .video : .image
        return NSPredicate(format: "mediaType == %d", mediaType.rawValue)
    }

    /// One index per media type, as each lookup fetches a single type.
    private static let imageFilenames = PhotoFilenameIndex()
    private static let videoFilenames = PhotoFilenameIndex()

    /// Local identifiers of assets that match the file at `path`. Matching is by
    /// original filename **and** byte size — the size check prevents `replace`
    /// from deleting an unrelated photo that merely shares a name (e.g. two
    /// different `IMG_0001.jpg`). When the source size is unknown, falls back to
    /// filename only.
    private static func matchingPhotoAssetIds(forFileAt path: String) -> [String] {
        let url = URL(fileURLWithPath: path)
        let filename = url.lastPathComponent
        let sourceSize = fileByteSize(path)

        let isVideo = (try? url.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier)
            .flatMap(UTType.init)?.conforms(to: .movie) ?? false
        let options = PHFetchOptions()
        options.predicate = photoFetchPredicate(isVideo: isVideo)

        let existing = PHAsset.fetchAssets(with: options)
        var assets: [PhotoFilenameIndex.Asset] = []
        assets.reserveCapacity(existing.count)
        existing.enumerateObjects { asset, _, _ in
            assets.append(.init(id: asset.localIdentifier, modified: asset.modificationDate))
        }
        let index = isVideo ? videoFilenames : imageFilenames
        let sameName = index.positions(named: filename, in: assets) { position in
            autoreleasepool {
                PHAssetResource.assetResources(for: existing.object(at: position)).map(\.originalFilename)
            }
        }
        guard let sourceSize else { return sameName.map { assets[$0].id } }
        return sameName.filter { position in
            PHAssetResource.assetResources(for: existing.object(at: position)).contains { resource in
                (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value == sourceSize
            }
        }.map { assets[$0].id }
    }
    #endif

    private static func photosLibraryContainsFile(_ path: String) -> Bool {
        #if canImport(Photos)
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return false }
        return !matchingPhotoAssetIds(forFileAt: path).isEmpty
        #else
        return false
        #endif
    }

    private static func removeFromPhotosLibrary(_ path: String) throws {
        #if canImport(Photos)
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        let localIds = matchingPhotoAssetIds(forFileAt: path)
        guard !localIds.isEmpty else { return }
        try PHPhotoLibrary.shared().performChangesAndWait {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: localIds, options: nil)
            PHAssetChangeRequest.deleteAssets(assets)
        }
        #endif
    }

    private static func importToPhotos(path: String, album: String = "") throws {
        #if canImport(Photos)
        let url = URL(fileURLWithPath: path)
        var targetAlbum: PHAssetCollection?
        if !album.isEmpty {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "title == %@", album)
            let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options)
            targetAlbum = collections.firstObject
        }
        let isVideo = (try? url.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier)
            .flatMap(UTType.init)?.conforms(to: .movie) ?? false
        try PHPhotoLibrary.shared().performChangesAndWait {
            let request: PHAssetChangeRequest?
            if isVideo {
                request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } else {
                request = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
            if let album = targetAlbum, let placeholder = request?.placeholderForCreatedAsset {
                let albumRequest = PHAssetCollectionChangeRequest(for: album)
                albumRequest?.addAssets([placeholder] as NSArray)
            }
        }
        #else
        throw ActionError("Photos import is not available on this platform.")
        #endif
    }

    /// Checks whether Forel has permission to access the given library, triggering
    /// the system permission dialog if the user hasn't decided yet. Returns `nil`
    /// when access is granted, or a user-facing message explaining why it isn't.
    /// Both `plan()` and `execute()` call this — so Dry Run prompts for consent
    /// just as Run Now and the watcher do, except for Music/TV automation
    /// (see `ensureMusicTVAccess`'s `launchIfNeeded`).
    private static func ensureLibraryAccess(libraryType: LibraryType, launchIfNeeded: Bool) -> String? {
        switch libraryType {
        case .photos:
            #if canImport(Photos)
            return ensurePhotosAccess()
            #else
            return "Photos import is not available on this platform."
            #endif
        case .music, .tv:
            return ensureMusicTVAccess(libraryType: libraryType, launchIfNeeded: launchIfNeeded)
        }
    }

    #if canImport(Photos)
    /// Thread-safe holder for the authorization result delivered on an arbitrary
    /// queue; the surrounding semaphore establishes the happens-before ordering.
    private final class AuthStatusBox: @unchecked Sendable {
        var status: PHAuthorizationStatus = .denied
    }
    #endif

    private static func ensurePhotosAccess() -> String? {
        #if canImport(Photos)
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited:
            return nil
        case .denied:
            return L10n.string("import_access_denied_grant_access")
        case .restricted:
            return L10n.string("import_access_restricted_parental_controls")
        case .notDetermined:
            let semaphore = DispatchSemaphore(value: 0)
            let box = AuthStatusBox()
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                box.status = status
                semaphore.signal()
            }
            semaphore.wait()
            switch box.status {
            case .authorized, .limited:
                return nil
            case .denied:
                return L10n.string("import_access_denied_grant_access")
            case .restricted:
                return L10n.string("import_access_restricted_parental_controls")
            default:
                return L10n.string("import_cannot_determine_access_status")
            }
        @unknown default:
            return L10n.string("import_cannot_determine_access_status")
        }
        #else
        return "Photos import is not available on this platform."
        #endif
    }

    /// `tell application "X" to ...` launches the app if it isn't already
    /// running, even for the no-op probe command below. When `launchIfNeeded`
    /// is `false` (Dry Run) and the app isn't running, we skip the live check
    /// rather than launch it just to preview a rule — Run Now will surface a
    /// real denial if automation access turns out to be missing.
    private static func ensureMusicTVAccess(libraryType: LibraryType, launchIfNeeded: Bool) -> String? {
        let appName = libraryType == .music ? "Music" : "TV"
        if !launchIfNeeded && !isAppRunning(appName) { return nil }
        do {
            try runAppleScript(automationProbeScript(app: appName))
            return nil
        } catch {
            return libraryType == .music
                ? L10n.string("import_automation_access_granted_allow")
                : L10n.string("import_automation_access_granted_allow_forel")
        }
    }

    /// AppleScript used to test whether Forel actually has Automation
    /// permission for `app`. `tell application "X" to get name` is *not*
    /// enough — `name`/`version` are part of every scriptable app's Required
    /// Suite, which macOS answers without enforcing Automation consent at all
    /// (they're treated as harmless metadata, not user data), so that probe
    /// always reports success regardless of the real grant. `count of tracks`
    /// reads actual library data and is the same class of Apple Event the real
    /// import (`add theFile`) sends, so it's gated identically. Shared with
    /// `PermissionsChecker`, which surfaces the same probe in Settings.
    static func automationProbeScript(app: String) -> String {
        "tell application \"\(app)\" to count of tracks"
    }

    /// Reverses a previously executed action using its stored `Undo`.
    public static func revert(_ undo: Undo) throws {
        switch undo {
        case .move(let from, let to):
            if FileManager.default.fileExists(atPath: from) {
                throw ActionError(L10n.string("action_error_cannot_restore_file_already", from))
            }
            let parent = (from as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
            try FileManager.default.moveItem(atPath: to, toPath: from)
        case .copy(let copy):
            if FileManager.default.fileExists(atPath: copy) {
                try FileManager.default.removeItem(atPath: copy)
            }
        case .addTags(let path, let tags):
            for tag in tags { try FinderTags.apply(path, tag: tag, add: false) }
        case .removeTags(let path, let tags):
            for tag in tags { try FinderTags.apply(path, tag: tag, add: true) }
        case .color(let path, let previous):
            try FinderTags.setColorLabel(path, color: previous)
        case .locked(let path, let previous):
            try setFileFlag(.toggleLock, path: path, value: previous)
        case .extensionHidden(let path, let previous):
            try setFileFlag(.toggleExtension, path: path, value: previous)
        case .none:
            throw ActionError(L10n.string("action_error_action_cannot_undone"))
        }
    }

    public static func preview(_ action: Action, path: String) throws -> String {
        try plan(action, path: path).description
    }

    public static func plan(_ action: Action, path: String, root: String? = nil) throws -> ActionPlan {
        let fileName = (path as NSString).lastPathComponent

        switch action.kind {
        case .moveToFolder:
            let destDir = expandedDestination(action.params[ActionParam.destination]?.stringValue ?? "", fileAtPath: path, root: root)

            // A file already directly in its destination folder is a no-op,
            // never a rename-to-avoid-itself collision — and since nothing
            // would change, the chain continues normally for this rule.
            if normalizedPath((path as NSString).deletingLastPathComponent) == normalizedPath(destDir) {
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("action_plan_already_in_destination"),
                    sourcePath: path,
                    targetPath: (destDir as NSString).appendingPathComponent(fileName),
                    status: .wouldSkip,
                    finalPath: path,
                    copiedPath: nil,
                    isTerminal: false,
                    explainsSkip: true
                )
            }

            let naiveTarget = (destDir as NSString).appendingPathComponent(fileName)
            let resolution = conflictResolution(action)
            let conflicts = FileManager.default.fileExists(atPath: naiveTarget)

            if conflicts, resolution == .skip {
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("skip_file_already_exists", naiveTarget),
                    sourcePath: path,
                    targetPath: naiveTarget,
                    status: .wouldSkip,
                    finalPath: path,
                    copiedPath: nil,
                    // Conceptually still a terminal move — it just didn't
                    // run — so later actions in *this* rule (e.g. a tag meant
                    // to apply after the move) don't run on a file that
                    // never actually moved.
                    isTerminal: true,
                    explainsSkip: true
                )
            }

            let (target, description) = conflictAwarePlan(.move, naiveTarget: naiveTarget, destDir: destDir, fileName: fileName, resolution: resolution, conflicts: conflicts)
            return ActionPlan(
                kind: action.kind,
                description: description,
                sourcePath: path,
                targetPath: target,
                status: .wouldRun,
                finalPath: target,
                copiedPath: nil,
                isTerminal: true,
                warning: destinationWarning(destDir)
            )
        case .copyToFolder:
            let destDir = expandedDestination(action.params[ActionParam.destination]?.stringValue ?? "", fileAtPath: path, root: root)
            let naiveTarget = (destDir as NSString).appendingPathComponent(fileName)
            let resolution = conflictResolution(action)
            let conflicts = FileManager.default.fileExists(atPath: naiveTarget)

            if conflicts, resolution == .skip {
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("skip_file_already_exists", naiveTarget),
                    sourcePath: path,
                    targetPath: naiveTarget,
                    status: .wouldSkip,
                    finalPath: path,
                    copiedPath: nil,
                    // Unlike moveToFolder, a copy never takes the file out of
                    // this location — later actions in this rule still act
                    // on the original, so this never needs to stop the chain.
                    isTerminal: false,
                    explainsSkip: true
                )
            }

            let (target, description) = conflictAwarePlan(.copy, naiveTarget: naiveTarget, destDir: destDir, fileName: fileName, resolution: resolution, conflicts: conflicts)
            return ActionPlan(
                kind: action.kind,
                description: description,
                sourcePath: path,
                targetPath: target,
                status: .wouldRun,
                finalPath: path,
                copiedPath: target,
                isTerminal: false,
                warning: destinationWarning(destDir)
            )
        case .syncFolders:
            return try planSyncFolders(action, path: path, root: root)
        case .rename:
            let pattern = action.params[ActionParam.pattern]?.stringValue ?? ""
            let newName = try renamedFileName(action, pattern: pattern, path: path)
            let dir = (path as NSString).deletingLastPathComponent
            let naiveTarget = (dir as NSString).appendingPathComponent(newName)
            guard renameConflicts(path: path, target: naiveTarget) else {
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("action_plan_rename_to", newName),
                    sourcePath: path,
                    targetPath: naiveTarget,
                    status: naiveTarget == path ? .wouldSkip : .wouldRun,
                    finalPath: naiveTarget,
                    copiedPath: nil,
                    isTerminal: false
                )
            }
            switch renameConflictResolution(action) {
            case .skip:
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("skip_file_already_exists", naiveTarget),
                    sourcePath: path,
                    targetPath: naiveTarget,
                    status: .wouldSkip,
                    finalPath: path,
                    copiedPath: nil,
                    // Later actions still apply to the file under its
                    // current name, as they did when the rename failed.
                    isTerminal: false,
                    explainsSkip: true
                )
            case .rename:
                let target = uniqueDest(dir: dir, fileName: newName)
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("action_plan_rename_renamed_avoid_existing", (target as NSString).lastPathComponent),
                    sourcePath: path,
                    targetPath: target,
                    status: .wouldRun,
                    finalPath: target,
                    copiedPath: nil,
                    isTerminal: false
                )
            case .replace:
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("action_plan_rename_replacing_existing_file", newName),
                    sourcePath: path,
                    targetPath: naiveTarget,
                    status: .wouldRun,
                    finalPath: naiveTarget,
                    copiedPath: nil,
                    isTerminal: false
                )
            }
        case .moveToTrash:
            let target = (try trashDir() as NSString).appendingPathComponent(fileName)
            return ActionPlan(
                kind: action.kind,
                description: L10n.string("move_to_trash"),
                sourcePath: path,
                targetPath: target,
                status: .wouldRun,
                finalPath: target,
                copiedPath: nil,
                isTerminal: true
            )
        case .delete:
            return ActionPlan(
                kind: action.kind,
                description: L10n.string("action_plan_delete_permanently"),
                sourcePath: path,
                targetPath: nil,
                status: .wouldRun,
                finalPath: path,
                copiedPath: nil,
                isTerminal: true
            )
        case .addTag:
            let tags = paramTags(action)
            let description: String
            // No count is shown, so one tag and a list are separate sentences.
            if tags.isEmpty { description = L10n.string("add_tag") }
            else if action.params["tag"] != nil && tags.count == 1 { description = L10n.string("action_plan_add_tag_quoted", tags[0]) }
            else if tags.count == 1 { description = L10n.string("action_plan_add_tag", tags[0]) }
            else { description = L10n.string("action_plan_add_tags", tags.joined(separator: ", ")) }
            return ActionPlan(
                kind: action.kind,
                description: description,
                sourcePath: path,
                targetPath: nil,
                status: wouldChange(action, path: path) ? .wouldRun : .wouldSkip,
                finalPath: path,
                copiedPath: nil,
                isTerminal: false
            )
        case .removeTag:
            let tags = paramTags(action)
            let description: String
            if tags.isEmpty { description = L10n.string("remove_tag") }
            else if action.params["tag"] != nil && tags.count == 1 { description = L10n.string("action_plan_remove_tag_quoted", tags[0]) }
            else if tags.count == 1 { description = L10n.string("action_plan_remove_tag", tags[0]) }
            else { description = L10n.string("action_plan_remove_tags", tags.joined(separator: ", ")) }
            return ActionPlan(
                kind: action.kind,
                description: description,
                sourcePath: path,
                targetPath: nil,
                status: wouldChange(action, path: path) ? .wouldRun : .wouldSkip,
                finalPath: path,
                copiedPath: nil,
                isTerminal: false
            )
        case .toggleLock, .toggleExtension:
            let target = try fileFlagTarget(action)
            // During Dry Run an earlier move or rename may have produced a
            // virtual path. Unknown state must not suppress the later action;
            // execution checks the actual item before applying the change.
            let current = try? fileFlag(action.kind, path: path)
            let description = action.kind == .toggleLock
                ? (target ? L10n.string("action_plan_lock_file") : L10n.string("action_plan_unlock_file"))
                : (target ? L10n.string("action_plan_hide_extension") : L10n.string("action_plan_show_extension"))
            return ActionPlan(
                kind: action.kind,
                description: description,
                sourcePath: path,
                targetPath: nil,
                status: current == target ? .wouldSkip : .wouldRun,
                finalPath: path,
                copiedPath: nil,
                isTerminal: false
            )
        case .setColorLabel:
            let color = action.params[ActionParam.color]?.stringValue ?? ""
            return ActionPlan(
                kind: action.kind,
                description: color.isEmpty ? L10n.string("action_plan_clear_color_label") : L10n.string("action_plan_set_color_label_to", FinderTags.displayName(forColor: color)),
                sourcePath: path,
                targetPath: nil,
                status: wouldChange(action, path: path) ? .wouldRun : .wouldSkip,
                finalPath: path,
                copiedPath: nil,
                isTerminal: false
            )
        case .runScript:
            let script = action.params[ActionParam.script]?.stringValue ?? ""
            let firstLine = script.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            return ActionPlan(
                kind: action.kind,
                description: firstLine.isEmpty ? L10n.string("run_script") : L10n.string("action_plan_run_script", firstLine),
                sourcePath: path,
                targetPath: nil,
                status: .wouldRun,
                finalPath: path,
                copiedPath: nil,
                isTerminal: false
            )
        case .runShortcut:
            let name = action.params[ActionParam.shortcutName]?.stringValue ?? ""
            let inputMode = shortcutInputMode(action)
            return ActionPlan(
                kind: action.kind,
                description: shortcutDescription(name: name, inputMode: inputMode),
                sourcePath: path,
                targetPath: nil,
                status: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .wouldSkip : .wouldRun,
                finalPath: path,
                copiedPath: nil,
                isTerminal: false
            )
        case .openApplication:
            let appPath = action.params[ActionParam.applicationPath]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let appName = appPath.isEmpty ? "" : ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
            let passesFile = passesFileToApplication(action)
            return ActionPlan(
                kind: action.kind,
                description: appName.isEmpty
                    ? L10n.string("open_application")
                    : passesFile ? L10n.string("action_plan_open_with_file", appName) : L10n.string("action_plan_open", appName),
                sourcePath: path,
                targetPath: nil,
                status: appPath.isEmpty ? .wouldSkip : .wouldRun,
                finalPath: path,
                copiedPath: nil,
                isTerminal: false
            )
        case .importToLibrary:
            let libraryTypeRaw = action.params[ActionParam.libraryType]?.stringValue ?? LibraryType.music.rawValue
            guard let libraryType = LibraryType(rawValue: libraryTypeRaw) else {
                throw ActionError(L10n.string("action_error_import_library_requires_library"))
            }
            guard canImportToLibrary(path, libraryType: libraryType) else {
                throw ActionError(unsupportedFormatMessage(for: libraryType))
            }

            if let accessMessage = ensureLibraryAccess(libraryType: libraryType, launchIfNeeded: false) {
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("import_to_failed", libraryType.label, accessMessage),
                    sourcePath: path,
                    targetPath: nil,
                    status: .needsConfirmation,
                    finalPath: path,
                    copiedPath: nil,
                    isTerminal: false
                )
            }

            let resolution = conflictResolution(action, default: .skip)
            let alreadyExists = try libraryContainsFile(path, libraryType: libraryType, launchIfNeeded: false)

            if alreadyExists && resolution == .skip {
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("import_skip_file_already_exists", libraryType.label),
                    sourcePath: path,
                    targetPath: nil,
                    status: .wouldSkip,
                    finalPath: path,
                    copiedPath: nil,
                    isTerminal: false,
                    explainsSkip: true
                )
            }

            return ActionPlan(
                kind: action.kind,
                description: alreadyExists && resolution == .replace
                    ? L10n.string("import_to_replacing", libraryType.label)
                    : L10n.string("import_to", libraryType.label),
                sourcePath: path,
                targetPath: nil,
                status: .wouldRun,
                finalPath: path,
                copiedPath: nil,
                isTerminal: false
            )
        case .uncompress:
            let extraction = try zipExtractionPlan(action, path: path)
            if extraction.conflicts, extraction.resolution == .skip {
                return ActionPlan(
                    kind: action.kind,
                    description: L10n.string("skip_file_already_exists", extraction.target),
                    sourcePath: path,
                    targetPath: extraction.target,
                    status: .wouldSkip,
                    finalPath: path,
                    copiedPath: nil,
                    isTerminal: true,
                    explainsSkip: true
                )
            }

            let description = extraction.conflicts && extraction.resolution == .replace
                ? L10n.string("action_plan_uncompress_replacing_existing_file", extraction.target)
                : extraction.conflicts && extraction.resolution == .rename
                    ? L10n.string("action_plan_uncompress_renamed_avoid_existing", extraction.target)
                    : L10n.string("action_plan_uncompress_to", extraction.target)
            return ActionPlan(
                kind: action.kind,
                description: description,
                sourcePath: path,
                targetPath: extraction.target,
                status: .wouldRun,
                finalPath: extraction.target,
                copiedPath: nil,
                isTerminal: false
            )
        case .compress:
            let dir = try compressionDirectory(action, path: path)
            let fileName = try compressArchiveName(action, path: path)
            let naiveTarget = (dir as NSString).appendingPathComponent(fileName)
            let conflicts = FileManager.default.fileExists(atPath: naiveTarget)
            // Existing archives are always preserved by numbering the new one.
            let target = try resolveDestination(naiveDest: naiveTarget, dir: dir, fileName: fileName, resolution: .rename)
            let cleanup = deletesSourceAfterCompression(action)
            let description = switch (conflicts, cleanup) {
            case (false, false): L10n.string("action_plan_compress_to", target)
            case (true, false): L10n.string("action_plan_compress_renamed_avoid_existing", target)
            case (false, true): L10n.string("action_plan_compress_permanently_delete_source", target)
            case (true, true): L10n.string("action_plan_compress_renamed_avoid_existing_archive", target)
            }
            let cleanupWarning = cleanup
                ? L10n.string("action_plan_original_file_folder_all")
                : nil
            let warning = [destinationWarning(dir), cleanupWarning].compactMap { $0 }.joined(separator: " ")
            return ActionPlan(
                kind: action.kind,
                description: description,
                sourcePath: path,
                targetPath: target,
                status: .wouldRun,
                finalPath: cleanup ? target : path,
                copiedPath: cleanup ? nil : target,
                isTerminal: false,
                warning: warning.isEmpty ? nil : warning
            )
        case .installDiskImage:
            return try planInstallDiskImage(action, path: path)
        }
    }

    public static func wouldChange(_ action: Action, path: String) -> Bool {
        switch action.kind {
        case .toggleLock, .toggleExtension:
            guard let target = try? fileFlagTarget(action), let current = try? fileFlag(action.kind, path: path) else { return true }
            return target != current
        case .setColorLabel:
            let target = (action.params[ActionParam.color]?.stringValue ?? "").lowercased()
            return FinderTags.currentColorName(path) != target
        case .addTag:
            let existing = FinderTags.read(path)
            return paramTags(action).contains { !existing.contains($0) }
        case .removeTag:
            let existing = FinderTags.read(path)
            return paramTags(action).contains { existing.contains($0) }
        case .rename:
            let pattern = action.params[ActionParam.pattern]?.stringValue ?? ""
            guard let newName = try? applyRenamePattern(pattern, path: path) else { return true }
            return (path as NSString).lastPathComponent != newName
        case .moveToFolder, .copyToFolder, .syncFolders, .moveToTrash, .delete, .runScript, .runShortcut, .openApplication, .importToLibrary, .uncompress, .compress, .installDiskImage:
            return true
        }
    }

    private static func paramTags(_ action: Action) -> [String] {
        if let tags = action.params[ActionParam.tags]?.arrayValue {
            return tags.compactMap(\.stringValue)
        }
        // Legacy single-tag param from older saved rules.
        if let tag = action.params["tag"]?.stringValue {
            return [tag]
        }
        return []
    }

    public static func passesFileToApplication(_ action: Action) -> Bool {
        action.params[ActionParam.passFileToApplication]?.boolValue ?? true
    }

    public static func shortcutInputMode(_ action: Action) -> ShortcutInputMode {
        guard let raw = action.params[ActionParam.shortcutInputMode]?.stringValue else {
            return .matchedFile
        }
        return ShortcutInputMode(rawValue: raw) ?? .matchedFile
    }

    private static func shortcutDescription(name: String, inputMode: ShortcutInputMode) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return L10n.string("run_shortcut") }
        switch inputMode {
        case .matchedFile:
            return L10n.string("action_plan_run_shortcut", trimmed)
        case .none:
            return L10n.string("action_plan_run_shortcut_input", trimmed)
        }
    }

    private static func shortcutInput(mode: ShortcutInputMode, path: String) throws -> ShortcutRunner.Input {
        switch mode {
        case .matchedFile:
            return .file(path)
        case .none:
            return .none
        }
    }

    private static func zipExtractionPlan(_ action: Action, path: String) throws -> ZipExtractionPlan {
        let url = URL(fileURLWithPath: path)
        guard url.pathExtension.lowercased() == "zip" else {
            throw ActionError(L10n.string("action_error_only_zip_archives_uncompressed"))
        }

        let topLevelItems = try zipTopLevelItems(path: path)
        guard !topLevelItems.isEmpty else {
            throw ActionError(L10n.string("action_error_zip_archive_is_empty"))
        }

        let parent = (path as NSString).deletingLastPathComponent
        let resolution = conflictResolution(action)
        let usesWrapperFolder = topLevelItems.count != 1
        let naiveTarget: String
        if usesWrapperFolder {
            naiveTarget = (parent as NSString).appendingPathComponent(url.deletingPathExtension().lastPathComponent)
        } else {
            naiveTarget = (parent as NSString).appendingPathComponent(topLevelItems[0])
        }

        let conflicts = FileManager.default.fileExists(atPath: naiveTarget)
        let target: String
        if conflicts, resolution == .rename {
            target = uniqueDest(dir: parent, fileName: (naiveTarget as NSString).lastPathComponent)
        } else {
            target = naiveTarget
        }

        return ZipExtractionPlan(
            target: target,
            topLevelItems: topLevelItems,
            usesWrapperFolder: usesWrapperFolder,
            conflicts: conflicts,
            resolution: resolution
        )
    }

    private static func zipTopLevelItems(path: String) throws -> [String] {
        let archive: Archive
        do {
            archive = try Archive(url: URL(fileURLWithPath: path), accessMode: .read, pathEncoding: nil)
        } catch {
            throw ActionError(L10n.string("action_error_could_read_zip_archive", String(describing: error)))
        }

        var items: Set<String> = []
        for entry in archive {
            guard let first = entry.path.split(separator: "/", omittingEmptySubsequences: true).first else {
                continue
            }
            let item = String(first)
            // Extraction (ditto) folds `__MACOSX` and AppleDouble `._*` entries back into
            // extended attributes, so they never appear on disk as top-level items.
            if item == "__MACOSX" || item.hasPrefix("._") { continue }
            if item == "." || item == ".." {
                throw ActionError(L10n.string("action_error_zip_archive_contains_invalid"))
            }
            items.insert(item)
        }
        return items.sorted()
    }

    /// Shared by `moveToFolder`/`copyToFolder` planning: the resolved target
    /// path and a human-readable description, for whichever resolution
    /// doesn't just skip outright (that's handled separately by the caller).
    private enum Transfer { case move, copy }

    private static func conflictAwarePlan(_ transfer: Transfer, naiveTarget: String, destDir: String, fileName: String, resolution: MoveConflictResolution, conflicts: Bool) -> (target: String, description: String) {
        switch resolution {
        case .rename:
            let target = conflicts ? uniqueDest(dir: destDir, fileName: fileName) : naiveTarget
            return (target, transferDescription(transfer, to: target, renamed: conflicts))
        case .replace:
            return (naiveTarget, transferDescription(transfer, to: naiveTarget, replacing: conflicts))
        case .skip:
            // `conflicts` is false here (the conflicting case is returned
            // separately by the caller), so this behaves like a plain move/copy.
            return (naiveTarget, transferDescription(transfer, to: naiveTarget))
        }
    }

    private static func transferDescription(_ transfer: Transfer, to target: String, renamed: Bool = false, replacing: Bool = false) -> String {
        switch (transfer, renamed, replacing) {
        case (.move, true, _): L10n.string("action_plan_move_renamed_avoid_existing", target)
        case (.move, _, true): L10n.string("action_plan_move_replacing_existing_file", target)
        case (.move, _, _): L10n.string("action_plan_move_to", target)
        case (.copy, true, _): L10n.string("action_plan_copy_renamed_avoid_existing", target)
        case (.copy, _, true): L10n.string("action_plan_copy_replacing_existing_file", target)
        case (.copy, _, _): L10n.string("action_plan_copy_to", target)
        }
    }

    /// A move/copy creates its destination folder on demand, so what has to
    /// be writable is that folder or, when it doesn't exist yet, its nearest
    /// existing ancestor. A network share that isn't mounted or that Forel
    /// isn't allowed to access shows up here as a missing folder under a
    /// location that can't be written to.
    static func destinationWarning(_ destDir: String) -> String? {
        guard !destDir.isEmpty else { return nil }
        var candidate = normalizedPath(destDir)
        while !FileManager.default.fileExists(atPath: candidate) {
            let parent = (candidate as NSString).deletingLastPathComponent
            guard parent != candidate, !parent.isEmpty else { break }
            candidate = parent
        }
        guard !FileManager.default.isWritableFile(atPath: candidate) else { return nil }
        if let volume = VolumePaths.unmountedVolume(of: destDir) {
            return volumeNotConnectedMessage(volume)
        }
        return L10n.string("action_plan_destination_folder_cant_reached")
    }

    static func normalizedPath(_ path: String) -> String {
        (path as NSString).standardizingPath
    }

    private static func formatFileSize(_ bytes: UInt64) -> String {
        let kb: Double = 1024
        let mb = 1024 * kb
        let gb = 1024 * mb
        let value = Double(bytes)
        if value >= gb { return String(format: "%.1fGB", value / gb) }
        if value >= mb { return String(format: "%.1fMB", value / mb) }
        if value >= kb { return String(format: "%.1fKB", value / kb) }
        return "\(bytes)B"
    }

    /// Substitutes tokens in rename patterns. Supported tokens: `{name}`,
    /// `{extension}`, `{date_created}`, `{date_modified}`, `{current_date}`,
    /// `{size}`, plus the date and kind tokens destination folders accept
    /// (`{year}`, `{month}`, `{day}`, `{hour}`, `{minute}`, `{quarter}`,
    /// `{kind}`). Those are resolved first, so a file name that happens to
    /// contain `{year}` is kept as is.
    private static func applyRenamePattern(_ pattern: String, path: String) throws -> String {
        let url = URL(fileURLWithPath: path)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let today = Date()

        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.calendar = Calendar(identifier: .gregorian)
        dayFormatter.dateFormat = "yyyy-MM-dd"
        dayFormatter.timeZone = .current

        var result = substituteFileTokens(pattern, fileAtPath: path)
            .replacingOccurrences(of: "{name}", with: stem)
            .replacingOccurrences(of: "{extension}", with: ext)
            .replacingOccurrences(of: "{current_date}", with: dayFormatter.string(from: today))

        if result.contains("{date_modified}") || result.contains("{date_created}") || result.contains("{size}") {
            let attrs = try FileManager.default.attributesOfItem(atPath: path)
            let modified = (attrs[.modificationDate] as? Date) ?? Date()
            let created = (attrs[.creationDate] as? Date) ?? Date()
            let size = (attrs[.size] as? UInt64) ?? 0
            result = result
                .replacingOccurrences(of: "{date_modified}", with: dayFormatter.string(from: modified))
                .replacingOccurrences(of: "{date_created}", with: dayFormatter.string(from: created))
                .replacingOccurrences(of: "{size}", with: formatFileSize(size))
        }

        if result.isEmpty {
            throw ActionError(L10n.string("action_error_rename_pattern_produced_empty"))
        }

        try validateMacOSFilename(result)

        // Append the original extension only when the pattern did not place it
        // explicitly (via the {extension} token or by typing it literally).
        let alreadyHasExt = result.lowercased().hasSuffix(".\(ext.lowercased())")
        if ext.isEmpty || pattern.contains("{extension}") || alreadyHasExt {
            return result
        }
        result = "\(result).\(ext)"
        return result
    }

    /// Converts a filename to a universal ASCII slug: transliterates any
    /// script to Latin (Cyrillic, Arabic, CJK…), strips diacritics,
    /// lowercases, replaces spaces and underscores with hyphens, splits
    /// camelCase boundaries, removes remaining non-alphanumeric characters,
    /// and collapses adjacent hyphens.
    public static func cleanFileName(_ name: String) -> String {
        let nsName = name as NSString
        let ext = nsName.pathExtension
        let stem = ext.isEmpty ? (name as NSString).deletingPathExtension : nsName.deletingPathExtension

        // Transliterate any script to Latin, then reduce to ASCII:
        //   "straße" → "strasse",  "Привет" → "Privet",  "中文" → "zhong wen"
        var cleaned = stem
            .applyingTransform(.toLatin, reverse: false)
            .map { (latin: String) -> String in
                let mutable = NSMutableString(string: latin)
                CFStringTransform(mutable, nil, "Latin-ASCII" as NSString, false)
                return mutable as String
            } ?? stem

        cleaned = cleaned
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "_", with: "-")

        // Insert hyphen at camelCase boundaries: "myFile" → "my-File"
        var withBoundaries = ""
        for ch in cleaned {
            if ch.isUppercase, let last = withBoundaries.last, last.isLowercase || last.isNumber {
                withBoundaries.append("-")
            }
            withBoundaries.append(ch)
        }
        cleaned = withBoundaries

        // Lowercase
        cleaned = cleaned.lowercased()

        // Remove remaining characters that aren't alphanumeric or hyphens
        cleaned = String(cleaned.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })

        // Collapse and strip hyphens
        while cleaned.contains("--") { cleaned = cleaned.replacingOccurrences(of: "--", with: "-") }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "-"))

        if cleaned.isEmpty { return name }
        return ext.isEmpty ? cleaned : "\(cleaned).\(ext)"
    }

    /// Returns a destination path that does not yet exist, appending ` (N)` to
    /// the stem when the intended name is already taken.
    static func uniqueDest(dir: String, fileName: String) -> String {
        let candidate = (dir as NSString).appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: candidate) { return candidate }

        let nsName = fileName as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension

        var i = 1
        while true {
            let newName = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"
            let candidate = (dir as NSString).appendingPathComponent(newName)
            if !FileManager.default.fileExists(atPath: candidate) { return candidate }
            i += 1
        }
    }

    static func trashDir() throws -> String {
        guard let home = ProcessInfo.processInfo.environment["HOME"] else {
            throw ActionError(L10n.string("action_error_home_not_set"))
        }
        return (home as NSString).appendingPathComponent(".Trash")
    }

    /// macOS filename rules: no `/` or null, not `.`/`..`, not empty,
    /// no trailing dot/space (silently stripped by the filesystem and
    /// impossible to use afterward), and within the 255-char limit.
    /// Note: empty is already rejected earlier.
    private static func validateMacOSFilename(_ name: String) throws {
        if name.contains("/") {
            throw ActionError(L10n.string("action_error_rename_pattern_produced_invalid"))
        }
        if name == "." || name == ".." {
            throw ActionError(L10n.string("action_error_rename_pattern_produced_invalid_filename"))
        }
        if name.utf8.count > 255 {
            throw ActionError(L10n.string("action_error_rename_pattern_produced_filename"))
        }
        if let lastChar = name.last, lastChar == "." || lastChar == " " {
            throw ActionError(L10n.string("action_error_rename_pattern_produced_filename_ending"))
        }
    }
}

public enum ShortcutCatalog {
    public static func availableShortcutNames() -> [String] {
        listOutput().map(parseShortcutList(_:)) ?? []
    }

    static func parseShortcutList(_ output: String) -> [String] {
        var seen = Set<String>()
        return output
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { seen.insert($0).inserted }
    }

    private static func listOutput() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ShortcutRunner.executablePath)
        process.arguments = ["list"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

enum ShortcutRunner {
    enum Input: Equatable {
        case file(String)
        case none
    }

    static let executablePath = "/usr/bin/shortcuts"
    private static let defaultTimeout: TimeInterval = 60

    static func run(name: String, input: Input, timeout: TimeInterval = defaultTimeout) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw ActionError(L10n.string("action_error_runshortcut_requires_param", ActionParam.shortcutName))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments(name: trimmedName, input: input)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        try process.run()

        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            process.waitUntilExit()
            group.leave()
        }

        if group.wait(timeout: DispatchTime.now() + timeout) == .timedOut {
            process.terminate()
            _ = group.wait(timeout: DispatchTime.now() + 2)
            throw ActionError(L10n.string("action_error_shortcut_timed_out"))
        }

        guard process.terminationStatus == 0 else {
            throw ActionError(L10n.string("action_error_shortcut_exited_with_status", Int(process.terminationStatus)))
        }
    }

    static func arguments(name: String, input: Input) -> [String] {
        var args = ["run", name]
        switch input {
        case .file(let path):
            args.append(contentsOf: ["--input-path", path])
        case .none:
            break
        }
        return args
    }
}
