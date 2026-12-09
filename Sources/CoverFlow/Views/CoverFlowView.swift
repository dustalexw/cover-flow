import SwiftUI
import AppKit

/// Holds the continuous browsing position. Fractional values are between two albums.
@MainActor
final class CoverFlowController: ObservableObject {
    @Published var position: Double = 0
    var count = 0
    var reduceMotion = false
    private var dragStart: Double?
    private var snapWork: DispatchWorkItem?
    private var wheelAccumulator: CGFloat = 0
    /// Unresisted gesture position: never feed rubber-banded output back as input.
    private var scrollPosition: Double?
    private(set) var target: Int = 0

    var index: Int { count == 0 ? 0 : Int(position.rounded()).clamped(0, count - 1) }

    private var spring: Animation {
        reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    func go(to i: Int, animated: Bool = true) {
        guard count > 0 else { return }
        let t = i.clamped(0, count - 1)
        target = t
        snapWork?.cancel(); snapWork = nil
        scrollPosition = nil
        if animated {
            withAnimation(spring) { position = Double(t) }
        } else {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) { position = Double(t) }
        }
    }

    func step(_ delta: Int) {
        // Base rapid key presses on the destination, not the in-flight position.
        let base = abs(Double(target) - position) < 1.5 ? target : index
        go(to: base + delta)
    }

    private func rubberBand(_ p: Double) -> Double {
        let maxP = Double(max(count - 1, 0))
        // Finite slope at the edge and bounded travel prevent tiny wheel deltas
        // from being amplified into visible oscillation.
        if p < 0 { return -0.25 * (-p) / (1 - p) }
        if p > maxP { let distance = p - maxP; return maxP + 0.25 * distance / (1 + distance) }
        return p
    }

    private func setLive(_ p: Double) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) { position = rubberBand(p) }
    }

    func dragChanged(_ translation: CGFloat, unit: CGFloat) {
        snapWork?.cancel()
        scrollPosition = nil
        if dragStart == nil { dragStart = position }
        setLive((dragStart ?? 0) - Double(translation / unit))
    }

    func dragEnded(predicted: CGFloat, unit: CGFloat) {
        let start = dragStart ?? position
        dragStart = nil
        // Limit how far a fling can travel so it stays controllable.
        let travel = Double(predicted / unit).clamped(-12, 12)
        go(to: Int((start - travel).rounded()))
    }

    func scroll(_ event: NSEvent, unit: CGFloat) {
        guard count > 0 else { return }
        if event.hasPreciseScrollingDeltas {
            // Trackpad / Magic Mouse: glide continuously, then settle.
            let dx = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            scrollPrecise(delta: dx, unit: unit, phase: event.phase, momentumPhase: event.momentumPhase)
        } else {
            // Mouse wheel: one album per notch.
            let d = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX
            wheelAccumulator += d
            if abs(wheelAccumulator) >= 0.9 {
                step(wheelAccumulator > 0 ? -1 : 1)
                wheelAccumulator = 0
            }
        }
    }
    /// Gesture phases keep a pause under the fingers from starting a competing
    /// snap. Phase-less devices still settle after a short idle interval.
    func scrollPrecise(delta: CGFloat, unit: CGFloat, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase) {
        guard count > 0, unit.isFinite, unit > 0, delta.isFinite else { return }
        snapWork?.cancel(); snapWork = nil
        if phase.contains(.began) || scrollPosition == nil { scrollPosition = position }
        if delta != 0 {
            let raw = (scrollPosition ?? position) - Double(delta / unit)
            let next = raw.clamped(-2, Double(count - 1) + 2)
            scrollPosition = next
            setLive(next)
        }
        if momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled) || phase.contains(.cancelled) {
            go(to: index)
        } else if momentumPhase.isEmpty && (phase.contains(.ended) || phase.isEmpty) {
            // Give macOS time to hand off finger scrolling to momentum.
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { guard let self else { return }; self.go(to: self.index) }
            }
            snapWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
        }
    }

}

private enum CoverFlowLayout {
    static let reflectionFraction: CGFloat = 0.14
    static let reflectionSpacing: CGFloat = 3
    static let verticalPadding: CGFloat = 8
    static let captionSpacing: CGFloat = 4
}

