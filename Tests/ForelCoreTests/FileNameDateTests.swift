import Foundation
import Testing
@testable import ForelCore

/// Dates written into file and folder names ({year}, {month}, {current_date}…)
/// are Gregorian, whatever calendar the Mac uses: on a Mac set to the Buddhist
/// calendar, the Mac's own calendar would write 2569 instead of 2026.
@Suite struct FileNameDateTests {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func gregorianDate(year: Int, month: Int, day: Int, hour: Int, minute: Int) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    @Test func dateTokensWriteGregorianValues() throws {
        let date = try gregorianDate(year: 2026, month: 12, day: 6, hour: 9, minute: 5)
        let resolved = ActionExecutor.substituteDateTokens("{year}/{month}/{day} {hour}:{minute} Q{quarter}", date: date)
        #expect(resolved == "2026/12/06 09:05 Q4")
    }

    @Test func destinationsAndRenamesUseTheGregorianCreationDate() throws {
        let dir = TempDir()
        let path = dir.file("scan.pdf", contents: "x")
        let created = try gregorianDate(year: 2026, month: 3, day: 7, hour: 8, minute: 30)
        try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: path)

        let move = makeAction(.moveToFolder, .object([ActionParam.destination: .string(dir.path + "/Archive/{year}/{month}")]))
        #expect(try ActionExecutor.plan(move, path: path).targetPath == dir.path + "/Archive/2026/03/scan.pdf")

        let rename = makeAction(.rename, .object([ActionParam.pattern: .string("{year}-{month}-{day} {name}")]))
        let renamed = try ActionExecutor.plan(rename, path: path).targetPath.map { ($0 as NSString).lastPathComponent }
        #expect(renamed == "2026-03-07 scan.pdf")
    }

    /// The Mac's calendar can't be switched inside a test, so this keeps the
    /// code that writes names from reading it: no `Calendar.current`, and
    /// every date formatter set to the Gregorian calendar.
    @Test func nameWritingCodeNeverUsesTheMacsCalendar() throws {
        let url = Self.repoRoot.appendingPathComponent("Sources/ForelCore/Engine/ActionExecutor.swift")
        let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        let macCalendar = lines.indices.filter {
            lines[$0].contains("Calendar.current") || lines[$0].contains("Calendar.autoupdatingCurrent")
        }
        #expect(macCalendar.isEmpty, "ActionExecutor.swift reads the Mac's calendar on lines \(macCalendar.map { $0 + 1 })")

        let formatters = lines.indices.filter { lines[$0].contains("DateFormatter()") }
        for index in formatters {
            let following = lines[index..<min(index + 8, lines.count)].joined(separator: "\n")
            #expect(
                following.contains("calendar = Calendar(identifier: .gregorian)"),
                "The date formatter on line \(index + 1) of ActionExecutor.swift doesn't set the Gregorian calendar"
            )
        }
    }
}
