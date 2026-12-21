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

import Foundation
import ForelCore
import Combine
import AppKit
import UserNotifications

private let historyCleanupInterval: TimeInterval = 3600
private let watcherNotificationDelay: Duration = .seconds(5)

/// Central observable state for the SwiftUI app: owns the database, the
/// watcher coordinator, and the in-memory view of folders/rules. Mirrors the
/// surface of the old `useForelStore` Zustand store, but as direct Swift
@MainActor
final class AppModel: ObservableObject {
    /// Which screen the detail pane shows. History is an in-app view reached
    /// from the sidebar; Settings is its own window (see `ForelMacApp`'s
    /// `Settings` scene), matching standard macOS app structure.
    enum DetailRoute { case rules, history }

    struct RunNowMessage: Equatable {
        let text: String
        let hasFailures: Bool
        /// The folder that was run: the result belongs to it, not to
        /// whichever folder is selected later.
        let folderId: String
    }

    @Published var folders: [WatchedFolder] = []
    @Published var selectedFolderId: String?
    @Published var rules: [Rule] = []
    @Published private(set) var ruleRunStats: [RuleRunStats] = []
    @Published var history: [HistoryEntry] = []
    @Published var historyTotalCount: Int = 0
    @Published var historyFolderFilterId: String?
    @Published private(set) var hasMoreHistory = false
    @Published private(set) var isLoadingHistory = false
    @Published var paused: Bool = false
    @Published var alertTitle: String = L10n.string("error")
    @Published var errorMessage: String?
    @Published var detailRoute: DetailRoute = .rules
    /// The rule being edited in the main window, until it is saved or the
    /// edit is cancelled. Kept here so navigating can't drop the edit.
    @Published var editingRule: Rule?
    /// The editor's current version of `editingRule`, unsaved. Not
    /// published: it changes on every keystroke and nothing displays it.
    var editingDraft: Rule?
    /// Where the user asked to go while the rule being edited has unsaved
    /// changes; the main window asks whether to save them first.
    @Published var pendingNavigation: PendingNavigation?

    struct PendingNavigation: Identifiable {
        let id = UUID()
        let perform: () -> Void
    }
    @Published var accentPreset: AccentPreset = .default
    @Published var showDockIcon: Bool = true
    @Published var watcherNotificationsEnabled: Bool = true
    @Published var historyMaxDays: Int = 30
    /// Bumped whenever the accent colour changes, so views can force a full
    /// re-render with `.id(model.accentVersion)` — `ForelTheme.accent` is a
    /// plain static var, not itself observable.
    @Published var accentVersion: Int = 0
    @Published private(set) var isRunningNow = false
    @Published private(set) var runNowMessage: RunNowMessage?
    private var runNowMessageId: UUID?
    @Published private(set) var isPreviewing = false
    @Published var previewResult: PreviewResult?
    @Published var proUpgrade: ProUpgradeContext?
    /// The welcome sheet: shown on first launch, reopened from the Help menu
    /// or an empty rule list.
    @Published var showsOnboarding = false
    @Published private var ruleExpansionPreferences = RuleExpansionPreferences()
    @Published private(set) var licenseAccessIsLimited = true
    var isPro: Bool { !licenseAccessIsLimited }
    var canAddFolder: Bool { FreePlan.canAddFolder(count: folders.count, isPro: isPro) }
    var canAddRule: Bool { selectedFolderId != nil && selectedFolderIsAllowed }
    var monthlyFileUsage: MonthlyFileUsage? {
        monthlyUsage.monthlyFileUsage()
    }
    var selectedFolderIsAllowed: Bool {
        guard let selectedFolderId else { return false }
        return FreePlan.allows(folderID: selectedFolderId, folders: folders, isPro: isPro)
    }
    var planNotice: String? {
        guard !isPro, selectedFolderId != nil else { return nil }
        if !selectedFolderIsAllowed { return L10n.string("app_folder_kept_pro_free") }
        if monthlyFileUsage?.isExhausted == true {
            return FreePlanError.monthlyFileLimit.localizedDescription
        }
        return nil
    }
    private func executionRules(for folder: WatchedFolder) -> [Rule] {
        db.withLock { db in (try? db.executionRules(folderID: folder.id, isPro: isPro)) ?? [] }
    }

    let db: Database
    private let monthlyUsage: MonthlyFileUsageStore
    private let coordinator: WatcherCoordinator
    private var registeredWatchPaths = Set<String>()
    private let historyPageSize = 200
    private let previewMatchLimit = 500
    private let ruleRunStatsWindowDays = 30
    private var historyCleanupTimer: AnyCancellable?
    private var pendingWatcherNotification = PendingWatcherNotification()
    private var watcherNotificationTask: Task<Void, Never>?
    private var volumeNotifier = VolumeUnavailableNotifier()
    private var volumeNotificationTask: Task<Void, Never>?
    private var volumeMountObserver: NSObjectProtocol?
    /// Bumped when automatic runs record history, for views showing recent
    /// activity. A burst of files makes one bump, not one per file.
    @Published private(set) var watcherHistoryRevision = 0
    private var watcherHistoryRevisionTask: Task<Void, Never>?
    /// When Forel was last seen running, read at launch: the files that
    /// arrived since are caught up once the license is known.
    private var pendingCatchUpSince: Date?
    private var lastSeenTimer: Timer?
    private static let lastSeenKey = "last_seen_at"
    /// When each watched folder's relative dates ("not in the last 30
    /// days") were last checked again; see `recheckRelativeDates`.
    private var relativeDateCheckpoints = RelativeDateCheckpoints()
    private static let relativeDatesCheckedKey = "relative_dates_checked_at"
    private let relativeDateRecheckInterval: TimeInterval = 30 * 60
    private var relativeDateTimer: AnyCancellable?
    private var wakeObserver: NSObjectProtocol?