struct CoverFlowView: View {
    let albums: [Album]
    /// The carousel theme's colors (nil for Standard, and for Responsive until ready).
    var themeColors: CoverFlowThemeColors? = nil
    @AppStorage(CoverFlowTheme.defaultsKey) private var theme: CoverFlowTheme = .standard
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var state: AppState
    @StateObject private var flow = CoverFlowController()
    @FocusState private var focused: Bool
    @State private var selectionDragStart: Int?
    /// The album turned over to show its back cover (only ever the centred one).
    @State private var flippedAlbumID: UUID?
    /// The record or cassette taken out by hand (the Record / Cassette button).
    @State private var outAlbumID: UUID?
    @AppStorage(CoverTurnStyle.defaultsKey) private var turnStyle: CoverTurnStyle = .flipWithDiscs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var current: Album? { albums[safe: flow.index] }

    var body: some View {
        GeometryReader { geo in
            let compactCaption = geo.size.width >= 900
            let captionHeight: CGFloat = compactCaption ? 100 : 148
            let scrubberHeight: CGFloat = albums.count > 6 ? 20 : 0
            let size = coverSize(for: geo.size, captionHeight: captionHeight, scrubberHeight: scrubberHeight)
            let unit = size * 0.3
            AnalogLookReader { look in
                VStack(spacing: 0) {
                    artworkStage(size: size, unit: unit, look: look)

                    AlbumCaption(album: current, compact: compactCaption, onPlay: playCurrent, onTracks: openCurrent,
                                 isFlipped: current != nil && current?.id == flippedAlbumID, onFlip: toggleFlip,
                                 isOut: current != nil && current?.id == outAlbumID, onToggleOut: toggleOut, cased: look.cased,
                                 turnStyle: turnStyle,
                                 media: current.map { look.media(for: $0) } ?? .cd)
                        .frame(height: captionHeight)
                        .padding(.top, CoverFlowLayout.captionSpacing)

                    if albums.count > 6 {
                        CollectionScrubber(flow: flow, count: albums.count)
                            .frame(maxWidth: min(560, geo.size.width - 80))
                            .frame(height: scrubberHeight)
                    }
                }
            }
            .padding(.vertical, CoverFlowLayout.verticalPadding)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow, phases: [.down, .repeat]) { event in navigate(-1, extend: event.modifiers.contains(.shift)); return .handled }
        .onKeyPress(.rightArrow, phases: [.down, .repeat]) { event in navigate(1, extend: event.modifiers.contains(.shift)); return .handled }
        .onKeyPress(.home) { flow.go(to: 0); return .handled }
        .onKeyPress(.end) { flow.go(to: albums.count - 1); return .handled }
        .onKeyPress(.pageUp) { flow.step(-5); return .handled }
        .onKeyPress(.pageDown) { flow.step(5); return .handled }
        .onKeyPress(.escape) { state.selection.clear(); return .handled }
        .onKeyPress(phases: .down) { event in
            guard event.modifiers.contains(.command), event.characters.lowercased() == "a" else { return .ignored }
            state.selection.selectAll(albums.map(\.id)); return .handled
        }
        .onKeyPress(.return) { openCurrent(); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "fF"), phases: .down) { event in
            guard event.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
            toggleFlip(); return .handled
        }
        .onKeyPress(.space) { player.togglePlayPause(); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "tT"), phases: .down) { event in
            guard event.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
            let all = CoverFlowTheme.allCases
            let i = all.firstIndex(of: theme) ?? 0
            theme = all[(i + (event.modifiers.contains(.shift) ? all.count - 1 : 1)) % all.count]
            Announcer.announce("Cover Flow theme, \(theme.title)")
            return .handled
        }
        .foregroundStyle(themeColors.map { AnyShapeStyle($0.foreground.color) } ?? AnyShapeStyle(HierarchicalShapeStyle.primary))
        .environment(\.coverReflection, theme.reflection)
        .environment(\.coversStandOnShelf, theme.hasShelf)
        .onAppear {
            flow.reduceMotion = reduceMotion
            flow.count = albums.count
            let start = state.browsedAlbumID.flatMap { id in albums.firstIndex { $0.id == id } } ?? 0
            flow.go(to: start, animated: false)
            focused = true
        }
        .onChange(of: albums.map(\.id)) {
            flow.count = albums.count
            let i = state.browsedAlbumID.flatMap { id in albums.firstIndex { $0.id == id } } ?? 0
            flow.go(to: i, animated: false)
        }
        .onChange(of: flow.index) {
            if let id = albums[safe: flow.index]?.id, id != state.browsedAlbumID { state.browsedAlbumID = id }
            if flippedAlbumID != nil && flippedAlbumID != albums[safe: flow.index]?.id { setFlipped(nil) }
            if outAlbumID != nil && outAlbumID != albums[safe: flow.index]?.id { outAlbumID = nil }
        }
        .onChange(of: state.revealRequest) {
            guard let req = state.revealRequest, let i = albums.firstIndex(where: { $0.id == req.id }) else { return }
            flow.go(to: i)
        }
        .onChange(of: reduceMotion) { flow.reduceMotion = reduceMotion }
    }

    private var browseDescription: String {
        guard let current else { return "Empty" }
        return "\(current.title) by \(current.artist), album \(flow.index + 1) of \(albums.count)"
    }

    private func artworkStage(size: CGFloat, unit: CGFloat, look: AnalogLook) -> some View {
        CoverFlowStage(position: flow.position, albums: albums, coverSize: size,
                       playingAlbumID: player.currentAlbumID,
                       // A record held by hand or a winding tape stays out of its sleeve or case.
                       isPlaying: player.isPlaying || player.isScratching || player.tapeWind != nil,
                       reduceMotion: reduceMotion, flippedAlbumID: flippedAlbumID, outAlbumID: outAlbumID, turnStyle: turnStyle, look: look) { index in
            handleTap(index)
        }
        .frame(maxWidth: .infinity)
        .frame(height: size * (1 + CoverFlowLayout.reflectionFraction) + CoverFlowLayout.reflectionSpacing)
        .background(alignment: .top) {
            // The shelf's top edge meets the bottom of the centred cover.
            if let themeColors, theme.hasShelf {
                CoverFlowThemeShelf(theme: theme, colors: themeColors, coverSize: size)
                    .frame(height: size * 0.8, alignment: .top)
                    .offset(y: size)
            }
        }
        .contentShape(Rectangle())
        .gesture(browseDrag(unit: unit))
        .background(ScrollWheelCatcher { flow.scroll($0, unit: unit) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cover Flow")
        .accessibilityValue(browseDescription)
        .accessibilityHint("Use left and right arrows to browse. Click or Return shows tracks. F turns the cover over. Space pauses or resumes playback.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: flow.step(1)
            case .decrement: flow.step(-1)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Play") { playCurrent() }
        .accessibilityAction(named: "Show Tracks") { openCurrent() }
        .accessibilityAction(named: "Flip Cover") { toggleFlip() }
    }

    private func browseDrag(unit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if selectionDragStart != nil || (NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false) {
                    if selectionDragStart == nil {
                        selectionDragStart = flow.index
                        if state.selection.anchor == nil, let id = current?.id { state.selection.select(id, ordered: albums.map(\.id)) }
                    }
                    let travel = Int((value.translation.width / unit).rounded())
                    let index = ((selectionDragStart ?? 0) - travel).clamped(0, albums.count - 1)
                    if let id = albums[safe: index]?.id { state.selection.select(id, ordered: albums.map(\.id), extend: true) }
                    flow.go(to: index, animated: false)
                } else { flow.dragChanged(value.translation.width, unit: unit) }
            }
            .onEnded { value in
                if selectionDragStart != nil { selectionDragStart = nil }
                else { flow.dragEnded(predicted: value.predictedEndTranslation.width, unit: unit) }
            }
    }

    private func coverSize(for size: CGSize, captionHeight: CGFloat, scrubberHeight: CGFloat) -> CGFloat {
        let reservedHeight = captionHeight + scrubberHeight + CoverFlowLayout.captionSpacing
            + CoverFlowLayout.verticalPadding * 2 + CoverFlowLayout.reflectionSpacing
        let byHeight = (size.height - reservedHeight) / (1 + CoverFlowLayout.reflectionFraction)
        return max(1, min(byHeight, size.width * 0.58))
    }

    private func navigate(_ delta: Int, extend: Bool) {
        if extend, state.selection.anchor == nil, let album = current { state.selection.select(album.id, ordered: albums.map(\.id)) }
        flow.step(delta)
        if extend, let album = albums[safe: flow.target] {
            state.selection.select(album.id, ordered: albums.map(\.id), extend: true)
        }
    }

    private func handleTap(_ index: Int) {
        guard let album = albums[safe: index] else { return }
        focused = true
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        // Option-click turns the centred cover over instead of opening its tracks.
        if flags.contains(.option), index == flow.index, !flags.contains(.shift), !flags.contains(.command) {
            toggleFlip()
            return
        }
        if flags.contains(.shift), state.selection.anchor == nil, let current {
            state.selection.select(current.id, ordered: albums.map(\.id))
        }
        state.selection.select(album.id, ordered: albums.map(\.id), extend: flags.contains(.shift), toggle: flags.contains(.command))
        flow.go(to: index)
        if !flags.contains(.shift) && !flags.contains(.command) {
            state.detailAlbum = IDRef(id: album.id)
        }
    }

    private func playCurrent() {
        guard let album = current else { return }
        if player.currentAlbumID == album.id {
            player.togglePlayPause()
        } else {
            player.play(albumID: album.id)
        }
    }

    private func openCurrent() {
        guard let album = current else { return }
        state.detailAlbum = IDRef(id: album.id)
    }

    private func toggleFlip() {
        guard let album = current else { return }
        setFlipped(flippedAlbumID == album.id ? nil : album.id)
    }

    /// Slides the record out of its sleeve or the cassette out of its case, or back.
    private func toggleOut() {
        guard let album = current else { return }
        outAlbumID = outAlbumID == album.id ? nil : album.id
    }

    private func setFlipped(_ id: UUID?) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.6, dampingFraction: 0.86)) {
            flippedAlbumID = id
        }
    }
}

