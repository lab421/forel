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

// Illustrations of the welcome sheet. Everything is drawn from SF Symbols
// and simple shapes, and holds still when Reduce Motion is on.

/// The colour each recipe is drawn in.
extension OnboardingRecipeStyle {
    static let invoices = OnboardingRecipeStyle(symbol: "doc.richtext", color: .orange)
    static let screenshots = OnboardingRecipeStyle(symbol: "camera.viewfinder", color: .teal)
    static let downloads = OnboardingRecipeStyle(symbol: "square.grid.2x2", color: .purple)
    static let installers = OnboardingRecipeStyle(symbol: "shippingbox", color: .green)
}

struct OnboardingRecipeStyle {
    let symbol: String
    let color: Color
}

// MARK: - Welcome hero

/// A loose pile of files that floats for a moment, then flies, one after the
/// other, into the folder it belongs to; each folder gives a little squish as
/// a file lands. Loops.
struct SortingHeroAnimation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let loop: Double = 8

    private struct Item {
        let symbol: String
        let bin: Int
        let start: CGPoint
        let phase: Double
    }

    private static let bins: [OnboardingRecipeStyle] = [.invoices, .screenshots, .downloads]

    private static let items: [Item] = [
        Item(symbol: "doc.richtext", bin: 0, start: CGPoint(x: 0.36, y: 0.24), phase: 0.0),
        Item(symbol: "photo", bin: 1, start: CGPoint(x: 0.52, y: 0.14), phase: 1.3),
        Item(symbol: "doc.zipper", bin: 2, start: CGPoint(x: 0.64, y: 0.3), phase: 2.1),
        Item(symbol: "doc.text", bin: 0, start: CGPoint(x: 0.44, y: 0.38), phase: 3.4),
        Item(symbol: "film", bin: 2, start: CGPoint(x: 0.58, y: 0.44), phase: 4.2),
        Item(symbol: "photo", bin: 1, start: CGPoint(x: 0.3, y: 0.42), phase: 5.0),
        Item(symbol: "music.note", bin: 2, start: CGPoint(x: 0.7, y: 0.16), phase: 5.9),
    ]

    private static let flyStart = 0.28
    private static let flyStagger = 0.065
    private static let flyDuration = 0.15

    private static func arrival(_ index: Int) -> Double {
        flyStart + flyStagger * Double(index) + flyDuration
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let t = reduceMotion ? 0 : seconds.truncatingRemainder(dividingBy: Self.loop) / Self.loop
            GeometryReader { geometry in
                let size = geometry.size
                ZStack {
                    ForEach(Self.bins.indices, id: \.self) { bin in
                        folder(bin, t: t)
                            .position(binPosition(bin, in: size))
                    }
                    ForEach(Self.items.indices, id: \.self) { index in
                        file(index, t: t, seconds: reduceMotion ? 0 : seconds, size: size)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func binPosition(_ bin: Int, in size: CGSize) -> CGPoint {
        CGPoint(x: size.width * (0.22 + 0.28 * CGFloat(bin)), y: size.height * 0.78)
    }

    private func folder(_ bin: Int, t: Double) -> some View {
        let style = Self.bins[bin]
        // Every file landing in this folder makes it squish briefly.
        let bump = Self.items.indices
            .filter { Self.items[$0].bin == bin }
            .map { pulse(t - Self.arrival($0), length: 0.07) }
            .reduce(0, +)
        return ZStack {
            Image(systemName: "folder.fill")
                .font(.system(size: 64))
                .foregroundStyle(style.color.gradient)
            Image(systemName: style.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .offset(y: 4)
        }
        .scaleEffect(x: 1 + 0.14 * bump, y: 1 - 0.1 * bump, anchor: .bottom)
        .shadow(color: style.color.opacity(0.25 + 0.3 * bump), radius: 10 + 8 * bump, y: 4)
    }

    @ViewBuilder
    private func file(_ index: Int, t: Double, seconds: Double, size: CGSize) -> some View {
        let item = Self.items[index]
        let style = Self.bins[item.bin]
        let begin = Self.flyStart + Self.flyStagger * Double(index)
        let progress = min(max((t - begin) / Self.flyDuration, 0), 1)
        // Before taking off, each file floats on its own slow wave.
        let float = CGSize(width: 5 * sin(seconds * 1.1 + item.phase), height: 7 * cos(seconds * 0.9 + item.phase))
        let start = CGPoint(x: item.start.x * size.width + float.width, y: item.start.y * size.height + float.height)
        let end = binPosition(item.bin, in: size)
        let eased = springEase(progress)
        // An arc through a point above the line between start and folder.
        let control = CGPoint(x: (start.x + end.x) / 2, y: min(start.y, end.y) - size.height * 0.22)
        let position = bezier(start, control, end, eased)
        // Files come back once all have landed, ready for the next loop.
        let returning = min(max((t - 0.9) / 0.08, 0), 1)
        let inFolder = progress >= 1 && returning == 0
        let opacity = progress >= 1 ? returning : 1 - max(0, (progress - 0.8) / 0.2)

        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.background)
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            Image(systemName: item.symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(style.color)
        }
        .frame(width: 42, height: 50)
        .rotationEffect(.degrees(progress > 0 ? 0 : 8 * sin(seconds * 0.7 + item.phase)))
        .scaleEffect(1 - 0.55 * eased)
        .opacity(inFolder ? 0 : opacity)
        .position(progress >= 1 ? start : position)
    }

    /// A spring that slightly overshoots before settling, for 0...1.
    private func springEase(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        return 1 - exp(-5.5 * x) * cos(9 * x)
    }

    /// A smooth hump lasting `length` after `x` reaches 0.
    private func pulse(_ x: Double, length: Double) -> Double {
        guard x > 0, x < length else { return 0 }
        return sin(x / length * .pi)
    }

    private func bezier(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        return CGPoint(
            x: u * u * p0.x + 2 * u * t * p1.x + t * t * p2.x,
            y: u * u * p0.y + 2 * u * t * p1.y + t * t * p2.y
        )
    }
}

// MARK: - Recipe thumbnails

/// The looping miniature on each recipe card.
struct RecipeThumbnail: View {
    let recipe: OnboardingRecipe
    var isActive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(recipe.style.color.opacity(0.12))
            if reduceMotion || !isActive {
                content(phase: 0)
            } else {
                PhaseAnimator([0, 1, 2, 3]) { phase in
                    content(phase: phase)
                } animation: { phase in
                    switch phase {
                    case 1: .easeInOut(duration: 0.9)
                    case 2: .spring(response: 0.55, dampingFraction: 0.6)
                    case 3: .easeInOut(duration: 0.5).delay(0.6)
                    default: .easeOut(duration: 0.4).delay(0.5)
                    }
                }
            }
        }
        .frame(width: 86, height: 68)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func content(phase: Int) -> some View {
        switch recipe {
        case .invoices: invoice(phase)
        case .screenshots: screenshot(phase)
        case .downloadsByKind: downloads(phase)
        case .archivesAndInstallers: installer(phase)
        }
    }

    private var folderIcon: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: 26))
            .foregroundStyle(recipe.style.color.gradient)
    }

    /// A line of text recognition sweeps the invoice, which then drops into
    /// its folder.
    private func invoice(_ phase: Int) -> some View {
        ZStack {
            folderIcon
                .offset(x: 22, y: 14)
                .scaleEffect(phase == 2 ? 1.12 : 1)
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.background)
                    .frame(width: 28, height: 36)
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(0..<4, id: \.self) { line in
                        Capsule().fill(Color.secondary.opacity(0.35)).frame(width: line == 0 ? 12 : 18, height: 2)
                    }
                }
                Capsule()
                    .fill(recipe.style.color)
                    .frame(width: 26, height: 2)
                    .shadow(color: recipe.style.color, radius: 3)
                    .offset(y: phase == 1 ? 14 : -14)
                    .opacity(phase == 1 ? 1 : 0)
            }
            .offset(x: phase >= 2 ? 22 : -14, y: phase >= 2 ? 10 : -4)
            .scaleEffect(phase >= 2 ? 0.35 : 1)
            .opacity(phase >= 2 ? 0 : 1)
        }
    }

    /// A screen flashes as a screenshot is taken, which shrinks into the
    /// month's folder.
    private func screenshot(_ phase: Int) -> some View {
        ZStack {
            folderIcon
                .overlay(
                    Text(verbatim: "11")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .offset(y: 2)
                )
                .offset(x: 22, y: 14)
                .scaleEffect(phase == 2 ? 1.12 : 1)
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: [.teal.opacity(0.7), .blue.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 40, height: 28)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.white)
                    .frame(width: 40, height: 28)
                    .opacity(phase == 1 ? 0.9 : 0)
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .offset(x: phase >= 2 ? 22 : -10, y: phase >= 2 ? 10 : -6)
            .scaleEffect(phase >= 2 ? 0.3 : 1)
            .opacity(phase >= 2 ? 0 : 1)
        }
    }

    /// An app pops out of its archive and flies into Applications, while the
    /// emptied archive fades away to the Trash.
    private func installer(_ phase: Int) -> some View {
        ZStack {
            Image(systemName: "folder.fill")
                .font(.system(size: 26))
                .foregroundStyle(recipe.style.color.gradient)
                .overlay(
                    Image(systemName: "app.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(y: 2)
                )
                .offset(x: 22, y: 14)
                .scaleEffect(phase == 2 ? 1.12 : 1)
            Image(systemName: "doc.zipper")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(recipe.style.color)
                .offset(x: -16, y: 6)
                .scaleEffect(phase == 1 ? 1.1 : 1)
                .opacity(phase >= 2 ? 0 : 1)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [.green.opacity(0.85), .teal.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                .frame(width: 20, height: 20)
                .overlay(Image(systemName: "sparkles").font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                .offset(x: phase >= 2 ? 22 : -16, y: phase == 0 ? 6 : (phase == 1 ? -16 : 10))
                .scaleEffect(phase == 0 ? 0.3 : (phase >= 2 ? 0.4 : 1))
                .opacity(phase == 0 || phase >= 2 ? 0 : 1)
        }
    }

    /// Scattered downloads gather into a tidy grid.
    private func downloads(_ phase: Int) -> some View {
        let symbols = ["photo", "doc.zipper", "film", "doc.text"]
        let scattered: [CGSize] = [CGSize(width: -24, height: -14), CGSize(width: 18, height: -20), CGSize(width: -8, height: 16), CGSize(width: 26, height: 12)]
        let angles: [Double] = [-18, 14, 22, -10]
        let tidy = phase == 1 || phase == 2
        return ZStack {
            ForEach(symbols.indices, id: \.self) { index in
                let grid = CGSize(width: index % 2 == 0 ? -13 : 13, height: index < 2 ? -12 : 12)
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(.background)
                        .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
                    Image(systemName: symbols[index])
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(recipe.style.color)
                }
                .frame(width: 22, height: 20)
                .rotationEffect(.degrees(tidy ? 0 : angles[index]))
                .offset(tidy ? grid : scattered[index])
            }
        }
    }
}

extension OnboardingRecipe {
    var style: OnboardingRecipeStyle {
        switch self {
        case .invoices: .invoices
        case .screenshots: .screenshots
        case .downloadsByKind: .downloads
        case .archivesAndInstallers: .installers
        }
    }
}

// MARK: - Success

/// A check mark drawn into a circle that springs in, with a soft ripple.
struct SuccessMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(ForelTheme.success.opacity(0.35), lineWidth: 2)
                .scaleEffect(shown ? 1.6 : 0.8)
                .opacity(shown ? 0 : 1)
            Circle()
                .fill(ForelTheme.success.gradient)
                .scaleEffect(shown ? 1 : 0.4)
            CheckShape()
                .trim(from: 0, to: shown ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                .padding(22)
        }
        .frame(width: 84, height: 84)
        .onAppear {
            if reduceMotion {
                shown = true
            } else {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.55)) { shown = true }
            }
        }
        .accessibilityHidden(true)
    }

    private struct CheckShape: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.12))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12))
            return path
        }
    }
}

/// Rings that pulse outward while folders are being read.
struct ScanningPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { ring in
                    let p = reduceMotion ? 0.5 : (t / 2.4 + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(ForelTheme.accent.opacity(0.5 * (1 - p)), lineWidth: 2)
                        .scaleEffect(0.4 + 0.9 * p)
                }
                Image(systemName: "folder.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(ForelTheme.accent.gradient)
                    .scaleEffect(reduceMotion ? 1 : 1 + 0.04 * sin(t * 2.6))
            }
        }
        .frame(width: 120, height: 120)
        .accessibilityHidden(true)
    }
}
