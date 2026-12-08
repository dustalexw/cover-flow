import SwiftUI
import AppKit

// MARK: - Themes

/// How the Album View window is dressed. Standard is the original look (the app's own
/// theme with a tint from the cover). Responsive takes all of its colors from the playing
/// cover. The color themes are fixed palettes. The collection themes (Sleek, Minimal,
/// Realistic) show the playing album as the record, CD or tape it is shelved as, standing
/// among the spines of its neighbors in the library.
enum AlbumViewTheme: String, CaseIterable, Identifiable {
    case standard, responsive
    case midnight, paper, ember, ocean, forest, rose
    case sleek, minimal, realistic

    static let defaultsKey = "albumView.theme"

    enum Kind: CaseIterable { case automatic, color, collection }

    var id: String { rawValue }

    var kind: Kind {
        switch self {
        case .standard, .responsive: return .automatic
        case .midnight, .paper, .ember, .ocean, .forest, .rose: return .color
        case .sleek, .minimal, .realistic: return .collection
        }
    }

    static func themes(_ kind: Kind) -> [AlbumViewTheme] { allCases.filter { $0.kind == kind } }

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
        case .responsive: return "Background, text and controls take their colors from the playing cover."
        case .midnight: return "Deep navy with a cool blue accent."
        case .paper: return "Warm off-white with ink-brown text."
        case .ember: return "Dark red-brown with an orange glow."
        case .ocean: return "Deep teal with a sea-green accent."
        case .forest: return "Dark green with a leaf-green accent."
        case .rose: return "Soft pink with a deep rose accent."
        case .sleek: return "The record, CD or tape on a glossy black shelf among its neighbors, with a reflection."
        case .minimal: return "The record, CD or tape on a plain white shelf among flat spines. No shadows or texture."
        case .realistic: return "The record, CD or tape on a lamp-lit wooden shelf among the spines of your collection."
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

    /// Collection themes stage the album as physical media instead of a flat cover.
    var showsPhysicalMedia: Bool { kind == .collection }

    /// Generated immersive scenes extend the cover across the whole window, which would hide
    /// a theme's own background, so they only run where the background follows the cover.
    var allowsImmersiveScene: Bool { self == .standard || self == .responsive }

    var next: AlbumViewTheme {
        let all = AlbumViewTheme.allCases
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
struct AlbumViewThemeColors: Equatable {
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
    static func fixed(_ theme: AlbumViewTheme) -> AlbumViewThemeColors? {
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
    static func responsive(_ palette: AlbumDetailPalette) -> AlbumViewThemeColors {
        let base = palette.background
        let deeper = base.mixed(with: .black, amount: base.luminance > 0.5 ? 0.12 : 0.38)
        return AlbumViewThemeColors(top: base, bottom: deeper, foreground: palette.foreground, accent: palette.accent)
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

extension Palette {
    static func accent(_ s: ColorScheme, _ theme: ThemeAccent?) -> Color { theme?.accent ?? accent(s) }
    static func onAccent(_ s: ColorScheme, _ theme: ThemeAccent?) -> Color { theme?.onAccent ?? onAccent(s) }
}

// MARK: - Backgrounds

/// The window background for every theme except Standard (which keeps TintBackground).
/// `floorY` is where the shelf top sits in the collection themes.
struct AlbumViewThemeBackground: View {
    let theme: AlbumViewTheme
    let colors: AlbumViewThemeColors
    let floorY: CGFloat

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                switch theme {
                case .sleek:
                    SleekRoom(colors: colors, floorY: floorY, size: size)
                case .minimal:
                    MinimalRoom(colors: colors, floorY: floorY, size: size)
                case .realistic:
                    RealisticRoom(floorY: floorY, size: size)
                default:
                    LinearGradient(colors: [colors.top.color, colors.bottom.color], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [colors.accent.color.opacity(colors.scheme == .dark ? 0.16 : 0.12), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.2), startRadius: 0, endRadius: max(size.width, size.height) * 0.7)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeInOut(duration: 0.9), value: colors)
    }
}

/// Graphite wall, a polished black shelf with a thin lit edge.
private struct SleekRoom: View {
    let colors: AlbumViewThemeColors
    let floorY: CGFloat
    let size: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [colors.top.color, colors.bottom.color], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.white.opacity(0.07), .clear], center: UnitPoint(x: 0.5, y: 0.25),
                           startRadius: 0, endRadius: max(size.width, size.height) * 0.6)
            // The shelf: a glossy plane fading into the dark.
            LinearGradient(stops: [.init(color: Color(white: 0.10), location: 0),
                                   .init(color: Color(white: 0.035), location: 0.5),
                                   .init(color: Color(white: 0.02), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: size.width, height: max(0, size.height - floorY))
                .offset(y: floorY)
            // Lit front edge, brightest in the middle.
            LinearGradient(colors: [.clear, Color.white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: size.width, height: 1)
                .offset(y: floorY)
        }
    }
}

/// A plain wall and a hairline shelf.
private struct MinimalRoom: View {
    let colors: AlbumViewThemeColors
    let floorY: CGFloat
    let size: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            colors.top.color
            colors.foreground.color.opacity(0.85)
                .frame(width: size.width, height: 1.5)
                .offset(y: floorY)
        }
    }
}

/// A plaster wall under a warm lamp, a walnut shelf with grain, and the shelf's shadow.
private struct RealisticRoom: View {
    let floorY: CGFloat
    let size: CGSize

