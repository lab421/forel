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
import AppKit
import ForelCore

struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var emphasized: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = emphasized
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
        nsView.isEmphasized = emphasized
    }
}

/// Background shared by the sidebar, the content beside it, and Settings:
/// the translucent material the sidebar always had, up to the top of the
/// window. The system sidebar material is nearly opaque; this lets the
/// desktop show through.
struct WindowBackdrop: View {
    /// How much of the theme background covers the material: 0 keeps it as
    /// translucent as the sidebar, higher lets less of the desktop through.
    var opacity: Double = 0

    var body: some View {
        ZStack {
            VisualEffectBlur(material: .hudWindow)
            ForelTheme.background.opacity(opacity)
        }
        .ignoresSafeArea()
    }
}

/// Small caps section header, e.g. "WATCHED FOLDERS".
struct SectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .textCase(.uppercase)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ForelTheme.secondaryText)
            .padding(.horizontal, 2)
    }
}

/// Pill badge, e.g. "ACTIVE" / "PAUSED".
struct StatusBadge: View {
    let active: Bool

    var body: some View {
        Text(active ? L10n.string("component_active") : L10n.string("component_paused"))
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(active ? ForelTheme.success : ForelTheme.danger)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Capsule().fill((active ? ForelTheme.success : ForelTheme.danger).opacity(0.16)))
    }
}

/// Translucent rounded surface used to group rows, matching the soft glass
/// cards in the reference design.
struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(ForelTheme.surface)
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.ultraThinMaterial.opacity(0.22))
                }
            )
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ForelTheme.surfaceBorder))
    }
}

/// Prominent banner shown in the quick panel when a new version is
/// available — filled orange surface so it reads at a glance instead of
/// blending in with the neutral glass cards around it.
struct UpdateAvailableBanner: View {
    let version: String?
    let isInstalling: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.white.opacity(0.22))
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.string("component_update_available"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(version.map { L10n.string("component_version", $0) } ?? L10n.string("component_new_version_available"))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .layoutPriority(1)

            Spacer(minLength: 6)

            Button(isInstalling ? L10n.string("component_installing") : L10n.string("component_download"), action: action)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.orange)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(.white))
                .disabled(isInstalling)
                .opacity(isInstalling ? 0.7 : 1)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [Color.orange, Color.orange.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.25)))
    }
}

/// A title/subtitle row with a trailing switch, e.g. "Watching".
struct ToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(ForelTheme.primaryText)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(ForelTheme.secondaryText)
            }
            Spacer()
            ForelSwitch(isOn: $isOn)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
    }
}

struct ForelSwitch: View {
    @Binding var isOn: Bool
    var compact: Bool = false

    private var width: CGFloat { compact ? 42 : 46 }
    private var height: CGFloat { compact ? 23 : 25 }
    private var knobSize: CGFloat { height - 5 }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Capsule()
                .fill(isOn ? ForelTheme.accent : ForelTheme.surfaceBorder.opacity(0.9))
                .frame(width: width, height: height)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: knobSize, height: knobSize)
                        .shadow(color: Color.black.opacity(0.25), radius: 1, y: 1)
                        .padding(.horizontal, 3)
                }
                // Only the switch animates. `withAnimation` around the toggle
                // animated everything the binding changes, such as the paused
                // banner above the rule list, and an animated List on
                // macOS 15 can loop AppKit's layout until it crashes (#105).
                .animation(.snappy(duration: 0.16), value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.string("enabled"))
        .accessibilityValue(isOn ? L10n.string("component_on") : L10n.string("component_off"))
        .accessibilityAddTraits(.isButton)
    }
}

