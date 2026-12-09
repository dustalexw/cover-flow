import SwiftUI
import AppKit

// MARK: - Visual settings

/// The look of vinyl and cassettes in Cover Flow (Settings › Analog Emulation),
/// plus which media each album is shown as.
struct AnalogLook: Equatable {
    var media: PhysicalMedia = .cd
    var albumMedia: [String: String] = [:]
    var speed: VinylSpeed = .rpm33
    var vinylColor: VinylColor = .black
    var finish: SleeveFinish = .matte
    var innerSleeve = true
    var shell: CassetteShell = .smoked
    var cased = true

    func media(for album: Album) -> PhysicalMedia {
        // Called for every visible cover on every frame of a scroll: skip the work when
        // there is nothing per album to look up.
        if albumMedia.isEmpty && media != .auto { return media }
        var settings = AnalogSettings()
        settings.media = media
        settings.albumMedia = albumMedia
        return settings.media(for: album)
    }
}

/// Reads every look preference with @AppStorage, so Cover Flow redraws when one changes.
struct AnalogLookReader<Content: View>: View {
    @AppStorage(AnalogSettings.Key.media) private var media: PhysicalMedia = .cd
    @AppStorage(AnalogSettings.Key.albumMedia) private var albumMedia = "{}"
    @AppStorage(AnalogSettings.Key.speed) private var speed: VinylSpeed = .rpm33
    @AppStorage(AnalogSettings.Key.vinylColor) private var vinylColor: VinylColor = .black
    @AppStorage(AnalogSettings.Key.sleeveFinish) private var finish: SleeveFinish = .matte
    @AppStorage(AnalogSettings.Key.innerSleeve) private var innerSleeve = true
    @AppStorage(AnalogSettings.Key.shell) private var shell: CassetteShell = .smoked
    @AppStorage(AnalogSettings.Key.cased) private var cased = true
    private let content: (AnalogLook) -> Content

    init(@ViewBuilder content: @escaping (AnalogLook) -> Content) { self.content = content }

    var body: some View {
        content(AnalogLook(media: media, albumMedia: AnalogSettings.decodeAlbumMedia(albumMedia), speed: speed,
                           vinylColor: vinylColor, finish: finish, innerSleeve: innerSleeve, shell: shell, cased: cased))
    }
}

extension PhysicalMedia {
    /// Toolbar and menu symbol.
    var symbol: String {
        switch self {
        case .cd: return "opticaldisc"
        case .vinyl: return "circle.circle.fill"
        case .cassette: return "recordingtape"
        case .eightTrack: return "8.square"
        case .auto: return "wand.and.stars"
        }
    }
}

// MARK: - Toolbar selector

/// CD | Vinyl | Cassette | Auto, beside the visualizer button.
struct MediaSelector: View {
    @AppStorage(AnalogSettings.Key.media) private var media: PhysicalMedia = .cd

