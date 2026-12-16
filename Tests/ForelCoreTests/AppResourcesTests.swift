import Foundation
import Testing

/// The packaged app keeps its resource bundle in Contents/Resources, where
/// SwiftPM's `Bundle.module` doesn't look: it falls back to the build folder
/// of the Mac that compiled the app and stops the app everywhere else.
/// ForelApp reads its resources through `AppResources.bundle` only.
@Suite struct AppResourcesTests {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func appReadsItsResourcesOnlyThroughAppResources() {
        let root = Self.repoRoot.appendingPathComponent("Sources/ForelApp")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "AppResources.swift" } ?? []
        #expect(!files.isEmpty)
        let offenders = files.compactMap { url -> String? in
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.contains("Bundle.module") else { return nil }
            return url.path.replacingOccurrences(of: Self.repoRoot.path + "/", with: "")
        }
        #expect(offenders.isEmpty, "Use AppResources.bundle instead of Bundle.module in: \(offenders.joined(separator: ", "))")
    }
}