/// The 3D arrangement. Animatable so every frame of a spring re-lays-out covers along their path.
struct CoverFlowStage: View, Animatable {
    var position: Double
    let albums: [Album]
    let coverSize: CGFloat
    let playingAlbumID: UUID?
    let isPlaying: Bool
    let reduceMotion: Bool
    var flippedAlbumID: UUID? = nil
    var outAlbumID: UUID? = nil
    var turnStyle: CoverTurnStyle = .flipWithDiscs
    /// Vinyl and cassette look, and which media each album is shown as.
    var look = AnalogLook()
    let onTap: (Int) -> Void
    @Environment(\.coversStandOnShelf) private var onShelf

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let count = albums.count
        let center = Int(position.rounded()).clamped(0, max(count - 1, 0))
        let lo = max(0, center - 8)
        let hi = min(count - 1, center + 8)
        ZStack {
            if count > 0 && lo <= hi {
                ForEach(lo...hi, id: \.self) { i in
                    let d = Double(i) - position
                    CoverItem(album: albums[i], size: coverSize,
                              isPlayingAlbum: albums[i].id == playingAlbumID, isPlaying: isPlaying,
                              emphasis: max(0, 1 - abs(d)), shade: min(abs(d), 1),
                              flipped: albums[i].id == flippedAlbumID, pulledOut: albums[i].id == outAlbumID,
                              reduceMotion: reduceMotion, turnStyle: turnStyle,
                              look: look, media: look.media(for: albums[i]))
                        .modifier(CoverTransform(d: d, size: coverSize, reduceMotion: reduceMotion, onShelf: onShelf))
                        .zIndex(-abs(d))
                        .onTapGesture { onTap(i) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Smooth position and rotation through the center/side-stack boundary. Endpoints
/// match the original arrangement, with continuous speed at one album's distance.
struct CoverFlowGeometry {
    let offset: Double
    let angle: Double
    let scale: Double
    let opacity: Double
    init(distance: Double, size: CGFloat, reduceMotion: Bool) {
        let a = abs(distance), sign: Double = distance < 0 ? -1 : 1
        let t = min(a, 1), eased = t * t * (3 - 2 * t)
        let gap = Double(size) * 0.68
        let spacing = Double(size) * (reduceMotion ? 0.3 : 0.18)
        offset = sign * (a * spacing + (gap - spacing) * eased)
        angle = -sign * (reduceMotion ? 0 : 62) * eased
        scale = 1 - (reduceMotion ? 0.22 : 0.1) * eased
        opacity = (8 - a).clamped(0, 1)
    }
}

struct CoverTransform: ViewModifier {
    let d: Double
    let size: CGFloat
    let reduceMotion: Bool
    /// Shrink toward the cover's bottom edge (not the item's centre) so side covers stand on the shelf.
    var onShelf = false

    func body(content: Content) -> some View {
        let geometry = CoverFlowGeometry(distance: d, size: size, reduceMotion: reduceMotion)
        let itemHeight = size * (1 + CoverFlowLayout.reflectionFraction) + CoverFlowLayout.reflectionSpacing
        content
            .rotation3DEffect(.degrees(geometry.angle), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.42)
            .scaleEffect(geometry.scale, anchor: onShelf ? UnitPoint(x: 0.5, y: size / itemHeight) : .center)
            .offset(x: geometry.offset)
            .opacity(geometry.opacity)
    }
}

struct CoverItem: View {
    let album: Album
    let size: CGFloat
    let isPlayingAlbum: Bool
    let isPlaying: Bool
    let emphasis: Double
    let shade: Double
    /// Turned over to show the back cover, with any disc art slid out to the right.
    var flipped = false
    /// The record or cassette taken out by hand.
    var pulledOut = false
    var reduceMotion = false
    /// How turning the cover over looks (Settings › Back Covers & Disc Art).
    var turnStyle: CoverTurnStyle = .flipWithDiscs
    var look = AnalogLook()
    /// CD, vinyl or cassette (never `.auto`).
    var media: PhysicalMedia = .cd
    @Environment(\.colorScheme) private var scheme
    @Environment(\.coverReflection) private var reflection

    /// Vinyl and cassettes come out on their own while their album plays in the centre,
    /// and when the sleeve or case is turned over (F) to its back. A bare cassette has no
    /// back to show, so turning it toggles which side faces you.
    private var playingHere: Bool { isPlayingAlbum && isPlaying && emphasis > 0.98 }
    /// Out: taken out by hand (Record / Cassette) or playing here; either one toggles the
    /// other, so a playing record can be put away. A bare cassette has no case to come
    /// out of: turning it shows side B.
    private var mediaOut: Bool {
        media == .cassette && !look.cased ? flipped : pulledOut != playingHere
    }
    private var turnedOver: Bool { flipped && (media == .vinyl || media == .eightTrack || look.cased) }

    /// The front (or back) of the case, sleeve or cassette. Compared by value so the
    /// frames of a scroll, which only change shade and shadow, don't rebuild it.
    private var sleeve: some View {
        CoverSleeve(album: album, size: size, media: media, look: look, flipped: flipped,
                    reduceMotion: reduceMotion, turnStyle: turnStyle)
            .equatable()
    }

    var body: some View {
        VStack(spacing: CoverFlowLayout.reflectionSpacing) {
            ZStack {
                if media == .vinyl {
                    VinylPackage(album: album, size: size, look: look, out: mediaOut,
                                 spinning: isPlayingAlbum && isPlaying, reduceMotion: reduceMotion,
                                 scratchable: isPlayingAlbum && emphasis > 0.98, flipped: turnedOver)
                        .equatable()
                        // Shade and shadow change on every frame of a scroll, so keep them off the
                        // record and its jacket: a tint over the jacket and a shadow from a plain
                        // square behind it are cheap to redraw; filtering the whole package isn't.
                        .overlay(Color.black.opacity((scheme == .dark ? 0.4 : 0.22) * shade)
                                    .frame(width: size, height: size).allowsHitTesting(false))
                        .background(Rectangle().fill(Color.black).frame(width: size * 0.98, height: size * 0.98)
                                        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.22), radius: 14 * emphasis + 5, y: 8 * emphasis + 3)
                                        // Out of the way while the jacket turns over.
                                        .opacity(turnedOver ? 0 : 1))
                } else if media == .cassette {
                    CassettePackage(album: album, size: size, look: look, out: mediaOut,
                                    isPlayingAlbum: isPlayingAlbum, reduceMotion: reduceMotion,
                                    scrubbable: isPlayingAlbum && emphasis > 0.98, flipped: turnedOver)
                        .equatable()
                        .colorMultiply(Color(white: 1 - (scheme == .dark ? 0.4 : 0.22) * shade))
                        .background(Color.black.opacity(0.001))
                        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.22), radius: 14 * emphasis + 5, y: 8 * emphasis + 3)
                } else if media == .eightTrack {
                    EightTrackTurning(album: album, size: size, flipped: flipped, reduceMotion: reduceMotion)
                        .colorMultiply(Color(white: 1 - (scheme == .dark ? 0.4 : 0.22) * shade))
                        .background(Color.black.opacity(0.001))
                        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.22), radius: 14 * emphasis + 5, y: 8 * emphasis + 3)
                        .overlay(alignment: .bottom) {
                            if isPlayingAlbum && emphasis > 0.9 && !flipped {
                                EightTrackProgramLamps(size: size)
                                    .offset(y: -size * 0.04)
                            }
                        }
                } else {
                    if turnStyle == .flipWithDiscs || turnStyle == .flipWithSpinningDisc {
                        CoverDiscs(album: album, size: size, out: flipped, reduceMotion: reduceMotion,
                                   spin: turnStyle == .flipWithSpinningDisc)
                            .equatable()
                    }
                    sleeve
                        .overlay(Color.black.opacity((scheme == .dark ? 0.4 : 0.22) * shade).allowsHitTesting(false))
                        .background(Color.black.opacity(0.001))
                        .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.25), radius: 18 * emphasis + 6, y: 10 * emphasis + 4)
                }
            }
            .frame(width: size, height: size)
            // Subtle reflection on the "shelf" (of whichever side is showing); the theme
            // can deepen it or, on a plain or wooden shelf, leave it out.
            if reflection > 0 {
                sleeve
                    .scaleEffect(x: 1, y: -1)
                    .frame(width: size, height: size * CoverFlowLayout.reflectionFraction, alignment: .top)
                    .clipped()
                    .opacity(1 - shade * 0.5)
                    .mask(LinearGradient(colors: [.black.opacity((scheme == .dark ? 0.22 : 0.16) * reflection), .clear],
                                         startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                Color.clear.frame(width: size, height: size * CoverFlowLayout.reflectionFraction)
            }
        }
        .frame(width: size)
    }
}