/// A watched-folder row: icon, name, enabled switch — laid out like the
/// volume-mixer rows in the reference design.
struct QuickFolderRow: View {
    let folder: WatchedFolder
    @Binding var isOn: Bool
    var isBlocked = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isBlocked ? ForelTheme.secondaryText.opacity(0.08) : ForelTheme.accent.opacity(0.18))
                Image(systemName: "folder.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(isBlocked ? ForelTheme.secondaryText : ForelTheme.accent)
            }
            .frame(width: 26, height: 26)

            Text((folder.path as NSString).lastPathComponent)
                .font(.system(size: 13))
                .foregroundStyle(isBlocked ? ForelTheme.secondaryText : ForelTheme.primaryText)
                .lineLimit(1)

            Spacer()
            if isBlocked {
                Label(L10n.string("pro"), systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(ForelTheme.pro)
            }
            ForelSwitch(isOn: isBlocked ? .constant(false) : $isOn, compact: true)
                .disabled(isBlocked)
                .opacity(isBlocked ? 0.5 : 1)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 14)
        .help(isBlocked ? L10n.string("reorder_folders_activate_pro") : folder.path)
    }
}

/// A title row with a trailing segmented picker, used in Settings (e.g. "Theme").
struct PickerRow<Value: Hashable, Content: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder var options: Content

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13)).foregroundStyle(ForelTheme.primaryText)
            Spacer()
            Picker("", selection: $selection) { options }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 200)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
    }
}

/// A title/subtitle row with a trailing borderless action button, e.g.
/// "Check for updates now".
struct SettingsActionRow: View {
    let title: String
    let subtitle: String?
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(ForelTheme.primaryText)
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(ForelTheme.secondaryText)
                }
            }
            Spacer()
            Button(buttonTitle, action: action)
                .buttonStyle(.bordered)
                .tint(ForelTheme.accent)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
    }
}

/// Bordered pill footer action sized to fill equally with its siblings, used
/// by the menu-bar quick panel — mirrors how native macOS widgets (Control
/// Center, the Notification Center weather widget) lay out footer actions.
struct QuickPanelFooterButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 10, weight: .medium))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
        .foregroundStyle(ForelTheme.primaryText)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ForelTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ForelTheme.surfaceBorder))
    }
}

/// Borderless footer link, e.g. "Settings" / "Quit".
struct FooterLink: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage).font(.system(size: 11))
                Text(title).font(.system(size: 12))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(ForelTheme.secondaryText)
    }
}

/// Swatch picker for the app's accent colour presets, used in Settings.
struct AccentColorPicker: View {
    @Binding var selection: AccentPreset

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AccentPreset.allCases) { preset in
                swatch(preset)
            }
            Spacer(minLength: 0)
        }
    }

    private func swatch(_ preset: AccentPreset) -> some View {
        let isSelected = selection == preset
        return Button {
            selection = preset
        } label: {
            Circle()
                .fill(preset.color)
                .frame(width: 22, height: 22)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .overlay {
                    Circle().strokeBorder(isSelected ? Color.white : ForelTheme.surfaceBorder, lineWidth: isSelected ? 2 : 1)
                }
        }
        .buttonStyle(.plain)
        .help(preset.name)
    }
}

// MARK: - Shared brand mark

/// The small rounded Forel logo tile reused across the panel, settings and
/// main-window headers.
struct BrandMark: View {
    var size: CGFloat = 34

    var body: some View {
        Group {
            if let appIcon = AppIcons.appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Color.black)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Standard window header: brand mark + title/subtitle + optional trailing
/// content.
struct ViewHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    var systemImage: String?
    @ViewBuilder var trailing: Trailing

    init(title: String, subtitle: String, systemImage: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            if let systemImage {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ForelTheme.accent.opacity(0.18))
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ForelTheme.accent)
                }
                .frame(width: 34, height: 34)
            } else {
                BrandMark()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(ForelTheme.primaryText)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(ForelTheme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            trailing
                .layoutPriority(1)
        }
    }
}

extension ViewHeader where Trailing == EmptyView {
    init(title: String, subtitle: String, systemImage: String? = nil) {
        self.init(title: title, subtitle: subtitle, systemImage: systemImage) { EmptyView() }
    }
}

// MARK: - Button styles

/// Filled indigo accent button (primary call to action).
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(ForelTheme.accent.opacity(configuration.isPressed ? 0.7 : 1)))
            .contentShape(Capsule())
    }
}

/// Subtle translucent surface button (secondary action).
struct SecondaryButtonStyle: ButtonStyle {
    var role: ButtonRole? = nil

    func makeBody(configuration: Configuration) -> some View {
        let tint = role == .destructive ? ForelTheme.danger : ForelTheme.primaryText
        return configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(ForelTheme.surface))
            .overlay(Capsule().strokeBorder(ForelTheme.surfaceBorder))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}