    var body: some View {
        Picker("Media", selection: $media) {
            ForEach(PhysicalMedia.allCases) { option in
                Image(systemName: option.symbol)
                    .accessibilityLabel(option.label)
                    .help(option.label)
                    .tag(option)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Show albums as Compact Disc, Vinyl LP, Cassette, 8-Track, or Auto (from each album’s genre tag or release decade)")
        .accessibilityLabel("Physical media")
        .accessibilityValue(media.label)
    }
}

/// "Show This Album As" — follows the toolbar, or a fixed media for this album.
struct AlbumMediaPicker: View {
    let albumID: UUID
    @AppStorage(AnalogSettings.Key.albumMedia) private var albumMedia = "{}"

    init(albumID: UUID) { self.albumID = albumID }

    var body: some View {
        let current = AnalogSettings.decodeAlbumMedia(albumMedia)[albumID.uuidString].flatMap(PhysicalMedia.init)
        Picker("Show This Album As", selection: Binding<PhysicalMedia?>(
            get: { current },
            set: { AnalogSettings.setOverride($0, for: albumID) })) {
            Text("Same as Toolbar").tag(PhysicalMedia?.none)
            Divider()
            ForEach(PhysicalMedia.allCases) { Label($0.label, systemImage: $0.symbol).tag(PhysicalMedia?.some($0)) }
        }
    }
}

// MARK: - Playback timing

/// Where the album's playback is, extrapolated between the engine's position updates
/// so reels and platters turn smoothly.
struct PlaybackAnchor: Equatable {
    var position: Double = 0
    var date = Date()
    var running = false
    func position(at now: Date) -> Double { running ? position + max(0, now.timeIntervalSince(date)) : position }
}

/// A rotation that keeps its angle when it stops and resumes from there.
struct TurntableClock: Equatable {
    var baseDegrees: Double = 0
    var since: Date?
    var degreesPerSecond: Double
    /// Where a hand is holding the record, overriding the motor.
    var held: Double?

    func degrees(at now: Date) -> Double {
        if let held { return held }
        guard let since else { return baseDegrees }
        return (baseDegrees + now.timeIntervalSince(since) * degreesPerSecond).truncatingRemainder(dividingBy: 360)
    }
    mutating func set(running: Bool, at now: Date = Date()) {
        if running, since == nil { since = now }
        else if !running, since != nil { baseDegrees = degrees(at: now); since = nil }
    }
    /// Hold the record at an angle, or (nil) let the motor take it on from there.
    mutating func hold(_ degrees: Double?, at now: Date = Date()) {
        if held != nil, degrees == nil, let last = held {
            baseDegrees = last.truncatingRemainder(dividingBy: 360)
            if since != nil { since = now }
        }
        held = degrees
    }

    mutating func setSpeed(_ speed: Double, at now: Date = Date()) {
        guard speed != degreesPerSecond else { return }
        if since != nil { baseDegrees = degrees(at: now); since = now }
        degreesPerSecond = speed
    }
}

// MARK: - Vinyl

/// A 12" LP: the cardboard jacket, an inner sleeve, and the record, which rests
/// mostly inside the jacket and slides out to the right when inspected or playing.
struct VinylPackage: View {
    let album: Album
    let size: CGFloat
    let look: AnalogLook
    let out: Bool
    let spinning: Bool
    let reduceMotion: Bool
    /// The playing album's record can be grabbed and scratched once it's out.
    var scratchable = false
    /// The jacket turned over to its back (the record comes out too).
    var flipped = false

    var body: some View {
        let diameter = size * 0.97
        ZStack {
            VinylRecord(album: album, diameter: diameter, look: look, spinning: spinning && out && !reduceMotion,
                        scratchable: scratchable && out)
                .frame(width: diameter, height: diameter)
                // Resting: 85 % inside the jacket; out: drawn clear like the CD.
                .offset(x: out ? size * 0.56 : size * 0.15)
                .animation(reduceMotion ? .easeOut(duration: 0.2)
                           : .spring(response: 0.7, dampingFraction: 0.84).delay(out ? 0.05 : 0), value: out)
                .accessibilityHidden(true)
            VinylJacketTurning(album: album, size: size, finish: look.finish, innerSleeve: look.innerSleeve,
                               flipped: flipped, reduceMotion: reduceMotion)
        }
        .frame(width: size, height: size)
    }
}

/// The jacket, turning over to its back like a CD sleeve. The back isn't built until it
/// turns (FlippableCover), so scrolling past stays cheap.
struct VinylJacketTurning: View {
    let album: Album
    let size: CGFloat
    let finish: SleeveFinish
    /// The paper inner sleeve peeking out of the open edge. It turns with the jacket, so
    /// nothing white is left standing behind it.
    var innerSleeve = false
    let flipped: Bool
    let reduceMotion: Bool

    var body: some View {
        FlippableCover(angle: flipped ? 180 : 0, reduceMotion: reduceMotion) {
            ZStack {
                if innerSleeve {
                    InnerSleeve(size: size)
                        .offset(x: size * 0.045)
                        .accessibilityHidden(true)
                }
                VinylJacket(album: album, size: size, finish: finish).equatable()
            }
        } back: {
            EditionBackCover(album: album, size: size, media: .vinyl, cornerRadius: 1.5)
        }
        .frame(width: size, height: size)
    }
}

/// The back of a vinyl sleeve or cassette J-card: the edition's own back (Find Artwork
/// Online › Vinyl or Cassette), else the album's back cover, else a printed one.
struct EditionBackCover: View {
    let album: Album
    let size: CGFloat
    let media: PhysicalMedia
    var cornerRadius: CGFloat = 3

    var body: some View {
        if let back = album.formatImage(media, .back) {
            AlbumImageView(image: back, pointSize: size, cornerRadius: cornerRadius, fill: true)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .accessibilityElement()
                .accessibilityLabel("Back of the \(media.label.lowercased()) edition of \(album.title)")
                .accessibilityAddTraits(.isImage)
        } else {
            BackCoverView(album: album, size: size)
        }
    }
}

/// A cassette case seen from behind: the J-card's back through the clear shell.
struct CassetteCaseBack: View {
    let album: Album
    let size: CGFloat

    var body: some View {
        let width = size * 0.63
        ZStack {
            Color(white: 0.12)
            Group {
                if let back = album.formatImage(.cassette, .back) {
                    AlbumImageView(image: back, pointSize: size, cornerRadius: 0, fill: true)
                } else if let back = album.backImage {
                    AlbumImageView(image: back, pointSize: size, cornerRadius: 0, fill: true)
                } else {
                    BackCoverView(album: album, size: size * 0.95)
                }
            }
            .frame(width: width * 0.96, height: size * 0.95)
            .clipped()
            RoundedRectangle(cornerRadius: size * 0.012)
                .fill(LinearGradient(colors: [.white.opacity(0.18), .clear, .white.opacity(0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: size * 0.012)
                .strokeBorder(Color.white.opacity(0.3), lineWidth: max(0.8, size * 0.005))
        }
        .frame(width: width, height: size * 0.98)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.012, style: .continuous))
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Back of the cassette case of \(album.title)")
        .accessibilityAddTraits(.isImage)
    }
}

/// The case, turning over to show the J-card's back.
struct CassetteCaseTurning: View {
    let album: Album
    let size: CGFloat
    let flipped: Bool
    let reduceMotion: Bool

    var body: some View {
        FlippableCover(angle: flipped ? 180 : 0, reduceMotion: reduceMotion) {
            CassetteCase(album: album, size: size).equatable()
        } back: {
            CassetteCaseBack(album: album, size: size)
        }
        .frame(width: size, height: size)
    }
}

/// The cardboard jacket: the cover printed on thin board, with worn edges, a spine
/// and a matte or glossy finish.
struct VinylJacket: View {
    let album: Album
    let size: CGFloat
    let finish: SleeveFinish

    var body: some View {
        ZStack(alignment: .leading) {
            if let edition = album.formatImage(.vinyl, .front) {
                AlbumImageView(image: edition, pointSize: size, cornerRadius: 1.5, fill: true)
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                ArtworkView(album: album, pointSize: size, cornerRadius: 1.5)
            }
            // Finish: a glossy laminate catches a broad diagonal highlight; matte board is flatter and a touch lighter.
            if finish == .gloss {
                LinearGradient(stops: [.init(color: .white.opacity(0.26), location: 0),
                                       .init(color: .white.opacity(0.06), location: 0.35),
                                       .init(color: .clear, location: 0.5),
                                       .init(color: .white.opacity(0.08), location: 0.95)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .blendMode(.screen)
            } else {
                Color.white.opacity(0.035).blendMode(.screen)
                LinearGradient(colors: [.white.opacity(0.07), .clear], startPoint: .top, endPoint: .center).blendMode(.screen)
            }
            // The spine: the fold along the left edge, with the title along it.
            ZStack {
                LinearGradient(colors: [.black.opacity(0.35), .white.opacity(0.08), .black.opacity(0.12)], startPoint: .leading, endPoint: .trailing)
                if size > 160 {
                    Text("\(album.artist.uppercased())  ·  \(album.title)")
                        .font(.system(size: max(4, size * 0.011), weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize()
                        .rotationEffect(.degrees(-90))
                        .frame(width: size * 0.016)
                        .blendMode(.overlay)
                }
            }
            .frame(width: size * 0.016)
            // Edge wear: whitened, slightly frayed board along the edges and corners.
            RoundedRectangle(cornerRadius: 1.5)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: max(0.6, size * 0.004))
                .blur(radius: max(0.3, size * 0.002))
            CornerWear(size: size)
            // The open edge on the right, where the record comes out.
            HStack { Spacer(); Rectangle().fill(Color.black.opacity(0.35)).frame(width: max(0.6, size * 0.004)) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 1.5, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Record sleeve of \(album.title)")
        .accessibilityAddTraits(.isImage)
    }
}

/// Lighter scuffs at the four corners of an often-handled sleeve.
private struct CornerWear: View {
    let size: CGFloat
    var body: some View {
        let r = size * 0.05
        ZStack {
            ForEach(0..<4, id: \.self) { corner in
                RadialGradient(colors: [.white.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: r)
                    .frame(width: r * 2, height: r * 2)
                    .position(x: corner % 2 == 0 ? 0 : size, y: corner < 2 ? 0 : size)
            }
        }
        .frame(width: size, height: size)
        .blendMode(.screen)
        .allowsHitTesting(false)
    }
}

/// The paper inner sleeve, peeking out of the jacket's open edge, with its thumb cut-out.
private struct InnerSleeve: View {
    let size: CGFloat
    var body: some View {
        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.86)], startPoint: .top, endPoint: .bottom))
            Circle()
                .fill(Color.black.opacity(0.55))
                .frame(width: size * 0.16, height: size * 0.16)
                .offset(x: size * 0.08)
        }
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
        .frame(width: size * 0.985, height: size * 0.975)
        .shadow(color: .black.opacity(0.25), radius: 2, x: 1)
    }
}

/// The record: polycarbonate black (or coloured, translucent vinyl from the album's tint),
/// a grooved surface with a quiet gap between tracks, a fixed anisotropic highlight
/// that stays put as the disc turns, and the centre label with its spindle hole.
struct VinylRecord: View {
    let album: Album
    let diameter: CGFloat
    let look: AnalogLook
    let spinning: Bool
    var scratchable = false
    @EnvironmentObject private var library: LibraryStore
    @State private var clock = TurntableClock(degreesPerSecond: VinylSpeed.rpm33.rpm * 6)

    var body: some View {
        let tracks = library.tracks(of: album)
        TimelineView(.animation(minimumInterval: nil, paused: !spinning)) { context in
            let degrees = clock.degrees(at: context.date)
            let radians = degrees * .pi / 180
            // A slightly warped pressing: a 0.5–1 mm rise and fall, twice a turn.
            let warp = diameter * 0.0025 * sin(2 * radians)
            ZStack {
                VinylSurface(album: album, diameter: diameter, look: look, tracks: tracks).equatable()
                    .rotationEffect(.degrees(degrees))
                VinylHighlight(diameter: diameter)
            }
            .rotation3DEffect(.degrees(spinning ? 0.9 * sin(radians) : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.3)
            .offset(y: spinning ? warp : 0)
        }
        .frame(width: diameter, height: diameter)
        .overlay {
            if scratchable {
                ScratchHandle(diameter: diameter, rpm: look.speed.rpm,
                              currentDegrees: { clock.degrees(at: Date()) },
                              onTurn: { clock.hold($0) })
            }
        }
        .shadow(color: .black.opacity(0.45), radius: diameter * 0.02, y: diameter * 0.01)
        .onAppear {
            clock.setSpeed(look.speed.rpm * 6)
            clock.set(running: spinning)
        }
        .onChange(of: spinning) { clock.set(running: spinning) }
        .onChange(of: look.speed) { clock.setSpeed(look.speed.rpm * 6) }
    }
}

/// Grab the record and turn it by hand: the music follows, backwards and forwards
/// (up to where it was), and carries on from there when you let go.
private struct ScratchHandle: View {
    let diameter: CGFloat
    let rpm: Double
    let currentDegrees: () -> Double
    let onTurn: (Double?) -> Void
    @EnvironmentObject private var player: PlayerEngine
    @State private var grab: (lastAngle: Double, turned: Double, base: Double)?
    @State private var hovering = false

    var body: some View {
        Circle()
            .fill(Color.white.opacity(0.001))
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .local)
                .onChanged { value in
                    let dx = value.location.x - diameter / 2, dy = value.location.y - diameter / 2
                    // Too close to the spindle to tell which way it turns.
                    guard Double(dx * dx + dy * dy) > Double(diameter * diameter) * 0.0025 else { return }
                    let angle = Double(atan2(dy, dx)) * 180 / .pi
                    if var held = grab {
                        var delta = angle - held.lastAngle
                        while delta > 180 { delta -= 360 }
                        while delta < -180 { delta += 360 }
                        held.turned += delta
                        held.lastAngle = angle
                        grab = held
                        player.scratch(to: held.turned / (rpm * 6))
                        onTurn(held.base + held.turned)
                    } else {
                        let base = currentDegrees()
                        grab = (angle, 0, base)
                        player.beginScratch()
                        onTurn(base)
                        NSCursor.closedHand.set()
                    }
                }
                .onEnded { _ in
                    grab = nil
                    player.endScratch()
                    onTurn(nil)
                    if hovering { NSCursor.openHand.set() }
                })
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if grab != nil { player.endScratch(); grab = nil }
                if hovering { NSCursor.pop(); hovering = false }
            }
            .help("Drag the record round to scratch it: back to go back, forward again to catch up. Let go to play on from there.")
            .accessibilityHidden(true)
    }
}

/// Everything that turns with the record.
private struct VinylSurface: View {
    let album: Album
    let diameter: CGFloat
    let look: AnalogLook
    let tracks: [Track]

    private var base: Color {
        switch look.vinylColor {
        case .black: return Color(white: 0.045)
        case .album:
            let tint = NSColor(hex: album.tintHex ?? "") ?? NSColor(red: 0.55, green: 0.1, blue: 0.12, alpha: 1)
            return Color(nsColor: tint.blended(withFraction: 0.15, of: .black) ?? tint).opacity(0.86)
        }
    }

    /// Track boundaries as fractions of the playing time, for the gaps in the grooves.
    private var boundaries: [Double] {
        let durations = tracks.map { max(0, $0.duration) }
        let total = durations.reduce(0, +)
        guard total > 0, durations.count > 1 else { return [] }
        var running = 0.0
        return durations.dropLast().map { running += $0; return running / total }
    }

    var body: some View {
        let label = diameter * 0.33
        ZStack {
            Circle().fill(base)
            Canvas { context, canvas in
                let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                let outer = canvas.width / 2
                let runIn = outer * 0.975, runOut = outer * 0.39
                let pitch = max(0.9, outer * 0.0065)
                // Micro-grooves between the run-in and the run-out.
                var r = runIn
                var odd = false
                while r > runOut {
                    let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                    context.stroke(ring, with: .color(.white.opacity(odd ? 0.045 : 0.018)), lineWidth: pitch * 0.5)
                    context.stroke(ring, with: .color(.black.opacity(0.35)), lineWidth: pitch * 0.18)
                    r -= pitch
                    odd.toggle()
                }
                // Smooth bands between tracks reflect a little more.
                for fraction in boundaries {
                    let rr = runIn - (runIn - runOut) * fraction
                    let band = Path(ellipseIn: CGRect(x: center.x - rr, y: center.y - rr, width: rr * 2, height: rr * 2))
                    context.stroke(band, with: .color(.white.opacity(0.10)), lineWidth: max(1, outer * 0.006))
                }
                // The glossy lip at the edge and the smooth run-out area.
                let lip = Path(ellipseIn: CGRect(x: center.x - outer * 0.99, y: center.y - outer * 0.99, width: outer * 1.98, height: outer * 1.98))
                context.stroke(lip, with: .color(.white.opacity(0.12)), lineWidth: max(0.8, outer * 0.012))
                let lead = Path(ellipseIn: CGRect(x: center.x - runOut, y: center.y - runOut, width: runOut * 2, height: runOut * 2))
                context.stroke(lead, with: .color(.white.opacity(0.08)), lineWidth: max(0.6, outer * 0.004))
            }
            VinylLabel(album: album, diameter: label, tracks: tracks, speed: look.speed)
            // The spindle hole, 7.24 mm on a 302 mm record.
            Circle().fill(Color.black).frame(width: diameter * 0.024, height: diameter * 0.024)
            Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5).frame(width: diameter * 0.026, height: diameter * 0.026)
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .drawingGroup()
    }
}

/// The paper label: the cover cropped round, with the track list printed in a ring.
private struct VinylLabel: View {
    let album: Album
    let diameter: CGFloat
    let tracks: [Track]
    let speed: VinylSpeed

    private var ringText: String {
        let list = tracks.prefix(14).enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "  ·  ")
        let head = "SIDE A  ·  \(speed == .rpm33 ? "33⅓" : speed.rawValue) RPM  ·  "
        return head + (list.isEmpty ? album.title : list) + "  ·  "
    }

    var body: some View {
        let edition = album.formatImage(.vinyl, .disc)
        ZStack {
            Circle().fill(Color(white: 0.9))
            if let edition {
                // A scan of the real label (Format Artwork), printed as it is.
                AlbumImageView(image: edition, pointSize: diameter, cornerRadius: 0, fill: true)
                    .frame(width: diameter, height: diameter)
                    .clipShape(Circle())
            } else {
                ArtworkView(album: album, pointSize: diameter, cornerRadius: 0)
                    .frame(width: diameter, height: diameter)
                    .clipShape(Circle())
                // Darken the outer ring so the printed track list reads.
                Circle()
                    .strokeBorder(Color.black.opacity(0.45), lineWidth: diameter * 0.13)
            }
            if diameter > 70 && edition == nil {
                RingText(text: ringText, radius: diameter * 0.435, fontSize: max(3, diameter * 0.045))
                    .foregroundStyle(.white.opacity(0.85))
            }
            Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
    }
}

/// Text set around a circle (clockwise from the top), trimmed to one turn.
private struct RingText: View {
    let text: String
    let radius: CGFloat
    let fontSize: CGFloat

    var body: some View {
        let advance = fontSize * 0.62
        let capacity = max(1, Int((2 * .pi * radius) / advance))
        let characters = Array(text.prefix(capacity))
        let step = 360.0 / Double(capacity)
        ZStack {
            ForEach(characters.indices, id: \.self) { i in
                Text(String(characters[i]))
                    .font(.system(size: fontSize, weight: .medium, design: .rounded))
                    .offset(y: -radius)
                    .rotationEffect(.degrees(Double(i) * step))
            }
        }
        .frame(width: radius * 2, height: radius * 2)
        .accessibilityHidden(true)
    }
}

/// The light from above caught by the grooves: two bright wedges either side of the
/// centre, sitting still while the record turns under them.
private struct VinylHighlight: View {
    let diameter: CGFloat
    var body: some View {
        ZStack {
            AngularGradient(stops: [
                .init(color: .clear, location: 0.00), .init(color: .white.opacity(0.20), location: 0.07),
                .init(color: .clear, location: 0.16), .init(color: .clear, location: 0.50),
                .init(color: .white.opacity(0.16), location: 0.57), .init(color: .clear, location: 0.66),
                .init(color: .clear, location: 1.00)], center: .center, angle: .degrees(-70))
            AngularGradient(stops: [
                .init(color: .clear, location: 0.20), .init(color: .white.opacity(0.06), location: 0.30),
                .init(color: .clear, location: 0.40), .init(color: .clear, location: 0.70),
                .init(color: .white.opacity(0.05), location: 0.80), .init(color: .clear, location: 0.90)],
                            center: .center, angle: .degrees(-70))
        }
        .blendMode(.screen)
        // Only the grooved area shines; the label stays matte paper.
        .mask(Circle().strokeBorder(Color.black, lineWidth: diameter * 0.32).frame(width: diameter * 0.98, height: diameter * 0.98))
        .frame(width: diameter, height: diameter)
        .allowsHitTesting(false)
    }
}

// MARK: - Cassette

/// A compact cassette: in its clear case behind the folded J-card, or bare. Inspecting
/// (or playing) slides the cassette out of the case to the right.
struct CassettePackage: View {
    let album: Album
    let size: CGFloat
    let look: AnalogLook
    let out: Bool
    let isPlayingAlbum: Bool
    let reduceMotion: Bool
    /// The playing cassette, centred: its tape can be dragged past the head by hand.
    var scrubbable = false
    /// The case turned over to its back (the cassette comes out too).
    var flipped = false

    var body: some View {
        Group {
            if look.cased {
                ZStack {
                    CassetteBody(album: album, width: size * 0.9, shell: look.shell, isPlayingAlbum: isPlayingAlbum, side: "A",
                                 scrubbable: scrubbable && out)
                        .equatable()
                        .rotationEffect(.degrees(out ? 0 : -90))
                        .offset(x: out ? size * 0.52 : 0)
                        .opacity(out ? 1 : 0)
                        .animation(reduceMotion ? .easeOut(duration: 0.2)
                                   : .spring(response: 0.65, dampingFraction: 0.84).delay(out ? 0.05 : 0), value: out)
                        .accessibilityHidden(true)
                    CassetteCaseTurning(album: album, size: size, flipped: flipped, reduceMotion: reduceMotion)
                }
            } else {
                // Bare: the cassette rests on the shelf; turning it over shows side B.
                FlippableCover(angle: out ? 180 : 0, reduceMotion: reduceMotion) {
                    CassetteBody(album: album, width: size, shell: look.shell, isPlayingAlbum: isPlayingAlbum, side: "A", onShelf: true,
                                 scrubbable: scrubbable && !out)
                        .equatable()
                } back: {
                    CassetteBody(album: album, width: size, shell: look.shell, isPlayingAlbum: false, side: "B", onShelf: true)
                        .equatable()
                }
                .frame(width: size, height: size, alignment: .bottom)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The clear polystyrene case, standing up, with the J-card's front flap behind it.
struct CassetteCase: View {
    let album: Album
    let size: CGFloat

    var body: some View {
        let width = size * 0.63
        let tint = Color(nsColor: NSColor(hex: album.tintHex ?? "") ?? NSColor(white: 0.18, alpha: 1))
        ZStack {
            // The J-card: the cover on top, title and artist on the strip below.
            VStack(spacing: 0) {
                ArtworkView(album: album, pointSize: width, cornerRadius: 0)
                    .frame(width: width * 0.94, height: width * 0.94)
                    .clipped()
                    .padding(.top, width * 0.03)
                VStack(spacing: size * 0.008) {
                    Text(album.artist.uppercased())
                        .font(.system(size: max(5, size * 0.03), weight: .heavy))
                        .tracking(size * 0.002)
                    Text(album.title)
                        .font(.system(size: max(5, size * 0.03), weight: .medium, design: .serif))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, width * 0.05)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: width * 0.96, height: size * 0.95)
            .background(LinearGradient(colors: [tint, tint.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            .overlay {
                // A cassette edition's own J-card (Format Artwork) replaces the made-up one.
                if let edition = album.formatImage(.cassette, .front) {
                    AlbumImageView(image: edition, pointSize: size, cornerRadius: 0, fill: true)
                        .frame(width: width * 0.96, height: size * 0.95)
                        .clipped()
                }
            }
            // The J-card's spine fold along the left edge.
            HStack(spacing: 0) {
                ZStack {
                    LinearGradient(colors: [.black.opacity(0.45), tint.opacity(0.9), .black.opacity(0.25)], startPoint: .leading, endPoint: .trailing)
                    if size > 160 {
                        Text("\(album.artist.uppercased())  ·  \(album.title)")
                            .font(.system(size: max(4, width * 0.03), weight: .bold))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(.white.opacity(0.75))
                            .rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: width * 0.06)
                .clipped()
                Spacer(minLength: 0)
            }
            .frame(width: width * 0.96, height: size * 0.95)
            // The clear shell: edge, sheen and the hinge knuckles at the bottom.
            RoundedRectangle(cornerRadius: size * 0.012)
                .fill(LinearGradient(stops: [.init(color: .white.opacity(0.22), location: 0),
                                             .init(color: .white.opacity(0.04), location: 0.4),
                                             .init(color: .clear, location: 0.55),
                                             .init(color: .white.opacity(0.07), location: 1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .blendMode(.screen)
            RoundedRectangle(cornerRadius: size * 0.012)
                .strokeBorder(Color.white.opacity(0.3), lineWidth: max(0.8, size * 0.005))
            VStack {
                Spacer()
                HStack(spacing: width * 0.5) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(width: width * 0.14, height: size * 0.012)
                    Capsule().fill(Color.white.opacity(0.22)).frame(width: width * 0.14, height: size * 0.012)
                }
                .padding(.bottom, size * 0.008)
            }
        }
        .frame(width: width, height: size * 0.98)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.012, style: .continuous))
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Cassette case of \(album.title)")
        .accessibilityAddTraits(.isImage)
    }
}

/// Tape-pack geometry for a C-cassette side: hubs 11 mm in radius, a full pack 24 mm,
/// tape running at 4.76 cm/s. Reels turn at tape speed ÷ pack radius, so the
/// emptying feed reel speeds up while the filling take-up reel slows down.
struct TapeReels: Equatable {
    static let hubRadius = 11.0, fullRadius = 24.0, tapeSpeed = 47.6   // mm, mm, mm/s

    /// Feed (left) and take-up (right) pack radii in mm, `progress` 0…1 through the side.
    static func radii(progress: Double) -> (feed: Double, takeUp: Double) {
        let p = min(1, max(0, progress.isFinite ? progress : 0))
        let span = fullRadius * fullRadius - hubRadius * hubRadius
        return ((hubRadius * hubRadius + span * (1 - p)).squareRoot(), (hubRadius * hubRadius + span * p).squareRoot())
    }

    /// How far each reel has turned (degrees) after `seconds` of a side lasting `total`
    /// seconds: the integral of tape speed over pack radius.
    static func angles(seconds: Double, total: Double) -> (feed: Double, takeUp: Double) {
        guard total > 0, seconds.isFinite else { return (0, 0) }
        let length = tapeSpeed * total
        let x = min(length, max(0, tapeSpeed * seconds))
        let c = (fullRadius * fullRadius - hubRadius * hubRadius) / length
        let h2 = hubRadius * hubRadius
        let takeUp = 2 / c * ((h2 + c * x).squareRoot() - hubRadius)
        let feed = 2 / c * ((h2 + c * length).squareRoot() - (h2 + c * (length - x)).squareRoot())
        return (feed * 180 / .pi, takeUp * 180 / .pi)
    }
}

/// The cassette shell itself, laid flat (landscape). Proportions follow the real
/// 100 × 63.8 mm shell; one unit below is a millimetre.
struct CassetteBody: View {
    let album: Album
    let width: CGFloat
    let shell: CassetteShell
    let isPlayingAlbum: Bool
    let side: String
    /// Sit at the bottom of a square (bare, on the Cover Flow shelf) instead of centred.
    var onShelf = false
    var scrubbable = false

    var body: some View {
        let mm = width / 100
        let height = 63.8 * mm
        ZStack {
            CassetteShellFace(album: album, mm: mm, shell: shell, side: side)
            Group {
                if isPlayingAlbum {
                    LiveCassetteReels(album: album, mm: mm, shell: shell)
                } else {
                    CassetteReels(mm: mm, shell: shell, progress: 0, feedAngle: 0, takeUpAngle: 0)
                }
            }
            CassetteLabel(album: album, mm: mm, shell: shell, side: side)
            CassetteScrews(mm: mm)
            if scrubbable && isPlayingAlbum {
                TapeScrubHandle(mm: mm)
            }
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.4), radius: mm * 1.5, y: mm * 0.8)
        .frame(width: width, height: onShelf ? width : height, alignment: .bottom)
    }
}

private extension CassetteShell {
    var plastic: Color {
        switch self {
        case .smoked: return Color(white: 0.16).opacity(0.88)
        case .white: return Color(white: 0.93)
        case .black: return Color(white: 0.07)
        }
    }
    var seam: Color { self == .white ? .black.opacity(0.18) : .white.opacity(0.14) }
}

/// Window cut-out in the label, in millimetres.
private let cassetteWindow = CGRect(x: 18, y: 16, width: 64, height: 21)

private struct CassetteShellFace: View {
    let album: Album
    let mm: CGFloat
    let shell: CassetteShell
    let side: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3 * mm).fill(shell.plastic)
            // Moulded texture and the sonic weld seam around the edge.
            RoundedRectangle(cornerRadius: 3 * mm)
                .fill(LinearGradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.12)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 2.4 * mm)
                .strokeBorder(shell.seam, lineWidth: max(0.5, 0.35 * mm))
                .padding(1.6 * mm)
            // The head opening: a trapezoid along the bottom with the capstan holes and the tape.
            HeadArea(mm: mm, shell: shell)
        }
        .frame(width: 100 * mm, height: 63.8 * mm)
    }
}

private struct HeadArea: View {
    let mm: CGFloat
    let shell: CassetteShell
    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: 21 * mm, y: 63.8 * mm))
                p.addLine(to: CGPoint(x: 26 * mm, y: 52 * mm))
                p.addLine(to: CGPoint(x: 74 * mm, y: 52 * mm))
                p.addLine(to: CGPoint(x: 79 * mm, y: 63.8 * mm))
                p.closeSubpath()
            }
            .fill(shell == .white ? Color(white: 0.85) : Color.black.opacity(0.35))
            // The tape crossing the head opening.
            Rectangle().fill(Color(red: 0.24, green: 0.15, blue: 0.09))
                .frame(width: 56 * mm, height: 0.9 * mm)
                .offset(x: 22 * mm, y: 61.6 * mm)
            ForEach([31.0, 69.0], id: \.self) { x in
                Circle().fill(Color.black.opacity(0.75))
                    .frame(width: 3 * mm, height: 3 * mm)
                    .offset(x: CGFloat(x - 1.5) * mm, y: 56 * mm)
            }
            ForEach([40.0, 50.0, 60.0], id: \.self) { x in
                RoundedRectangle(cornerRadius: 0.5 * mm).fill(Color.black.opacity(0.7))
                    .frame(width: 4.5 * mm, height: 3 * mm)
                    .offset(x: CGFloat(x - 2.25) * mm, y: 58.5 * mm)
            }
        }
        .frame(width: 100 * mm, height: 63.8 * mm, alignment: .topLeading)
    }
}

/// The paper label stuck over the shell, with the window cut out of it.
private struct CassetteLabel: View {
    let album: Album
    let mm: CGFloat
    let shell: CassetteShell
    let side: String