    private var shelfDepth: CGFloat { min(26, max(10, size.height * 0.025)) }
    private var shelfFront: CGFloat { min(30, max(12, size.height * 0.03)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.25, green: 0.18, blue: 0.13), Color(red: 0.10, green: 0.07, blue: 0.05)],
                           startPoint: .top, endPoint: .bottom)
            PlasterTexture().opacity(0.5)
            // Lamp light from above.
            RadialGradient(colors: [Color(red: 1, green: 0.84, blue: 0.6).opacity(0.26), .clear],
                           center: UnitPoint(x: 0.5, y: 0.02), startRadius: 0, endRadius: max(size.width, size.height) * 0.75)
            // Shelf top, seen slightly from above, then its front edge.
            WoodGrain(base: Color(red: 0.50, green: 0.32, blue: 0.19), seed: 3)
                .overlay(LinearGradient(colors: [Color.black.opacity(0.35), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom))
                .frame(width: size.width, height: shelfDepth)
                .offset(y: floorY - shelfDepth * 0.55)
            WoodGrain(base: Color(red: 0.36, green: 0.22, blue: 0.12), seed: 11)
                .overlay(alignment: .top) { Color(red: 1, green: 0.86, blue: 0.66).opacity(0.35).frame(height: 1) }
                .overlay(LinearGradient(colors: [.clear, Color.black.opacity(0.35)], startPoint: .top, endPoint: .bottom))
                .frame(width: size.width, height: shelfFront)
                .offset(y: floorY + shelfDepth * 0.45)
            // Shadow cast on the wall under the shelf.
            LinearGradient(colors: [Color.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(width: size.width, height: shelfFront * 2.5)
                .offset(y: floorY + shelfDepth * 0.45 + shelfFront)
            // Vignette.
            RadialGradient(colors: [.clear, Color.black.opacity(0.55)], center: .center,
                           startRadius: min(size.width, size.height) * 0.35, endRadius: max(size.width, size.height) * 0.8)
        }
    }
}

/// Fine speckle, drawn once and cached as a bitmap.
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

// MARK: - The album as physical media

/// The playing album as the record, CD or cassette it is shelved as. When it plays, the
/// record slides out of its jacket and turns, the CD slides out and spins, the cassette
/// comes out of its case; the package shifts left so the pair stays centred.
struct AlbumViewMediaStage: View {
    let album: Album
    let theme: AlbumViewTheme
    let maxSize: CGSize
    let out: Bool
    let spinning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(CoverTurnStyle.defaultsKey) private var turnStyle: CoverTurnStyle = .flipWithDiscs

    /// How far past the package's right edge the medium reaches when out, as a fraction of its size.
    static func overhang(_ media: PhysicalMedia) -> CGFloat {
        switch media {
        case .vinyl: return 0.545
        case .cassette: return 0.47
        default: return 0.39
        }
    }

    static func fittedSize(_ media: PhysicalMedia, in maxSize: CGSize, theme: AlbumViewTheme) -> CGFloat {
        let reflection: CGFloat = theme == .sleek ? 0.22 : 0
        return max(40, min(maxSize.width / (1 + overhang(media)), maxSize.height / (1 + reflection))).rounded()
    }

