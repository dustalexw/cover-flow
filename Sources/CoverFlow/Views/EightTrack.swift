import SwiftUI

// MARK: - 8-track cartridge

/// Proportions of a real cartridge (about 13.3 × 10.2 cm), laid flat with its label
/// facing out and the open end, where the tape meets the head, on the right.
enum EightTrackShape {
    static let aspect: CGFloat = 0.77
    static let labelWidth: CGFloat = 0.8
}

/// The cartridge seen from the front: a black plastic shell with grip ribs, the album on
/// its label, a strip naming the four programs, and the open end with the tape, the
/// pressure pad and the pinch roller.
struct EightTrackCartridge: View, Equatable {
    let album: Album
    let size: CGFloat

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.size == rhs.size && lhs.album == rhs.album }

    var body: some View {
        let height = size * EightTrackShape.aspect
        ZStack(alignment: .topLeading) {
            EightTrackShell(size: size)
            EightTrackFrontLabel(album: album, size: size)
                .offset(x: size * 0.045, y: height * 0.07)
            EightTrackHeadEnd(size: size)
                .offset(x: size * 0.875, y: height * 0.1)
        }
        .frame(width: size, height: height, alignment: .topLeading)
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("\(album.title) on 8-track cartridge")
    }
}

/// The plastic shell: moulded black with a soft sheen, a seam, and ribs to grip by.
private struct EightTrackShell: View {
    let size: CGFloat

    var body: some View {
        let height = size * EightTrackShape.aspect
        let corner = size * 0.035
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.09), Color(white: 0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.03)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: max(0.6, size * 0.004))
            // Grip ribs along the top and bottom edges.
            ForEach(0..<14, id: \.self) { i in
                let x = size * (0.07 + CGFloat(i) * 0.05)
                Rectangle().fill(Color.white.opacity(0.07))
                    .frame(width: max(0.5, size * 0.006), height: height * 0.035)
                    .offset(x: x, y: height * 0.012)
                Rectangle().fill(Color.white.opacity(0.05))
                    .frame(width: max(0.5, size * 0.006), height: height * 0.035)
                    .offset(x: x, y: height * 0.953)
            }
        }
        .frame(width: size, height: height)
        .shadow(color: .black.opacity(0.35), radius: size * 0.01, y: size * 0.006)
    }
}

/// The paper label: cover art above, a cream strip with the title, artist and the
/// program numbers below.
private struct EightTrackFrontLabel: View {
    let album: Album
    let size: CGFloat

    var body: some View {
        let width = size * EightTrackShape.labelWidth
        let height = size * EightTrackShape.aspect * 0.86
        let artHeight = height * 0.72
        VStack(spacing: 0) {
            Group {
                if let edition = album.formatImage(.eightTrack, .front) {
                    AlbumImageView(image: edition, pointSize: width, cornerRadius: 0, fill: true)
                } else {
                    ArtworkView(album: album, pointSize: width, cornerRadius: 0)
                }
            }
            .frame(width: width, height: width)
            .frame(width: width, height: artHeight)
            .clipped()
            ZStack {
                Color(red: 0.95, green: 0.92, blue: 0.84)
                HStack(spacing: size * 0.02) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(album.title)
                            .font(.system(size: max(5, size * 0.04), weight: .bold, design: .serif))
                            .lineLimit(1)
                        Text(album.artist)
                            .font(.system(size: max(4, size * 0.03), weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color(white: 0.12))
                    Spacer(minLength: 0)
                    VStack(spacing: 0) {
                        Text("PROGRAM")
                            .font(.system(size: max(3, size * 0.018), weight: .heavy))
                        HStack(spacing: size * 0.012) {
                            ForEach(1...4, id: \.self) { n in
                                Text("\(n)")
                                    .font(.system(size: max(4, size * 0.03), weight: .heavy, design: .rounded))
                            }
                        }
                    }
                    .foregroundStyle(Color(red: 0.55, green: 0.12, blue: 0.08))
                }
                .padding(.horizontal, size * 0.025)
            }
            .frame(width: width, height: height - artHeight)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.008))
        .overlay(RoundedRectangle(cornerRadius: size * 0.008).strokeBorder(Color.black.opacity(0.35), lineWidth: 0.5))
    }
}

/// The open end of the cartridge: brown tape running past the window, the foam pressure
/// pad that holds it against the head, and the rubber pinch roller below.
private struct EightTrackHeadEnd: View {
    let size: CGFloat

