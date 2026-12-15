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
import os

/// Forel's translated text, looked up by key in
/// `Localization/<language>.lproj/Localizable.strings`.
///
///     L10n.string("settings_language")                  // "Langue"
///     L10n.string("rule_list_to", destination)          // "%@" in the value
///     L10n.plural("rule_list_rules_selected", count)    // "_one" / "_other" keys
///
/// Values only use `%@` (`%1$@`, `%2$@` when a translation reorders them);
/// integers are passed formatted for the current locale ("5 000"). A key
/// missing from the language shown falls back to English.
///
/// The app's bundle holds the `.lproj` folders, copied there by `build.sh`.
/// A debug build without them, such as `swift test`, reads English straight
/// from `Localization/en.lproj` in the source tree.
public enum L10n {
    public static func string(_ key: String, _ args: CVarArg...) -> String {
        format(value(for: key), args)
    }

    /// Reads the plural form `count` takes in the language shown — `key_one`,
    /// `key_few`, `key_many`, or `key_other` — which becomes the first `%@`;
    /// `args` follow it.
    public static func plural(_ key: String, _ count: Int, _ args: CVarArg...) -> String {
        let form = pluralForm(count, language: language)
        var text = translated("\(key)_\(form)")
        if text == nil, form != "one", form != "other" {
            // A language adding a form its table leaves out still reads.
            text = translated("\(key)_other")
        }
        return format(text ?? key, [count] + args)
    }

    /// The plural form `count` takes in `language`: "_one", "_few", "_many",
    /// or "_other".
    ///
    /// French treats 0 as singular ("0 fichier"); English, Spanish, and German
    /// only 1. Russian tells 1 ("1 файл"), 2–4 ("2 файла"), and 5 and above
    /// ("5 файлов") apart, so its file carries "_few" and "_many" keys too.
    static func pluralForm(_ count: Int, language: String) -> String {
        switch language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? language {
        case "fr", "pt":
            return count == 0 || count == 1 ? "one" : "other"
        case "ru":
            let lastTwo = count % 100
            let last = count % 10
            if last == 1, lastTwo != 11 { return "one" }
            if (2...4).contains(last), !(12...14).contains(lastTwo) { return "few" }
            return "many"
        default:
            return count == 1 ? "one" : "other"
        }
    }

    /// Whether `count` takes the singular ("_one") form in `language`.
    static func usesOneForm(_ count: Int, language: String) -> Bool {
        pluralForm(count, language: language) == "one"
    }

    private static let missing = "\u{0}missing"
    private static let englishCache = OSAllocatedUnfairLock<(path: String, table: [String: String])?>(initialState: nil)

    private static var language: String {
        Bundle.main.preferredLocalizations.first ?? "en"
    }

    private static func value(for key: String) -> String {
        translated(key) ?? key
    }

    /// The value in the language shown, or in English when that language
    /// leaves the key out, or `nil` when no file has it.
    private static func translated(_ key: String) -> String? {
        let found = Bundle.main.localizedString(forKey: key, value: missing, table: nil)
        if found != missing { return found }
        return english[key]
    }

    private static var englishPath: String? {
        if let path = Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en") {
            return path
        }
        #if DEBUG
        let sourceTree = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Localization/en.lproj/Localizable.strings").path
        if FileManager.default.fileExists(atPath: sourceTree) { return sourceTree }
        #endif
        return nil
    }

    private static var english: [String: String] {
        guard let path = englishPath else { return [:] }
        return englishCache.withLock { cache in
            if let cache, cache.path == path { return cache.table }
            let table = NSDictionary(contentsOfFile: path) as? [String: String] ?? [:]
            cache = (path, table)
            return table
        }
    }

    /// Puts `args` in place of `%@` and `%1$@`, `%2$@`…, and `%%` becomes
    /// `%`. Values only use those (`LocalizationFilesTests` checks), so this
    /// replaces `String(format:)`, which crashes on a value it can't match to
    /// its arguments: a translation can't take the app down. A placeholder
    /// without an argument shows nothing; any other `%` stays as written.
    static func format(_ value: String, _ args: [CVarArg]) -> String {
        guard !args.isEmpty else { return value }
        let texts = args.map(text)
        var result = ""
        var nextArgument = 0
        var index = value.startIndex

        func argument(_ position: Int) -> String {
            texts.indices.contains(position) ? texts[position] : ""
        }

        while index < value.endIndex {
            let character = value[index]
            let afterPercent = value.index(after: index)
            guard character == "%", afterPercent < value.endIndex else {
                result.append(character)
                index = afterPercent
                continue
            }
            if value[afterPercent] == "%" {
                result.append("%")
                index = value.index(after: afterPercent)
                continue
            }
            if value[afterPercent] == "@" {
                result += argument(nextArgument)
                nextArgument += 1
                index = value.index(after: afterPercent)
                continue
            }
            var digitsEnd = afterPercent
            while digitsEnd < value.endIndex, value[digitsEnd].isASCII, value[digitsEnd].isNumber {
                digitsEnd = value.index(after: digitsEnd)
            }
            if digitsEnd > afterPercent,
               value[afterPercent...].hasPrefix(value[afterPercent..<digitsEnd] + "$@"),
               let position = Int(value[afterPercent..<digitsEnd]), position >= 1 {
                result += argument(position - 1)
                index = value.index(digitsEnd, offsetBy: 2)
                continue
            }
            result.append(character)
            index = afterPercent
        }
        return result
    }

    /// Numbers formatted for the language ("5 000"); anything else as text.
    private static func text(_ argument: CVarArg) -> String {
        switch argument {
        case let text as String: return text
        case let number as Int: return number.formatted()
        case let number as Int64: return number.formatted()
        case let number as Int32: return number.formatted()
        case let number as UInt: return number.formatted()
        case let number as UInt64: return number.formatted()
        case let number as Double: return number.formatted()
        case let number as Float: return number.formatted()
        default: return String(describing: argument)
        }
    }
}
