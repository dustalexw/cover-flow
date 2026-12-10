import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - Themes

/// How the Cover Flow carousel is dressed. Standard is the original look (the app's own
/// theme with a tint from the cover). Responsive takes all of its colors from the album in
/// the centre. The color themes are fixed palettes. The collection themes (Sleek, Minimal,
/// Realistic) stand the records, CDs and tapes on a shelf so the carousel reads as a
/// physical collection.
enum CoverFlowTheme: String, CaseIterable, Identifiable {
    case standard, responsive
    case midnight, paper, ember, ocean, forest, rose
    case sleek, minimal, realistic

    static let defaultsKey = "coverFlow.theme"

    enum Kind: CaseIterable { case automatic, color, collection }

    var id: String { rawValue }

    var kind: Kind {
        switch self {
        case .standard, .responsive: return .automatic
        case .midnight, .paper, .ember, .ocean, .forest, .rose: return .color
        case .sleek, .minimal, .realistic: return .collection
        }
    }

    static func themes(_ kind: Kind) -> [CoverFlowTheme] { allCases.filter { $0.kind == kind } }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .responsive: return "Responsive"
        case .midnight: return "Midnight"
        case .paper: return "Paper"
        case .ember: return "Ember"
        case .ocean: return "Ocean"
        case .forest: return "Forest"
        case .rose: return "Rose"
        case .sleek: return "Sleek"
        case .minimal: return "Minimal"
        case .realistic: return "Realistic"
        }
    }

    var summary: String {
        switch self {
        case .standard: return "Follows the app’s theme, with a quiet tint from the cover."
        case .responsive: return "Background, text and controls take their colors from the album in the centre."
        case .midnight: return "Deep navy with a cool blue accent."
        case .paper: return "Warm off-white with ink-brown text."
        case .ember: return "Dark red-brown with an orange glow."
        case .ocean: return "Deep teal with a sea-green accent."
        case .forest: return "Dark green with a leaf-green accent."
        case .rose: return "Soft pink with a deep rose accent."
        case .sleek: return "Records, CDs and tapes on a glossy black shelf, with a deep reflection."
        case .minimal: return "Records, CDs and tapes on a plain white shelf. No reflection or texture."
        case .realistic: return "Records, CDs and tapes on a lamp-lit walnut shelf against a plaster wall."
        }
    }

    var symbol: String {
        switch self {
        case .standard: return "circle.lefthalf.filled"
        case .responsive: return "wand.and.stars"
        case .sleek: return "sparkles"
        case .minimal: return "square"
        case .realistic: return "books.vertical"
        default: return "paintpalette"
        }
    }

    /// How strongly covers are mirrored below themselves: glossy black reflects most,
    /// a plain or wooden shelf not at all.
    var reflection: Double {
        switch self {
        case .sleek: return 1.8
        case .minimal, .realistic: return 0
        default: return 1
        }
    }

    /// The collection themes draw a shelf for the covers to stand on.
    var hasShelf: Bool { kind == .collection }

    var next: CoverFlowTheme {
        let all = CoverFlowTheme.allCases
        let i = all.firstIndex(of: self) ?? 0
        return all[(i + 1) % all.count]
    }
}

// MARK: - Colors

typealias ThemeRGB = AlbumDetailPalette.RGB

extension AlbumDetailPalette.RGB {
    init(_ hex: UInt32) {
        self.init(r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255, b: Double(hex & 0xFF) / 255)
    }
}

/// The resolved colors of a theme: a background running from `top` to `bottom`, and text
/// and accent colors that keep readable contrast against both ends.
struct CoverFlowThemeColors: Equatable {
    let top: ThemeRGB
    let bottom: ThemeRGB
    let foreground: ThemeRGB
    let accent: ThemeRGB