/// What a cover shows on the shelf: the CD sleeve (or jewel case), the record jacket or
/// the cassette. The same view draws the reflection.
struct CoverSleeve: View, Equatable {
    let album: Album
    let size: CGFloat
    let media: PhysicalMedia
    let look: AnalogLook
    let flipped: Bool
    let reduceMotion: Bool
    let turnStyle: CoverTurnStyle

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size && lhs.media == rhs.media && lhs.flipped == rhs.flipped
            && lhs.reduceMotion == rhs.reduceMotion && lhs.turnStyle == rhs.turnStyle
            && lhs.look.finish == rhs.look.finish && lhs.look.cased == rhs.look.cased && lhs.look.shell == rhs.look.shell
            && lhs.look.innerSleeve == rhs.look.innerSleeve
            && lhs.album == rhs.album
    }

    @ViewBuilder var body: some View {
        if media == .vinyl {
            VinylJacketTurning(album: album, size: size, finish: look.finish, innerSleeve: look.innerSleeve,
                               flipped: flipped, reduceMotion: reduceMotion)
        } else if media == .cassette {
            if look.cased {
                CassetteCaseTurning(album: album, size: size, flipped: flipped, reduceMotion: reduceMotion)
            } else {
                CassetteBody(album: album, width: size, shell: look.shell, isPlayingAlbum: false, side: "A", onShelf: true)
                    .equatable()
            }
        } else if media == .eightTrack {
            EightTrackTurning(album: album, size: size, flipped: flipped, reduceMotion: reduceMotion)
        } else if turnStyle == .jewelCase {
            JewelCaseView(openness: flipped ? 1 : 0, album: album, size: size, reduceMotion: reduceMotion)
        } else {
            FlippableCover(angle: flipped ? 180 : 0, reduceMotion: reduceMotion) {
                ArtworkView(album: album, pointSize: size, cornerRadius: 3)
            } back: {
                BackCoverView(album: album, size: size)
            }
            .frame(width: size, height: size)
        }
    }
}

