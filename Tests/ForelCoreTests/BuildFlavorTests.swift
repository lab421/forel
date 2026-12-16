import Testing
@testable import ForelCore

/// The App Store updates the App Store build: it never checks GitHub for
/// updates, while the builds downloaded from GitHub do.
@Suite struct BuildFlavorTests {
    @Test func onlyTheAppStoreBuildLeavesUpdatesToTheStore() {
        #expect(!BuildFlavor.appStore.capabilities.supportsSelfUpdates)
        #expect(BuildFlavor.adHoc.capabilities.supportsSelfUpdates)
        #expect(BuildFlavor.development.capabilities.supportsSelfUpdates)
        #expect(BuildFlavor.allCases.filter { !$0.capabilities.supportsSelfUpdates } == [.appStore])
    }
}
