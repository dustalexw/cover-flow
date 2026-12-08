import SwiftUI

/// Volume ▸ Analyze & Adjust: what mp3gain, aacgain and rsgain measure in each song of an
/// album, and the changes they can make to the songs picked in the list, or to all of
/// them. MP3 and AAC files have their volume changed; other formats get ReplayGain tags.
struct VolumeAnalysisView: View {
    let albumID: UUID
    /// The song to select when the panel opens.
    var focus: UUID? = nil
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(VolumeGain.targetDefaultsKey) private var target = VolumeGain.standardTarget
    @State private var selection = Set<UUID>()
    @State private var manualSteps = 1
    @State private var toolsInstalled = true
    /// ReplayGain tags found in the songs' files.
    @State private var tags: [UUID: ReplayGain.Tags] = [:]

    struct Row: Identifiable {
        let id: UUID
        var number: String
        var title: String
        var file: URL
        /// A format one of the tools handles.
        var supported: Bool
        /// A format that gets ReplayGain tags, where MP3 and AAC have their volume changed.
        var tagged: Bool
        var reading: VolumeReading?
    }

    private var rows: [Row] {
        guard let album = library.album(albumID) else { return [] }
        return library.tracks(of: album).enumerated().map { index, track in
            let format = track.isDemo ? nil : VolumeGain.Format(track.fileURL)
            return Row(id: track.id, number: String(track.trackNumber ?? index + 1), title: track.title, file: track.fileURL,
                       supported: format != nil, tagged: format == .tagged, reading: track.volume)
        }
    }

    /// The songs the buttons act on: the ones selected, or every song when none is.
    private func chosen(_ rows: [Row]) -> [UUID] {
        let picked = rows.filter { selection.contains($0.id) }
        return (picked.isEmpty ? rows : picked).filter(\.supported).map(\.id)
    }

