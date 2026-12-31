# Changelog

All notable changes to Forel are documented here. Format loosely follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Forel is now available in Dutch. It follows the language of macOS, or choose Nederlands in Settings > General > Language.
- Move and Copy destinations accept {folder}, the watched folder, e.g. {folder}/Exports. A rule copied to another watched folder then files into that folder's own Exports, with nothing to edit.
- Run Now shows its progress, such as 120 / 3,400, and has a Stop button (⌘.). Stopping finishes the current file, leaves the others in place, and keeps what was done in Activity.
- The menu bar panel shows when Forel is processing files, during a Run Now or when they arrive in a watched folder, and how many are left.

### Fixed
- In the rule editor, the matching files no longer flicker at every change to the rule, and an icon shows when the rule matches nothing.
- Import to Library is much faster with a large Photos library. Only the first photo and the first video imported after Forel opens still wait for the whole library to be checked for duplicates.
- Name, Comment, and Extension conditions accept a single space as a search value.
- Rules with a date condition such as "Date added is not in the last 30 days" now run on their own once a file is old enough: Forel checks them again every 30 minutes and when the Mac wakes. They used to run only with Run Now or when the file arrived. Files that were already old enough before this update stay put; use Run Now for them.

### Changed
- In the rule editor, the matching files list only shows which files the rule finds. Use Dry Run to see what its actions would do.

## [1.3.0] - 2026-12-16

### Added
- Reorder a rule's actions by dragging the handle at the left of each action in the rule editor, like rules and watched folders. Actions run from top to bottom.
- Forel is now available in Turkish. It follows the language of macOS, or choose Türkçe in Settings > General > Language.
- Forel is now available in Simplified Chinese. It follows the language of your Mac, or the one you choose in Settings > General > Language, applied after a relaunch.
- New text conditions ignore capital letters, like Finder: "invoice" finds "Invoice.pdf". Click Aa next to the value to match case. Conditions you already have keep matching case.

### Fixed
- Rename patterns now accept {year}, {month}, {day}, {hour}, {minute}, {quarter}, and {kind}, like destination folders, e.g. {year}-{month}-{day} {name}. They used to be left in the file name as typed.
- Builds that can't update themselves, such as the App Store build, no longer check GitHub for updates and no longer show the Updates settings.
- Forel built with Xcode 26.6 no longer stops at launch on a Mac without its build folder, and shows the icon packaged in the app.

### Changed
- The Rename editor has a button for each of its 13 tokens under Advanced Settings, grouped into File, Dates, and Creation date, and wrapping onto new rows. Clicking a highlighted button removes its token. The preview now also fills in {date_created}, {date_modified}, and {size}, and stays hidden until a pattern is typed.
- In the rule editor, an action's menu and buttons now line up with the top of taller actions such as Rename and Run Script, instead of their middle.
- In the rule editor, a Matching Files button at the top right shows how many files the rule matches and opens or closes the list. Beside the rule, the list can be made wider or narrower by dragging its edge.
- The main window and the sidebar are a little less transparent.

## [1.2.2] - 2026-12-06

### Added
- A welcome sheet suggests four ready-made recipes for new users: Downloads sorted by kind, invoices and receipts filed by year, screenshots filed by month, and archives and disk images installed. Open it again from Help > Welcome to Forel….
- Filter files by Screenshot, with true or false, whatever their name or the language of your Mac.
- Rename now has an "If a file already exists" option, like Move and Copy. Skip is the default.
- Select all of a folder's rules in one click, then enable, disable, or delete the selected rules at once from the selection bar or the right-click menu. Pressing Delete also deletes the selected rules, after a confirmation.
- Files that arrive in a watched folder while Forel isn't running (it was quit, or the Mac was off) now get their rules at the next launch. Files that were already there stay put.

### Fixed
- A file moved out of a watched folder by one rule is no longer picked up by the folder's later rules.
- License activation errors now explain why in your language, for example when the license is already used on another Mac or the key is for another app.
- Changing only the case of a file name with Rename is no longer blocked.
- Forel no longer crashes on macOS 15 when watching is turned on or rules run while the rule list is open. The Run Now result now appears without sliding in.
- The "If" and "Do" labels of expanded rules no longer break onto two lines in German, French, and Spanish.
- The Library, Playlist, and Album labels of Import to library are no longer cut off in French and German.
- A size typed with a decimal comma, such as "1,5" MB in German or French, is no longer read as 15 MB.
- Dates in file and folder names ({year}, {current_date}…) and date conditions use the Gregorian calendar even when the Mac uses another one, such as the Buddhist or Japanese calendar.
  
