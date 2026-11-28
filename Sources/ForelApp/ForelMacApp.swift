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

import SwiftUI
import ForelCore

@main
struct ForelMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var model: AppModel
    @StateObject private var updater: UpdaterManager

    init() {
        let model = try! AppModel()
        _model = StateObject(wrappedValue: model)
        let updater = UpdaterManager(db: model.db)
        _updater = StateObject(wrappedValue: updater)
        AppDelegate.launchContext = (model, updater)
    }

    var body: some Scene {
        WindowGroup(L10n.string("forel")) {
            ContentView()
                .environmentObject(model)
                .environmentObject(updater)
                .environmentObject(appDelegate.license)
                .environmentObject(appDelegate.settingsNavigation)
                .frame(minWidth: 960, minHeight: 520)
                .background(WindowAccessor { appDelegate.mainWindowDidAttach($0) })
                .onAppear {
                    appDelegate.configure(model: model, updater: updater)
                }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 620)
        .commands {
            // View > Show/Hide Sidebar (⌃⌘S), like every sidebar app.
            SidebarCommands()
            CommandGroup(after: .help) {
                Button(L10n.string("onboarding_menu_welcome")) {
                    appDelegate.openMainWindow()
                    model.showsOnboarding = true
                }
            }
            CommandGroup(replacing: .appInfo) {
                Button(L10n.string("menu_about_forel")) {
                    var options: [NSApplication.AboutPanelOptionKey: Any] = [
                        .applicationName: AppInfo.name,
                        .applicationVersion: AppInfo.version,
                        .version: L10n.string("menu_build", AppInfo.build),
                        .credits: Self.aboutCredits,
                    ]

                    if let icon = Bundle.module.url(forResource: "AppIcon", withExtension: "png")
                        .flatMap({ NSImage(contentsOf: $0) }) {
                        options[.applicationIcon] = icon
                    }

                    NSApplication.shared.orderFrontStandardAboutPanel(options: options)
                }
            }
        }

        // A real `Settings` scene (not an in-app route) so Settings behaves
        // like every other macOS app: its own window, a "Settings…" item
        // under the Forel menu, and the standard ⌘, shortcut, all wired up
        // automatically by SwiftUI.
        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(updater)
                .environmentObject(appDelegate.license)
                .environmentObject(appDelegate.settingsNavigation)
        }
        .windowResizability(.contentSize)
    }

    private static var aboutCredits: NSAttributedString {
        let credits = NSMutableAttributedString(
            string: "\n" + L10n.string("github_repository"),
            attributes: [.link: AppInfo.repositoryURL]
        )

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        credits.addAttribute(
            .paragraphStyle,
            value: paragraphStyle,
            range: NSRange(location: 0, length: credits.length)
        )
        return credits
    }
}