    var body: some View {
        let rows = self.rows
        let songs = chosen(rows)
        let busy = library.importProgress != nil
        let idle = !busy && toolsInstalled && !songs.isEmpty
        let scope = rows.contains { selection.contains($0.id) }
            ? (songs.count == 1 ? "Selected Song" : "\(songs.count) Selected Songs") : "Each Song"
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Volume of “\(library.album(albumID)?.title ?? "Album")”")
                    .font(.title3.weight(.semibold)).lineLimit(1)
                Text("Volume is how loud each song’s file is. Track Gain is the change that brings a song to the target; Album Gain is the single change that brings the whole album there and keeps its quiet and loud songs apart. Leveling changes the volume stored in MP3 and AAC files; FLAC and other formats get ReplayGain tags instead, which Cover Flow applies as it plays. Select songs to change only those.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Table(rows, selection: $selection) {
                TableColumn("#") { row in
                    Text(row.number).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(30)
                TableColumn("Song") { row in
                    Text(row.title).lineLimit(1).help(row.title)
                }
                TableColumn("Volume") { row in
                    Text(Self.volume(row)).monospacedDigit()
                }
                .width(72)
                TableColumn("Track Gain") { row in
                    Text(Self.trackGain(row, target: target)).lineLimit(1).help(Self.trackGain(row, target: target))
                }
                .width(min: 110, ideal: 170)
                TableColumn("Album Gain") { row in
                    Text(Self.albumGain(row, target: target)).lineLimit(1).help(Self.albumGain(row, target: target))
                }
                .width(min: 90, ideal: 150)
                TableColumn("Peak") { row in
                    Text(Self.peak(row)).monospacedDigit()
                        .foregroundStyle(row.reading?.clips == true ? Color.red : Color.primary)
                }
                .width(96)
                TableColumn("ReplayGain Tags") { row in
                    Text(Self.tagged(row, tags: tags[row.id])).lineLimit(1).help(Self.tagged(row, tags: tags[row.id]))
                }
                .width(min: 90, ideal: 150)
            }
            .frame(minHeight: 220)

            HStack(spacing: 10) {
                Stepper(value: $target, in: VolumeGain.targetRange, step: 1) {
                    Text("Target: \(Int(target)) dB").monospacedDigit()
                }
                .fixedSize()
                .help("89 dB is the standard. Higher is louder, and more often held back to keep a song from clipping.")
                Text(Self.albumLine(rows)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button(rows.contains { $0.reading != nil } ? "Analyze Again" : "Analyze") {
                    library.levelVolume([albumID], .analyze)
                }
                .disabled(busy || !toolsInstalled || !rows.contains(where: \.supported))
                .help("Measures every song and the album. Analysis only reads the files.")
            }

            HStack(spacing: 10) {
                Button("Level \(scope) (Track Gain)…") { library.levelVolume(tracks: songs, .track) }
                    .help("Brings each of these songs to the target, each by its own Track Gain.")
                Button("Level the Album (Album Gain)…") { library.levelVolume([albumID], .album) }
                    .help("Changes every song in the album by the album’s one Album Gain.")
                Spacer()
                Button("Undo Changes…") { library.levelVolume(tracks: songs, .undo) }
                    .help("Puts these songs back to the volume they had before mp3gain or aacgain changed them.")
            }
            .disabled(!idle)

            HStack(spacing: 10) {
                Picker("Turn up or down by", selection: $manualSteps) {
                    ForEach(Self.manualChoices, id: \.self) { steps in
                        Text(VolumeGain.label(steps: steps)).tag(steps)
                    }
                }
                .fixedSize()
                Button("Change Volume…") { library.levelVolume(tracks: songs, .change(steps: manualSteps)) }
                    .help("Changes MP3 and AAC songs by exactly this much, without measuring them first.")
                Spacer()
            }
            .disabled(!idle)

            Divider()

            HStack(alignment: .center, spacing: 10) {
                if let progress = library.importProgress {
                    ProgressView().controlSize(.small)
                    Text("\(progress.activity): \(progress.done + 1) of \(progress.total) — \(progress.current)")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    if library.volumeWorkRunning {
                        Button("Stop") { library.stopVolumeWork() }
                    }
                } else if !toolsInstalled {
                    Text("None of rsgain, mp3gain and aacgain is installed. \(VolumeGain.installHint)")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                } else if let notice = library.notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 940, height: 620)
        .task(id: busy) {
            // Read again after every run: tagging and undo change what the files carry.
            guard !busy else { return }
            let files = rows.map { ($0.id, $0.file) }
            tags = await Task.detached(priority: .utility) {
                var found: [UUID: ReplayGain.Tags] = [:]
                for (id, file) in files { found[id] = ReplayGain.read(file) }
                return found
            }.value
        }
        .onAppear {
            toolsInstalled = !VolumeGain.installedTools().isEmpty
            if let focus { selection = [focus] }
            // Analysis only reads the files, so an album not measured yet is measured on opening.
            if toolsInstalled, library.importProgress == nil,
               rows.contains(where: { $0.supported && $0.reading == nil }) {
                library.levelVolume([albumID], .analyze)
            }
        }
    }

    // MARK: Wording

    /// Louder first, without "no change".
    static let manualChoices: [Int] = VolumeGain.manualSteps.reversed().filter { $0 != 0 }

    static func volume(_ row: Row) -> String {
        guard let reading = row.reading else { return row.supported ? "—" : "" }
        return String(format: "%.1f dB", reading.loudness)
    }

    static func gain(_ steps: Int, held: Int) -> String {
        held == steps ? VolumeGain.label(steps: steps)
            : "\(VolumeGain.label(steps: held)) (\(VolumeGain.label(steps: steps)) would clip)"
    }

    /// A tagged format is turned up or down by any amount as it plays; MP3 and AAC move in steps.
    static func exact(_ decibels: Double, target: Double) -> String {
        let change = decibels + (VolumeGain.offset(for: target) ?? 0)
        return abs(change) < 0.05 ? "0 dB" : (change > 0 ? "+" : "−") + String(format: "%.1f dB", abs(change))
    }

    static func trackGain(_ row: Row, target: Double) -> String {
        guard row.supported else { return "Format not supported" }
        guard let reading = row.reading else { return "Not analyzed" }
        if row.tagged { return exact(reading.gain, target: target) }
        return gain(reading.trackSteps(target: target), held: reading.heldTrackSteps(target: target))
    }

    static func albumGain(_ row: Row, target: Double) -> String {
        guard let reading = row.reading, let decibels = reading.albumGain else { return row.supported ? "—" : "" }
        if row.tagged { return exact(decibels, target: target) }
        guard let steps = reading.albumSteps(target: target), let held = reading.heldAlbumSteps(target: target) else { return "—" }
        return gain(steps, held: held)
    }

    /// The gains the file's ReplayGain tags carry, against the standard 89 dB.
    static func tagged(_ row: Row, tags: ReplayGain.Tags?) -> String {
        guard let tags else { return row.tagged ? "None" : "—" }
        var parts: [String] = []
        if let gain = tags.trackGain { parts.append("Song " + exact(gain, target: VolumeGain.standardTarget)) }
        if let gain = tags.albumGain { parts.append("Album " + exact(gain, target: VolumeGain.standardTarget)) }
        return parts.joined(separator: " · ")
    }

    /// The peak as a share of the loudest a file can hold.
    static func peak(_ row: Row) -> String {
        guard let reading = row.reading else { return row.supported ? "—" : "" }
        let percent = String(format: "%.0f%%", reading.peak / VolumeGain.fullScale * 100)
        return reading.clips ? percent + " clips" : percent
    }

    static func albumLine(_ rows: [Row]) -> String {
        guard let loudness = rows.compactMap({ $0.reading?.albumLoudness }).first else { return "" }
        return String(format: "Album volume: %.1f dB", loudness)
    }
}
