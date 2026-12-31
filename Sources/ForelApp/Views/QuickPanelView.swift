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

import AppKit
import SwiftUI
import ForelCore
import Lab421Licensing

/// The menu-bar quick panel: header with status badge, a "Watching" master
/// switch, watched-folder toggles, and an activity summary. Deep editing
/// (rules, conditions, actions) stays in the main window; this is the
/// glanceable surface.
struct QuickPanelView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: UpdaterManager
    @EnvironmentObject var license: ForelLicenseManager
    @Environment(\.openSettings) private var openSettings
    let onOpenMainWindow: () -> Void
    let onQuit: () -> Void
    var onOpenLicense: (() -> Void)?
    @State private var totalRuleCount = 0

    var body: some View {
        ZStack {
            // `.popover` (unlike `.hudWindow`) follows the system/app
            // appearance instead of always rendering dark, so the panel
            // stays legible in Light mode.
            VisualEffectBlur(material: .popover, blendingMode: .behindWindow)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(ForelTheme.background.opacity(0.55))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(ForelTheme.surfaceBorder, lineWidth: 1)

            VStack(alignment: .leading, spacing: 14) {
                header

                if updater.updateAvailable {
                    UpdateAvailableBanner(
                        version: updater.latestVersion,
                        isInstalling: updater.isInstalling,
                        action: updater.installUpdate
                    )
                }

                GlassCard {
                    ToggleRow(
                        title: L10n.string("watching"),
                        subtitle: model.paused ? L10n.string("paused_new_files_ignored") : L10n.string("watching_folders_rules_run"),
                        isOn: watchingBinding
                    )
                }

                if !model.folders.isEmpty {
                    SectionLabel(title: L10n.string("watched_folders"))
                    GlassCard {
                        VStack(spacing: 0) {
                            ForEach(model.folders, id: \.id) { folder in
                                QuickFolderRow(
                                    folder: folder,
                                    isOn: folderBinding(folder),
                                    isBlocked: !FreePlan.allows(folderID: folder.id, folders: model.folders, isPro: model.isPro)
                                )
                                if folder.id != model.folders.last?.id {
                                    Divider().overlay(ForelTheme.divider).padding(.leading, 50)
                                }
                            }
                        }
                    }
                }

                SectionLabel(title: L10n.string("quick_panel_overview"))
                GlassCard {
                    HStack(spacing: 0) {
                        QuickCount(value: model.folders.count, label: L10n.string("quick_panel_folders"))
                        Divider().overlay(ForelTheme.divider).frame(height: 28)
                        QuickCount(value: totalRuleCount, label: L10n.string("rules"))
                        Divider().overlay(ForelTheme.divider).frame(height: 28)
                        QuickCount(value: model.historyTotalCount, label: L10n.string("quick_panel_history"))
                    }
                    .padding(.vertical, 10)
                }

                SectionLabel(title: L10n.string("quick_panel_recent_activity"))
                QuickActivityFeed(db: model.db)

                Divider().overlay(ForelTheme.divider)

                HStack(spacing: 8) {
                    QuickPanelFooterButton(title: L10n.string("quick_panel_open_forel"), systemImage: "arrow.up.forward.app", action: onOpenMainWindow)
                    QuickPanelFooterButton(title: L10n.string("quit"), systemImage: "power", action: onQuit)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .padding(.top, 14)
            .frame(width: 320)
        }
        .padding(1)
        .onAppear {
            model.reloadFolders()
            model.reloadHistory()
            reloadTotalRuleCount()
        }
        .onReceive(model.$rules) { _ in reloadTotalRuleCount() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            BrandMark(size: 38)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(L10n.string("forel"))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(ForelTheme.primaryText)
                    Button(action: showLicenseSettings) {
                      Text(license.hasAccess ? L10n.string("pro") : L10n.string("quick_panel_free"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(license.hasAccess ? ForelTheme.pro : ForelTheme.primaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(license.hasAccess ? ForelTheme.pro.opacity(0.16) : ForelTheme.surface))
                        .overlay(Capsule().strokeBorder(license.hasAccess ? ForelTheme.pro.opacity(0.35) : ForelTheme.surfaceBorder, lineWidth: 1))
                        .accessibilityLabel(license.hasAccess ? L10n.string("forel_pro") : L10n.string("forel_free"))
                    }
                    .buttonStyle(.plain)
                    .help(license.hasAccess ? L10n.string("quick_panel_manage_your_pro_license") : L10n.string("quick_panel_discover_forel_pro"))
                }
                HStack(spacing: 8) {
                    StatusBadge(active: !model.paused)
                    ProcessingLabel()
                }
                if !license.hasAccess {
                    MonthlyFileUsageView(onUpgrade: showLicenseSettings)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func reloadTotalRuleCount() {
        totalRuleCount = model.db.withLock { db in (try? db.countRules()) ?? 0 }
    }

    private func showLicenseSettings() {
        onOpenLicense?()
        openSettings()
    }

    private var watchingBinding: Binding<Bool> {
        Binding(get: { !model.paused }, set: { enabled in
            if enabled == model.paused {
                model.togglePaused()
            }
        })
    }

    private func folderBinding(_ folder: WatchedFolder) -> Binding<Bool> {
        Binding(
            get: {
                model.folders.first { $0.id == folder.id }?.enabled ?? folder.enabled
            },
            set: { model.toggleFolder(folder, enabled: $0) }
        )
    }
}

/// "Processing 12 files…" during a Run Now or while the watcher works. Beside
/// the badge, so the panel keeps its height when it comes and goes.
private struct ProcessingLabel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let text = text
            // Always there, even unseen: a timeline with nothing in it might
            // not keep going.
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text(text ?? "")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(ForelTheme.secondaryText)
                    .lineLimit(1)
            }
            .opacity(text == nil ? 0 : 1)
            .accessibilityHidden(text == nil)
        }
    }

    /// Run Now first: it's what the user just started.
    private var text: String? {
        if let run = model.activeRun?.run, isWorthShowing(since: run.startedAt) {
            if run.isStopping { return L10n.string("rule_list_stopping") }
            let progress = run.progress
            return processing(progress.total.map { max($0 - progress.completed, 0) })
        }
        if let progress = model.watchingProgress, isWorthShowing(since: progress.since) {
            return processing(progress.remaining)
        }
        return nil
    }

    /// Most files take an instant: shown for those, it would flicker.
    private func isWorthShowing(since start: Date) -> Bool {
        Date().timeIntervalSince(start) > 1
    }

    private func processing(_ remaining: Int?) -> String {
        guard let remaining, remaining > 0 else { return L10n.string("quick_panel_processing") }
        return L10n.plural("quick_panel_processing_files", remaining)
    }
}

/// A big number over a small label, used for the quick panel's overview row.
private struct QuickCount: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: "\(value)")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(ForelTheme.primaryText)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(ForelTheme.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }
}
