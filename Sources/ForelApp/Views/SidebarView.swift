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
import UniformTypeIdentifiers

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @State private var draggedFolderId: String?
    @State private var insertionIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewHeader(title: L10n.string("forel"), subtitle: L10n.string("sidebar_file_automation")) {
                StatusBadge(active: !model.paused)
            }

            GlassCard {
                ToggleRow(
                    title: model.paused ? L10n.string("sidebar_paused") : L10n.string("watching"),
                    subtitle: model.paused ? L10n.string("sidebar_new_files_are_ignored") : L10n.string("sidebar_rules_run_automatically"),
                    isOn: watchingBinding
                )
            }

            HStack {
                SectionLabel(title: L10n.string("watched_folders"))
                Spacer()
                Button(action: addFolder) {
                    Image(systemName: "plus")
                }
                .buttonStyle(IconButtonStyle())
                .help(L10n.string("sidebar_add_folder_watch"))
            }

            if model.folders.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(model.folders.enumerated()), id: \.element.id) { index, folder in
                            folderDropTarget(index)

                            folderCard(folder)
                                .opacity(draggedFolderId == folder.id ? 0.55 : 1)
                                .onDrag {
                                    draggedFolderId = folder.id
                                    return NSItemProvider(object: folder.id as NSString)
                                }
                                .onDrop(
                                    of: [.plainText],
                                    delegate: FolderInsertionDropDelegate(
                                        insertionIndex: index,
                                        folders: model.folders,
                                        draggedFolderId: $draggedFolderId,
                                        activeInsertionIndex: $insertionIndex,
                                        move: model.reorderFolders
                                    )
                                )
                        }
                        folderDropTarget(model.folders.count)
                    }
                    .animation(.easeInOut(duration: 0.12), value: insertionIndex)
                    .onDrop(
                        of: [.plainText],
                        delegate: FolderInsertionDropDelegate(
                            insertionIndex: model.folders.count,
                            folders: model.folders,
                            draggedFolderId: $draggedFolderId,
                            activeInsertionIndex: $insertionIndex,
                            move: model.reorderFolders
                        )
                    )
                }
                .scrollIndicators(.never)
            }

            Spacer(minLength: 0)

            if !model.isPro { MonthlyFileUsageView() }

            HStack {
                if #available(macOS 14.0, *) {
                    SettingsFooterLink()
                } else {
                    FooterLink(title: L10n.string("settings"), systemImage: "gearshape") {
                        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                    }
                    .help(L10n.string("settings"))
                }
                Spacer()
                FooterLink(title: L10n.string("activity"), systemImage: "clock.arrow.circlepath") {
                    model.leaveRuleEditor { model.showActivity() }
                }
                .help(L10n.string("activity_history"))
            }
        }
        .padding(16)
        .frame(minWidth: 250)
        .background(WindowBackdrop(opacity: 0.4))
        // The content shares this backdrop, so the edge needs its own line,
        // up to the top of the window.
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(ForelTheme.divider)
                .frame(width: 1)
                .ignoresSafeArea()
        }
    }

    private func folderDropTarget(_ index: Int) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.clear)
                .frame(height: 10)

            if insertionIndex == index, draggedFolderId != nil {
                Capsule()
                    .fill(ForelTheme.accent)
                    .frame(height: 2)
                    .shadow(color: ForelTheme.accent.opacity(0.35), radius: 2, y: 1)
            }
        }
        .contentShape(Rectangle())
        .onDrop(
            of: [.plainText],
            delegate: FolderInsertionDropDelegate(
                insertionIndex: index,
                folders: model.folders,
                draggedFolderId: $draggedFolderId,
                activeInsertionIndex: $insertionIndex,
                move: model.reorderFolders
            )
        )
    }

    private func folderCard(_ folder: WatchedFolder) -> some View {
        let isSelected = model.selectedFolderId == folder.id
        let isAllowed = FreePlan.allows(folderID: folder.id, folders: model.folders, isPro: model.isPro)
        let isActive = folder.enabled && isAllowed
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11))
                .foregroundStyle(ForelTheme.secondaryText.opacity(0.6))

            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? ForelTheme.accent.opacity(0.18) : ForelTheme.secondaryText.opacity(0.08))
                if model.activeRun?.folder.id == folder.id {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(L10n.string("rule_list_running"))
                } else {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(isActive ? ForelTheme.accent : ForelTheme.secondaryText)
                }
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text((folder.path as NSString).lastPathComponent)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isAllowed ? ForelTheme.primaryText : ForelTheme.secondaryText)
                    .lineLimit(1)
                Text((folder.path as NSString).deletingLastPathComponent)
                    .font(.system(size: 10))
                    .foregroundStyle(ForelTheme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer(minLength: 4)

            if !isAllowed {
                Label(L10n.string("pro"), systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(ForelTheme.pro)
            }
            ForelSwitch(isOn: isAllowed ? enabledBinding(folder) : .constant(false), compact: true)
                .disabled(!isAllowed)
                .opacity(isAllowed ? 1 : 0.5)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? (isAllowed ? ForelTheme.accent : ForelTheme.secondaryText).opacity(0.14) : ForelTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? (isAllowed ? ForelTheme.accent : ForelTheme.secondaryText).opacity(0.5) : ForelTheme.surfaceBorder)
        )
        .help(isAllowed ? folder.path : L10n.string("reorder_folders_activate_pro"))
        .contentShape(Rectangle())
        .onTapGesture {
            model.leaveRuleEditor {
                model.selectedFolderId = folder.id
                model.detailRoute = .rules
                model.reloadRules()
            }
        }
        .contextMenu {
            Button(L10n.string("show_in_finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder.path)])
            }
            Divider()
            Button(L10n.string("sidebar_change_path_of_folder")) { changeFolder(folder) }
            Button(L10n.string("sidebar_remove"), role: .destructive) {
                // Its rules go with it, including one being edited.
                if model.editingRule?.folderId == folder.id {
                    model.leaveRuleEditor { model.removeFolder(folder) }
                } else {
                    model.removeFolder(folder)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 28))
                .foregroundStyle(ForelTheme.secondaryText)
            Text(L10n.string("sidebar_no_folders_yet"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ForelTheme.primaryText)
            Text(L10n.string("sidebar_add_folder_start_automating"))
                .font(.system(size: 11))
                .foregroundStyle(ForelTheme.secondaryText)
                .multilineTextAlignment(.center)
            Button(L10n.string("sidebar_add_folder"), action: addFolder)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func enabledBinding(_ folder: WatchedFolder) -> Binding<Bool> {
        Binding(get: { folder.enabled }, set: { model.toggleFolder(folder, enabled: $0) })
    }

    private var watchingBinding: Binding<Bool> {
        Binding(get: { !model.paused }, set: { enabled in
            if enabled == model.paused {
                model.togglePaused()
            }
        })
    }

    private func addFolder() {
        guard model.canAddFolder else {
            model.proUpgrade = .folders
            return
        }
        if let path = FolderPicker.choose() {
            // Adding a folder selects it, which leaves the rule editor.
            model.leaveRuleEditor { model.addFolder(path: path) }
        }
    }

    private func changeFolder(_ folder: WatchedFolder) {
        if let path = FolderPicker.choose(startingAt: folder.path) {
            model.updateFolderPath(folder, path: path)
        }
    }
}

@available(macOS 14.0, *)
private struct SettingsFooterLink: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        FooterLink(title: L10n.string("settings"), systemImage: "gearshape") {
            openSettings()
        }
        .help(L10n.string("settings"))
    }
}

private struct FolderInsertionDropDelegate: DropDelegate {
    let insertionIndex: Int
    let folders: [WatchedFolder]
    @Binding var draggedFolderId: String?
    @Binding var activeInsertionIndex: Int?
    let move: ([String]) -> Void

    func dropEntered(info: DropInfo) {
        guard draggedFolderId != nil else { return }
        activeInsertionIndex = insertionIndex
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        activeInsertionIndex = insertionIndex
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggedFolderId = nil
            activeInsertionIndex = nil
        }

        guard
            let draggedFolderId,
            let sourceIndex = folders.firstIndex(where: { $0.id == draggedFolderId })
        else { return false }

        var ids = folders.map(\.id)
        ids.remove(at: sourceIndex)
        let targetIndex = sourceIndex < insertionIndex ? insertionIndex - 1 : insertionIndex
        let boundedTargetIndex = max(0, min(targetIndex, ids.count))
        ids.insert(draggedFolderId, at: boundedTargetIndex)

        guard ids != folders.map(\.id) else { return true }
        move(ids)
        return true
    }
}