    init(top: ThemeRGB, bottom: ThemeRGB, foreground: ThemeRGB, accent: ThemeRGB) {
        self.top = top
        self.bottom = bottom
        // Check each color against the background end it contrasts with least.
        func worst(_ color: ThemeRGB) -> ThemeRGB { color.contrast(with: top) < color.contrast(with: bottom) ? top : bottom }
        let text = foreground.readable(on: worst(foreground), minimum: 4.5)
        self.foreground = text.readable(on: worst(text), minimum: 4.5)
        let tint = accent.readable(on: worst(accent), minimum: 3)
        self.accent = tint.readable(on: worst(tint), minimum: 3)
    }

    var scheme: ColorScheme { (top.luminance + bottom.luminance) / 2 < 0.3 ? .dark : .light }

    /// Text on an accent-filled control (the play button, the selected size).
    var onAccent: ThemeRGB {
        ThemeRGB.white.contrast(with: accent) >= ThemeRGB.black.contrast(with: accent) ? .white : ThemeRGB(0x111111)
    }

    var themeAccent: ThemeAccent { ThemeAccent(accent: accent.color, onAccent: onAccent.color) }

    /// Fixed palettes. nil for Standard and Responsive, which depend on the app theme or the cover.
    static func fixed(_ theme: CoverFlowTheme) -> CoverFlowThemeColors? {
        switch theme {
        case .standard, .responsive: return nil
        case .midnight: return .init(top: ThemeRGB(0x16203A), bottom: ThemeRGB(0x070A12), foreground: ThemeRGB(0xE8ECF6), accent: ThemeRGB(0x86AEFF))
        case .paper: return .init(top: ThemeRGB(0xF6F1E6), bottom: ThemeRGB(0xE6DDCB), foreground: ThemeRGB(0x2A241C), accent: ThemeRGB(0x8A4B1F))
        case .ember: return .init(top: ThemeRGB(0x34130C), bottom: ThemeRGB(0x120605), foreground: ThemeRGB(0xF7E7DD), accent: ThemeRGB(0xFF8E52))
        case .ocean: return .init(top: ThemeRGB(0x0D313B), bottom: ThemeRGB(0x04141A), foreground: ThemeRGB(0xE0F4F6), accent: ThemeRGB(0x52D6C8))
        case .forest: return .init(top: ThemeRGB(0x182C20), bottom: ThemeRGB(0x08110C), foreground: ThemeRGB(0xE5F0E7), accent: ThemeRGB(0x92D17F))
        case .rose: return .init(top: ThemeRGB(0xF8E7EA), bottom: ThemeRGB(0xEACFD5), foreground: ThemeRGB(0x3A1E26), accent: ThemeRGB(0xB0385A))
        case .sleek: return .init(top: ThemeRGB(0x1D1E22), bottom: ThemeRGB(0x060607), foreground: ThemeRGB(0xF2F2F4), accent: ThemeRGB(0xD9DEE6))
        case .minimal: return .init(top: ThemeRGB(0xF7F7F5), bottom: ThemeRGB(0xF7F7F5), foreground: ThemeRGB(0x141414), accent: ThemeRGB(0x141414))
        case .realistic: return .init(top: ThemeRGB(0x3B2A1F), bottom: ThemeRGB(0x17100B), foreground: ThemeRGB(0xF4EADB), accent: ThemeRGB(0xE2AA5C))
        }
    }

    /// Responsive: the cover's dominant edge color becomes the background (deepening toward
    /// the bottom), with its most characteristic saturated color as the accent.
    static func responsive(_ palette: AlbumDetailPalette) -> CoverFlowThemeColors {
        let base = palette.background
        let deeper = base.mixed(with: .black, amount: base.luminance > 0.5 ? 0.12 : 0.38)
        return CoverFlowThemeColors(top: base, bottom: deeper, foreground: palette.foreground, accent: palette.accent)
    }
}

// MARK: - Accent in the environment

/// Lets a themed window recolor the shared controls (sliders, play button, toggles)
/// without each one knowing about themes. nil keeps the app's own accent.
struct ThemeAccent {
    let accent: Color
    let onAccent: Color
}