    var body: some View {
        let height = size * EightTrackShape.aspect * 0.8
        let width = size * 0.09
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: size * 0.008)
                .fill(Color(white: 0.03))
            // The tape.
            Rectangle()
                .fill(LinearGradient(colors: [Color(red: 0.32, green: 0.2, blue: 0.11), Color(red: 0.45, green: 0.29, blue: 0.16),
                                              Color(red: 0.3, green: 0.19, blue: 0.1)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: width * 0.22, height: height * 0.92)
                .offset(x: width * 0.22, y: height * 0.04)
            // Pressure pad: a little block of foam on bronze.
            RoundedRectangle(cornerRadius: size * 0.003)
                .fill(Color(red: 0.86, green: 0.8, blue: 0.62))
                .frame(width: width * 0.28, height: height * 0.16)
                .offset(x: -width * 0.05, y: height * 0.3)
            // Pinch roller.
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.35), Color(white: 0.08)], center: .center,
                                     startRadius: 0, endRadius: width * 0.3))
                .frame(width: width * 0.55, height: width * 0.55)
                .offset(x: -width * 0.05, y: height * 0.74)
        }
        .frame(width: width, height: height)
    }
}

/// The back of the cartridge: plain shell with a sticker listing what is on each program.
struct EightTrackBack: View {
    let album: Album
    let size: CGFloat
    @EnvironmentObject private var library: LibraryStore

    /// The album's tracks grouped into four programs of equal running time (a track goes
    /// in the program it starts in).
    private var programs: [[String]] {
        let tracks = album.trackIDs.compactMap { library.track($0) }
        let total = tracks.reduce(0) { $0 + max(0, $1.duration) }
        var result: [[String]] = [[], [], [], []]
        var start = 0.0
        for track in tracks {
            let n = total > 0 ? min(3, Int(start / total * 4)) : 0
            result[n].append(track.title)
            start += max(0, track.duration)
        }
        return result
    }

    var body: some View {
        let height = size * EightTrackShape.aspect
        ZStack(alignment: .topLeading) {
            EightTrackShell(size: size)
            VStack(alignment: .leading, spacing: size * 0.012) {
                Text(album.title.uppercased())
                    .font(.system(size: max(5, size * 0.035), weight: .heavy))
                    .lineLimit(1)
                Text(album.artist)
                    .font(.system(size: max(4, size * 0.028), weight: .medium))
                    .lineLimit(1)
                Divider()
                HStack(alignment: .top, spacing: size * 0.02) {
                    ForEach(Array(programs.enumerated()), id: \.offset) { index, titles in
                        VStack(alignment: .leading, spacing: size * 0.004) {
                            Text("PROGRAM \(index + 1)")
                                .font(.system(size: max(3, size * 0.02), weight: .heavy))
                                .foregroundStyle(Color(red: 0.55, green: 0.12, blue: 0.08))
                            ForEach(Array(titles.prefix(6).enumerated()), id: \.offset) { _, title in
                                Text(title)
                                    .font(.system(size: max(3, size * 0.019)))
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .foregroundStyle(Color(white: 0.12))
            .padding(size * 0.03)
            .frame(width: size * EightTrackShape.labelWidth, height: height * 0.86, alignment: .topLeading)
            .background(Color(red: 0.95, green: 0.92, blue: 0.84), in: RoundedRectangle(cornerRadius: size * 0.008))
            .offset(x: size * 0.045, y: height * 0.07)
            EightTrackHeadEnd(size: size)
                .offset(x: size * 0.875, y: height * 0.1)
        }
        .frame(width: size, height: height, alignment: .topLeading)
        .frame(width: size, height: size)
    }
}

/// Front or back, turned over with F like the other media.
struct EightTrackTurning: View {
    let album: Album
    let size: CGFloat
    let flipped: Bool
    let reduceMotion: Bool

    var body: some View {
        FlippableCover(angle: flipped ? 180 : 0, reduceMotion: reduceMotion) {
            EightTrackCartridge(album: album, size: size).equatable()
        } back: {
            EightTrackBack(album: album, size: size)
        }
        .frame(width: size, height: size)
    }
}

/// While its album plays, the cartridge's program lamp: which of the four is playing,
/// as the lights on a player's front panel show it.
struct EightTrackProgramLamps: View {
    let size: CGFloat
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        if let program = player.eightTrackProgram {
            HStack(spacing: size * 0.02) {
                ForEach(1...4, id: \.self) { n in
                    Circle()
                        .fill(n == program ? Color(red: 1, green: 0.42, blue: 0.12) : Color(white: 0.25))
                        .frame(width: size * 0.028, height: size * 0.028)
                        .shadow(color: n == program ? Color.orange.opacity(0.9) : .clear, radius: size * 0.012)
                }
            }
            .padding(.horizontal, size * 0.02)
            .padding(.vertical, size * 0.012)
            .background(Capsule().fill(Color.black.opacity(0.75)))
            .accessibilityElement()
            .accessibilityLabel("Program \(program) of 4")
        }
    }
}

/// The 8-track player's Program button: on to the next program with a ka-chunk.
struct EightTrackProgramButton: View {
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        Button { player.nextProgram() } label: {
            Label("Program \(player.eightTrackProgram.map(String.init) ?? "1")", systemImage: "8.square")
        }
        .buttonStyle(PillButtonStyle())
        .help("Change program (1 → 2 → 3 → 4 → 1), as an 8-track player's Program button does")
        .accessibilityLabel("Next program")
        .accessibilityValue("Program \(player.eightTrackProgram ?? 1) of 4")
    }
}