    init() throws {
        let appSupportRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let appSupport = appSupportRoot.appendingPathComponent("com.lab421.forel", isDirectory: true)
        Self.migrateLegacyAppSupportDirectoryIfNeeded(root: appSupportRoot, newDirectory: appSupport)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let dbPath = appSupport.appendingPathComponent("forel.db").path

        let usagePreferences = UserDefaults(suiteName: "com.lab421.forel.usage") ?? .standard
        let monthlyUsage = MonthlyFileUsageStore(preferences: usagePreferences)
        self.monthlyUsage = monthlyUsage
        let db = try Database(path: dbPath)
        self.db = db
        self.coordinator = WatcherCoordinator(db: db, monthlyUsage: monthlyUsage)
        self.coordinator.onActivity = { [weak self] summary in
            Task { @MainActor in
                self?.queueWatcherNotification(summary)
            }
        }
        self.coordinator.onVolumeUnavailable = { [weak self] event in
            Task { @MainActor in
                self?.queueVolumeNotification(event)
            }
        }
        self.coordinator.onHistoryRecorded = { [weak self] in
            Task { @MainActor in
                self?.bumpWatcherHistoryRevision()
            }
        }
        self.coordinator.onMonthlyQuotaReached = { [weak self] in
            Task { @MainActor in self?.bumpWatcherHistoryRevision() }
        }
        self.coordinator.onProcessingError = { [weak self] message in
            Task { @MainActor in self?.showNotice(title: L10n.string("app_could_process_file"), message: message) }
        }
        // Default to paused (watching off) on a fresh install — a brand-new
        // user hasn't set up any rules yet, and starting to watch folders
        // immediately means triggering permission prompts and risking rule-less
        // surprises before they've configured anything. Once they've explicitly
        // set this either way, that choice persists.
        let storedPaused = db.withLock { db in try? db.getSetting("paused") }
        self.paused = storedPaused.map { $0 == "1" } ?? true

        let storedAccent = db.withLock { db in (try? db.getSetting("accent_color")) ?? nil }
        let preset = storedAccent.flatMap(AccentPreset.init(rawValue:)) ?? .default
        self.accentPreset = preset
        ForelTheme.apply(preset)

        let storedShowDockIcon = db.withLock { db in try? db.getSetting("show_dock_icon") }
        self.showDockIcon = storedShowDockIcon.map { $0 == "1" } ?? true

        let storedWatcherNotificationsEnabled = db.withLock { db in try? db.getSetting("watcher_notifications_enabled") }
        self.watcherNotificationsEnabled = storedWatcherNotificationsEnabled.map { $0 == "1" } ?? true

        let storedMaxDays = db.withLock { db in (try? db.getSetting("history_max_days")).flatMap { Int($0) } }
        self.historyMaxDays = min(max(storedMaxDays ?? 30, 1), 30)

        self.ruleExpansionPreferences = db.withLock { db in RuleExpansionPreferences.load(from: db) }

        pendingCatchUpSince = db.withLock { db in (try? db.getSetting(Self.lastSeenKey)).flatMap { Double($0) } }
            .map(Date.init(timeIntervalSince1970:))
        relativeDateCheckpoints = RelativeDateCheckpoints(
            encoded: db.withLock { db in (try? db.getSetting(Self.relativeDatesCheckedKey)) ?? nil }
        )
        coordinator.setProAccess(isPro)
        reloadFolders()
        startHistoryCleanupTimer()
        observeVolumeMounts()
    }