    var body: some View {
        let label = CGRect(x: 6 * mm, y: 4.5 * mm, width: 88 * mm, height: 44 * mm)
        let window = CGRect(x: cassetteWindow.minX * mm, y: cassetteWindow.minY * mm,
                            width: cassetteWindow.width * mm, height: cassetteWindow.height * mm)
        let tint = Color(nsColor: NSColor(hex: album.tintHex ?? "") ?? NSColor(red: 0.8, green: 0.35, blue: 0.2, alpha: 1))
        ZStack(alignment: .topLeading) {
            Path { p in
                p.addRoundedRect(in: label, cornerSize: CGSize(width: 1.5 * mm, height: 1.5 * mm))
                p.addRoundedRect(in: window, cornerSize: CGSize(width: 3 * mm, height: 3 * mm))
            }
            .fill(Color(red: 0.97, green: 0.95, blue: 0.9), style: FillStyle(eoFill: true))
            if let edition = album.formatImage(.cassette, .disc) {
                // A photo of the edition's cassette (Format Artwork) as the label print.
                AlbumImageView(image: edition, pointSize: label.width, cornerRadius: 0, fill: true)
                    .frame(width: 100 * mm, height: 63.8 * mm)
                    .clipped()
                    .mask(Path { p in
                        p.addRoundedRect(in: label, cornerSize: CGSize(width: 1.5 * mm, height: 1.5 * mm))
                        p.addRoundedRect(in: window, cornerSize: CGSize(width: 3 * mm, height: 3 * mm))
                    }.fill(style: FillStyle(eoFill: true)))
            }
            if album.formatImage(.cassette, .disc) == nil {
                // A coloured stripe below the window, as on many stock labels.
                Rectangle().fill(tint)
                    .frame(width: label.width, height: 5 * mm)
                    .offset(x: label.minX, y: window.maxY + 2 * mm)
                // Side letter and the writing lines on top.
                Text(side)
                    .font(.system(size: 7 * mm, weight: .black, design: .rounded))
                    .foregroundStyle(tint)
                    .offset(x: label.minX + 2.5 * mm, y: label.minY + 1.2 * mm)
                VStack(alignment: .leading, spacing: 0.6 * mm) {
                    Text(album.title)
                        .font(.system(size: max(3, 3.6 * mm), weight: .semibold, design: .serif))
                    Text(album.artist)
                        .font(.system(size: max(3, 2.8 * mm), weight: .regular))
                        .opacity(0.7)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Color(white: 0.12))
                .frame(width: 68 * mm, alignment: .leading)
                .offset(x: label.minX + 12 * mm, y: label.minY + 1.8 * mm)
            }
            // Window frame.
            RoundedRectangle(cornerRadius: 3 * mm)
                .strokeBorder(Color.black.opacity(0.3), lineWidth: max(0.5, 0.4 * mm))
                .frame(width: window.width, height: window.height)
                .offset(x: window.minX, y: window.minY)
        }
        .frame(width: 100 * mm, height: 63.8 * mm, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// Five brass screws: four corners and one at the bottom centre.
private struct CassetteScrews: View {
    let mm: CGFloat
    var body: some View {
        let points = [CGPoint(x: 4, y: 4), CGPoint(x: 96, y: 4), CGPoint(x: 4, y: 59.8), CGPoint(x: 96, y: 59.8), CGPoint(x: 50, y: 49.5)]
        ZStack(alignment: .topLeading) {
            ForEach(points.indices, id: \.self) { i in
                ZStack {
                    Circle().fill(RadialGradient(colors: [Color(red: 0.95, green: 0.82, blue: 0.5), Color(red: 0.6, green: 0.45, blue: 0.2)],
                                                 center: .topLeading, startRadius: 0, endRadius: 2.2 * mm))
                    Rectangle().fill(Color.black.opacity(0.5)).frame(width: 1.8 * mm, height: 0.35 * mm)
                    Rectangle().fill(Color.black.opacity(0.5)).frame(width: 0.35 * mm, height: 1.8 * mm)
                }
                .frame(width: 2.4 * mm, height: 2.4 * mm)
                .offset(x: (points[i].x - 1.2) * mm, y: (points[i].y - 1.2) * mm)
            }
        }
        .frame(width: 100 * mm, height: 63.8 * mm, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// The reels for the playing album, driven by the playback position through the whole album.
/// Drag the tape past the head by hand: right plays on, left goes back, at the speed
/// of the hand (a cassette's tape moves 4.76 cm a second, so half its width is about a
/// second of music). Let go to play on from there.
private struct TapeScrubHandle: View {
    let mm: CGFloat
    @EnvironmentObject private var player: PlayerEngine
    @State private var scrubbing = false
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.001))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .local)
                .onChanged { value in
                    if !scrubbing {
                        scrubbing = true
                        player.beginScratch(tape: true)
                        NSCursor.closedHand.set()
                    }
                    player.scratch(to: Double(value.translation.width / mm) / TapeReels.tapeSpeed)
                }
                .onEnded { _ in
                    scrubbing = false
                    player.endScratch()
                    if hovering { NSCursor.openHand.set() }
                })
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if scrubbing { player.endScratch(); scrubbing = false }
                if hovering { NSCursor.pop(); hovering = false }
            }
            // The window and the tape across the head, not the whole shell.
            .frame(width: 84 * mm, height: 50 * mm)
            .position(x: 50 * mm, y: 38 * mm)
            .help("Drag the tape sideways to scrub it past the head: right to go on, left to go back. Let go to play on from there.")
            .accessibilityHidden(true)
    }
}

private struct LiveCassetteReels: View {
    let album: Album
    let mm: CGFloat
    let shell: CassetteShell
    @EnvironmentObject private var player: PlayerEngine
    @EnvironmentObject private var library: LibraryStore
    @State private var anchor = PlaybackAnchor()

