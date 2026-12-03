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

/// The welcome sheet: what Forel does, a few ready-made recipes to pick, and
/// what they would tidy right now in the user's own folders.
struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Step: Int, CaseIterable {
        case welcome, recipes, preview
    }

    @State private var step: Step = .welcome
    @State private var movingForward = true
    @State private var selections = Self.initialSelections()
    @State private var included: Set<OnboardingRecipe> = Set(OnboardingRecipe.allCases)
    /// The recipes are on: going back or skipping no longer makes sense.
    @State private var isFinished = false

    private var chosen: [AppModel.RecipeSelection] {
        selections.filter { included.contains($0.recipe) }
    }

    var body: some View {
        VStack(spacing: 0) {
            StepDots(count: Step.allCases.count, current: step.rawValue)
                .padding(.top, 20)

            ZStack {
                switch step {
                case .welcome:
                    OnboardingWelcomeStep()
                        .transition(stepTransition)
                case .recipes:
                    OnboardingRecipesStep(selections: $selections, included: $included)
                        .transition(stepTransition)
                case .preview:
                    OnboardingPreviewStep(selections: chosen, isFinished: $isFinished, onFinish: finish)
                        .transition(stepTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footer
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
        }
        .frame(width: 820, height: 660)
        .foregroundStyle(ForelTheme.primaryText)
        // The same background as the main window's content.
        .background(WindowBackdrop(opacity: 0.55))
        .tint(ForelTheme.accent)
    }

    /// Every recipe with its default folders. Screenshots are watched where
    /// the Mac saves them (Screenshot app > Options > Save to).
    private static func initialSelections() -> [AppModel.RecipeSelection] {
        let screenshotLocation = OnboardingRecipe.systemScreenshotLocation()
        return OnboardingRecipe.allCases.map { recipe in
            AppModel.RecipeSelection(
                recipe: recipe,
                source: recipe.sourceFolder(screenshotLocation: screenshotLocation),
                destination: recipe.defaultDestination(screenshotLocation: screenshotLocation)
            )
        }
    }

    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let edge: Edge = movingForward ? .trailing : .leading
        return .asymmetric(
            insertion: .move(edge: edge).combined(with: .opacity),
            removal: .move(edge: edge == .trailing ? .leading : .trailing).combined(with: .opacity)
        )
    }

    @ViewBuilder
    private var footer: some View {
        HStack {
            if isFinished {
                EmptyView()
            } else if step == .welcome {
                Button(L10n.string("onboarding_skip"), action: finish)
                    .buttonStyle(.link)
                    .keyboardShortcut(.cancelAction)
            } else {
                Button(L10n.string("onboarding_back")) { go(to: Step(rawValue: step.rawValue - 1) ?? .welcome) }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
            Spacer()
            switch step {
            case .welcome:
                Button(L10n.string("onboarding_get_started")) { go(to: .recipes) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            case .recipes:
                Button(L10n.string("onboarding_continue")) { go(to: .preview) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
                    .opacity(chosen.isEmpty ? 0.45 : 1)
            case .preview:
                // The preview step has its own buttons, depending on what it found.
                if !isFinished {
                    Button(L10n.string("onboarding_skip"), action: finish)
                        .buttonStyle(.link)
                }
            }
        }
    }

    private func go(to next: Step) {
        movingForward = next.rawValue > step.rawValue
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.85)) {
            step = next
        }
    }

    private func finish() {
        model.showsOnboarding = false
    }
}

/// Progress through the steps: the current one stretches into a capsule.
private struct StepDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? ForelTheme.accent : ForelTheme.secondaryText.opacity(0.3))
                    .frame(width: index == current ? 22 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: current)
        .accessibilityElement()
        .accessibilityLabel(L10n.string("onboarding_step", current + 1, count))
    }
}

// MARK: - Step 1

private struct OnboardingWelcomeStep: View {
    var body: some View {
        VStack(spacing: 14) {
            SortingHeroAnimation()
                .frame(width: 640, height: 320)
            Text(L10n.string("onboarding_welcome_title"))
                .font(.system(size: 26, weight: .bold))
                .multilineTextAlignment(.center)
            Text(L10n.string("onboarding_welcome_message"))
                .font(.system(size: 14))
                .foregroundStyle(ForelTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 32)
    }
}

// MARK: - Step 2

private struct OnboardingRecipesStep: View {
    @Binding var selections: [AppModel.RecipeSelection]
    @Binding var included: Set<OnboardingRecipe>

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.string("onboarding_recipes_title"))
                    .font(.system(size: 22, weight: .bold))
                Text(L10n.string("onboarding_recipes_message"))
                    .font(.system(size: 13))
                    .foregroundStyle(ForelTheme.secondaryText)
            }
            VStack(spacing: 10) {
                ForEach($selections, id: \.recipe) { $selection in
                    RecipeCard(selection: $selection, isIncluded: binding(for: selection.recipe))
                }
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func binding(for recipe: OnboardingRecipe) -> Binding<Bool> {
        Binding(
            get: { included.contains(recipe) },
            set: { isOn in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                    if isOn { included.insert(recipe) } else { included.remove(recipe) }
                }
            }
        )
    }
}

