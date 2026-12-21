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
import Darwin

public enum ConditionEvaluator {
    /// Returns true if the file at `path` satisfies the condition.
    public static func evaluate(_ condition: Condition, path: String, allowOCR: Bool = true) -> Bool {
        let url = URL(fileURLWithPath: path)
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)

        switch condition.kind {
        case .name:
            return matchName(condition.operator, url: url, condition.value, matchCase: condition.matchCase)

        case .comment:
            guard let comment = FinderComment.read(path) else { return false }
            return matchString(condition.operator, comment, condition.value, matchCase: condition.matchCase)

        case .locked:
            // Finder's Locked checkbox sets the user immutable flag, rather
            // than removing write permissions. Unavailable metadata is unknown.
            guard let locked = try? url.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable else {
                return false
            }
            switch condition.operator {
            case .isTrue: return locked
            case .isFalse: return !locked
            default: return false
            }

        case .screenshot:
            guard let isScreenshot = ScreenCapture.isScreenshot(path) else { return false }
            switch condition.operator {
            case .isTrue: return isScreenshot
            case .isFalse: return !isScreenshot
            default: return false
            }

        case .extension_:
            let ext = url.pathExtension.lowercased()
            let value = condition.value.trimmingPrefix(while: { $0 == "." }).lowercased()
            return matchString(condition.operator, ext, value, matchCase: false)

        case .kind:
            guard let attrs else { return false }
            let detected = detectKind(path: path, attrs: attrs)
            switch condition.operator {
            case .is: return detected == condition.value
            case .isNot: return detected != condition.value
            default: return false
            }

        case .sizeBytes:
            guard let attrs else { return false }
            let size = (attrs[.size] as? UInt64) ?? 0
            let threshold = parseSize(condition.value)
            switch condition.operator {
            case .is: return size == threshold
            case .isNot: return size != threshold
            case .greaterThan: return size > threshold
            case .lessThan: return size < threshold
            default: return false
            }

        case .tags:
            let target = condition.value.trimmingCharacters(in: .whitespaces).lowercased()
            let names = FinderTags.read(path).map { tagName($0).lowercased() }
            switch condition.operator {
            case .is: return names.contains(target)
            case .isNot: return !names.contains(target)
            case .contains: return names.contains { $0.contains(target) }
            case .doesNotContain: return !names.contains { $0.contains(target) }
            case .startsWith: return names.contains { $0.hasPrefix(target) }
            case .endsWith: return names.contains { $0.hasSuffix(target) }
            case .matchesRegex:
                guard let re = try? NSRegularExpression(pattern: condition.value) else { return false }
                return names.contains { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
            default: return false
            }

        case .colorLabel:
            let target = condition.value.lowercased()
            let has = FinderTags.read(path).contains { tagName($0).lowercased() == target }
            switch condition.operator {
            case .is: return has
            case .isNot: return !has
            default: return false
            }

        case .contents:
            return evaluateContents(condition, path: path, allowOCR: allowOCR).matched

        case .createdAt:
            guard let attrs else { return false }
            guard let created = attrs[.creationDate] as? Date else { return false }
            return matchDate(condition.operator, created, condition.value)

        case .dateModified:
            guard let attrs else { return false }
            guard let modified = attrs[.modificationDate] as? Date else { return false }
            return matchDate(condition.operator, modified, condition.value)

        case .dateAdded:
            guard let added = dateAdded(path: path) else { return false }
            return matchDate(condition.operator, added, condition.value)

        case .dateLastOpened:
            guard let opened = LastOpenedDate.read(path) else { return false }
            return matchDate(condition.operator, opened, condition.value)

        case .downloadedFromWebsite:
            return matchAnyOf(condition.operator, DownloadMetadata.websiteURLs(path), condition.value, matchCase: condition.matchCase)

        case .downloadedWithApp:
            guard let app = DownloadMetadata.downloadedWithApp(path) else {
                return matchAnyOf(condition.operator, [], condition.value, matchCase: condition.matchCase)
            }
            return matchDownloadedApp(condition.operator, app, condition.value, matchCase: condition.matchCase)

        case .rawWhereFromMetadata:
            return matchAnyOf(condition.operator, DownloadMetadata.whereFroms(path), condition.value, matchCase: condition.matchCase)
        }
    }