    /// A disk or share coming back runs the rules again on the files that
    /// couldn't be moved or copied to it while it was missing.
    private func observeVolumeMounts() {
        volumeMountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated {
                self?.volumeDidMount(atPath: url.path)
            }
        }
    }

    private func bumpWatcherHistoryRevision() {
        guard watcherHistoryRevisionTask == nil else { return }
        watcherHistoryRevisionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.watcherHistoryRevisionTask = nil
            self?.watcherHistoryRevision += 1
        }
    }

    private func volumeDidMount(atPath mountPoint: String) {
        volumeNotifier.volumeConnected((mountPoint as NSString).lastPathComponent)
        coordinator.volumeDidMount(atPath: mountPoint)
    }

    /// Forel's bundle identifier moved from `com.forel.app` (`.app` isn't a
    /// valid reverse-DNS component on macOS) to `com.lab421.forel`. Existing
    /// users have their database and settings under the old identifier's
    /// Application Support folder; move that folder to the new location so
    /// they don't lose rules or history. No-ops once migrated, and never
    /// overwrites a new-location folder that already exists.
    private static func migrateLegacyAppSupportDirectoryIfNeeded(root: URL, newDirectory: URL) {
        let legacyDirectory = root.appendingPathComponent("com.forel.app", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyDirectory.path), !fm.fileExists(atPath: newDirectory.path) else { return }
        try? fm.moveItem(at: legacyDirectory, to: newDirectory)
    }

    func applyDockIconPreference(keepingWindowsVisible: Bool = false) {
        let visibleWindows = NSApp.windows.filter { window in
            window.isVisible && !(window is NSPanel)
        }
        let keyWindow = NSApp.keyWindow

        NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)

        guard keepingWindowsVisible else { return }

        let windowsToRestore = visibleWindows.isEmpty
            ? NSApp.windows.filter { !($0 is NSPanel) }
            : visibleWindows

        let restoreWindows = {
            for window in windowsToRestore {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
            keyWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        restoreWindows()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            for window in windowsToRestore {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
            keyWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func setShowDockIcon(_ enabled: Bool) {
        showDockIcon = enabled
        db.withLock { db in try? db.setSetting("show_dock_icon", enabled ? "1" : "0") }
        applyDockIconPreference(keepingWindowsVisible: true)
    }

    func setWatcherNotificationsEnabled(_ enabled: Bool) {
        watcherNotificationsEnabled = enabled
        db.withLock { db in try? db.setSetting("watcher_notifications_enabled", enabled ? "1" : "0") }
        guard !enabled else { return }
        watcherNotificationTask?.cancel()
        watcherNotificationTask = nil
        pendingWatcherNotification = PendingWatcherNotification()
        volumeNotificationTask?.cancel()
        volumeNotificationTask = nil
        volumeNotifier.discardPending()
    }

    func setAccentPreset(_ preset: AccentPreset) {
        accentPreset = preset
        ForelTheme.apply(preset)
        accentVersion += 1
        db.withLock { db in try? db.setSetting("accent_color", preset.rawValue) }
    }

    func setHistoryMaxDays(_ days: Int) {
        let clamped = min(max(days, 1), 30)
        guard clamped != historyMaxDays else { return }
        historyMaxDays = clamped
        db.withLock { db in try? db.setSetting("history_max_days", "\(clamped)") }
        runHistoryCleanup()
    }

    private func runHistoryCleanup() {
        let days = historyMaxDays
        Task.detached(priority: .background) { [db] in
            try? db.withLock { db in
                try db.purgeHistory(before: days)
            }
        }
    }

    private func startHistoryCleanupTimer() {
        historyCleanupTimer = Timer.publish(every: historyCleanupInterval, tolerance: 60, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.runHistoryCleanup() }
        runHistoryCleanup()
    }

    private func queueWatcherNotification(_ summary: WatcherActivitySummary) {
        guard watcherNotificationsEnabled else { return }
        pendingWatcherNotification.add(summary)
        guard watcherNotificationTask == nil else { return }
        watcherNotificationTask = Task { [weak self] in
            try? await Task.sleep(for: watcherNotificationDelay)
            await self?.flushWatcherNotification()
        }
    }

    private func flushWatcherNotification() async {
        watcherNotificationTask = nil
        guard watcherNotificationsEnabled else {
            pendingWatcherNotification = PendingWatcherNotification()
            return
        }
        guard let notification = pendingWatcherNotification.makeNotification() else { return }
        pendingWatcherNotification = PendingWatcherNotification()
        await postNotification(title: notification.title, body: notification.body)
    }

    private func queueVolumeNotification(_ event: VolumeUnavailableEvent) {
        guard watcherNotificationsEnabled, volumeNotifier.add(event) else { return }
        guard volumeNotificationTask == nil else { return }
        volumeNotificationTask = Task { [weak self] in
            try? await Task.sleep(for: watcherNotificationDelay)
            await self?.flushVolumeNotification()
        }
    }

    private func flushVolumeNotification() async {
        volumeNotificationTask = nil
        guard watcherNotificationsEnabled, let notification = volumeNotifier.makeNotification() else { return }
        await postNotification(title: notification.title, body: notification.body)
    }

    private func postNotification(title: String, body: String) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        guard (await center.notificationSettings()).authorizationStatus == .authorized else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "forel-watcher-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }

    func reloadFolders() {
        folders = db.withLock { db in (try? db.listFolders()) ?? [] }
        if let selectedFolderId, !folders.contains(where: { $0.id == selectedFolderId }) {
            self.selectedFolderId = folders.first?.id
        }
        if selectedFolderId == nil {
            selectedFolderId = folders.first?.id
        }
        if let historyFolderFilterId, !folders.contains(where: { $0.id == historyFolderFilterId }) {
            self.historyFolderFilterId = nil
            reloadHistory()
        }
        reloadRules()
        refreshWatching()
    }

    func reloadRules() {
        guard let folderId = selectedFolderId else { rules = []; return }
        rules = db.withLock { db in (try? db.listRules(folderId: folderId)) ?? [] }
        reloadRuleRunStats()
    }

    func reloadHistory() {
        loadHistoryPage(reset: true)
        reloadRuleRunStats()
    }

    /// Success/failed run counts per rule over the last `ruleRunStatsWindowDays`
    /// days — kept in sync with `rules` and `history`, since both can change
    /// what these totals should be.
    private func reloadRuleRunStats() {
        let days = ruleRunStatsWindowDays
        ruleRunStats = db.withLock { db in (try? db.ruleRunStats(sinceDays: days)) ?? [] }
    }

    func runStats(for rule: Rule) -> RuleRunStats? {
        ruleRunStats.first { $0.id == rule.id }
    }

    func isRuleExpanded(_ rule: Rule) -> Bool {
        ruleExpansionPreferences.isExpanded(rule)
    }

    func toggleRuleExpanded(_ rule: Rule) {
        db.withLock { db in ruleExpansionPreferences.toggle(rule, in: db) }
    }

    private func clearRuleExpansionState(_ ruleId: String) {
        db.withLock { db in ruleExpansionPreferences.clear(ruleId: ruleId, in: db) }
    }

    private func clearRuleExpansionState(_ ruleIds: Set<String>) {
        db.withLock { db in ruleExpansionPreferences.clear(ruleIds: ruleIds, in: db) }
    }

    var totalSuccessCount30d: Int { ruleRunStats.reduce(0) { $0 + $1.successCount } }
    var totalFailedCount30d: Int { ruleRunStats.reduce(0) { $0 + $1.failedCount } }

    func loadMoreHistoryIfNeeded(currentEntry entry: HistoryEntry? = nil) {
        guard hasMoreHistory, !isLoadingHistory else { return }
        if let entry, history.last?.id != entry.id { return }
        loadHistoryPage(reset: false)
    }

    func setHistoryFolderFilter(_ folderId: String?) {
        guard historyFolderFilterId != folderId else { return }
        historyFolderFilterId = folderId
        reloadHistory()
    }

    private func loadHistoryPage(reset: Bool) {
        guard !isLoadingHistory else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }

        let directoryPath = historyFilterDirectoryPath
        if reset {
            history = []
            historyTotalCount = db.withLock { db in (try? db.countHistory(directoryPath: directoryPath)) ?? 0 }
        }

        let offset = reset ? 0 : history.count
        let limit = historyPageSize
        let page = db.withLock { db in (try? db.listHistory(limit: limit, offset: offset, directoryPath: directoryPath)) ?? [] }
        history = reset ? page : history + page
        hasMoreHistory = history.count < historyTotalCount
    }

    private var historyFilterDirectoryPath: String? {
        guard let historyFolderFilterId else { return nil }
        return folders.first(where: { $0.id == historyFolderFilterId })?.path
    }

    private var isWatchingAllowed: Bool { !paused }

    func setLicenseAccessLimited(_ limited: Bool) {
        licenseAccessIsLimited = limited
        coordinator.setProAccess(!limited)
        refreshWatching()
        reloadRules()
        catchUpAfterDowntime()
    }

    /// Once per launch, when the license is known so Pro rules run too: the
    /// files that arrived in the watched folders while Forel wasn't running
    /// get their rules. Nothing on a first launch (there's no "while"), nor
    /// when watching is paused. Only then does Forel start noting that it
    /// runs, so a crash before this point can't skip those files.
    private func catchUpAfterDowntime() {
        guard lastSeenTimer == nil else { return }
        let since = pendingCatchUpSince
        if let since, isWatchingAllowed, !registeredWatchPaths.isEmpty {
            coordinator.catchUp(watchedFolders: Array(registeredWatchPaths), arrivedAfter: since)
        }
        pendingCatchUpSince = nil
        recordLastSeen()
        lastSeenTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.recordLastSeen() }
        }
        // Files that became due while Forel wasn't running, except those
        // that arrived meanwhile: the catch-up just ran all their rules.
        recheckRelativeDates(arrivedAfter: since)
        startRelativeDateRechecks()
    }

    /// Every half hour, and when the Mac wakes, runs the rules that time
    /// made match: "Date added is not in the last 30 days" starts matching
    /// a file with nothing happening to it, so no event would run it.
    private func startRelativeDateRechecks() {
        relativeDateTimer = Timer.publish(every: relativeDateRecheckInterval, tolerance: 120, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.recheckRelativeDates() }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Give disks and shares a moment to come back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                MainActor.assumeIsolated { self?.recheckRelativeDates() }
            }
        }
    }

    private func recheckRelativeDates(arrivedAfter: Date? = nil) {
        let now = Date()
        let spans = relativeDateCheckpoints.advance(roots: registeredWatchPaths, to: now) {
            FileManager.default.fileExists(atPath: $0)
        }
        saveRelativeDateCheckpoints()
        guard !spans.isEmpty else { return }
        coordinator.recheckRelativeDates(spans: spans, until: now, arrivedAfter: arrivedAfter)
    }

    private func saveRelativeDateCheckpoints() {
        let encoded = relativeDateCheckpoints.encoded
        db.withLock { db in try? db.setSetting(Self.relativeDatesCheckedKey, encoded) }
    }

    /// Notes that Forel is running, paused or not: files that arrive while
    /// it runs are the watcher's, not the next launch's catch-up.
    func recordLastSeen() {
        guard lastSeenTimer != nil || pendingCatchUpSince == nil else { return }
        let now = String(Date().timeIntervalSince1970)
        db.withLock { db in try? db.setSetting(Self.lastSeenKey, now) }
    }

    private func refreshWatching() {
        let paths = Set(folders.filter {
            isWatchingAllowed && $0.enabled && FreePlan.allows(folderID: $0.id, folders: folders, isPro: isPro)
        }.map(\.path))
        for path in registeredWatchPaths.subtracting(paths) { coordinator.remove(path) }
        for path in paths.subtracting(registeredWatchPaths) { coordinator.add(path) }
        registeredWatchPaths = paths
        // A folder that stops being watched (paused, disabled, removed)
        // starts over when it's watched again: what time made due meanwhile
        // stays put, like files that arrive while watching is paused. Not
        // before the first check at launch, while the license isn't known
        // yet and Pro folders may look unwatched.
        if relativeDateTimer != nil, relativeDateCheckpoints.forgetAll(except: paths) {
            saveRelativeDateCheckpoints()
        }
    }

    func addFolder(path: String) {
        let normalizedPath = (path as NSString).standardizingPath
        if let existingFolder = folders.first(where: { ($0.path as NSString).standardizingPath == normalizedPath }) {
            selectedFolderId = existingFolder.id
            detailRoute = .rules
            reloadRules()
            showNotice(
                title: L10n.string("app_folder_already_watched"),
                message: L10n.string("app_already_watched_folders", (existingFolder.path as NSString).lastPathComponent)
            )
            return
        }

        guard canAddFolder else {
            proUpgrade = .folders
            return
        }
        let folder = WatchedFolder(path: normalizedPath)
        do {
            try db.withLock { db in try db.insertFolder(folder, isPro: isPro) }
            reloadFolders()
        } catch {
            showError(error)
        }
    }

    func removeFolder(_ folder: WatchedFolder) {
        let removedRuleIds = db.withLock { db in
            Set(((try? db.listRules(folderId: folder.id)) ?? []).map(\.id))
        }
        coordinator.remove(folder.path)
        db.withLock { db in try? db.deleteFolder(folder.id) }
        clearRuleExpansionState(removedRuleIds)
        reloadFolders()
    }

    func updateFolderPath(_ folder: WatchedFolder, path: String) {
        guard !isRunningNow && !isPreviewing else {
            showNotice(
                title: L10n.string("app_folder_is_busy"),
                message: L10n.string("app_wait_current_run_now")
            )
            return
        }
        guard !coordinator.isProcessing(in: folder.path) else {
            showNotice(
                title: L10n.string("app_folder_is_busy"),
                message: L10n.string("app_forel_still_processing_file")
            )
            return
        }

        let normalizedPath = (path as NSString).standardizingPath
        let oldPath = (folder.path as NSString).standardizingPath
        guard normalizedPath != oldPath else { return }

        if let existingFolder = folders.first(where: { existing in
            existing.id != folder.id && (existing.path as NSString).standardizingPath == normalizedPath
        }) {
            selectedFolderId = existingFolder.id
            detailRoute = .rules
            reloadRules()
            showNotice(
                title: L10n.string("app_folder_already_watched"),
                message: L10n.string("app_already_watched_folders", (existingFolder.path as NSString).lastPathComponent)
            )
            return
        }

        do {
            try db.withLock { db in try db.updateFolderPath(folder.id, path: normalizedPath) }
            reloadFolders()
            reloadRules()
            if historyFolderFilterId == folder.id {
                reloadHistory()
            }
        } catch {
            showError(error)
        }
    }

    func toggleFolder(_ folder: WatchedFolder, enabled: Bool) {
        if enabled, !FreePlan.allows(folderID: folder.id, folders: folders, isPro: isPro) {
            proUpgrade = .folders
            return
        }
        db.withLock { db in try? db.toggleFolder(folder.id, enabled: enabled) }
        reloadFolders()
    }

    func reorderFolders(_ folderIds: [String]) {
        db.withLock { db in try? db.reorderFolders(folderIds) }
        reloadFolders()
    }

    var editorHasUnsavedChanges: Bool {
        guard let editingRule, let editingDraft else { return false }
        return editingDraft != editingRule
    }

    func closeRuleEditor() {
        editingRule = nil
        editingDraft = nil
        pendingNavigation = nil
    }

    /// Runs `navigation` (selecting a folder, showing Activity…), leaving the
    /// rule editor first. Unsaved changes are never dropped silently: the
    /// main window asks whether to save them, and `navigation` only runs
    /// once they are saved or discarded.
    func leaveRuleEditor(then navigation: @escaping () -> Void) {
        guard editingRule != nil else { return navigation() }
        guard editorHasUnsavedChanges else {
            closeRuleEditor()
            return navigation()
        }
        pendingNavigation = PendingNavigation(perform: navigation)
    }

    /// The "Save" choice of that question. Returns `false`, keeping the
    /// editor open, when the draft can't be saved as it is.
    @discardableResult
    func savePendingDraftAndNavigate() -> Bool {
        guard let draft = editingDraft, let navigation = pendingNavigation?.perform else { return false }
        guard RuleEditorDraftCheck.problems(draft).isEmpty, saveRule(draft) else {
            pendingNavigation = nil
            return false
        }
        closeRuleEditor()
        navigation()
        return true
    }

    func discardPendingDraftAndNavigate() {
        guard let navigation = pendingNavigation?.perform else { return }
        closeRuleEditor()
        navigation()
    }

    @discardableResult
    func saveRule(_ rule: Rule) -> Bool {
        if !isPro, rule.enabled, let feature = FreePlan.requiredFeature(for: rule) {
            proUpgrade = .feature(feature)
            return false
        }
        let exists = rules.contains { $0.id == rule.id }
        if !exists, !canAddRule {
            proUpgrade = .folders
            return false
        }
        do {
            try db.withLock { db in
                let existing = try db.listRules(folderId: rule.folderId)
                if existing.contains(where: { $0.id == rule.id }) {
                    try db.updateRule(rule, isPro: isPro)
                } else {
                    try db.insertRule(rule, isPro: isPro)
                }
            }
            reloadRules()
            return true
        } catch { showError(error); return false }
    }

    func copyRules(_ ruleIDs: Set<String>, fromFolderID: String, toFolderID: String) throws {
        _ = try db.withLock { db in
            try db.copyRules(ruleIDs, fromFolderID: fromFolderID, toFolderID: toFolderID, isPro: isPro)
        }
        selectedFolderId = toFolderID
        reloadRules()
    }

    func deleteRule(_ rule: Rule) {
        db.withLock { db in try? db.deleteRule(rule.id) }
        clearRuleExpansionState(rule.id)
        reloadRules()
    }

    func toggleRule(_ rule: Rule, enabled: Bool) {
        if enabled, !isPro {
            guard FreePlan.allows(folderID: rule.folderId, folders: folders, isPro: false) else {
                proUpgrade = .folders
                return
            }
        }
        if enabled, !isPro, let feature = FreePlan.requiredFeature(for: rule) {
            proUpgrade = .feature(feature)
            return
        }
        do { try db.withLock { db in try db.toggleRule(rule.id, enabled: enabled) } }
        catch { showError(error) }
        reloadRules()
    }

    func deleteRules(_ ruleIDs: Set<String>) {
        guard !ruleIDs.isEmpty else { return }
        do { try db.withLock { db in try db.deleteRules(ruleIDs) } }
        catch { showError(error) }
        clearRuleExpansionState(ruleIDs)
        reloadRules()
    }

    /// Enables or disables the selected rules. Without Pro, enabling skips the
    /// rules that need a Pro feature and offers the upgrade instead.
    func toggleRules(_ ruleIDs: Set<String>, enabled: Bool) {
        let selected = rules.filter { ruleIDs.contains($0.id) }
        guard let first = selected.first else { return }
        var ids = Set(selected.map(\.id))
        var blockedFeature: ProFeature?
        if enabled, !isPro {
            guard FreePlan.allows(folderID: first.folderId, folders: folders, isPro: false) else {
                proUpgrade = .folders
                return
            }
            for rule in selected {
                guard let feature = FreePlan.requiredFeature(for: rule) else { continue }
                ids.remove(rule.id)
                if blockedFeature == nil { blockedFeature = feature }
            }
        }
        do { try db.withLock { db in try db.toggleRules(ids, enabled: enabled) } }
        catch { showError(error) }
        reloadRules()
        if let blockedFeature { proUpgrade = .feature(blockedFeature) }
    }

    func reorderRules(_ ruleIds: [String]) {
        guard let folderId = selectedFolderId else { return }
        db.withLock { db in try? db.reorderRules(folderId: folderId, ruleIds: ruleIds) }
        reloadRules()
    }

    /// Runs all enabled rules in the selected folder against every file
    /// currently in it (a manual "Run Now"), bounded by each rule's scope.
    func runNow() {
        guard !isRunningNow else { return }
        guard let folder = folders.first(where: { $0.id == selectedFolderId }) else { return }
        let folderRules = executionRules(for: folder)
        guard !folderRules.isEmpty else {
            showRunNowMessage(RunNowMessage(text: L10n.string("app_run_complete_enabled_rules"), hasFailures: false, folderId: folder.id))
            return
        }
        isRunningNow = true
        let isPro = self.isPro
        let usage = monthlyUsage
        Task {
            defer { isRunningNow = false }
            let result = await Task.detached(priority: .userInitiated) {
                let maxDepth = RuleEngine.maxRuleDepth(folderRules)
                let entries = RuleEngine.walkEntries(root: folder.path, maxDepth: maxDepth)
                let batchId = UUID().uuidString
                var allHistory: [HistoryEntry] = []
                var limitReached = false
                var errorMessage: String?
                for entry in entries {
                    do {
                        let result = try usage.runWithFreePlan(path: entry.path, depth: entry.depth, rules: folderRules,
                                                                 batchId: batchId, root: folder.path, isPro: isPro)
                        allHistory.append(contentsOf: result.history)
                    } catch FreePlanError.monthlyFileLimit {
                        limitReached = true
                        break
                    } catch {
                        errorMessage = error.localizedDescription
                        break
                    }
                }
                if !limitReached, errorMessage == nil {
                    allHistory += RuleEngine.runSyncRemovals(rules: folderRules, root: folder.path, path: folder.path,
                                                             batchId: batchId, isPro: isPro)
                }
                return (history: allHistory, limitReached: limitReached, error: errorMessage)
            }.value
            let allHistory = result.history
            if !allHistory.isEmpty {
                db.withLock { db in try? db.insertHistoryEntries(allHistory) }
            }
            reloadHistory()
            showRunNowMessage(RunNowMessage(
                text: result.limitReached
                    ? L10n.string("app_run_paused_monthly_free")
                    : RunSummary.message(for: allHistory),
                hasFailures: result.limitReached || result.error != nil || allHistory.contains { $0.status == .failed },
                folderId: folder.id
            ))
            if result.limitReached { proUpgrade = .monthlyFiles }
            if let error = result.error { showNotice(title: L10n.string("app_could_complete_run_now"), message: error) }
        }
    }

    /// Shows the result of a manual run. A clean run is auto-dismissed a few
    /// seconds later — unless a newer run has already replaced it. A run with
    /// failures stays until dismissed, so there is time to open Activity.
    private func showRunNowMessage(_ message: RunNowMessage) {
        let id = UUID()
        runNowMessageId = id
        runNowMessage = message
        guard !message.hasFailures else { return }
        Task {
            try? await Task.sleep(for: .seconds(3))
            if runNowMessageId == id { runNowMessage = nil }
        }
    }

    func dismissRunNowMessage() {
        runNowMessage = nil
    }

    /// The last Run Now result, shown only with the folder it was run on. A
    /// result with failures stays until dismissed, so it is back when that
    /// folder is selected again.
    var runNowMessageForSelectedFolder: RunNowMessage? {
        guard let runNowMessage, runNowMessage.folderId == selectedFolderId else { return nil }
        return runNowMessage
    }

    /// Opens Activity. When coming from a folder's run result, a filter set
    /// to another folder would hide that run, so it is cleared.
    func showActivity(forFolder folderId: String? = nil) {
        if let folderId, let historyFolderFilterId, historyFolderFilterId != folderId {
            self.historyFolderFilterId = nil
        }
        reloadHistory()
        detailRoute = .history
    }

    /// Runs Dry Run off the main thread — scanning every file in a large
    /// folder can take a while, so `isPreviewing` drives a loading state on
    /// the button instead of freezing the UI. Sets `previewResult` when done,
    /// which the view presents as a sheet.
    func preview() {
        guard !isPreviewing else { return }
        guard let folder = folders.first(where: { $0.id == selectedFolderId }) else {
            previewResult = PreviewResult(filesScanned: 0, matches: [])
            return
        }
        let folderRules = executionRules(for: folder)
        guard !folderRules.isEmpty else {
            previewResult = PreviewResult(filesScanned: 0, matches: [])
            return
        }
        let matchLimit = previewMatchLimit
        isPreviewing = true
        let isPro = self.isPro
        Task {
            defer { isPreviewing = false }
            previewResult = await Task.detached(priority: .userInitiated) {
                let maxDepth = RuleEngine.maxRuleDepth(folderRules)
                var filesScanned = 0
                var matches: [FilePreview] = []
                var reachedMatchLimit = false
                RuleEngine.forEachEntry(root: folder.path, maxDepth: maxDepth) { entry in
                    filesScanned += 1
                    guard let match = RuleEngine.previewFile(path: entry.path, depth: entry.depth, rules: folderRules, root: folder.path, isPro: isPro) else {
                        return
                    }
                    if matches.count < matchLimit {
                        matches.append(match)
                    } else {
                        reachedMatchLimit = true
                    }
                }
                let removals = RuleEngine.previewSyncRemovals(rules: folderRules, root: folder.path, path: folder.path, isPro: isPro)
                let room = max(0, matchLimit - matches.count)
                if removals.count > room { reachedMatchLimit = true }
                matches += removals.prefix(room)
                return PreviewResult(
                    filesScanned: filesScanned,
                    matches: matches,
                    matchLimit: matchLimit,
                    reachedMatchLimit: reachedMatchLimit
                )
            }.value
        }
    }

    /// The enabled rules and watched root currently covering `path`, if
    /// watching is actually active there — empty/`nil` when paused or the
    /// folder is disabled, since the watcher
    /// wouldn't reprocess anything in that case regardless of what the rules
    /// say.
    private func activeRules(coveringRestorePath path: String) -> (rules: [Rule], watchedRoot: String?) {
        guard isWatchingAllowed else { return ([], nil) }
        return db.withLock { db -> (rules: [Rule], watchedRoot: String?) in
            guard let folder = try? db.folderForPath(path), folder.enabled else { return ([], nil) }
            let rules = (try? db.executionRules(folderID: folder.id, isPro: isPro)) ?? []
            return (rules, folder.path)
        }
    }

    /// Reverses `entry` only if `UndoChecker` finds it safe right now —
    /// never a silent best-effort rollback on a file that no longer matches
    /// what Forel originally changed.
    func undo(_ entry: HistoryEntry) {
        guard entry.status == .applied else { return }
        let context = activeRules(coveringRestorePath: entry.originalPath)
        switch UndoChecker.evaluate(entry, activeRules: context.rules, watchedRoot: context.watchedRoot, isPro: isPro) {
        case .unsafe(let reason):
            showNotice(title: L10n.string("app_cant_undo_this_action"), message: reason)
        case .safe:
            do {
                try ActionExecutor.revert(Undo.fromJSON(entry.undo))
                try db.withLock { db in try db.markHistoryUndone(entry.id) }
                reloadHistory()
            } catch {
                showError(error)
            }
        }
    }

    /// Reverts every still-applied, reversible entry in a batch that
    /// `UndoChecker` finds safe, in reverse application order so chained
    /// actions on the same file (e.g. tag then rename) revert correctly.
    /// Entries that aren't safe — including ones that would collide with
    /// another restore in the same batch — are left untouched and reported,
    /// rather than attempted.
    func undoBatch(_ batchId: String) {
        let entries = db.withLock { db in (try? db.listHistoryBatch(batchId)) ?? [] }
        let reversible = entries.filter { $0.status == .applied && $0.reversible }
        let colliding = UndoChecker.collidingRestoreTargets(reversible)

        var failures: [String] = []
        for entry in reversible.reversed() {
            if colliding.contains(entry.id) {
                failures.append(L10n.string("app_collide_another_file_being", (entry.originalPath as NSString).lastPathComponent))
                continue
            }
            let context = activeRules(coveringRestorePath: entry.originalPath)
            switch UndoChecker.evaluate(entry, activeRules: context.rules, watchedRoot: context.watchedRoot, isPro: isPro) {
            case .unsafe(let reason):
                failures.append(L10n.string("app_label_value", (entry.originalPath as NSString).lastPathComponent, reason))
            case .safe:
                do {
                    try ActionExecutor.revert(Undo.fromJSON(entry.undo))
                    try db.withLock { db in try db.markHistoryUndone(entry.id) }
                } catch {
                    failures.append(L10n.string("app_label_value", (entry.originalPath as NSString).lastPathComponent, String(describing: error)))
                }
            }
        }

        if !failures.isEmpty {
            showError(L10n.string("app_some_actions_could_undone", failures.joined(separator: "\n")))
        }
        reloadHistory()
    }

    func togglePaused() {
        paused.toggle()
        let isPaused = paused
        db.withLock { db in try? db.setSetting("paused", isPaused ? "1" : "0") }
        refreshWatching()
    }

    // MARK: - Onboarding recipes

    /// A recipe the user kept in the welcome sheet, with its folders.
    struct RecipeSelection: Equatable {
        let recipe: OnboardingRecipe
        var source: String
        var destination: String
    }

    /// The recipe rules grouped by source folder, in run order: the
    /// catch-all recipe after the others. Rules aren't saved; `folderId` is a
    /// placeholder until `installRecipes`.
    nonisolated static func recipeRulesByFolder(_ selections: [RecipeSelection]) -> [(folder: String, rules: [(recipe: OnboardingRecipe, rule: Rule)])] {
        var groups: [(folder: String, rules: [(recipe: OnboardingRecipe, rule: Rule)])] = []
        let ordered = selections.filter { !$0.recipe.isCatchAll } + selections.filter { $0.recipe.isCatchAll }
        for selection in ordered {
            let folder = (selection.source as NSString).standardizingPath
            let rules = selection.recipe.makeRules(folderId: "", destination: selection.destination).map { (selection.recipe, $0) }
            if let index = groups.firstIndex(where: { $0.folder == folder }) {
                groups[index].rules += rules
            } else {
                groups.append((folder, rules))
            }
        }
        return groups
    }

    /// Whether the folders `selections` need can be watched: Free watches
    /// two, and only the first two.
    func recipeFoldersFitPlan(_ selections: [RecipeSelection]) -> Bool {
        guard !isPro else { return true }
        var count = folders.count
        for group in Self.recipeRulesByFolder(selections) {
            if let existing = watchedFolder(at: group.folder) {
                guard FreePlan.allows(folderID: existing.id, folders: folders, isPro: false) else { return false }
            } else {
                count += 1
            }
        }
        return count <= FreePlan.folderLimit
    }

    private func watchedFolder(at path: String) -> WatchedFolder? {
        let normalized = (path as NSString).standardizingPath
        return folders.first { ($0.path as NSString).standardizingPath == normalized }
    }

    /// Watches the recipes' folders when needed and adds their rules, turned
    /// on for the files that arrive from now on. A recipe already installed
    /// by an earlier visit, and still there, isn't added twice. Returns the
    /// folders the recipes run in.
    @discardableResult
    func installRecipes(_ selections: [RecipeSelection]) throws -> [WatchedFolder] {
        guard recipeFoldersFitPlan(selections) else { throw FreePlanError.folderLimit }
        var installed: [WatchedFolder] = []
        // One transaction: a failure part way leaves no folder watched with
        // only some of its rules.
        try db.withLock { db in
            try db.transaction {
                for group in Self.recipeRulesByFolder(selections) {
                    let folder: WatchedFolder
                    if let existing = watchedFolder(at: group.folder) {
                        folder = existing
                    } else {
                        folder = WatchedFolder(path: group.folder)
                        try db.insertFolder(folder, isPro: isPro)
                    }
                    try installRecipeRules(group.rules, in: folder, db: db)
                    installed.append(folder)
                }
            }
        }
        if let first = installed.first {
            selectedFolderId = first.id
            detailRoute = .rules
        }
        reloadFolders()
        return installed
    }

    /// Adds the rules of each recipe to `folder`, unless an earlier visit
    /// already did and they're still there, then puts the catch-all last.
    private func installRecipeRules(_ rules: [(recipe: OnboardingRecipe, rule: Rule)], in folder: WatchedFolder, db: Database) throws {
        let existingIds = Set(try db.listRules(folderId: folder.id).map(\.id))
        var catchAllIds = Set<String>()
        var recipes: [OnboardingRecipe] = []
        for (recipe, _) in rules where !recipes.contains(recipe) { recipes.append(recipe) }
        for recipe in recipes {
            // The ids of the rules a recipe made, comma-separated.
            let key = "onboarding_recipe_\(recipe.rawValue)"
            let installedIds = (try db.getSetting(key) ?? "").split(separator: ",").map(String.init)
            let stillThere = installedIds.filter(existingIds.contains)
            if !stillThere.isEmpty {
                if recipe.isCatchAll { catchAllIds.formUnion(stillThere) }
                continue
            }
            var ids: [String] = []
            for case let (ruleRecipe, draft) in rules where ruleRecipe == recipe {
                var rule = draft
                rule.folderId = folder.id
                try db.insertRule(rule, isPro: isPro)
                ids.append(rule.id)
            }
            try db.setSetting(key, ids.joined(separator: ","))
            if recipe.isCatchAll { catchAllIds.formUnion(ids) }
        }
        let current = try db.listRules(folderId: folder.id)
        if let order = OnboardingRecipe.orderPuttingCatchAllLast(current, catchAllIds: catchAllIds) {
            try db.reorderRules(folderId: folder.id, ruleIds: order)
        }
    }

    func showNotice(title: String, message: String) {
        alertTitle = title
        errorMessage = message
    }

    private func showError(_ error: any Error) {
        showError("\(error)")
    }

    private func showError(_ message: String) {
        alertTitle = L10n.string("error")
        errorMessage = message
    }
}

private struct PendingWatcherNotification {
    var actionCount = 0
    var fileCount = 0
    var ruleCounts: [String: Int] = [:]

    mutating func add(_ summary: WatcherActivitySummary) {
        actionCount += summary.actionCount
        fileCount += summary.fileCount
        for ruleName in summary.ruleNames {
            ruleCounts[ruleName, default: 0] += 1
        }
    }

    mutating func makeNotification() -> (title: String, body: String)? {
        guard actionCount > 0 else { return nil }

        let title = L10n.plural("app_forel_applied_actions", actionCount)

        let ruleNames = ruleCounts
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            .map(\.key)
        let visibleRules = ruleNames.prefix(3)
        let remainingRuleCount = max(0, ruleNames.count - visibleRules.count)
        let rulesText: String
        if visibleRules.isEmpty {
            rulesText = L10n.string("app_no_rules")
        } else if remainingRuleCount > 0 {
            rulesText = L10n.plural("and_more", remainingRuleCount, visibleRules.joined(separator: ", "))
        } else {
            rulesText = visibleRules.joined(separator: ", ")
        }

        return (
            title,
            L10n.plural("app_files_processed_rules", fileCount, rulesText)
        )
    }
}