/// Disc art behind a CD sleeve, sliding out when the cover is turned over.
struct CoverDiscs: View, Equatable {
    let album: Album
    let size: CGFloat
    let out: Bool
    let reduceMotion: Bool
    let spin: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size && lhs.out == rhs.out && lhs.reduceMotion == rhs.reduceMotion && lhs.spin == rhs.spin
            && lhs.album == rhs.album
    }

    var body: some View {
        if spin || !album.discImages.isEmpty {
            DiscStack(album: album, size: size, out: out, reduceMotion: reduceMotion, spin: spin)
        }
    }
}

struct AlbumCaption: View {
    let album: Album?
    let compact: Bool
    let onPlay: () -> Void
    let onTracks: () -> Void
    var isFlipped = false
    var onFlip: (() -> Void)? = nil
    /// The record or cassette is out of its sleeve or case (by hand).
    var isOut = false
    var onToggleOut: (() -> Void)? = nil
    /// Cassettes are shown in their cases.
    var cased = true
    var turnStyle: CoverTurnStyle = .flipWithDiscs
    var media: PhysicalMedia = .cd
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var state: AppState
    @Environment(\.colorScheme) private var scheme
    @AppStorage(CoverTurnStyle.defaultsKey) private var turnStyleSetting: CoverTurnStyle = .flipWithDiscs