/// Compact circular icon button.
struct IconButtonStyle: ButtonStyle {
    var role: ButtonRole? = nil
    /// Filled with the accent color, for a button that toggles an option on.
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        let tint = isOn ? Color.white : role == .destructive ? ForelTheme.danger : ForelTheme.secondaryText
        return configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(Circle().fill(isOn ? ForelTheme.accent : ForelTheme.surface))
            .overlay(Circle().strokeBorder(isOn ? Color.clear : ForelTheme.surfaceBorder))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Circle())
    }
}

// MARK: - Inputs

/// Dark glass text field matching the surface styling.
struct GlassField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(ForelTheme.primaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ForelTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ForelTheme.surfaceBorder))
    }
}

/// A folder path field with a "Choose…" button opening the native macOS
/// Finder directory picker, and an editable text field underneath so paths
/// with tokens (e.g. `/Volumes/Archive/{year}/{month}`) can be typed.
/// Used everywhere a folder is selected.
struct FolderField: View {
    let placeholder: String
    @Binding var path: String
    /// Shown under the field only while the user is typing in it.
    var hint: String? = nil
    @FocusState private var isEditing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(ForelTheme.secondaryText)
                    TextField(placeholder, text: $path)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(ForelTheme.primaryText)
                        .lineLimit(1)
                        .focused($isEditing)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ForelTheme.surface))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ForelTheme.surfaceBorder))

                Button(L10n.string("choose"), action: choose).buttonStyle(SecondaryButtonStyle())
            }

            if let hint, isEditing {
                Text(hint)
                    .font(.system(size: 10))
                    .foregroundStyle(ForelTheme.secondaryText)
                    .padding(.leading, 10)
            }
        }
    }

    private func choose() {
        let chosen = FolderPicker.choose(startingAt: path)
        if let chosen { path = chosen }
    }
}

/// Native macOS Finder directory picker, shared by every folder selection.
enum FolderPicker {
    @MainActor
    static func choose(startingAt path: String? = nil) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.string("component_choose")
        if let path, !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: path)
        }
        guard panel.runModal() == .OK, let path = panel.url?.path else { return nil }
        // A share picked through "Network" while already connected comes back
        // as its temporary second mount (/Volumes/<name>-1): keep the first.
        return VolumePaths.canonical(path)
    }
}

/// Visual picker for the 7 macOS Finder colour labels, shown as colour
/// swatches instead of a free-text field. Binds to the capitalised colour
/// name ("Red", "Blue", …); empty string means "no label".
struct ColorLabelPicker: View {
    @Binding var selection: String
    var allowNone: Bool = true

    /// Approximation of the macOS Finder label colours. The names are stored
    /// in rules as is; `FinderTags.displayName(forColor:)` gives the one to show.
    static let colors: [(name: String, color: Color)] = [
        ("Red", .red),
        ("Orange", .orange),
        ("Yellow", .yellow),
        ("Green", .green),
        ("Blue", .blue),
        ("Purple", .purple),
        ("Gray", .gray),
    ]

    var body: some View {
        HStack(spacing: 8) {
            if allowNone {
                swatch(name: "", color: nil)
            }
            ForEach(Self.colors, id: \.name) { item in
                swatch(name: item.name, color: item.color)
            }
            Spacer(minLength: 0)
        }
    }

    private func swatch(name: String, color: Color?) -> some View {
        let isSelected = selection.lowercased() == name.lowercased()
        return Button {
            selection = name
        } label: {
            Circle()
                .fill(color ?? ForelTheme.surface)
                .frame(width: 22, height: 22)
                .overlay {
                    if color == nil {
                        Image(systemName: "slash.circle").font(.system(size: 12)).foregroundStyle(ForelTheme.secondaryText)
                    } else if isSelected {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .overlay {
                    Circle().strokeBorder(isSelected ? Color.white : ForelTheme.surfaceBorder, lineWidth: isSelected ? 2 : 1)
                }
        }
        .buttonStyle(.plain)
        .help(name.isEmpty ? L10n.string("color_no_label") : FinderTags.displayName(forColor: name))
    }
}
