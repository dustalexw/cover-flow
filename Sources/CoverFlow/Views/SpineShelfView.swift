import SwiftUI
import AppKit

/// Spines: the collection as it looks on a rack, every album a spine standing on a shelf,
/// in the current sort order. CDs by default; albums shown as vinyl or cassettes (toolbar
/// media choice or the album's own) get record or tape-case spines. Click a spine to see
/// its tracks; hover pulls it forward a little.
struct SpineShelfView: View {
    let albums: [Album]
    /// The carousel theme's colors, so a collection theme dresses the shelves too.
    var themeColors: CoverFlowThemeColors? = nil
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var state: AppState
    @AppStorage(CoverFlowTheme.defaultsKey) private var theme: CoverFlowTheme = .standard
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geometry in
            AnalogLookReader { look in
                let medias = albums.map { look.media(for: $0) }
                let available = max(120, geometry.size.width - SpineMetrics.margin * 2)
                let rows = SpineMetrics.rows(widths: medias.map { SpineMetrics.size(for: $0).width },
                                             available: available)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows, id: \.lowerBound) { row in
                                let height = row.map { SpineMetrics.size(for: medias[$0]).height }.max() ?? 0
                                HStack(alignment: .bottom, spacing: SpineMetrics.spacing) {
                                    ForEach(row, id: \.self) { i in
                                        SpineView(album: albums[i], media: medias[i], theme: theme,
                                                  isPlayingAlbum: albums[i].id == player.currentAlbumID,
                                                  isSelected: state.selection.ids.contains(albums[i].id),
                                                  isBrowsed: albums[i].id == state.browsedAlbumID) {
                                            select(albums[i])
                                        }
                                        .id(albums[i].id)
                                    }
                                }
                                .frame(height: height + SpineMetrics.pullOut, alignment: .bottom)
                                .padding(.horizontal, SpineMetrics.margin)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(alignment: .bottom) { shelf.frame(height: 0, alignment: .top) }
                                .padding(.bottom, SpineMetrics.shelfClearance)
                            }
                        }
                        .padding(.top, 18)
                        .padding(.bottom, 30)
                    }
                    .onAppear {
                        if let id = state.browsedAlbumID { proxy.scrollTo(id, anchor: .center) }
                    }
                    .onChange(of: state.revealRequest) {
                        guard let req = state.revealRequest else { return }
                        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(req.id, anchor: .center) }
                    }
                    .onChange(of: state.browsedAlbumID) {
                        if let id = state.browsedAlbumID, focused { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .foregroundStyle(themeColors.map { AnyShapeStyle($0.foreground.color) } ?? AnyShapeStyle(HierarchicalShapeStyle.primary))
        .focusable().focused($focused).focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress(.space) { player.togglePlayPause(); return .handled }
        .onKeyPress(.escape) { state.selection.clear(); return .handled }
        .onKeyPress(.return) {
            if let id = state.browsedAlbumID { state.detailAlbum = IDRef(id: id) }
            return .handled
        }
        .onKeyPress(.leftArrow, phases: [.down, .repeat]) { _ in move(-1); return .handled }
        .onKeyPress(.rightArrow, phases: [.down, .repeat]) { _ in move(1); return .handled }
        .onKeyPress(phases: .down) { event in
            guard event.modifiers.contains(.command), event.characters.lowercased() == "a" else { return .ignored }
            state.selection.selectAll(albums.map(\.id))
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Spines")
    }

    /// The shelf board under each row: the theme's when it has one, otherwise a plain ledge.
    @ViewBuilder private var shelf: some View {
        if let themeColors, theme.hasShelf {
            CoverFlowThemeShelf(theme: theme, colors: themeColors, coverSize: 140)
                .frame(height: SpineMetrics.shelfClearance + 40, alignment: .top)
        } else {
            VStack(spacing: 0) {
                Rectangle().fill(Color.primary.opacity(scheme == .dark ? 0.22 : 0.18)).frame(height: 5)
                LinearGradient(colors: [Color.black.opacity(scheme == .dark ? 0.45 : 0.14), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 14)
            }
            .frame(height: SpineMetrics.shelfClearance + 40, alignment: .top)
            .allowsHitTesting(false)
        }
    }

    private func select(_ album: Album) {
        focused = true
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        state.selection.select(album.id, ordered: albums.map(\.id),
                               extend: flags.contains(.shift), toggle: flags.contains(.command))
        state.browsedAlbumID = album.id
        if !flags.contains(.shift) && !flags.contains(.command) {
            state.detailAlbum = IDRef(id: album.id)
        }
    }

    private func move(_ delta: Int) {
        guard !albums.isEmpty else { return }
        let current = albums.firstIndex { $0.id == state.browsedAlbumID } ?? (delta > 0 ? -1 : albums.count)
        let next = (current + delta).clamped(0, albums.count - 1)
        state.browsedAlbumID = albums[next].id
        state.selection.select(albums[next].id, ordered: albums.map(\.id))
    }
}

/// Spine proportions and row packing.
enum SpineMetrics {
    static let spacing: CGFloat = 1.5
    static let margin: CGFloat = 24
    /// How far a hovered spine is drawn forward (up), kept clear above each row.
    static let pullOut: CGFloat = 10
    static let shelfClearance: CGFloat = 34

    /// Real proportions, made readable: a CD jewel case spine is about 10 × 125 mm, an LP
    /// jacket's 3 × 315 mm (widened so the text fits), a cassette case's 17 × 109 mm.
    static func size(for media: PhysicalMedia) -> CGSize {
        switch media {
        case .vinyl: return CGSize(width: 13, height: 250)
        case .cassette: return CGSize(width: 22, height: 132)
        default: return CGSize(width: 17, height: 190)
        }
    }

    /// Splits spines into shelf rows that fit `available` points, in order.
    static func rows(widths: [CGFloat], available: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (i, w) in widths.enumerated() {
            let needed = used == 0 ? w : used + spacing + w
            if needed > available && i > start {
                rows.append(start..<i)
                start = i
                used = w
            } else {
                used = needed
            }
        }
        if start < widths.count { rows.append(start..<widths.count) }
        return rows
    }
}

/// One album's spine: its color from the cover, artist and title running down it, and a
/// small piece of the cover at the top, as many CD spines carry.
struct SpineView: View {
    let album: Album
    let media: PhysicalMedia
    let theme: CoverFlowTheme
    let isPlayingAlbum: Bool
    let isSelected: Bool
    let isBrowsed: Bool
    let onSelect: () -> Void
    @EnvironmentObject private var player: PlayerEngine
    @Environment(\.themeAccent) private var themeAccent
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false
    @AppStorage(CoverLetteringMatcher.defaultsKey) private var coverLettering = false

    private var size: CGSize { SpineMetrics.size(for: media) }
    /// A scanned spine from Find Artwork Online, for this media.
    private var scan: AlbumImage? { album.spineImage(for: media) }
    /// The cover's matched lettering, when Cover Lettering is on and it has been read.
    private var letteringFont: Font? {
        guard coverLettering, let lettering = album.lettering, lettering.artworkVersion == album.artworkVersion,
              let font = lettering.title else { return nil }
        return font.font(size: min(size.width * 0.52, 10.5))
    }

    var body: some View {
        let base = ThemeRGB(hex: album.tintHex) ?? AlbumDetailPalette.fallback(album).background
        let color = theme == .minimal ? base.mixed(with: .white, amount: 0.6) : base
        let ink: ThemeRGB = ThemeRGB.white.contrast(with: color) > ThemeRGB.black.contrast(with: color) ? .white : .black
        let accent = Palette.accent(scheme, themeAccent)
        Button(action: onSelect) {
            ZStack(alignment: .top) {
                Rectangle().fill(color.color)
                if let scan {
                    SpineScanView(image: scan, size: size)
                }
                finish
                if scan == nil {
                    VStack(spacing: 4) {
                        if album.hasArtwork && media != .vinyl {
                            ArtworkView(album: album, pointSize: size.width, cornerRadius: 0)
                                .frame(width: size.width - 4, height: size.width - 4)
                                .padding(.top, 2)
                        }
                        Text(spineText)
                            .font(letteringFont ?? .system(size: min(size.width * 0.52, 10.5), weight: .semibold,
                                                           design: theme == .realistic ? .serif : .default))
                            .foregroundStyle(ink.color.opacity(0.9))
                            .lineLimit(1)
                            .fixedSize()
                            .rotationEffect(.degrees(90))
                            .frame(width: size.width, height: textLength, alignment: .center)
                            .clipped()
                    }
                }
                if isPlayingAlbum {
                    NowPlayingBars(playing: player.isPlaying, color: accent, height: 9)
                        .padding(3)
                        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 2))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 4)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: media == .vinyl ? 0.5 : 1.5))
            .overlay(RoundedRectangle(cornerRadius: media == .vinyl ? 0.5 : 1.5)
                        .strokeBorder(isSelected || isBrowsed ? accent : Color.black.opacity(0.35),
                                      lineWidth: isSelected ? 2 : (isBrowsed ? 1.2 : 0.5)))
            .shadow(color: .black.opacity(hover ? 0.45 : 0), radius: 6, y: 3)
            .offset(y: hover ? -SpineMetrics.pullOut : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .contextMenu { AlbumContextMenu(album: album) }
        .help("\(album.title) — \(album.artist)\(album.year.map { " (\($0))" } ?? "")")
        .accessibilityLabel("\(album.title) by \(album.artist)\(isPlayingAlbum ? ", now playing" : "")")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityHint("Click shows tracks. Shift-click selects a range.")
        .accessibilityAction(named: "Show Tracks") { onSelect() }
    }

    private var spineText: String {
        let text = "\(album.artist)  \u{2014}  \(album.title)"
        guard coverLettering, album.lettering?.artworkVersion == album.artworkVersion, album.lettering?.title?.uppercase == true else { return text }
        return text.uppercased()
    }

    private var textLength: CGFloat {
        size.height - (album.hasArtwork && media != .vinyl ? size.width + 6 : 8)
    }

    /// What the spine is made of: a jewel case's clear hinge edge, printed board, or a
    /// cassette case's ribbed plastic.
    @ViewBuilder private var finish: some View {
        switch media {
        case .vinyl:
            LinearGradient(colors: [Color.black.opacity(0.3), Color.white.opacity(0.06), Color.black.opacity(0.3)],
                           startPoint: .leading, endPoint: .trailing)
        case .cassette:
            LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.04), Color.black.opacity(0.25)],
                           startPoint: .leading, endPoint: .trailing)
            VStack {
                Spacer()
                ForEach(0..<3, id: \.self) { _ in Rectangle().fill(Color.black.opacity(0.18)).frame(height: 1) }
            }
            .padding(.bottom, 22)
        default:
            // The jewel case: clear plastic over the printed spine, with a bright edge.
            LinearGradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0.05), .clear, Color.black.opacity(0.22)],
                           startPoint: .leading, endPoint: .trailing)
            if theme == .sleek {
                LinearGradient(colors: [Color.white.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
            }
        }
    }
}


/// A scanned spine filling the spine. Scans are usually upright; one scanned lying down
/// (wider than tall) is turned to read top to bottom, as spines do.
struct SpineScanView: View {
    let image: AlbumImage
    let size: CGSize

    var body: some View {
        let lying = image.pixelWidth > image.pixelHeight
        AlbumImageView(image: image, pointSize: max(size.width, size.height), cornerRadius: 0, fill: true)
            .frame(width: lying ? size.height : size.width, height: lying ? size.width : size.height)
            .rotationEffect(.degrees(lying ? 90 : 0))
            .frame(width: size.width, height: size.height)
            .clipped()
            .accessibilityHidden(true)
    }
}