    private func flipHelp(_ album: Album) -> String {
        if media == .vinyl {
            return isFlipped ? "Show the front of the sleeve (F)" : "Turn the sleeve over to its back (F or Option-click). Right-click to choose this album’s media."
        }
        if media == .eightTrack {
            return isFlipped ? "Show the front of the cartridge (F)" : "Turn the cartridge over to the program listing (F or Option-click). Right-click to choose this album’s media."
        }
        if media == .cassette {
            if !cased { return isFlipped ? "Turn the cassette back to side A (F)" : "Turn the cassette over to side B (F or Option-click). Right-click to choose this album’s media." }
            return isFlipped ? "Show the front of the case (F)" : "Turn the case over to the J-card’s back (F or Option-click). Right-click to choose this album’s media."
        }
        switch turnStyle {
        case .jewelCase:
            return isFlipped ? "Close the case (F)" : "Open the jewel case to see the disc (F or Option-click). Right-click for other styles."
        case .flipWithSpinningDisc:
            return isFlipped ? "Show the front cover (F)" : "Turn the cover over; the disc slides out and spins (F or Option-click). Right-click for other styles."
        case .backOnly:
            return isFlipped ? "Show the front cover (F)" : "Turn the cover over to see the back (F or Option-click). Right-click for other styles."
        case .flipWithDiscs:
            return isFlipped ? "Show the front cover (F)" : (album.hasExtraImages
                ? "Turn the cover over to see the back and disc art (F or Option-click). Right-click for other styles."
                : "Turn the cover over (F or Option-click). Right-click for other styles.")
        }
    }