    var body: some View {
        AnalogLookReader { look in
            let media = look.media(for: album)
            let size = Self.fittedSize(media, in: maxSize, theme: theme)
            let shift = out ? -size * Self.overhang(media) / 2 : 0
            VStack(spacing: 0) {
                package(media: media, look: look, size: size)
                    .frame(width: size, height: size)
                    .offset(x: shift)
                if theme == .sleek {
                    // The jacket, case or sleeve mirrored in the glossy shelf.
                    CoverSleeve(album: album, size: size, media: media, look: look, flipped: false,
                                reduceMotion: reduceMotion, turnStyle: .backOnly)
                        .equatable()
                        .scaleEffect(x: 1, y: -1)
                        .frame(width: size, height: size * 0.22, alignment: .top)
                        .clipped()
                        .mask(LinearGradient(colors: [.black.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                        .offset(x: shift)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.7, dampingFraction: 0.86), value: out)
            .frame(width: maxSize.width, height: maxSize.height, alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(media.label) of \(album.title) by \(album.artist)")
            .accessibilityAddTraits(.isImage)
        }
    }

    @ViewBuilder
    private func package(media: PhysicalMedia, look: AnalogLook, size: CGFloat) -> some View {
        let shadowed = theme != .minimal
        let shadowColor = Color.black.opacity(theme == .realistic ? 0.65 : 0.5)
        Group {
            if media == .vinyl {
                VinylPackage(album: album, size: size, look: look, out: out, spinning: spinning,
                             reduceMotion: reduceMotion, scratchable: out)
                    .equatable()
            } else if media == .cassette {
                CassettePackage(album: album, size: size, look: look, out: out, isPlayingAlbum: true,
                                reduceMotion: reduceMotion, scrubbable: out)
                    .equatable()
            } else {
                ZStack {
                    DiscStack(album: album, size: size, out: out, reduceMotion: reduceMotion, spin: true)
                    if theme == .realistic || turnStyle == .jewelCase {
                        JewelCaseView(openness: 0, album: album, size: size, reduceMotion: reduceMotion)
                    } else {
                        ArtworkView(album: album, pointSize: size, cornerRadius: theme == .minimal ? 0 : 3)
                            .frame(width: size, height: size)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if theme == .minimal {
                // A single hairline keeps a white sleeve from dissolving into the white wall.
                Rectangle().strokeBorder(Color.black.opacity(0.12), lineWidth: 1)
                    .frame(width: size, height: size)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: shadowed ? shadowColor : .clear, radius: theme == .realistic ? 22 : 18, y: theme == .realistic ? 4 : 10)
    }
}

// MARK: - Neighboring spines

/// The albums either side of the playing one, alphabetically by artist as on a real shelf,
/// drawn as spines in the space beside the stage.
struct AlbumShelfSpines: View, Equatable {
    let currentID: UUID
    let theme: AlbumViewTheme
    let media: PhysicalMedia
    /// The playing package's height; spines match it.
    let height: CGFloat
    let floorY: CGFloat
    /// Horizontal extent kept clear for the playing album.
    let stage: ClosedRange<CGFloat>
    let width: CGFloat
    @EnvironmentObject private var library: LibraryStore

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.currentID == rhs.currentID && lhs.theme == rhs.theme && lhs.media == rhs.media && lhs.height == rhs.height
            && lhs.floorY == rhs.floorY && lhs.stage == rhs.stage && lhs.width == rhs.width
    }

    private var spineWidth: CGFloat {
        switch media {
        case .vinyl: return max(5, height * 0.032)
        case .cassette: return max(9, height * 0.16)
        default: return max(7, height * 0.075)
        }
    }
    private var spineHeight: CGFloat {
        switch media {
        case .cassette: return height * 0.62
        case .vinyl: return height
        default: return height * 0.88
        }
    }

    var body: some View {
        let gap: CGFloat = max(10, height * 0.06)
        let margin: CGFloat = 18
        let leftRoom = stage.lowerBound - gap - margin
        let rightRoom = width - stage.upperBound - gap - margin
        let w = spineWidth + (theme == .minimal ? 2 : 0.5)
        let leftCount = max(0, min(40, Int(leftRoom / w)))
        let rightCount = max(0, min(40, Int(rightRoom / w)))
        let neighbors = Self.neighbors(of: currentID, in: library.albums, before: leftCount, after: rightCount)
        ZStack(alignment: .topLeading) {
            ForEach(Array(neighbors.before.enumerated()), id: \.element.id) { i, album in
                // Nearest neighbor closest to the stage.
                spine(album, index: i)
                    .offset(x: stage.lowerBound - gap - CGFloat(neighbors.before.count - i) * w, y: floorY - spineHeight)
            }
            ForEach(Array(neighbors.after.enumerated()), id: \.element.id) { i, album in
                spine(album, index: i + 7)
                    .offset(x: stage.upperBound + gap + CGFloat(i) * w, y: floorY - spineHeight)
            }
        }
        .frame(width: width, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func neighbors(of id: UUID, in albums: [Album], before: Int, after: Int) -> (before: [Album], after: [Album]) {
        guard before + after > 0 else { return ([], []) }
        let shelf = albums.sorted {
            let a = $0.artist.localizedStandardCompare($1.artist)
            if a != .orderedSame { return a == .orderedAscending }
            if ($0.year ?? 0) != ($1.year ?? 0) { return ($0.year ?? 0) < ($1.year ?? 0) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        guard let i = shelf.firstIndex(where: { $0.id == id }) else { return ([], []) }
        let lower = max(0, i - before)
        let upper = min(shelf.count, i + 1 + after)
        return (Array(shelf[lower..<i]), Array(shelf[(i + 1)..<upper]))
    }

    private func spineColor(_ album: Album) -> ThemeRGB {
        let base = ThemeRGB(hex: album.tintHex) ?? AlbumDetailPalette.fallback(album).background
        switch theme {
        case .minimal: return base.mixed(with: .white, amount: 0.72)
        case .sleek: return base.mixed(with: .black, amount: 0.35)
        default: return base.mixed(with: ThemeRGB(0x3A2A1C), amount: 0.18)
        }
    }

    /// Slight differences in height, as on a real shelf; the same for an album every time.
    private func heightJitter(_ album: Album) -> CGFloat {
        guard theme != .minimal else { return 0 }
        var rng = SeededRandom(seed: album.id.uuidString.stableHash)
        return CGFloat(rng.next() - 0.5) * 0.04
    }

    @ViewBuilder
    private func spine(_ album: Album, index: Int) -> some View {
        let color = spineColor(album)
        let ink: ThemeRGB = ThemeRGB.white.contrast(with: color) > ThemeRGB.black.contrast(with: color) ? .white : .black
        let h = spineHeight * (1 + heightJitter(album))
        ZStack {
            Rectangle().fill(color.color)
            switch theme {
            case .realistic:
                // Worn cardboard: darker at the edges, a little lighter where the light falls.
                LinearGradient(colors: [Color.black.opacity(0.35), Color.white.opacity(0.08), Color.black.opacity(0.35)],
                               startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [Color(red: 1, green: 0.85, blue: 0.6).opacity(0.12), Color.black.opacity(0.25)],
                               startPoint: .top, endPoint: .bottom)
            case .sleek:
                LinearGradient(colors: [Color.white.opacity(0.16), .clear, Color.black.opacity(0.3)],
                               startPoint: .leading, endPoint: .trailing)
            default:
                EmptyView()
            }
            if spineWidth >= 9 {
                Text("\(album.artist)  ·  \(album.title)")
                    .font(.system(size: min(spineWidth * 0.5, 11), weight: theme == .minimal ? .regular : .semibold,
                                  design: theme == .realistic ? .serif : .default))
                    .foregroundStyle(ink.color.opacity(0.85))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: h - 8)
                    .rotationEffect(.degrees(90))
                    .frame(width: spineWidth, height: h)
                    .clipped()
            }
        }
        .frame(width: spineWidth, height: h)
        .overlay(Rectangle().strokeBorder(theme == .minimal ? Color.black.opacity(0.14) : Color.black.opacity(0.4), lineWidth: 0.5))
        .offset(y: spineHeight - h)
    }
}

// MARK: - Choosing a theme

/// The theme choices, grouped, for the Album View top bar, View menu and Settings.
struct AlbumViewThemePicker: View {
    @Binding var theme: AlbumViewTheme

    var body: some View {
        Picker("Album View Theme", selection: $theme) {
            ForEach(AlbumViewTheme.themes(.automatic)) { Text($0.title).tag($0) }
            Section("Colors") {
                ForEach(AlbumViewTheme.themes(.color)) { Text($0.title).tag($0) }
            }
            Section("Collection") {
                ForEach(AlbumViewTheme.themes(.collection)) { Text($0.title).tag($0) }
            }
        }
    }
}

/// Top-bar button that opens the theme list.
struct AlbumViewThemeMenu: View {
    @EnvironmentObject private var controller: AlbumViewController

    var body: some View {
        Menu {
            AlbumViewThemePicker(theme: $controller.theme)
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            Image(systemName: "paintpalette")
                .font(.system(size: 12, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Theme: \(controller.theme.title). \(controller.theme.summary) Press T to try the next one.")
        .accessibilityLabel("Album View theme")
        .accessibilityValue(controller.theme.title)
    }
}