    /// Evaluates a `contents` condition, returning the match result together
    /// with which extraction strategy was used and any short reason. The Dry Run
    /// uses the extra detail to explain what was read; `evaluate` discards it.
    /// When no text can be extracted every operator is `false`, so a rule never
    /// matches on content it could not read (including the negative operators).
    static func evaluateContents(_ condition: Condition, path: String, allowOCR: Bool = true) -> (matched: Bool, strategy: ContentStrategy, message: String?) {
        let result = ContentExtractor.extract(path: path, allowOCR: allowOCR)
        if let text = result.text {
            return (matchString(condition.operator, text, condition.value, matchCase: condition.matchCase), result.strategy, result.message)
        }
        // Nothing readable in-process. For formats macOS indexes but we can't
        // read directly (e.g. legacy .xls), fall back to Spotlight — which can
        // only confirm a `contains` match, never a negative operator.
        if condition.operator == .contains,
           !condition.value.isEmpty,
           ContentExtractor.supportsSpotlightFallback(path: path),
           ContentExtractor.spotlightContains(path: path, term: condition.value) {
            return (true, .spotlight, nil)
        }
        return (false, result.strategy, result.message)
    }

    /// True if any value in `haystacks` satisfies the operator against
    /// `needle`. `is not`/`does not contain` are defined as the exact
    /// negation of `is`/`contains` across the whole list (same pattern as the
    /// `tags` condition above), which gives the right behavior when the list
    /// is empty — e.g. a file with no download metadata at all: every
    /// positive operator is `false`, every negative operator is `true`.
    private static func matchAnyOf(_ operator_: Operator, _ haystacks: [String], _ needle: String, matchCase: Bool) -> Bool {
        switch operator_ {
        case .isNot: return !matchAnyOf(.is, haystacks, needle, matchCase: matchCase)
        case .doesNotContain: return !matchAnyOf(.contains, haystacks, needle, matchCase: matchCase)
        default: return haystacks.contains { matchString(operator_, $0, needle, matchCase: matchCase) }
        }
    }

    private static func matchDownloadedApp(_ operator_: Operator, _ actual: String, _ expected: String, matchCase: Bool) -> Bool {
        switch operator_ {
        case .is:
            return appNamesMatch(actual: actual, expected: expected, matchCase: matchCase)
        case .isNot:
            return !appNamesMatch(actual: actual, expected: expected, matchCase: matchCase)
        default:
            return matchAnyOf(operator_, [actual], expected, matchCase: matchCase)
        }
    }

    private static func appNamesMatch(actual: String, expected: String, matchCase: Bool) -> Bool {
        matchString(.is, actual, expected, matchCase: matchCase)
            || matchString(.is, actual, quarantineAgentAlias(forAppName: expected), matchCase: matchCase)
    }

    private static func quarantineAgentAlias(forAppName name: String) -> String {
        if name.hasPrefix("Google ") {
            return String(name.dropFirst("Google ".count))
        }
        return name
    }

