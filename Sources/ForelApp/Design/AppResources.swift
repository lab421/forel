import Foundation

/// ForelApp's SwiftPM resource bundle, found where the packaged app keeps it.
///
/// `build.sh` copies `Forel_ForelApp.bundle` into `Contents/Resources`, but the
/// `Bundle.module` that SwiftPM generates (as of Xcode 26.6) only looks in the
/// app's root folder and then in the build folder it was compiled in, and
/// stops the app with `fatalError` when neither has it. A packaged app then
/// reads its icon from the build folder, and on a Mac without that folder it
/// stops at launch. Same approach as Lab421Licensing's `resourceBundle`.
enum AppResources {
    static let bundle: Bundle = {
        let name = "Forel_ForelApp.bundle"
        let folders = [
            Bundle.main.resourceURL,
            Bundle.main.bundleURL,
            Bundle.main.executableURL?.deletingLastPathComponent(),
        ]
        for case let folder? in folders {
            let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path), let bundle = Bundle(url: url) {
                return bundle
            }
        }
        return Bundle.module
    }()
}