    var body: some View {
        let layout = compact
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 24))
            : AnyLayout(VStackLayout(spacing: 8))
        Group {
            if let album {
                let isCurrent = player.currentAlbumID == album.id
                layout {
                    VStack(alignment: compact ? .leading : .center, spacing: 4) {
                        if album.isDemo || album.missingMetadata {
                            HStack(spacing: 8) {
                                if album.isDemo { DemoChip() }
                                if album.missingMetadata {
                                    Label("Missing album info", systemImage: "exclamationmark.circle")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(height: 16)
                        }
                        Text(album.title)
                            .font(Typography.albumTitle(compact ? 24 : 26))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(album.artist)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(meta(album))
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
                    HStack(spacing: 10) {
                        Button(action: onPlay) {
                            Label(isCurrent ? (player.isPlaying ? "Pause" : "Resume") : "Play",
                                  systemImage: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .help(isCurrent ? "Pause or resume this album" : "Play this album from the start")
                        if media == .cassette && isCurrent {
                            TapeTransportButtons()
                        }
                        if media == .eightTrack && isCurrent {
                            EightTrackProgramButton()
                        }
                        Button(action: onTracks) {
                            Label("Tracks", systemImage: "list.bullet")
                        }
                        .buttonStyle(PillButtonStyle())
                        .help("Show the track list (Return)")
                        if let onToggleOut, media == .vinyl || (media == .cassette && cased) {
                            // Out or back in, independent of turning the sleeve over.
                            Button(action: onToggleOut) {
                                Label(media == .vinyl ? "Record" : "Cassette", systemImage: media.symbol)
                            }
                            .buttonStyle(PillButtonStyle())
                            .help(media == .vinyl
                                  ? "Slide the record out of its sleeve, or back in. It comes out on its own while the album plays."
                                  : "Take the cassette out of its case, or put it back. It comes out on its own while the album plays.")
                            .contextMenu { AlbumMediaPicker(albumID: album.id) }
                        }
                        if let onFlip {
                            Button(action: onFlip) {
                                if media == .cassette && !cased {
                                    Label(isFlipped ? "Side A" : "Side B", systemImage: "rectangle.2.swap")
                                } else if media == .vinyl || media == .cassette || media == .eightTrack {
                                    Label(isFlipped ? "Front" : "Flip", systemImage: "rectangle.2.swap")
                                } else if turnStyle == .jewelCase {
                                    Label(isFlipped ? "Close" : "Open", systemImage: "opticaldisc")
                                } else {
                                    Label(isFlipped ? "Front" : "Flip", systemImage: "rectangle.2.swap")
                                }
                            }
                            .buttonStyle(PillButtonStyle())
                            .help(flipHelp(album))
                            .contextMenu {
                                AlbumMediaPicker(albumID: album.id)
                                Divider()
                                Picker("When Turning a Cover Over", selection: $turnStyleSetting) {
                                    ForEach(CoverTurnStyle.allCases) { Text($0.label).tag($0) }
                                }
                                .pickerStyle(.inline)
                            }
                        }
                        if isCurrent {
                            HStack(spacing: 6) {
                                NowPlayingBars(playing: player.isPlaying, color: Palette.accent(scheme), height: 11)
                                Text(player.isPlaying ? "Now Playing" : "Paused")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Palette.accent(scheme))
                            }
                            .padding(.leading, 4)
                            .accessibilityElement(children: .combine)
                        } else if let playing = player.currentAlbum {
                            Button {
                                state.reveal(playing.id)
                            } label: {
                                HStack(spacing: 6) {
                                    NowPlayingBars(playing: player.isPlaying, color: .secondary, height: 10)
                                    Text("Playing: \(playing.title)").lineLimit(1)
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: 220)
                            .help("Go to the album that’s playing (⌘L)")
                        }
                    }
                    .fixedSize(horizontal: compact, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, compact ? 32 : 24)
        .animation(nil, value: album?.id)
    }

    private func meta(_ album: Album) -> String {
        var parts: [String] = []
        if let y = album.year { parts.append(String(y)) }
        let n = album.trackIDs.count
        parts.append(n == 1 ? "1 track" : "\(n) tracks")
        parts.append(formatLongDuration(library.totalDuration(album)))
        if let g = album.genre, g != "Demo" { parts.append(g) }
        return parts.joined(separator: " · ")
    }
}

/// A slim position bar for jumping through large collections.
struct CollectionScrubber: View {
    @ObservedObject var flow: CoverFlowController
    let count: Int

    var body: some View {
        Slider(value: Binding(get: { Double(flow.index) },
                              set: { flow.go(to: Int($0.rounded()), animated: false) }),
               in: 0...Double(max(count - 1, 1)))
            .controlSize(.mini)
            .opacity(0.55)
            .accessibilityLabel("Position in collection")
            .accessibilityValue("Album \(flow.index + 1) of \(count)")
    }
}

/// Captures trackpad and mouse-wheel scrolling over a region without blocking clicks.
struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (NSEvent) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onScroll = onScroll
        return v
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class CatcherView: NSView {
        var onScroll: ((NSEvent) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let p = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return event }
                self.onScroll?(event)
                return nil
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