    /// macOS "Date Added" (when the file was added to its current folder). Not
    /// exposed by `stat`/`FileManager`, so it is read via `getattrlist` with
    /// `ATTR_CMN_ADDEDTIME`. Returns `nil` if the volume does not track it.
    static func dateAdded(path: String) -> Date? {
        var attrList = attrlist()
        attrList.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        attrList.commonattr = attrgroup_t(ATTR_CMN_ADDEDTIME)

        var buf = [UInt8](repeating: 0, count: 4 + 16)
        let rc = buf.withUnsafeMutableBytes { rawBuf in
            getattrlist(path, &attrList, rawBuf.baseAddress, rawBuf.count, 0)
        }
        guard rc == 0 else { return nil }

        let secs = buf.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) }
        if secs == 0 { return nil }
        let nsecs = buf.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12, as: Int64.self) }
        return Date(timeIntervalSince1970: Double(secs) + Double(nsecs) / 1_000_000_000)
    }

    /// Matches a file timestamp against a date operator, keyed on the operator
    /// (not the condition kind) so it is reusable by any date condition.
    /// `before`/`after` take a calendar date ("YYYY-MM-DD"); `older_than`/
    /// `within_last` take a relative duration ("30 days"). Invalid values never match.
    private static func matchDate(_ operator_: Operator, _ fileDate: Date, _ value: String) -> Bool {
        switch operator_ {
        case .before:
            guard let day = parseDate(value) else { return false }
            return fileDate < day
        case .after:
            guard let day = parseDate(value), let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: day) else { return false }
            return fileDate >= nextDay
        case .olderThan:
            guard let cutoff = cutoffDate(value) else { return false }
            return fileDate < cutoff
        case .withinLast:
            guard let cutoff = cutoffDate(value) else { return false }
            return fileDate >= cutoff
        default:
            return false
        }
    }

    /// Parses "YYYY-MM-DD" into midnight local time on that day. The value is
    /// stored in the Gregorian calendar whatever the Mac's region (a Thai or
    /// Japanese calendar would otherwise read "2026" as another year).
    static func parseDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        return formatter.date(from: value.trimmingCharacters(in: .whitespaces))
    }

    /// The count of a relative duration ("5" in "5 minutes"), or nil when it
    /// is missing or below 1: "within the last 0 hours" means nothing.
    static func relativeDurationCount(_ value: String) -> Int? {
        let s = value.trimmingCharacters(in: .whitespaces)
        let numPart = s.prefix(while: \.isNumber)
        guard let n = Int(numPart), n >= 1 else { return nil }
        return n
    }

    /// The file date a date condition reads, or nil when the condition isn't
    /// about a date or the file doesn't have one (never opened, for example).
    static func fileDate(_ kind: ConditionKind, path: String) -> Date? {
        switch kind {
        case .createdAt:
            return (try? FileManager.default.attributesOfItem(atPath: path))?[.creationDate] as? Date
        case .dateModified:
            return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        case .dateAdded:
            return dateAdded(path: path)
        case .dateLastOpened:
            return LastOpenedDate.read(path)
        default:
            return nil
        }
    }

    /// Parses a relative duration ("5 minutes", "2 hours", "30 days", "2 weeks", "6 months", "1 years")
    /// into the cutoff instant `now - duration`. Months/years use calendar arithmetic.
    static func cutoffDate(_ value: String, now: Date = Date()) -> Date? {
        let s = value.trimmingCharacters(in: .whitespaces)
        guard let splitIndex = s.firstIndex(where: { !$0.isNumber }),
              let n = relativeDurationCount(s) else { return nil }
        let unitPart = String(s[splitIndex...]).trimmingCharacters(in: .whitespaces).lowercased()

        var component: Calendar.Component
        switch unitPart {
        case "minute", "minutes": component = .minute
        case "hour", "hours": component = .hour
        case "day", "days": component = .day
        case "week", "weeks": component = .weekOfYear
        case "month", "months": component = .month
        case "year", "years": component = .year
        default: return nil
        }
        return Calendar.current.date(byAdding: component, value: -n, to: now)
    }

    /// Classifies a file into a Hazel-style kind string based on its extension.
    /// Also names `{kind}` destination folders.
    static func detectKind(path: String, attrs: [FileAttributeKey: Any]) -> String {
        let url = URL(fileURLWithPath: path)
        let isDir = (attrs[.type] as? FileAttributeType) == .typeDirectory
        if isDir {
            return url.pathExtension.lowercased() == "app" ? "application" : "folder"
        }

        let ext = url.pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "bmp", "tiff", "tif", "webp", "svg", "heic", "heif", "raw", "cr2", "cr3", "nef", "arw", "dng":
            return "image"
        case "mp4", "mov", "avi", "mkv", "m4v", "wmv", "flv", "webm", "mpg", "mpeg":
            return "movie"
        case "mp3", "aac", "flac", "wav", "aiff", "aif", "m4a", "ogg", "wma", "opus":
            return "music"
        case "pdf":
            return "pdf"
        case "txt", "md", "markdown", "rtf", "rst", "log":
            return "text"
        case "ppt", "pptx", "key", "odp":
            return "presentation"
        case "zip", "tar", "gz", "bz2", "7z", "rar", "xz", "zst", "tgz", "tbz", "cab":
            return "archive"
        case "dmg", "iso", "img", "sparseimage", "sparsebundle":
            return "disk_image"
        default:
            return "document"
        }
    }

    /// Text conditions ignore case, like Finder: "invoice" matches
    /// "Invoice.pdf". Match Case on a condition compares the text exactly,
    /// as every condition did before the option existed. Accents always count.
    private static func matchString(_ operator_: Operator, _ haystack: String, _ needle: String, matchCase: Bool) -> Bool {
        if operator_ == .matchesRegex {
            guard let re = try? NSRegularExpression(pattern: needle, options: matchCase ? [] : .caseInsensitive) else {
                return false
            }
            return re.firstMatch(in: haystack, range: NSRange(haystack.startIndex..., in: haystack)) != nil
        }
        if matchCase {
            switch operator_ {
            case .is: return haystack == needle
            case .isNot: return haystack != needle
            case .contains: return haystack.contains(needle)
            case .doesNotContain: return !haystack.contains(needle)
            case .startsWith: return haystack.hasPrefix(needle)
            case .endsWith: return haystack.hasSuffix(needle)
            default: return false
            }
        }
        // An empty value is found in any text, as with String.contains.
        func finds(_ options: String.CompareOptions) -> Bool {
            needle.isEmpty || haystack.range(of: needle, options: options.union(.caseInsensitive)) != nil
        }
        switch operator_ {
        case .is: return haystack.compare(needle, options: .caseInsensitive) == .orderedSame
        case .isNot: return haystack.compare(needle, options: .caseInsensitive) != .orderedSame
        case .contains: return finds([])
        case .doesNotContain: return !finds([])
        case .startsWith: return finds(.anchored)
        case .endsWith: return finds([.anchored, .backwards])
        default: return false
        }
    }

    /// Name conditions traditionally operate on the extensionless stem, but
    /// exact comparisons also accept the complete filename. This keeps rules
    /// such as `Name is invoice` working while allowing exclusions copied from
    /// Finder, such as `Name is not Desktop.ini`, to compare the intended name.
    private static func matchName(_ operator_: Operator, url: URL, _ needle: String, matchCase: Bool) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent
        let fullName = url.lastPathComponent
        switch operator_ {
        case .is:
            return matchString(.is, stem, needle, matchCase: matchCase)
                || matchString(.is, fullName, needle, matchCase: matchCase)
        case .isNot:
            return !matchName(.is, url: url, needle, matchCase: matchCase)
        default:
            return matchString(operator_, stem, needle, matchCase: matchCase)
        }
    }

    /// Parses a size threshold into bytes. Accepts a plain number ("5242880")
    /// or a number with a unit suffix ("5 MB", "100kb", "1,5 MB"). Unitless
    /// values are bytes. A comma is a decimal separator, as in German or French.
    static func parseSize(_ value: String) -> UInt64 {
        let s = value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let splitIndex = s.firstIndex(where: { !$0.isNumber && $0 != "." }) else {
            return clampedBytes(Double(s) ?? 0)
        }
        let numPart = String(s[s.startIndex..<splitIndex]).trimmingCharacters(in: .whitespaces)
        let unitPart = String(s[splitIndex...]).trimmingCharacters(in: .whitespaces).lowercased()
        let n = Double(numPart) ?? 0
        let multiplier: Double
        switch unitPart {
        case "kb": multiplier = 1024
        case "mb": multiplier = 1024 * 1024
        case "gb": multiplier = 1024 * 1024 * 1024
        default: multiplier = 1
        }
        return clampedBytes(n * multiplier)
    }

    /// A checked `UInt64(...)` conversion traps on values that don't fit
    /// (a very long digit string parses to a huge or infinite `Double`), so
    /// an oversized threshold saturates instead of crashing the rule run.
    private static func clampedBytes(_ value: Double) -> UInt64 {
        guard value > 0 else { return 0 }
        guard value < Double(UInt64.max) else { return .max }
        return UInt64(value)
    }

    private static func tagName(_ tag: String) -> String {
        let name = tag.split(separator: "\n").first.map(String.init) ?? tag
        return name.trimmingCharacters(in: .whitespaces)
    }
}

private extension String {
    func trimmingPrefix(while predicate: (Character) -> Bool) -> String {
        var s = Substring(self)
        while let first = s.first, predicate(first) { s = s.dropFirst() }
        return String(s)
    }
}
