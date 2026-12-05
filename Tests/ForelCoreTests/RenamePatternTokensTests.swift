import Testing
@testable import ForelCore

/// The rename editor's token buttons insert a token, or remove it when the
/// pattern already has it.
@Suite struct RenamePatternTokensTests {
    @Test func everyTokenARenamePatternAcceptsHasAButton() {
        let placeholders = RenamePatternTokens.groups.flatMap(\.tokens).map(\.placeholder)
        #expect(placeholders.sorted() == [
            "{current_date}", "{date_created}", "{date_modified}", "{day}", "{extension}", "{hour}",
            "{kind}", "{minute}", "{month}", "{name}", "{quarter}", "{size}", "{year}",
        ])
        #expect(RenamePatternTokens.groups.allSatisfy { !$0.title.isEmpty && $0.tokens.allSatisfy { !$0.label.isEmpty } })
    }

    @Test(arguments: [
        ("", "{year}", "{year}"),
        ("{name}", "{year}", "{name}-{year}"),
        ("Invoice ", "{year}", "Invoice-{year}"),
        ("{year}-", "{month}", "{year}-{month}"),
        ("{name}", "{extension}", "{name}.{extension}"),
    ])
    func insertingAddsASeparator(pattern: String, token: String, expected: String) {
        #expect(RenamePatternTokens.toggling(token, in: pattern) == expected)
    }

    @Test(arguments: [
        ("{year}", "{year}", ""),
        ("{year}-{month}-{day}", "{month}", "{year}-{day}"),
        ("{year}-{month}-{day}", "{year}", "{month}-{day}"),
        ("{year}-{month}-{day}", "{day}", "{year}-{month}"),
        ("Invoice {year} {name}", "{year}", "Invoice {name}"),
        ("{name}.{extension}", "{extension}", "{name}"),
        ("{name}_{size}_{name}", "{name}", "{size}"),
    ])
    func aSecondClickRemovesTheTokenAndItsSeparator(pattern: String, token: String, expected: String) {
        #expect(RenamePatternTokens.toggling(token, in: pattern) == expected)
    }

    @Test func insertThenRemoveRestoresThePattern() {
        let pattern = "Invoice-{name}"
        let inserted = RenamePatternTokens.toggling("{year}", in: pattern)
        #expect(inserted == "Invoice-{name}-{year}")
        #expect(RenamePatternTokens.toggling("{year}", in: inserted) == pattern)
    }
}