    /// Seconds into the album before the current track, and the album's length.
    private var albumTiming: (before: Double, total: Double) {
        let tracks = library.tracks(of: album)
        let total = tracks.reduce(0) { $0 + max(0, $1.duration) }
        guard let current = player.currentTrackID, let index = tracks.firstIndex(where: { $0.id == current }) else {
            return (0, max(total, player.duration))
        }
        let before = tracks[..<index].reduce(0) { $0 + max(0, $1.duration) }
        return (before, max(total, before + player.duration))
    }

    /// While the tape winds, the reels follow the transport through the queue.
    private func windingSeconds(at date: Date, tracks: [Track], total: Double) -> Double? {
        guard player.tapeWind != nil, let position = player.windQueuePosition(at: date),
              let location = player.queueLocation(position), let id = player.queue[safe: location.index] else { return nil }
        guard let index = tracks.firstIndex(where: { $0.id == id }) else {
            // Wound into another album: the side is either finished or not started.
            let albumIDs = Set(tracks.map(\.id))
            let firstHere = player.queue.firstIndex { albumIDs.contains($0) } ?? 0
            return location.index < firstHere ? 0 : total
        }
        return tracks[..<index].reduce(0) { $0 + max(0, $1.duration) } + location.seconds
    }

    var body: some View {
        let timing = albumTiming
        let tracks = library.tracks(of: album)
        TimelineView(.animation(minimumInterval: nil, paused: !anchor.running && player.tapeWind == nil)) { context in
            let seconds = windingSeconds(at: context.date, tracks: tracks, total: timing.total)
                ?? timing.before + (player.scratchTime ?? anchor.position(at: context.date))
            let angles = TapeReels.angles(seconds: seconds, total: timing.total)
            CassetteReels(mm: mm, shell: shell, progress: timing.total > 0 ? seconds / timing.total : 0,
                          feedAngle: angles.feed, takeUpAngle: angles.takeUp)
        }
        .onAppear { reanchor() }
        .onChange(of: player.currentTime) { reanchor() }
        .onChange(of: player.isPlaying) { reanchor() }
        .onChange(of: player.isBuffering) { reanchor() }
    }