private struct RecipeCard: View {
    @Binding var selection: AppModel.RecipeSelection
    @Binding var isIncluded: Bool
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            RecipeThumbnail(recipe: selection.recipe, isActive: isIncluded)
            VStack(alignment: .leading, spacing: 4) {
                Text(selection.recipe.title)
                    .font(.system(size: 14, weight: .semibold))
                Text(selection.recipe.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(ForelTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if selection.recipe == .invoices, !model.isPro {
                    Label(L10n.string("onboarding_invoices_ocr_pro"), systemImage: "text.viewfinder")
                        .font(.system(size: 11))
                        .foregroundStyle(ForelTheme.pro)
                }
                HStack(spacing: 6) {
                    Text(L10n.string("onboarding_from_to", folderName(selection.source), destinationText))
                        .font(.system(size: 11))
                        .foregroundStyle(ForelTheme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(selection.destination)
                    Button(L10n.string("onboarding_change_destination"), action: chooseDestination)
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                        .help(L10n.string("onboarding_change_destination_help"))
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 8)
            Toggle(isOn: $isIncluded) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel(L10n.string("onboarding_include_recipe", selection.recipe.title))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(ForelTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isIncluded ? selection.recipe.style.color.opacity(0.55) : ForelTheme.surfaceBorder, lineWidth: isIncluded ? 1.5 : 1)
        )
        .opacity(isIncluded ? 1 : 0.6)
        .scaleEffect(isIncluded ? 1 : 0.985)
        .contentShape(Rectangle())
        .onTapGesture { isIncluded.toggle() }
    }

    private var destinationText: String {
        let base = (selection.recipe.baseFolder(of: selection.destination) as NSString).abbreviatingWithTildeInPath
        switch selection.recipe {
        case .invoices: return L10n.string("onboarding_destination_by_year", base)
        case .screenshots: return L10n.string("onboarding_destination_by_month", base)
        case .downloadsByKind: return L10n.string("onboarding_destination_by_kind", base)
        case .archivesAndInstallers: return FileManager.default.displayName(atPath: selection.destination)
        }
    }

    private func folderName(_ path: String) -> String {
        onboardingFolderLabel(path)
    }

    private func chooseDestination() {
        let current = selection.recipe.baseFolder(of: selection.destination)
        guard let chosen = FolderPicker.choose(startingAt: FileManager.default.fileExists(atPath: current) ? current : nil) else { return }
        selection.destination = selection.recipe.destination(in: chosen)
        isIncluded = true
    }
}

extension OnboardingRecipe {
    var title: String {
        switch self {
        case .invoices: L10n.string("onboarding_recipe_invoices_title")
        case .screenshots: L10n.string("onboarding_recipe_screenshots_title")
        case .downloadsByKind: L10n.string("onboarding_recipe_downloads_title")
        case .archivesAndInstallers: L10n.string("onboarding_recipe_installers_title")
        }
    }

    var summary: String {
        switch self {
        case .invoices: L10n.string("onboarding_recipe_invoices_message")
        case .screenshots: L10n.string("onboarding_recipe_screenshots_message")
        case .downloadsByKind: L10n.string("onboarding_recipe_downloads_message")
        case .archivesAndInstallers: L10n.string("onboarding_recipe_installers_message")
        }
    }

    func countText(_ count: Int) -> String {
        switch self {
        case .invoices: L10n.plural("onboarding_count_invoices", count)
        case .screenshots: L10n.plural("onboarding_count_screenshots", count)
        case .downloadsByKind: L10n.plural("onboarding_count_downloads", count)
        case .archivesAndInstallers: L10n.plural("onboarding_count_installers", count)
        }
    }
}

// MARK: - Step 3

/// What the recipes would have tidied in the user's folders today, then
/// turning them on for the files that arrive from now on. Nothing already
/// there is moved: that would use up Forel Free's monthly allowance at once.
private struct OnboardingPreviewStep: View {
    let selections: [AppModel.RecipeSelection]
    @Binding var isFinished: Bool
    let onFinish: () -> Void

    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Phase: Equatable {
        case scanning
        case ready(OnboardingPreviewResult)
        case done
    }

    @State private var phase: Phase = .scanning
    @State private var shownTotal = 0
    @State private var scanTask: Task<OnboardingPreviewResult, Never>?
    /// The folder named under the scanning animation.
    @State private var scanningFolder: String?
    @State private var installError: String?

    var body: some View {
        VStack(spacing: 14) {
            switch phase {
            case .scanning:
                scanning
            case .ready(let result):
                ready(result)
            case .done:
                done
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.8), value: phase)
        .task { await scan() }
        .onDisappear { scanTask?.cancel() }
    }

    // MARK: Scanning

    private var scanning: some View {
        VStack(spacing: 14) {
            ScanningPulse()
            Text(L10n.string("onboarding_scanning"))
                .font(.system(size: 16, weight: .semibold))
            if let scanningFolder {
                Label {
                    Text(verbatim: onboardingFolderLabel(scanningFolder))
                } icon: {
                    Image(systemName: "folder")
                }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ForelTheme.accent)
                    .id(scanningFolder)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
            Text(L10n.string("onboarding_preview_access"))
                .font(.system(size: 12))
                .foregroundStyle(ForelTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .transition(.opacity)
    }

    /// Even when the folders are read in a blink, the step stays a few
    /// seconds, naming each folder in turn, so the user sees Forel at work.
    private static let minimumScanDuration: Duration = .seconds(3)
    private static let folderNameInterval: Duration = .milliseconds(1100)

    private func scan() async {
        phase = .scanning
        shownTotal = 0
        let groups = AppModel.recipeRulesByFolder(selections)
        let folders = groups.map(\.folder)
        let isPro = model.isPro
        let clock = ContinuousClock()
        let start = clock.now
        let task = Task.detached(priority: .userInitiated) {
            OnboardingPreview.scan(rulesByFolder: groups, isPro: isPro, keepPerRecipe: 2, isCancelled: { Task.isCancelled })
        }
        scanTask = task
        let ticker = Task { @MainActor in
            var index = 0
            while !Task.isCancelled, !folders.isEmpty {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                    scanningFolder = folders[index % folders.count]
                }
                index += 1
                try? await Task.sleep(for: Self.folderNameInterval)
            }
        }
        let result = await task.value
        let elapsed = clock.now - start
        if elapsed < Self.minimumScanDuration {
            try? await Task.sleep(for: Self.minimumScanDuration - elapsed)
        }
        ticker.cancel()
        guard !task.isCancelled, !Task.isCancelled else { return }
        scanningFolder = nil
        phase = .ready(result)
        // Let the number roll up once it's on screen.
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 250))
        withAnimation(reduceMotion ? nil : .spring(response: 1.1, dampingFraction: 0.9)) {
            shownTotal = result.total
        }
    }

    // MARK: Ready

    @ViewBuilder
    private func ready(_ result: OnboardingPreviewResult) -> some View {
        let fitsPlan = model.recipeFoldersFitPlan(selections)
        VStack(spacing: 6) {
            Text(shownTotal, format: .number)
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .foregroundStyle(ForelTheme.accent.gradient)
                .contentTransition(.numericText(value: Double(shownTotal)))
            Text(result.total == 0 ? L10n.string("onboarding_nothing_to_tidy") : L10n.plural("onboarding_files_ready", result.total))
                .font(.system(size: 16, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(L10n.string("onboarding_files_ready_message"))
                .font(.system(size: 12))
                .foregroundStyle(ForelTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, result.total > 0 ? 0 : 40)

        if result.total > 0 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { chips(result) }
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    let pairs = stride(from: 0, to: selections.count, by: 2).map { Array(selections[$0..<min($0 + 2, selections.count)]) }
                    ForEach(pairs.indices, id: \.self) { row in
                        GridRow {
                            ForEach(pairs[row], id: \.recipe) { chip($0, result: result) }
                        }
                    }
                }
            }

            FoundFilesPreview(result: result, recipes: selections.map(\.recipe))
        }

        Spacer(minLength: 0)

        VStack(spacing: 6) {
            if !result.isComplete {
                note(L10n.string("onboarding_scan_incomplete", result.checked), symbol: "ellipsis.circle")
            }
            ForEach(result.unreadableFolders, id: \.self) { folder in
                note(L10n.string("onboarding_folder_unreadable", onboardingFolderLabel(folder)), symbol: "lock")
            }
            if !fitsPlan {
                note(L10n.string("onboarding_free_folder_limit"), symbol: "folder.badge.questionmark")
            }
            if let installError {
                note(installError, symbol: "exclamationmark.triangle", color: ForelTheme.danger)
            }
        }
        .frame(maxWidth: 560)

        HStack(spacing: 10) {
            if !result.unreadableFolders.isEmpty {
                Button(L10n.string("onboarding_open_privacy_settings")) {
                    SystemSettings.openPrivacyPane(.filesAndFolders)
                }
                .buttonStyle(SecondaryButtonStyle())
                Button(L10n.string("onboarding_try_again")) { Task { await scan() } }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if fitsPlan {
                Button(L10n.string("onboarding_turn_on")) { turnOn() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(L10n.string("discover_pro")) { finish(showing: .folders) }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    @ViewBuilder
    private func chips(_ result: OnboardingPreviewResult) -> some View {
        ForEach(selections, id: \.recipe) { chip($0, result: result) }
    }

    /// A recipe and how many files it would have taken.
    private func chip(_ selection: AppModel.RecipeSelection, result: OnboardingPreviewResult) -> some View {
        HStack(spacing: 6) {
            Image(systemName: selection.recipe.style.symbol)
                .foregroundStyle(selection.recipe.style.color)
            Text(selection.recipe.countText(result.counts[selection.recipe] ?? 0))
                .lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(selection.recipe.style.color.opacity(0.12)))
        .fixedSize()
    }

    /// Closes the sheet, then offers Pro once it's gone: a sheet can't be
    /// presented while this one is still being dismissed.
    private func finish(showing upgrade: ProUpgradeContext?) {
        onFinish()
        guard let upgrade else { return }
        let model = model
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            model.proUpgrade = upgrade
        }
    }

    private func note(_ text: String, symbol: String, color: Color = ForelTheme.secondaryText) -> some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.system(size: 12))
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func turnOn() {
        installError = nil
        do {
            try model.installRecipes(selections)
        } catch {
            installError = L10n.string("onboarding_could_not_turn_on", error.localizedDescription)
            return
        }
        isFinished = true
        phase = .done
    }

    // MARK: Done

    private var done: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            SuccessMark()
            Text(L10n.string("onboarding_done_watching"))
                .font(.system(size: 22, weight: .bold))
                .multilineTextAlignment(.center)
            Text(L10n.string("onboarding_done_message"))
                .font(.system(size: 13))
                .foregroundStyle(ForelTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.string("onboarding_done")) { finish(showing: nil) }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .transition(.scale(scale: 0.92).combined(with: .opacity))
    }
}

/// A short preview of the files found: a few per recipe, each with the folder
/// it would go to. Rows drift in one after the other.
private struct FoundFilesPreview: View {
    let result: OnboardingPreviewResult
    let recipes: [OnboardingRecipe]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        let shown = recipes.filter { (result.counts[$0] ?? 0) > 0 }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element) { section, recipe in
                if section > 0 { Divider().padding(.horizontal, 14) }
                let files = result.matches.filter { $0.recipe == recipe }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(files.enumerated()), id: \.element.id) { index, match in
                        FoundFileRow(match: match)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 6)
                            .animation(
                                reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.85)
                                    .delay(Double(section * 2 + index) * 0.05),
                                value: appeared
                            )
                    }
                    let hidden = (result.counts[recipe] ?? 0) - files.count
                    if hidden > 0 {
                        Text(L10n.plural("onboarding_more_files", hidden))
                            .font(.system(size: 11))
                            .foregroundStyle(ForelTheme.secondaryText)
                            .padding(.leading, 42)
                            .padding(.top, 1)
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ForelTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ForelTheme.surfaceBorder))
        .onAppear { appeared = true }
    }
}

private struct FoundFileRow: View {
    let match: OnboardingPreviewResult.Match

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: match.path))
                .resizable()
                .frame(width: 18, height: 18)
            Text(verbatim: match.name)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 16)
            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(match.recipe.style.color)
            Text(verbatim: destinationFolder)
                .font(.system(size: 11))
                .foregroundStyle(ForelTheme.secondaryText)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: 320, alignment: .trailing)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .help(match.path)
        .contextMenu {
            Button(L10n.string("show_in_finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: match.path)])
            }
        }
    }

    private var destinationFolder: String {
        guard let folder = match.destinationFolder else { return "—" }
        return (folder as NSString).abbreviatingWithTildeInPath
    }
}

/// A folder as the user knows it: Downloads and Desktop by their Finder
/// name, in the Mac's language; any other folder by its path.
private func onboardingFolderLabel(_ path: String) -> String {
    let home = NSHomeDirectory() as NSString
    let standard = [home.appendingPathComponent("Downloads"), home.appendingPathComponent("Desktop")]
    let normalized = (path as NSString).standardizingPath
    if standard.contains(normalized) {
        return FileManager.default.displayName(atPath: normalized)
    }
    return (normalized as NSString).abbreviatingWithTildeInPath
}