## [1.2.1] - 2026-11-27

### Added
- Forel is now available in French, Spanish, and German. It follows the language of your Mac, or the one you choose in Settings > General > Language, applied after a relaunch.
- Added an Install disk image action that copies the apps in a disk image into Applications or a folder you choose. You can choose whether to move the disk image to the Trash afterwards, and whether an app that is already installed is replaced by the new version (the old one goes to the Trash). If an install fails partway, the apps already installed are put back as they were.
- Date conditions can now use minutes, for example "Date modified is not in the last 5 minutes".

### Fixed
- A relative date condition can no longer be saved with a duration of 0. An existing rule that already uses one no longer matches any file: "older than 0 hours" used to match every file.
- The rule list and the Dry Run preview now say "1 rule" and "1 item scanned" instead of "1 rules" and "1 items scanned".
- Uncompressing a ZIP archive now leaves signed apps intact. Archives that carry extended attributes as AppleDouble (`._*`) files used to extract those files as extra items inside the app, which broke its signature so macOS reported it as damaged.

### Changed
- Files uncompressed from a downloaded ZIP now keep the archive's quarantine flag, so macOS checks extracted apps on first launch just as it does after a double-click in Finder.
- The main window's content and Settings now use the same translucent background as the sidebar, slightly more opaque behind the content, with a line separating the sidebar. Settings no longer shows its title.
- Rule cards in the rule list only get a coloured border when selected, no longer when expanded.
- The Matching Files panel in the rule editor is now open by default, and stays closed once you close it.

## [1.2.0] - 2026-11-09

### Added
- The rule editor now has a Matching Files panel listing the files the rule matches in its folder right now, with what its first action would do, updated as you edit conditions and actions. It starts collapsed, showing only how many items were checked, and stays open once you open it.
- Destination folders now support {extension}
- Run Script actions now have a multi-line code editor with line numbers, shell syntax colouring and a live syntax check.
- Destination folders now support {quarter} (1–4), e.g. {year} - Q{quarter} for quarterly filing.
- Add Toggle lock and Toggle extension actions to lock or unlock items and hide or show their filename extensions, with undo support.
- Filter files and folders by their Finder Locked state with true or false.
- Filter files and folders by Date last opened, using an absolute date or a relative duration.
- Filter files and folders by Finder comment, with the same text and regex operators as Name.
- Added a Sync Folders action that mirrors a watched folder into another folder, keeping its subfolder structure. Deletions can optionally move the mirrored copy to the Trash or delete it permanently.

### Changed
- Deleting a rule now asks for confirmation first, so a misclick on the trash button no longer removes it.
- Rules are now edited directly in the main window instead of a separate sheet. In a wide window, the open Matching Files panel stays visible in a column beside the rule.
- The main window's sidebar is now translucent like other Mac apps, and can be hidden or shown with the sidebar button in the title bar or View > Hide Sidebar (⌃⌘S).
- Download and tag conditions now explain exactly what they read. Downloaded from website only matches http and https addresses and points to Raw where-from metadata for other sources, such as blob: addresses from browser extensions.

### Fixed
- Batch undo now supports combined Finder metadata changes on the same file without reporting a false collision.

## [1.1.1] - 2026-11-02

### Added
- Copy one or more rules to another watched folder without recreating their conditions and actions.
- Date conditions now support hours, with an "is not in the last" option for excluding recently added, created, or modified files.
- New Compress action: zips the matched file or folder into "<name>.zip" next to it, numbering the archive if one already exists.
- Move to folder and Copy to folder destinations now accept {year}, {month}, and {day} date tokens (e.g. ~/Archive/{year}/{month}), resolved from each file's creation date. The destination field can now also be typed into.

### Changed
- The menu bar icon now follows light and dark mode like other menu bar icons, without the green status dot. Paused watching shows an outlined leaf, and an available update shows a small dot.

### Fixed
- Symbolic links to folders no longer cause automatic rules to process files outside the watched folder.
- Date Added conditions no longer crash when reading a file's timestamp.
- Moving a folder into a watched folder now applies matching rules to the files inside it automatically, the same way Run Now does.
- Rules no longer reach inside apps, Photos libraries, and other packages: Run Now, Dry Run, and automatic watching treat them as a single item, so a rule can no longer move a file out of an app and break it.
- Editing the number in a relative date or size condition no longer resets its unit, which could silently turn "2 Months" into "2 Days".

