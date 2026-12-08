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
    /// Spine size, from the slider, a pinch, or ⌘+ / ⌘− / ⌘0. Remembered between launches.
    @AppStorage(SpineMetrics.scaleKey) private var scale: Double = 1
    @State private var pinchBase: Double?
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geometry in
            AnalogLookReader { look in
                let medias = albums.map { look.media(for: $0) }
                let available = max(120, geometry.size.width - SpineMetrics.margin * 2)
                let sizes = albums.indices.map {
                    SpineMetrics.size(for: medias[$0], scale: scale, aspect: SpineMetrics.scanAspect(albums[$0], medias[$0]))
                }
                let rows = SpineMetrics.rows(widths: sizes.map(\.width),
                                             available: available)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows, id: \.lowerBound) { row in
                                let height = row.map { sizes[$0].height }.max() ?? 0
                                HStack(alignment: .bottom, spacing: SpineMetrics.spacing) {
                                    ForEach(row, id: \.self) { i in
                                        SpineView(album: albums[i], media: medias[i], theme: theme, scale: scale,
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
        .overlay(alignment: .bottomTrailing) {
            SpineSizeControl(scale: $scale)
                .padding(12)
        }
        .simultaneousGesture(MagnifyGesture()
            .onChanged { value in
                let base = pinchBase ?? scale
                if pinchBase == nil { pinchBase = base }
                scale = SpineMetrics.clampScale(base * value.magnification)
            }
            .onEnded { _ in pinchBase = nil })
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
            guard event.modifiers.contains(.command) else { return .ignored }
            switch event.characters.lowercased() {
            case "a": state.selection.selectAll(albums.map(\.id))
            case "=", "+": scale = SpineMetrics.clampScale(scale + SpineMetrics.scaleStep)
            case "-": scale = SpineMetrics.clampScale(scale - SpineMetrics.scaleStep)
            case "0": scale = 1
            default: return .ignored
            }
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
    static let scaleKey = "spines.scale"
    static let scaleRange: ClosedRange<Double> = 0.5...2.5
    static let scaleStep = 0.15

    static func clampScale(_ value: Double) -> Double { value.clamped(scaleRange.lowerBound, scaleRange.upperBound) }

    /// Real proportions: a CD jewel case spine is 10.4 × 125 mm (1 : 12), a cassette case's
    /// 17 × 109 mm; an LP jacket's 3 × 315 mm is widened so its lettering stays readable.
    /// A scanned spine keeps its own proportions (`aspect` is its height over width, within
    /// reason), so the whole scan shows instead of being cropped to fit.
    static func size(for media: PhysicalMedia, scale: Double = 1, aspect: CGFloat? = nil) -> CGSize {
        let s = CGFloat(clampScale(scale))
        let base: CGSize
        switch media {
        case .vinyl: base = CGSize(width: 13, height: 250)
        case .cassette: base = CGSize(width: 22, height: 141)
        default: base = CGSize(width: 17, height: 204)
        }
        var height = base.height
        if let aspect, aspect.isFinite, aspect > 0 {
            height = (base.width * aspect).clamped(base.height * 0.6, base.height * 1.5)
        }
        return CGSize(width: (base.width * s).rounded(), height: (height * s).rounded())
    }

    /// A per-spine height for scanned spines: none, so the shelf stays uniform.
    static func scanAspect(_ album: Album, _ media: PhysicalMedia) -> CGFloat? {
        // Every spine of a media stands the same height; a scan is stretched to it
        // (SpineScanView) rather than given its own.
        nil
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
    var scale: Double = 1
    let isPlayingAlbum: Bool
    let isSelected: Bool
    let isBrowsed: Bool
    let onSelect: () -> Void
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var state: AppState
    @Environment(\.themeAccent) private var themeAccent
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false
    @AppStorage(CoverLetteringMatcher.defaultsKey) private var coverLettering = false

    private var size: CGSize { SpineMetrics.size(for: media, scale: scale, aspect: SpineMetrics.scanAspect(album, media)) }
    /// A scanned spine from Find Artwork Online, for this media.
    private var scan: AlbumImage? { album.spineImage(for: media) }
    /// The cover's matched lettering, when Cover Lettering is on and it has been read.
    private var letteringFont: Font? {
        guard coverLettering, let lettering = album.lettering, lettering.artworkVersion == album.artworkVersion,
              let font = lettering.title else { return nil }
        return font.font(size: min(size.width * 0.52, 10.5 * max(1, scale)))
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
                        if album.hasArtwork && media != .vinyl && size.width >= 10 {
                            ArtworkView(album: album, pointSize: size.width, cornerRadius: 0)
                                .frame(width: size.width - 4, height: size.width - 4)
                                .padding(.top, 2)
                        }
                        // Laid out along the spine's length, then turned to read top to bottom: long
                        // names shrink to fit (and only then end in "…"), never run off the end.
                        Text(spineText)
                            .font(letteringFont ?? .system(size: min(size.width * 0.52, 10.5 * max(1, scale)), weight: .semibold,
                                                           design: theme == .realistic ? .serif : .default))
                            .foregroundStyle(ink.color.opacity(0.9))
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .truncationMode(.tail)
                            .frame(width: textLength, height: size.width)
                            .rotationEffect(.degrees(90))
                            .frame(width: size.width, height: textLength)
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
        .contextMenu {
            AlbumContextMenu(album: album)
            if scan != nil {
                Divider()
                Button("Crop Spine…") { state.spineCrop = SpineCropRequest(albumID: album.id, media: media) }
            }
        }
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

    /// The run of the spine left for lettering, below the cover sliver and clear of both ends.
    private var textLength: CGFloat {
        max(10, size.height - (album.hasArtwork && media != .vinyl && size.width >= 10 ? size.width + 6 : 0) - 12)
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

/// Smaller / slider / larger, floating in the corner of the spines view.
struct SpineSizeControl: View {
    @Binding var scale: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeAccent) private var themeAccent

    var body: some View {
        HStack(spacing: 6) {
            Button { scale = SpineMetrics.clampScale(scale - SpineMetrics.scaleStep) } label: {
                Image(systemName: "textformat.size.smaller")
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .help("Smaller spines (⌘−)")
            .accessibilityLabel("Smaller spines")
            Slider(value: $scale, in: SpineMetrics.scaleRange)
                .controlSize(.mini)
                .tint(Palette.accent(scheme, themeAccent))
                .frame(width: 110)
                .accessibilityLabel("Spine size")
                .accessibilityValue("\(Int((scale * 100).rounded())) percent")
            Button { scale = SpineMetrics.clampScale(scale + SpineMetrics.scaleStep) } label: {
                Image(systemName: "textformat.size.larger")
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .help("Larger spines (⌘+). ⌘0 resets; you can also pinch.")
            .accessibilityLabel("Larger spines")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.hairline(scheme)))
    }
}

/// A scanned spine in its slot. Every spine stands the same height and the whole scan
/// always shows. A scan close to the slot's proportions is stretched to fill it; one far
/// off them (much wider, or much longer and thinner) is stretched only so far, about a
/// third, and the rest of the slot is filled with the scan's own edge colour, so its
/// lettering isn't squashed out of shape. Plain scanner margins are trimmed off first.
struct SpineScanView: View {
    let image: AlbumImage
    let size: CGSize
    @EnvironmentObject private var library: LibraryStore
    @State private var loaded: (file: String, scan: TrimmedScan)?

    /// How far a scan may be stretched out of proportion, either way.
    static let maxDistortion: CGFloat = 1.35

    var body: some View {
        let shown = loaded?.file == image.file ? loaded?.scan : TrimmedLogoCache.shared.cachedScan(image.file)
        ZStack {
            if let shown, shown.image.size.width > 0, shown.image.size.height > 0 {
                // Read upright: a scan lying on its side is turned.
                let lying = shown.image.size.width > shown.image.size.height
                let fit = Self.fit(upright: lying ? CGSize(width: shown.image.size.height, height: shown.image.size.width)
                                                  : shown.image.size, in: size)
                Color(nsColor: shown.edge)
                Image(nsImage: shown.image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: lying ? fit.height : fit.width, height: lying ? fit.width : fit.height)
                    .rotationEffect(.degrees(lying ? 90 : 0))
                    .frame(width: fit.width, height: fit.height)
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
        .task(id: image.file) {
            guard TrimmedLogoCache.shared.cachedScan(image.file) == nil else { return }
            let url = library.artwork.fileURL(image.file), file = image.file
            if let trimmed = await Task.detached(priority: .userInitiated, operation: { TrimmedLogoCache.trimmedScan(url) }).value {
                TrimmedLogoCache.shared.store(trimmed, for: file)
                loaded = (file, trimmed)
            }
        }
    }

    /// The size to draw an upright scan of `natural` proportions in `slot`: the slot
    /// itself when that's within maxDistortion of the scan's shape, otherwise as close as
    /// allowed, filling the slot's width (a scan that's too short) or height (too thin).
    static func fit(upright natural: CGSize, in slot: CGSize) -> CGSize {
        guard natural.width > 0, natural.height > 0, slot.width > 0, slot.height > 0 else { return slot }
        let scan = natural.width / natural.height, target = slot.width / slot.height
        let shown = min(max(target, scan / maxDistortion), scan * maxDistortion)
        if shown < target { return CGSize(width: slot.height * shown, height: slot.height) }
        if shown > target { return CGSize(width: slot.width, height: slot.width / shown) }
        return slot
    }
}

/// Picks the spine out of an album's saved spine image again, from its context menu in
/// the Spines view: for scans that carry more than the spine.
struct SpineCropRequest: Identifiable {
    let id = UUID()
    let albumID: UUID
    let media: PhysicalMedia
}

struct SpineCropSheet: View {
    let request: SpineCropRequest
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var data: Data?
    @State private var crop: CGRect?
    @State private var saving = false
    @State private var message: String?

    private var format: PhysicalMedia { request.media == .vinyl || request.media == .cassette ? request.media : .cd }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Crop Spine").font(Typography.albumTitle(22))
            Text("Drag across the image to mark just the spine. What’s left out is cut off when you save.")
                .font(.callout).foregroundStyle(.secondary)
            if let data {
                SpineCropEditor(data: data, crop: $crop).frame(height: 380)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 380)
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Spine") { save() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(saving || data == nil || crop == nil)
            }
        }
        .padding(24)
        .frame(width: 560)
        .task {
            guard let file = library.album(request.albumID)?.spineImage(for: request.media)?.file else { dismiss(); return }
            let url = library.artwork.fileURL(file)
            data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
        }
    }

    private func save() {
        guard let data, let crop, let strip = ArtCandidate.crop(data, to: crop) else {
            message = "Couldn’t crop that image. Mark a larger area."
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await library.replaceSpineImage(request.albumID, format: format, with: strip)
                dismiss()
            } catch { message = error.localizedDescription }
        }
    }
}
