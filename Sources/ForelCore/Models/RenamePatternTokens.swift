import Foundation

/// The tokens a rename pattern accepts, grouped as the rule editor shows
/// them, and the text edits its token buttons make.
public enum RenamePatternTokens {
    public struct Token: Sendable, Hashable {
        public let placeholder: String
        public let label: String
    }

    public struct Group: Sendable, Hashable {
        public let title: String
        public let tokens: [Token]
    }

    public static var groups: [Group] { [
        Group(title: L10n.string("rule_editor_token_group_file"), tokens: [
            Token(placeholder: "{name}", label: L10n.string("rule_editor_token_name")),
            Token(placeholder: "{extension}", label: L10n.string("rule_editor_token_extension")),
            Token(placeholder: "{kind}", label: L10n.string("rule_editor_token_kind")),
            Token(placeholder: "{size}", label: L10n.string("rule_editor_token_size")),
        ]),
        Group(title: L10n.string("rule_editor_token_group_dates"), tokens: [
            Token(placeholder: "{date_created}", label: L10n.string("rule_editor_token_date_created")),
            Token(placeholder: "{date_modified}", label: L10n.string("rule_editor_token_date_modified")),
            Token(placeholder: "{current_date}", label: L10n.string("rule_editor_token_current_date")),
        ]),
        Group(title: L10n.string("rule_editor_token_group_creation_date"), tokens: [
            Token(placeholder: "{year}", label: L10n.string("rule_editor_token_year")),
            Token(placeholder: "{month}", label: L10n.string("rule_editor_token_month")),
            Token(placeholder: "{day}", label: L10n.string("rule_editor_token_day")),
            Token(placeholder: "{hour}", label: L10n.string("rule_editor_token_hour")),
            Token(placeholder: "{minute}", label: L10n.string("rule_editor_token_minute")),
            Token(placeholder: "{quarter}", label: L10n.string("rule_editor_token_quarter")),
        ]),
    ] }

    private static let separators: Set<Character> = ["-", "_", " ", "."]

    /// Appends `token` to the pattern after a separator: a dot before
    /// `{extension}`, a hyphen otherwise, none when the pattern is empty or
    /// already ends with one.
    public static func inserting(_ token: String, into pattern: String) -> String {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return token }
        if separators.contains(last) { return trimmed + token }
        return trimmed + (token == "{extension}" ? "." : "-") + token
    }

    /// Removes every occurrence of `token`, each with the separator that
    /// joined it to the rest (the one before it, or else the one after), so
    /// "{year}-{month}-{day}" without `{month}` reads "{year}-{day}".
    public static func removing(_ token: String, from pattern: String) -> String {
        var result = pattern
        while let range = result.range(of: token) {
            var lower = range.lowerBound
            var upper = range.upperBound
            if lower > result.startIndex, separators.contains(result[result.index(before: lower)]) {
                lower = result.index(before: lower)
            } else if upper < result.endIndex, separators.contains(result[upper]) {
                upper = result.index(after: upper)
            }
            result.removeSubrange(lower..<upper)
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " -_"))
    }

    /// What a token button does: insert the token, or remove it when the
    /// pattern already has it.
    public static func toggling(_ token: String, in pattern: String) -> String {
        pattern.contains(token) ? removing(token, from: pattern) : inserting(token, into: pattern)
    }
}