private struct ThemeAccentKey: EnvironmentKey {
    static let defaultValue: ThemeAccent? = nil
}

extension EnvironmentValues {
    var themeAccent: ThemeAccent? {
        get { self[ThemeAccentKey.self] }
        set { self[ThemeAccentKey.self] = newValue }
    }
}

#if os(macOS)
extension Palette {
    static func accent(_ s: ColorScheme, _ theme: ThemeAccent?) -> Color { theme?.accent ?? accent(s) }
    static func onAccent(_ s: ColorScheme, _ theme: ThemeAccent?) -> Color { theme?.onAccent ?? onAccent(s) }
}
#endif
// MARK: - Backgrounds

/// The wall behind the carousel; runs up under the see-through toolbar.
struct CoverFlowThemeWall: View {
    let theme: CoverFlowTheme
    let colors: CoverFlowThemeColors

    var body: some View {
        GeometryReader { geo in
            let reach = max(geo.size.width, geo.size.height)
            ZStack {
                switch theme {
                case .minimal:
                    colors.top.color
                case .realistic:
                    LinearGradient(colors: [Color(red: 0.25, green: 0.18, blue: 0.13), Color(red: 0.10, green: 0.07, blue: 0.05)],
                                   startPoint: .top, endPoint: .bottom)
                    PlasterTexture().opacity(0.5)
                    // Lamp light from above.
                    RadialGradient(colors: [Color(red: 1, green: 0.84, blue: 0.6).opacity(0.26), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.02), startRadius: 0, endRadius: reach * 0.75)
                    RadialGradient(colors: [.clear, Color.black.opacity(0.5)], center: .center,
                                   startRadius: min(geo.size.width, geo.size.height) * 0.4, endRadius: reach * 0.85)
                case .sleek:
                    LinearGradient(colors: [colors.top.color, colors.bottom.color], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [Color.white.opacity(0.07), .clear], center: UnitPoint(x: 0.5, y: 0.3),
                                   startRadius: 0, endRadius: reach * 0.6)
                default:
                    LinearGradient(colors: [colors.top.color, colors.bottom.color], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [colors.accent.color.opacity(colors.scheme == .dark ? 0.16 : 0.12), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.25), startRadius: 0, endRadius: reach * 0.7)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeInOut(duration: 0.9), value: colors)
    }
}

/// The shelf the covers stand on, drawn with its top edge at y = 0 of this view's frame.
/// Nothing for the themes without one.
struct CoverFlowThemeShelf: View {
    let theme: CoverFlowTheme
    let colors: CoverFlowThemeColors
    /// Front-cover size: the shelf scales with it.
    let coverSize: CGFloat

    var body: some View {
        switch theme {
        case .sleek:
            VStack(spacing: 0) {
                // Lit front edge, brightest in the middle.
                LinearGradient(colors: [.clear, Color.white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1)
                LinearGradient(stops: [.init(color: Color.white.opacity(0.05), location: 0),
                                       .init(color: Color.black.opacity(0.35), location: 0.6),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: coverSize * 0.5)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        case .minimal:
            colors.foreground.color.opacity(0.85)
                .frame(height: 1.5)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        case .realistic:
            let depth = min(26, max(10, coverSize * 0.05))
            let front = min(30, max(12, coverSize * 0.06))
            VStack(spacing: 0) {
                // The top, seen slightly from above, then the front edge and its shadow on the wall.
                WoodGrain(base: Color(red: 0.50, green: 0.32, blue: 0.19), seed: 3)
                    .overlay(LinearGradient(colors: [Color.black.opacity(0.35), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom))
                    .frame(height: depth)
                WoodGrain(base: Color(red: 0.36, green: 0.22, blue: 0.12), seed: 11)
                    .overlay(alignment: .top) { Color(red: 1, green: 0.86, blue: 0.66).opacity(0.35).frame(height: 1) }
                    .overlay(LinearGradient(colors: [.clear, Color.black.opacity(0.35)], startPoint: .top, endPoint: .bottom))
                    .frame(height: front)
                LinearGradient(colors: [Color.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: front * 2.5)
            }
            .offset(y: -depth * 0.55)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        default:
            EmptyView()
        }
    }
}

/// How strongly covers reflect, set by the theme (1 is the standard reflection).
private struct CoverReflectionKey: EnvironmentKey {
    static let defaultValue: Double = 1
}

/// Covers shrink toward their bottom edge, so the side stacks stand on the shelf too.
private struct CoversStandOnShelfKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var coverReflection: Double {
        get { self[CoverReflectionKey.self] }
        set { self[CoverReflectionKey.self] = newValue }
    }
    var coversStandOnShelf: Bool {
        get { self[CoversStandOnShelfKey.self] }
        set { self[CoversStandOnShelfKey.self] = newValue }
    }
}

private struct PlasterTexture: View {
    var body: some View {
        Canvas { ctx, size in
            var rng = SeededRandom(seed: 7)
            let count = Int(min(6000, size.width * size.height / 140))
            for _ in 0..<count {
                let x = CGFloat(rng.next()) * size.width, y = CGFloat(rng.next()) * size.height
                let light = rng.next() > 0.5
                ctx.fill(Path(CGRect(x: x, y: y, width: 1.2, height: 1.2)),
                         with: .color(light ? Color.white.opacity(0.05) : Color.black.opacity(0.10)))
            }
        }
        .drawingGroup()
    }
}

/// Long, gently wandering grain lines over a base color.
struct WoodGrain: View {
    let base: Color
    let seed: UInt64

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
            var rng = SeededRandom(seed: seed)
            let lines = max(4, Int(size.height / 2.2))
            for i in 0..<lines {
                let y0 = (Double(i) + rng.next()) * size.height / Double(lines)
                let amplitude = 0.6 + rng.next() * 1.6
                let wavelength = 120 + rng.next() * 260
                let phase = rng.next() * .pi * 2
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y0))
                var x = 0.0
                while x <= size.width {
                    path.addLine(to: CGPoint(x: x, y: y0 + amplitude * sin(x / wavelength * .pi * 2 + phase)))
                    x += 6
                }
                let dark = rng.next() > 0.35
                ctx.stroke(path, with: .color(dark ? Color.black.opacity(0.10 + rng.next() * 0.14) : Color.white.opacity(0.05)),
                           lineWidth: 0.6 + rng.next() * 0.9)
            }
        }
        .drawingGroup()
    }
}

/// Deterministic noise so textures don't shimmer between redraws.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state % 1_000_000) / 1_000_000
    }
}

// MARK: - Choosing a theme

/// The theme choices, grouped, for the toolbar, View menu and Settings.
struct CoverFlowThemePicker: View {
    @Binding var theme: CoverFlowTheme

    var body: some View {
        Picker("Cover Flow Theme", selection: $theme) {
            ForEach(CoverFlowTheme.themes(.automatic)) { Text($0.title).tag($0) }
            Section("Colors") {
                ForEach(CoverFlowTheme.themes(.color)) { Text($0.title).tag($0) }
            }
            Section("Collection") {
                ForEach(CoverFlowTheme.themes(.collection)) { Text($0.title).tag($0) }
            }
        }
    }
}

/// Toolbar button that opens the theme list.
struct CoverFlowThemeMenu: View {
    @AppStorage(CoverFlowTheme.defaultsKey) private var theme: CoverFlowTheme = .standard

    var body: some View {
        Menu {
            CoverFlowThemePicker(theme: $theme)
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            Image(systemName: "paintpalette")
        }
        .menuIndicator(.hidden)
        .help("Cover Flow theme: \(theme.title). \(theme.summary) Press T in Cover Flow to try the next one.")
        .accessibilityLabel("Cover Flow theme")
        .accessibilityValue(theme.title)
    }
}