    private func reanchor() {
        anchor = PlaybackAnchor(position: player.currentTime, date: Date(), running: player.isPlaying && !player.isBuffering)
    }
}

/// Two spoked hubs and the wound tape packs seen through the window.
private struct CassetteReels: View {
    let mm: CGFloat
    let shell: CassetteShell
    let progress: Double
    let feedAngle: Double
    let takeUpAngle: Double

    var body: some View {
        let radii = TapeReels.radii(progress: progress)
        let window = CGRect(x: cassetteWindow.minX * mm, y: cassetteWindow.minY * mm,
                            width: cassetteWindow.width * mm, height: cassetteWindow.height * mm)
        let hubY = 26.5 * mm
        ZStack(alignment: .topLeading) {
            // Inside the window: smoked backing, then the two packs and hubs.
            Rectangle().fill(Color.black.opacity(shell == .white ? 0.25 : 0.5))
            reel(radius: radii.feed, angle: feedAngle).position(x: (50 - 21.25) * mm, y: hubY)
            reel(radius: radii.takeUp, angle: takeUpAngle).position(x: (50 + 21.25) * mm, y: hubY)
            // The window's clear plastic.
            LinearGradient(colors: [.white.opacity(0.16), .clear, .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .blendMode(.screen)
        }
        .frame(width: 100 * mm, height: 63.8 * mm, alignment: .topLeading)
        .mask(RoundedRectangle(cornerRadius: 3 * mm).frame(width: window.width, height: window.height)
            .position(x: window.midX, y: window.midY))
        .accessibilityHidden(true)
    }

    private func reel(radius: Double, angle: Double) -> some View {
        let pack = CGFloat(radius) * 2 * mm
        let hub = CGFloat(TapeReels.hubRadius) * 2 * mm
        return ZStack {
            // The tape pack, with faint winding rings.
            Circle().fill(RadialGradient(colors: [Color(red: 0.30, green: 0.19, blue: 0.11), Color(red: 0.20, green: 0.12, blue: 0.07)],
                                         center: .center, startRadius: hub / 2, endRadius: pack / 2))
                .frame(width: pack, height: pack)
            Circle().strokeBorder(Color.white.opacity(0.06), lineWidth: max(0.4, 0.25 * mm))
                .frame(width: pack * 0.8 + hub * 0.2, height: pack * 0.8 + hub * 0.2)
            // The hub: white plastic with six drive teeth inside, turning with the pack.
            ZStack {
                Circle().fill(Color(white: 0.92)).frame(width: hub, height: hub)
                Circle().fill(Color(white: 0.2)).frame(width: hub * 0.62, height: hub * 0.62)
                ForEach(0..<6, id: \.self) { i in
                    Rectangle().fill(Color(white: 0.92))
                        .frame(width: hub * 0.09, height: hub * 0.16)
                        .offset(y: -hub * 0.24)
                        .rotationEffect(.degrees(Double(i) * 60))
                }
                Rectangle().fill(Color(white: 0.75)).frame(width: hub * 0.08, height: hub * 0.2).offset(y: -hub * 0.4)
            }
            .rotationEffect(.degrees(angle))
        }
    }
}

// MARK: - Settings

/// Settings › Analog Emulation.
struct AnalogEmulationSettings: View {
    @AppStorage(AnalogSettings.Key.media) private var media: PhysicalMedia = .cd
    @AppStorage(AnalogSettings.Key.enabled) private var enabled = true
    @AppStorage(AnalogSettings.Key.surfaceNoise) private var surfaceNoise = AnalogSettings.Default.surfaceNoise
    @AppStorage(AnalogSettings.Key.dust) private var dust = AnalogSettings.Default.dust
    @AppStorage(AnalogSettings.Key.speed) private var speed: VinylSpeed = .rpm33
    @AppStorage(AnalogSettings.Key.vinylColor) private var vinylColor: VinylColor = .black
    @AppStorage(AnalogSettings.Key.sleeveFinish) private var finish: SleeveFinish = .matte
    @AppStorage(AnalogSettings.Key.innerSleeve) private var innerSleeve = true
    @AppStorage(AnalogSettings.Key.hiss) private var hiss = AnalogSettings.Default.hiss
    @AppStorage(AnalogSettings.Key.tapeType) private var tapeType: TapeType = .typeI
    @AppStorage(AnalogSettings.Key.wowFlutter) private var wowFlutter = AnalogSettings.Default.wowFlutter
    @AppStorage(AnalogSettings.Key.shell) private var shell: CassetteShell = .smoked
    @AppStorage(AnalogSettings.Key.cased) private var cased = true
    @AppStorage(AnalogSettings.Key.autoMute) private var autoMute = true
    @AppStorage(AnalogSettings.Key.fadeSeconds) private var fadeSeconds = AnalogSettings.Default.fadeSeconds
    @AppStorage(AnalogSettings.Key.rumble) private var rumble = AnalogSettings.Default.rumble
    @AppStorage(AnalogSettings.Key.crackle) private var crackle = AnalogSettings.Default.crackle
    @AppStorage(AnalogSettings.Key.warp) private var warp = AnalogSettings.Default.warp
    @AppStorage(AnalogSettings.Key.grooveWear) private var grooveWear = AnalogSettings.Default.grooveWear
    @AppStorage(AnalogSettings.Key.stereoWidth) private var stereoWidth = AnalogSettings.Default.stereoWidth
    @AppStorage(AnalogSettings.Key.cartridge) private var cartridge: Cartridge = .movingMagnet
    @AppStorage(AnalogSettings.Key.needleDrop) private var needleDrop = true
    @AppStorage(AnalogSettings.Key.flutter) private var flutter = AnalogSettings.Default.flutter
    @AppStorage(AnalogSettings.Key.saturation) private var saturation = AnalogSettings.Default.saturation
    @AppStorage(AnalogSettings.Key.dropouts) private var dropouts = AnalogSettings.Default.dropouts
    @AppStorage(AnalogSettings.Key.azimuth) private var azimuth = AnalogSettings.Default.azimuth
    @AppStorage(AnalogSettings.Key.tapeAge) private var tapeAge = AnalogSettings.Default.tapeAge
    @AppStorage(AnalogSettings.Key.printThrough) private var printThrough = AnalogSettings.Default.printThrough
    @AppStorage(AnalogSettings.Key.noiseReduction) private var noiseReduction: NoiseReduction = .off
    @AppStorage(AnalogSettings.Key.hum) private var hum = AnalogSettings.Default.hum
    @AppStorage(AnalogSettings.Key.humFrequency) private var humFrequency: HumFrequency = .hz60
    @AppStorage(AnalogSettings.Key.intensity) private var intensity = AnalogSettings.Default.intensity
    @AppStorage(AnalogSettings.Key.motorSeconds) private var motorSeconds = AnalogSettings.Default.motorSeconds
    @AppStorage(AnalogSettings.Key.motor) private var motor = true
    @AppStorage(AnalogSettings.Key.innerGroove) private var innerGroove = AnalogSettings.Default.innerGroove
    @AppStorage(AnalogSettings.Key.runout) private var runout = true
    @AppStorage(AnalogSettings.Key.transportNoise) private var transportNoise = AnalogSettings.Default.transportNoise
    @AppStorage(AnalogSettings.Key.autoReverse) private var autoReverse = true
    @AppStorage(AnalogSettings.Key.eightHiss) private var eightHiss = AnalogSettings.Default.eightHiss
    @AppStorage(AnalogSettings.Key.eightWow) private var eightWow = AnalogSettings.Default.eightWow
    @AppStorage(AnalogSettings.Key.crosstalk) private var crosstalk = AnalogSettings.Default.crosstalk
    @AppStorage(AnalogSettings.Key.trackWander) private var trackWander = AnalogSettings.Default.trackWander
    @AppStorage(AnalogSettings.Key.squeal) private var squeal = AnalogSettings.Default.squeal
    @AppStorage(AnalogSettings.Key.programChange) private var programChange = true
    @AppStorage(AnalogSettings.Key.cdEnabled) private var cdEnabled = true
    @AppStorage(AnalogSettings.Key.cdDrive) private var cdDrive = AnalogSettings.Default.cdDrive
    @AppStorage(AnalogSettings.Key.cdScratches) private var cdScratches = AnalogSettings.Default.cdScratches
    @AppStorage(AnalogSettings.Key.cdPreEmphasis) private var cdPreEmphasis = false
    @AppStorage(AnalogSettings.Key.cdMechanics) private var cdMechanics = true

    /// The current values, for showing which condition preset they match.
    private var current: AnalogSettings {
        var s = AnalogSettings()
        s.surfaceNoise = surfaceNoise; s.dust = dust; s.rumble = rumble; s.crackle = crackle; s.warp = warp
        s.grooveWear = grooveWear
        s.hiss = hiss; s.wowFlutter = wowFlutter; s.flutter = flutter; s.saturation = saturation
        s.dropouts = dropouts; s.azimuth = azimuth; s.tapeAge = tapeAge
        return s
    }

    var body: some View {
        Section("Analog Emulation") {
            Picker("Show albums as", selection: $media) {
                ForEach(PhysicalMedia.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
            }
            Text("Auto picks from an album’s genre tag (“Vinyl”, “LP”, “Cassette”, “Tape”, “8-Track”, “CD”), otherwise its decade: before 1980 vinyl, the 1980s cassette, later CD. Right-click an album’s Record or Cassette button to choose its media yourself.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Enable Physical Audio FX", isOn: $enabled)
            AnalogIntensitySlider()
                .disabled(!enabled)
        }

        Section("Vinyl") {
            Group {
                LabeledContent("Record Condition") {
                    Menu(VinylCondition.matching(current)?.label ?? "Custom") {
                        ForEach(VinylCondition.allCases) { preset in
                            Button(preset.label) { preset.apply() }
                        }
                    }
                    .fixedSize()
                }
                percentSlider("Surface Noise", value: $surfaceNoise, reset: AnalogSettings.Default.surfaceNoise)
                percentSlider("Turntable Rumble", value: $rumble, reset: AnalogSettings.Default.rumble)
                percentSlider("Dust & Scratches (Clicks/Pops)", value: $dust, reset: AnalogSettings.Default.dust)
                percentSlider("Crackle", value: $crackle, reset: AnalogSettings.Default.crackle)
                percentSlider("Warp", value: $warp, reset: AnalogSettings.Default.warp)
                percentSlider("Groove Wear", value: $grooveWear, reset: AnalogSettings.Default.grooveWear)
                percentSlider("Stereo Width", value: $stereoWidth, reset: AnalogSettings.Default.stereoWidth, max: 1)
                Picker("Cartridge", selection: $cartridge) {
                    ForEach(Cartridge.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Needle drop when a record starts", isOn: $needleDrop)
            }
            .disabled(!enabled)
            Text("Rumble rides on the surface noise. Crackle is a fine, constant fizz under the clicks. Warp sways the pitch once a turn; past 25 % groove wear also dulls the treble. 78 RPM plays as shellac: mono, narrow and noisier.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Record", selection: $vinylColor) {
                ForEach(VinylColor.allCases) { Text($0.label).tag($0) }
            }
            Picker("Sleeve finish", selection: $finish) {
                ForEach(SleeveFinish.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("Show the paper inner sleeve", isOn: $innerSleeve)
        }

        Section("Cassette") {
            Group {
                LabeledContent("Tape Condition") {
                    Menu(CassetteCondition.matching(current)?.label ?? "Custom") {
                        ForEach(CassetteCondition.allCases) { preset in
                            Button(preset.label) { preset.apply() }
                        }
                    }
                    .fixedSize()
                }
                percentSlider("Tape Hiss Level", value: $hiss, reset: AnalogSettings.Default.hiss)
                Picker("Noise Reduction", selection: $noiseReduction) {
                    ForEach(NoiseReduction.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Tape Type Profile", selection: $tapeType) {
                    ForEach(TapeType.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
                percentSlider("Wow & Flutter (Wear & Age)", value: $wowFlutter, reset: AnalogSettings.Default.wowFlutter)
                percentSlider("Flutter (vs. Wow)", value: $flutter, reset: AnalogSettings.Default.flutter)
                percentSlider("Saturation", value: $saturation, reset: AnalogSettings.Default.saturation)
                percentSlider("Dropouts", value: $dropouts, reset: AnalogSettings.Default.dropouts)
                percentSlider("Head Azimuth Error", value: $azimuth, reset: AnalogSettings.Default.azimuth)
                percentSlider("Tape Age (Treble Loss)", value: $tapeAge, reset: AnalogSettings.Default.tapeAge, max: 1)
                percentSlider("Print-Through Echo", value: $printThrough, reset: AnalogSettings.Default.printThrough)
            }
            .disabled(!enabled)
            Picker("Shell", selection: $shell) {
                ForEach(CassetteShell.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Keep cassettes in their cases", isOn: $cased)
            Text("Type I tapes hiss the most, brightest around 6–12 kHz; chrome and metal are quieter. Dolby B takes hiss down 10 dB and Dolby C 20 dB, letting a little back under loud music. Dropouts are brief dull dips where the oxide has worn; print-through is a faint echo of what played a second earlier.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Section("Turntable") {
            TurntableControls()
            Group {
                Toggle("Motor start and brake", isOn: $motor)
                LabeledContent("Platter start / stop time") {
                    HStack {
                        Slider(value: $motorSeconds, in: 0.1...3.0, step: 0.1)
                            .frame(width: 180)
                        Text(String(format: "%.1f s", motorSeconds))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                .disabled(!motor)
                percentSlider("Inner-Groove Distortion", value: $innerGroove, reset: AnalogSettings.Default.innerGroove)
                Toggle("Run-out groove after the last track", isOn: $runout)
            }
            .disabled(!enabled)
            Text("Records play at the speed the turntable is set to: a 33⅓ LP at 45 runs 35 % fast and high, a 45 single at 33⅓ slow and low. Automatic speed switches to each record’s own speed (LPs 33⅓, four tracks or fewer 45, a “78” or “Shellac” genre 78). Played, a record spins up; paused, it brakes to a stop. Distortion grows toward the end of each side, and after the last track the stylus rides the locked groove for a few turns.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Section("Cassette Deck") {
            Group {
                percentSlider("Transport Noise (Motor & Mechanism)", value: $transportNoise, reset: AnalogSettings.Default.transportNoise)
                Toggle("Auto-reverse to side B halfway through the album", isOn: $autoReverse)
            }
            .disabled(!enabled)
        }

        Section("Compact Disc") {
            Toggle("CD player effects", isOn: $cdEnabled)
                .disabled(!enabled)
            Group {
                percentSlider("Drive & Laser Noise", value: $cdDrive, reset: AnalogSettings.Default.cdDrive)
                percentSlider("Disc Scratches (Skips & Read Errors)", value: $cdScratches, reset: AnalogSettings.Default.cdScratches)
                CDQuickControls()
                Toggle("Undecoded pre-emphasis (bright early discs)", isOn: $cdPreEmphasis)
                Toggle("Tray, spin-up and laser seek sounds", isOn: $cdMechanics)
            }
            .disabled(!enabled || !cdEnabled)
            Text("A clean disc plays bit-perfect, so these are the player around it: the tray pulling in and the disc spinning up, the laser seeking when you skip, the spindle’s faint whine. A scratched disc stutters, repeats a moment or glitches as the player conceals what it can’t read; a portable player’s anti-skip memory turns those into short dropouts. The first players used 14-bit converters and steep analogue filters, some discs were pre-emphasised for players that never decoded it, and Mega Bass is the Discman’s bass boost.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Section("8-Track") {
            Group {
                percentSlider("Tape Hiss Level", value: $eightHiss, reset: AnalogSettings.Default.eightHiss)
                percentSlider("Wow & Flutter", value: $eightWow, reset: AnalogSettings.Default.eightWow)
                percentSlider("Program Crosstalk", value: $crosstalk, reset: AnalogSettings.Default.crosstalk)
                percentSlider("Head Wander", value: $trackWander, reset: AnalogSettings.Default.trackWander)
                percentSlider("Pinch Roller Squeal", value: $squeal, reset: AnalogSettings.Default.squeal)
                Toggle("Program change ka-chunk", isOn: $programChange)
            }
            .disabled(!enabled)
            Text("An 8-track holds the album as four programs of equal length, so a program change can cut a song in two: the foil splice ticks past, the head jumps with a ka-chunk and the music is gone for a moment. The Program button beside Play jumps to the next one. At 3¾ ips on narrow tracks it hisses more and sounds duller than a cassette, the neighbouring program bleeds through faintly, and the head drifts between tracks. Saturation, dropouts, tape age, transport noise and hum come from the cassette and deck settings.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Section("Deck") {
            percentSlider("Mains Hum", value: $hum, reset: AnalogSettings.Default.hum)
                .disabled(!enabled)
            Picker("Mains Frequency", selection: $humFrequency) {
                ForEach(HumFrequency.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!enabled || hum == 0)
            Text("A ground-loop hum from the turntable or deck, on 50 Hz (Europe, most of the world) or 60 Hz (North America) mains.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Section("Playback Link") {
            Toggle("Mute surface noise and hiss when paused or stopped", isOn: $autoMute)
                .disabled(!enabled)
            LabeledContent("Needle lift / tape stop fade") {
                HStack {
                    Slider(value: $fadeSeconds, in: 0.1...2.0, step: 0.1)
                        .frame(width: 180)
                    Text(String(format: "%.1f s", fadeSeconds))
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }
            .disabled(!enabled || !autoMute)
        }
    }

    private func percentSlider(_ title: String, value: Binding<Double>, reset: Double,
                               max: Double = AnalogSettings.Default.sliderMax) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: 0...max)
                    .frame(width: 180)
                Text("\(Int((value.wrappedValue * 100).rounded())) %")
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }
            .contextMenu { Button("Reset to \(Int(reset * 100)) %") { value.wrappedValue = reset } }
        }
        .accessibilityValue("\(Int((value.wrappedValue * 100).rounded())) percent")
    }
}

// MARK: - Turntable controls

/// How strong every effect is, over all the individual sliders (0–300 %).
struct AnalogIntensitySlider: View {
    @AppStorage(AnalogSettings.Key.intensity) private var intensity = AnalogSettings.Default.intensity

    var body: some View {
        LabeledContent("Effect Intensity") {
            HStack {
                Slider(value: $intensity, in: 0...3)
                    .frame(width: 180)
                Text("\(Int((intensity * 100).rounded())) %")
                    .monospacedDigit()
                    .frame(width: 46, alignment: .trailing)
            }
            .contextMenu {
                Button("Reset to \(Int(AnalogSettings.Default.intensity * 100)) %") { intensity = AnalogSettings.Default.intensity }
            }
        }
        .help("Scales every noise, click and wobble at once. 100 % is calibrated to sound like real media; more exaggerates it.")
        .accessibilityValue("\(Int((intensity * 100).rounded())) percent")
    }
}

/// The turntable's speed selector and pitch fader (the pitch fader also runs a cassette deck).
struct TurntableControls: View {
    var compact = false
    @EnvironmentObject private var player: PlayerEngine
    @AppStorage(AnalogSettings.Key.enabled) private var enabled = true
    @AppStorage(AnalogSettings.Key.speed) private var speed: VinylSpeed = .rpm33
    @AppStorage(AnalogSettings.Key.autoSpeed) private var autoSpeed = true
    @AppStorage(AnalogSettings.Key.pitch) private var pitch = 0.0
    @AppStorage(AnalogSettings.Key.pitchRange) private var range: PitchRange = .narrow

    var body: some View {
        Picker("Turntable Speed", selection: $speed) {
            ForEach(VinylSpeed.allCases) { Text($0.shortLabel).tag($0) }
        }
        .pickerStyle(.segmented)
        .help("The turntable's speed selector. Play a record at another speed than it was cut at to hear it fast and high or slow and low.")
        if let status = player.analogFXStatus, let record = status.recordSpeed {
            Text(record == speed ? "This record is \(record.label): playing at its own speed."
                 : "This record is \(record.label), playing at \(speed.label): \(Int(((status.rate - 1) * 100).rounded())) %.")
                .font(.caption).foregroundStyle(record == speed ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.orange))
                .fixedSize(horizontal: false, vertical: true)
        }
        Toggle("Automatic speed (match each record)", isOn: $autoSpeed)
        LabeledContent("Pitch") {
            HStack {
                Slider(value: Binding(get: { max(-range.fraction, min(range.fraction, pitch)) }, set: { pitch = $0 }),
                       in: -range.fraction...range.fraction)
                    .frame(width: compact ? 150 : 180)
                Text(String(format: "%+.1f %%", pitch * 100))
                    .monospacedDigit()
                    .frame(width: 56, alignment: .trailing)
                Button("0") { pitch = 0 }
                    .help("Reset the pitch to 0")
                    .disabled(pitch == 0)
            }
        }
        .disabled(!enabled)
        .accessibilityValue(String(format: "%+.1f percent", pitch * 100))
        Picker("Pitch Range", selection: $range) {
            ForEach(PitchRange.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// The popover behind the player's vinyl / cassette button: on and off, how strong, the
/// turntable's speed and pitch, and the condition of the record or tape.
struct AnalogQuickControls: View {
    let media: PhysicalMedia
    @AppStorage(AnalogSettings.Key.enabled) private var enabled = true
    @AppStorage(AnalogSettings.Key.pitch) private var pitch = 0.0
    @AppStorage(AnalogSettings.Key.pitchRange) private var range: PitchRange = .narrow
    @AppStorage(AnalogSettings.Key.motor) private var motor = true

    var body: some View {
        Form {
            Toggle("\(media.shortLabel) sound effects", isOn: $enabled)
            AnalogIntensitySlider()
                .disabled(!enabled)
            if media == .cd {
                CDQuickControls()
                    .disabled(!enabled)
            } else {
                analogControls
            }
            Text("Every effect has its own slider in Settings › Analog Emulation.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 400)
    }

    @ViewBuilder private var analogControls: some View {
            if media == .vinyl {
                TurntableControls(compact: true)
                    .disabled(!enabled)
            } else {
                LabeledContent("Pitch") {
                    HStack {
                        Slider(value: Binding(get: { max(-range.fraction, min(range.fraction, pitch)) }, set: { pitch = $0 }),
                               in: -range.fraction...range.fraction)
                            .frame(width: 150)
                        Text(String(format: "%+.1f %%", pitch * 100)).monospacedDigit().frame(width: 56, alignment: .trailing)
                        Button("0") { pitch = 0 }.disabled(pitch == 0)
                    }
                }
                .disabled(!enabled)
            }
            Toggle(media == .vinyl ? "Motor start and brake" : "Tape start and stop", isOn: $motor)
                .disabled(!enabled)
            if media != .eightTrack {
            LabeledContent(media == .vinyl ? "Record Condition" : "Tape Condition") {
                Menu("Choose") {
                    if media == .vinyl {
                        ForEach(VinylCondition.allCases) { preset in Button(preset.label) { preset.apply() } }
                    } else {
                        ForEach(CassetteCondition.allCases) { preset in Button(preset.label) { preset.apply() } }
                    }
                }
                .fixedSize()
            }
            .disabled(!enabled)
            }
    }
}

/// The CD player's quick controls: disc condition, anti-skip and Mega Bass.
struct CDQuickControls: View {
    @AppStorage(AnalogSettings.Key.cdScratches) private var scratches = AnalogSettings.Default.cdScratches
    @AppStorage(AnalogSettings.Key.cdAntiSkip) private var antiSkip = false
    @AppStorage(AnalogSettings.Key.cdMegaBass) private var megaBass = false
    @AppStorage(AnalogSettings.Key.cdConverter) private var converter: CDConverter = .modern

    var body: some View {
        LabeledContent("Disc Condition") {
            Menu(CDCondition.allCases.first { abs($0.scratches - scratches) < 0.005 }?.label ?? "Custom") {
                ForEach(CDCondition.allCases) { preset in Button(preset.label) { preset.apply() } }
            }
            .fixedSize()
        }
        Toggle("Portable player anti-skip", isOn: $antiSkip)
        Toggle("Mega Bass", isOn: $megaBass)
        Picker("Converter", selection: $converter) {
            ForEach(CDConverter.allCases) { Text($0.label).tag($0) }
        }
    }
}

// MARK: - Tape transport

/// Rewind and fast forward for the playing cassette. Each latches like a deck's
/// button: click again (or Play) to stop, and playback carries on from there.
struct TapeTransportButtons: View {
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        HStack(spacing: 6) {
            button(forward: false)
            button(forward: true)
        }
    }

    private func button(forward: Bool) -> some View {
        let active = player.tapeWind.map { ($0.direction > 0) == forward } ?? false
        let name = forward ? "Fast Forward" : "Rewind"
        return Button { player.wind(forward: forward) } label: {
            Image(systemName: active ? "stop.fill" : (forward ? "forward.fill" : "backward.fill"))
                .frame(width: 18)
        }
        .buttonStyle(PillButtonStyle(prominent: active))
        .help(active ? "Stop the tape" : "\(name) the tape (click again to stop)")
        .accessibilityLabel(active ? "Stop \(name.lowercased())" : name)
    }
}

// MARK: - Redrawing only when something changes

// Cover Flow re-evaluates every visible cover on every frame of a scroll (their shade and
// shadow change). These parts look the same throughout, so compare them by value and
// keep what was drawn: the grooves, ring text and blend modes are not cheap to redo.

extension VinylJacket: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size && lhs.finish == rhs.finish && lhs.album == rhs.album
    }
}

extension VinylSurface: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.diameter == rhs.diameter && lhs.look.vinylColor == rhs.look.vinylColor && lhs.look.speed == rhs.look.speed
            && lhs.album == rhs.album && lhs.tracks == rhs.tracks
    }
}

extension CassetteCase: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size && lhs.album == rhs.album
    }
}

extension CassetteBody: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.width == rhs.width && lhs.shell == rhs.shell && lhs.isPlayingAlbum == rhs.isPlayingAlbum
            && lhs.side == rhs.side && lhs.onShelf == rhs.onShelf && lhs.scrubbable == rhs.scrubbable
            && lhs.album == rhs.album
    }
}

extension VinylPackage: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size && lhs.out == rhs.out && lhs.spinning == rhs.spinning && lhs.reduceMotion == rhs.reduceMotion
            && lhs.scratchable == rhs.scratchable && lhs.flipped == rhs.flipped && lhs.look == rhs.look && lhs.album == rhs.album
    }
}

extension CassettePackage: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size && lhs.out == rhs.out && lhs.isPlayingAlbum == rhs.isPlayingAlbum
            && lhs.reduceMotion == rhs.reduceMotion && lhs.scrubbable == rhs.scrubbable && lhs.flipped == rhs.flipped
            && lhs.look == rhs.look && lhs.album == rhs.album
    }
}