## [1.1.0] - 2026-10-22

### Added
- Right-clicking a watched folder in the sidebar now offers Show in Finder.
- Activity can now be opened from the bottom of the sidebar, next to Settings.
- When Run Now has failed actions, its result now stays on screen with a Show in Activity link to see what went wrong.
- Automatic rules now notify you once when a disk or network share they move or copy to isn't connected, and run again on the waiting files as soon as it's back.
- Added a getting-started example for lowercasing filenames and replacing spaces with underscores, with guidance on how scripts receive files.
- The menu bar quick panel now shows recent activity across all folders, showing the 10 latest actions first and loading more as you scroll.

### Changed
- Forel now comes in Free and Pro. Details in [this discussion](https://github.com/lab421/forel/discussions/75).
- Forel now requires macOS 14 Sonoma or later.
- The menu bar quick panel no longer shows the Last 30 Days success and failure counters, and its folder, rule, and history counts now appear in a simpler Overview row.
- The menu bar quick panel now counts the rules of all folders instead of only the folder selected in the main window.
- Settings → About now shows the version, build, copyright, and repository link, matching the About Forel window.

### Fixed
- The menu bar icon now appears when Forel starts at login, without having to reopen the app.
- Turning off Automatic updates in Settings now works: the switch used to stay on, and clicking it again turned the setting back on.
- Run Now no longer reports failed actions as applied: its result now counts applied, failed, skipped, and pending actions separately.
- Dry Run now warns when a Move or Copy destination can't be reached or written to, such as a disconnected disk or network share.
- Folders on a network share chosen through Network in the folder picker no longer stop working later.
- When a Move or Copy fails because a disk or network share isn't connected, Activity and Dry Run now name it.
- Rules with a Size condition no longer crash when the entered size is an extremely large number.
- Rules no longer move or change macOS system files such as a folder's custom icon file, so folders keep their custom icons. iCloud placeholders, volume system folders, and Windows `Thumbs.db` / `desktop.ini` files are ignored too.
- Automatic rules now wait until an arriving file or folder has finished being written before acting on it, so AirDrop transfers, Finder copies, and other in-progress files are no longer moved while incomplete or left behind as empty duplicates. Pausing automatic watching during a transfer also keeps rules from running when it completes. Files still being copied by Finder are also skipped by Dry Run and Run Now.
- Files downloaded with Firefox are no longer moved before the download finishes, which left an empty file at the destination and the real download renamed with " (1)".

## [1.0.9] - 2026-10-02

### Fixed
- About Forel now displays the app name, version, build number, copyright, and repository link.
- Automatic rules now keep processing simultaneous file arrivals when an earlier file takes time to move to another disk or network folder.
- Activity timestamps now follow the Mac's current locale, time zone, and clock format instead of displaying UTC.
- Automatic watching can now be paused or resumed from the main window and Settings, with a clear explanation above paused rules.
- File actions no longer crash when macOS or a network volume returns a file identifier outside the signed integer range.

## [1.0.8] - 2026-07-24

### Fixed
- The Forel logo now appears correctly in the menu-bar quick panel and app header in universal builds.

## [1.0.7] - 2026-07-24

### Changed
- Releases now provide one universal DMG for Apple Silicon and Intel Macs, while automatic updates remain compatible with older architecture-specific downloads.

### Fixed
- Add Tag and Remove Tag actions now require at least one tag before a rule can be saved.
- Rule editor sheets now grow taller with the main window instead of staying fixed at their default height.
- Rule editor validation errors now appear together at the top of the editor instead of inside separate sections.

## [1.0.6] - 2026-07-15

### Added
- Added an Open Application action that launches a chosen app, with an option to pass the matched file to it.
- Watcher notifications: a new toggle in Settings lets you enable or disable system notifications when automatic rules process files.

### Changed
- Settings now opens in its own window, with a "Settings…" item under the Forel menu and the standard ⌘, shortcut, instead of being a pane inside the main window.
- Forel now requires macOS 13 Ventura or later, down from macOS 14 Sonoma.

### Fixed
- Opening Forel's main window from the menu-bar quick panel now reliably switches the top menu bar to Forel's own menu (Forel, File, Edit, View…) instead of sometimes leaving the previous app's menu showing.
- Opening the Permissions tab in Settings no longer hitches while it checks whether Music/TV are running.

## [1.0.5] - 2026-07-06

### Added
- Rule editor now validates conditions and actions before saving — empty condition values, invalid regex, empty destination or rename pattern are reported on save instead of silently causing wrong behaviour.
- About Forel panel now shows the app icon, name and version.

### Changed
- Removed the Light/Dark theme override from Settings; Forel now always follows the system appearance.
- When no rules exist, the action bar is hidden and a centered "New Rule" button is shown in the empty state.
- The "Clean file name" option in Rename actions now transliterates any script (Cyrillic, Arabic, CJK, German ß…) to a universal ASCII slug.

### Fixed
- Move to Trash no longer blocks with a "file already at destination" error when an identically-named file is already in the Trash.

## [1.0.4] - 2026-07-01

### Changed
- Release downloads are now signed with an Apple Developer ID certificate and notarized by Apple so macOS can verify their publisher.

### Fixed
- Fixed exact Name exclusions with file extensions being ignored when combined with other conditions.

## [1.0.3] - 2026-06-22

### Added
- Added grouped watcher notifications that summarize automatically applied rule actions without sending one alert per file, with a Settings toggle to turn them on or off.
- Added an Uncompress action for ZIP archives, with conflict handling and action chaining on the extracted item.
- Added the ability to change the path of an existing watched folder while keeping its rules.

## Fixed
- Fixed the menu bar panel staying open after clicking elsewhere.
- Fixed the automatic watcher potentially missing files when macOS reports dropped filesystem events by rescanning the affected folder while still skipping unchanged files.

## [1.0.2] - 2026-06-22

### Added
- Added an Uncompress action for ZIP archives, with conflict handling and action chaining on the extracted item.
- Added the ability to change the path of an existing watched folder while keeping its rules.
- Added expandable rule cards that show each rule's conditions and actions directly in the rule list.
- Each rule now shows its run count from the last 30 days, hidden when there's nothing to show, and the menu bar quick panel has a "Last 30 Days" section with success and failed totals across all rules.

### Changed
- Dry Run now shows each matched file's full path beneath its name.
- Refreshed the menu bar quick panel with a cleaner header, bordered footer buttons, and a background that now properly adapts to Light mode instead of always looking dark and hard to read.

### Fixed
- Fixed expanded/collapsed rule cards resetting after restarting the app.
- Fixed incomplete browser downloads from Safari, Chrome, Firefox, and other common downloaders being treated as ready documents and moved before the download finished.
- Fixed the automatic watcher potentially missing files when macOS reports dropped filesystem events by rescanning the affected folder while still skipping unchanged files.
- Fixed a crash that could happen when dropping a large batch of files into a watched folder while the app window was also active (e.g. running Run Now, switching folders) — all database access from the app now goes through the same lock the watcher already used.
- Fixed the app icon appearing off-center and larger than other apps' icons in the Dock and Cmd-Tab switcher.

## [1.0.1] - 2026-06-22

### Added
- Added an Import to Library action that can add files to the Music, Photos, or TV native macOS libraries. When a file is already present you can choose to skip it (leave the library untouched) or replace it (remove the existing entry before re-importing). File format compatibility is checked before each import, and importing into Photos requires granting access in System Settings.
- The Contents condition now uses on-device Vision OCR and the Apple Neural Engine to extract text from scanned PDFs and images — everything stays private and works offline, with no data sent to the cloud.
- Added image OCR support for WebP, GIF, BMP, JPEG 2000, and Photoshop files.
- Added content extraction support for Office template formats (.dotx, .xltx, .potx).
- Added a Permissions section to Settings showing the status of Photos and Music/TV automation access, with buttons to grant access or open the relevant System Settings pane.

### Changed
- Activity and Dry Run text (file paths, messages, rule names) can now be selected and copied.
- Import to Library now only offers Skip and Replace as conflict options (Rename removed), with Skip as the default.
- The action kind and condition kind pickers now show SF Symbol icons and are grouped into labelled sections.
- Forel's app identifier moved to `com.lab421.forel`. Existing rules, history, and settings carry over automatically.

### Fixed
- The watcher now also ignores Microsoft Office lock files (`~$...`) and macOS resource-fork files (`._...`), in addition to `.DS_Store`.

## [1.0.0] - 2026-06-21

🎉🍾 **Forel is exiting beta.** This release marks the transition to a stable. Faster, safer, and ready for everyday use.

### Added
- Added an options button to the Rename action with a "Clean file name" toggle that strips accents and special characters, lowercases, and converts camelCase and spaces to hyphens.
- Added a directory filter and paginated loading to Activity so large histories open faster.
- Added an option to Move to Folder and Copy to Folder rules for handling a file that already exists at the destination: rename the new file (default), replace the existing file (sent to the Trash, not deleted), or skip the file to avoid creating a duplicate.
- Added a History retention setting to limit stored activity entries, with automatic background cleanup of entries older than the configured number of days.

### Changed
- Dry Run, Run Now, and the automatic watcher now always agree on what a rule would do to a file, including which files are skipped, blocked, or already sorted — no more surprises between a preview and what actually happens.
- Undo now refuses to act if the file changed since the original action, or if an active rule would immediately reprocess the restored file, instead of silently restoring the wrong file or letting the watcher redo what was just undone.
- Copy to Folder is no longer undoable — a copy is an independent file once created, not something to roll back.
- The action options button in the rule editor is now hidden for actions that have no options instead of showing an empty popover.
- Database upgrades now run through an ordered migration list to keep future updates safer.

### Fixed
- Fixed a rare crash in automatic history cleanup caused by unsynchronized database access from background threads.
- Fixed history retention cleanup incorrectly comparing dates across timezones — dates are now always stored and compared in UTC.
- Fixed the watcher re-evaluating every file once after migrating to the new path-state schema, instead of trusting a matching fingerprint.
- Fixed Run Script actions hanging forever when the script doesn't exit — they now time out after 60 seconds.
- Delete now permanently removes the file instead of moving it to the Trash (undo is no longer available for Delete).
- Fixed rename patterns containing `/` being able to move files outside the source directory — they now produce an error instead.
- Rename patterns are now validated against macOS filename rules (`.`, `..`, trailing spaces/dots, max length) and show live warnings in the editor.
- Fixed Dry Run showing an empty action area instead of explaining when a matched rule has no actions.
- Fixed Activity becoming unresponsive when opening very large history logs.
- Fixed renamed or moved files being immediately reprocessed by the watcher and receiving repeated rename suffixes.
- Fixed Dry Run crashing when a very large folder produced too many preview matches.
- Fixed rules stopping after a successful Move to Folder action instead of continuing with later actions on the moved file.
- Fixed Dry Run showing rename actions as unavailable after a simulated move when the rename pattern only used the file name.
- Fixed unreadable rule editor selectors in Light mode.
- Fixed Dry Run hiding files that matched a rule with conditions but no actions.
- Fixed a bug where a destination conflict could rename a file mid-move into a numbered duplicate that Dry Run never showed.
- Fixed the automatic watcher repeatedly re-running a Copy to Folder rule on the same untouched file, flooding Activity with duplicate entries.
- Fixed the automatic watcher logging a spurious "doesn't exist" entry for a file it had just successfully moved, caused by a duplicate filesystem notification for the same change.

## [0.1.0-beta.5] - 2026-06-19

### Added
- Added a Run Shortcut rule action that lists macOS Shortcuts and lets each action choose matched-file or no-input mode.
- Added a Settings toggle to show or hide Forel's Dock icon while the app keeps running.
- Added drag-and-drop reordering for watched folders in the sidebar.

### Fixed
- Fix hidden title window
- Adding an already-watched folder now shows a clear explanation instead of a database error.

## [0.1.0-beta.4] - 2026-06-18

### Added
- Added metadata conditions for matching files by download website and download app, backed by macOS where-from metadata.
- The Contents condition now matches text inside PDFs (including scanned PDFs via OCR), Word documents, Excel spreadsheets (.xlsx), PowerPoint presentations (.pptx), Apple iWork documents (Pages, Numbers, Keynote), OpenDocument files (.odt, .ods, .odp), RTF files, and images (via OCR), and the Dry Run shows which content was read.
- The Contents condition can also match other indexed formats (.xls, .ppt, Pages, Numbers, Keynote, OpenDocument, EPUB) through the macOS Spotlight index, for "contains" matching when the file has been indexed.

### Changed
- The rule editor now warns that all-level subfolder scans can slow execution in folders with many files.

### Fixed
- Dry Run and Run Now no longer scan nested folders when only current-folder rules are enabled.
- The main window now has a larger minimum size so rule controls stay visible when resized.

## [0.1.0-beta.3] - 2026-06-18

### Added
- Dry Run now shows detailed per-file rule previews, including matched
  conditions, planned actions, source/target paths, and statuses such as
  "would run", "would skip", and "blocked by conflict".
- Dry Run now detects destination conflicts for move, copy, rename, trash,
  and delete previews without modifying files.
- Action history now records skipped and failed actions, including the reason
  or error message when available.
- Run Now shows a loading state while it's working and a confirmation
  message with the result once it's done.

### Changed
- New installs now start at login by default, and start with watching
  paused until you've set up your folders and rules.
- The old Preview action is now presented as Dry Run in the UI.
- The Dry Run window is larger to make rule details easier to inspect.
- The menu bar panel has more top padding so its header is not cramped under
  the popover arrow.
- The History view now groups activity by batch and file, shows full
  original path -> result path flow, and displays explicit status badges.
- Size conditions now default to MB instead of bytes.
- Crisper, better-sized menu bar icon.

### Fixed
- Fixed the "Update available" banner text getting cut off in the menu bar
  panel.
- Dry Run now follows simulated rename paths when evaluating following rules,
  matching the real execution order more closely.
- Condition rows in the rule editor now align consistently to the left.

## [0.1.0-beta.2] - 2026-06-17

### Fixed
- Fixed rules getting stuck when chained after a rename.
- Fixed the update checker sometimes offering an older alpha release
- Hardened folder-watching against a rare internal timing issue (no
  user-visible change).
- Rules with an invalid regex condition now show an error right in the
  editor and can't be saved, instead of silently never matching any file.
- Fixed the update checker occasionally announcing an update that wasn't
  actually downloadable yet, right after a new version was tagged.

## [0.1.0-beta.1] - 2026-06-17

The app has been rewritten from scratch in Swift, replacing the previous
Tauri + React + Rust stack (archived under `tauri/`). This isn't a port for
its own sake: a native SwiftUI/AppKit app gives Forel direct, low-level
control over the things that matter most for a file-automation tool —
FSEvents watching, the menu bar, window/login-item behavior, native macOS
look and feel — without a JS runtime or webview in the loop. It's a better
foundation for where the project is going: a simple, fast, and efficient
macOS-native experience, aimed at being a credible alternative to Hazel.

### Added
- Full native rewrite: SwiftUI/AppKit app shell (`ForelApp`) over a Swift
  core package (`ForelCore`) with its own rule engine, SQLite persistence,
  and FSEvents-based folder watcher.
- Menu bar quick panel: watching toggle, per-folder enable switches, and an
  activity summary, without opening the main window.
- Settings: appearance (theme, accent color), start at login, and update
  preferences, backed by the same SQLite `app_settings` table as the rest
  of the app's state.
- Self-updater: checks GitHub Releases for newer tags (every 12h, plus a
  manual "Check Now"), shows a prominent in-app banner and a menu bar badge
  when an update is available, and installs it in place — no Sparkle
  dependency, no appcast required.
- Action history with undo/redo per entry and per batch.

### Changed
- Continues the existing `0.1.0.x` line started by the Tauri-era alphas
  below — this beta is the same product, rebuilt on a native stack, not a
  fresh project.

### Removed
- The Tauri/React frontend and Rust backend are no longer the active app;
  the source is kept under `tauri/` for reference only.
- Sparkle dependency (was already disabled in dev builds; replaced by the
  GitHub Releases-based updater above).

## [0.1.0-alpha.8] - 2026-06-17
- Drag & drop to reorder rules.
- Homebrew distribution pipeline.
- Tray icon rebuilds on theme change, with a status dot.

## [0.1.0-alpha.7] - 2026-06-16
- Fixed a bad release ID in the publish workflow.

## [0.1.0-alpha.6] - 2026-06-16
- Date-based rule conditions.
- Launch at login preference.
- Integration tests; public module boundaries for testability.

## [0.1.0-alpha.5] - 2026-06-16
- Versioning fix in the release pipeline.

## [0.1.0-alpha.4] - 2026-06-15
- Prevented undoing activity newer than the undo target.
- Refactored rule application to run on folder update/toggle.
- Auto-focus the new rule title field; pause watcher during update checks.

## [0.1.0-alpha.3] - 2026-06-15
- Update checks run on app launch and every 4 hours.
- Persisted app settings, including paused/watching state.

## [0.1.0-alpha.2] - 2026-06-15
- Fixed the release tag; settings panel now shows the running version
  dynamically instead of a hardcoded string.

## [0.1.0-alpha.1] - 2026-06-15
- Action history with undo support.
- Rule recursion depth limits and scoped evaluation.
- Auto-update support and a release workflow.

## [0.1.0-alpha] - 2026-06-15
- First tagged release: rule engine (name, extension, kind, size, color
  label, custom tags), preview before running rules, tray icon with status
  indicator, CI and release workflows.
