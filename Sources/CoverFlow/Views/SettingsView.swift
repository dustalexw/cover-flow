import SwiftUI
import AppKit

struct SettingsView: View {
    private var mediaExplanation: String {
        guard media.keepOrganized else {
            return "Off: Cover Flow plays files where they are and never copies or moves them."
        }
        let how = media.mode == .copy
            ? "A copy of each imported file goes into the media folder; your originals stay where they are."
            : "Imported files are moved into the media folder. Files that can’t be moved (for example on a locked or read-only drive) are copied instead."
        return how + " Files are arranged as Artist › Album › “01 Title”. Lyric files (.lrc) beside a track come along with it."
    }

    private var organizeTitle: String {
        organizeCount == 0 ? "Everything is already in your media folder"
            : "\(media.mode == .copy ? "Copy" : "Move") \(organizeCount == 1 ? "1 file" : "\(organizeCount) files") into your media folder?"
    }

    private var organizeMessage: String {
        guard organizeCount > 0 else { return "There’s nothing to organize." }
        let what = media.mode == .copy
            ? "Copies go into \(media.displayPath); your original files stay where they are."
            : "The files are moved into \(media.displayPath) and removed from their current folders."
        return what + " Karaoke versions you’ve prepared for these tracks will need preparing again."
    }

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var albumView: AlbumViewController
    @EnvironmentObject private var media: MediaLibrarySettings
    @State private var confirmClear = false
    @AppStorage(TextScale.key) private var textScale = 1.0
    @State private var confirmOrganize = false
    @State private var organizeCount = 0
    @AppStorage(ExtraArtSettings.fanartKeyDefaultsKey) private var fanartKey = ""
    @AppStorage(LibraryStore.writeEditsDefaultsKey) private var writeEditsToFiles = false
    @AppStorage(CoverTurnStyle.defaultsKey) private var turnStyle: CoverTurnStyle = .flipWithDiscs
    @AppStorage(PlayerEngine.autoMixDefaultsKey) private var autoMix = true
    @AppStorage(VolumeGain.targetDefaultsKey) private var gainTarget = VolumeGain.standardTarget
    @AppStorage(ReplayGain.modeDefaultsKey) private var replayGainMode: ReplayGain.Mode = .track

    private var gainToolsStatus: String {
        let tools = VolumeGain.installedTools()
        let how = "Right-click an album or a song and choose Volume › Analyze & Adjust to see what the tools measure in each song and level the ones you pick. MP3 and AAC files have the volume stored in them changed, without re-encoding, so they play the same everywhere. FLAC and other formats get ReplayGain tags instead, which Cover Flow applies as it plays. Undo Volume Changes puts a file back."
        let found = VolumeGain.Tool.allCases.filter { tools[$0] != nil }.map(\.rawValue)
        guard !found.isEmpty else {
            return "Cover Flow measures and levels volume with the rsgain, mp3gain and aacgain tools, and none is installed yet. \(VolumeGain.installHint)"
        }
        var missing: [String] = []
        if tools[.rsgain] == nil { missing.append("FLAC and other tagged formats need rsgain") }
        if tools[.aacgain] == nil { missing.append(tools[.mp3gain] == nil ? "MP3 and AAC need aacgain" : "AAC needs aacgain") }
        let installed = "Installed: \(found.joined(separator: ", "))."
        return missing.isEmpty ? "\(installed) \(how)" : "\(installed) \(missing.joined(separator: "; ")). \(VolumeGain.installHint)"
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $state.theme) {
                    ForEach(AppTheme.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Text size", selection: $textScale) {
                    Text("Standard").tag(1.0)
                    Text("Large").tag(1.12)
                    Text("Larger").tag(1.25)
                }
                .pickerStyle(.segmented)
                Text("Dark lets covers stand out most. The background takes a quiet tint from the album you’re browsing.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Playback") {
                Toggle("AutoMix", isOn: $autoMix)
                Text(autoMix
                     ? "Each song blends into the next like a DJ set. When two songs share a steady, compatible tempo their beats are matched and the basslines swapped; otherwise they crossfade. Albums played in order keep their gapless joins."
                     : "Off: every song plays to its end and the next begins without a gap.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Album View") {
                Toggle("Keep Album View above other windows", isOn: $albumView.keepOnTop)
                Toggle("Artwork focus: hide controls when idle", isOn: $albumView.focusMode)
                Text("Size and position are remembered between launches. Immersive always hides controls after a few seconds; move the pointer or press any key to bring them back.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Media Folder") {
                Toggle("Keep media organized", isOn: $media.keepOrganized)
                Picker("When importing", selection: $media.mode) {
                    ForEach(MediaImportMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!media.keepOrganized)
                LabeledContent("Location") {
                    HStack(spacing: 8) {
                        Text(media.displayPath)
                            .lineLimit(1).truncationMode(.middle)
                            .help(media.folder.path)
                        Button("Change…") { media.chooseFolder() }
                    }
                }
                .disabled(!media.keepOrganized)
                Text(mediaExplanation)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Organize Existing Music…") {
                        organizeCount = library.tracksOutsideMediaFolder().count
                        confirmOrganize = true
                    }
                    .disabled(!media.keepOrganized || library.importProgress != nil || library.albums.isEmpty)
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: media.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([media.folder])
                    }
                    .disabled(!media.keepOrganized)
                    if media.folder.standardizedFileURL != MediaLibrarySettings.defaultFolder.standardizedFileURL {
                        Button("Use Default") { media.resetFolder() }
                            .disabled(!media.keepOrganized)
                    }
                }
            }

            Section("Back Covers & Disc Art") {
                Picker("When turning a cover over", selection: $turnStyle) {
                    ForEach(CoverTurnStyle.allCases) { Text($0.label).tag($0) }
                }
                Text("Flip a cover in Cover Flow (F or ⌥-click) to see its back and its discs. Cover Flow looks for images named like “Back.jpg” or “CD1.png” beside your music (and in Scans or Artwork folders), pictures embedded in the files, and online in the Cover Art Archive and TheAudioDB.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("fanart.tv API key (optional)", text: $fanartKey)
                    .textFieldStyle(.roundedBorder)
                Text("A free personal key from fanart.tv adds its large collection of disc art.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Find Missing Back Covers & Disc Art") {
                    library.findExtraArt(library.albums.filter { library.needsExtraArt($0) }.map(\.id))
                }
                .disabled(library.importProgress != nil || library.albums.allSatisfy { $0.isDemo })
            }

            LastFmSettings()

            Section("Volume Analysis & Leveling (ReplayGain, mp3gain & aacgain)") {
                Stepper(value: $gainTarget, in: VolumeGain.targetRange, step: 1) {
                    LabeledContent("Target volume", value: "\(Int(gainTarget)) dB")
                }
                Picker("ReplayGain when playing", selection: $replayGainMode) {
                    ForEach(ReplayGain.Mode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Songs that carry ReplayGain tags are turned up or down as they play, to the target above, and never so far that they clip. Each Song evens out every song; Each Album evens out albums and keeps each one’s quiet and loud songs apart. The files aren’t changed, and a new choice takes effect from the next song.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(gainToolsStatus + " 89 dB is the standard target; higher is louder and more likely to be held back to avoid clipping.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Analyze Entire Collection") { library.levelVolume(library.albums.map(\.id), .analyze) }
                    Button("Level Entire Collection…") { library.levelVolume(library.albums.map(\.id), .track) }
                    Button("Undo for Entire Collection…") { library.levelVolume(library.albums.map(\.id), .undo) }
                }
                .disabled(library.importProgress != nil || library.albums.allSatisfy { $0.isDemo })
                if library.volumeWorkRunning, let progress = library.importProgress {
                    HStack {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        Button("Stop") { library.stopVolumeWork() }
                    }
                    Text("\(progress.activity): \(progress.done + 1) of \(progress.total). Stop finishes the songs in hand and leaves the rest as they are.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Editing") {
                Toggle("Save album and track edits to the audio files", isOn: $writeEditsToFiles)
                Text(writeEditsToFiles
                     ? "Edit Album Info and Edit Track Info also write the changes into the files’ tags (title, artist, album, album artist, year, genre, track and disc numbers), so other apps see them too. Each file is updated through a copy that replaces it only after the new tags are checked; everything else in the file is kept."
                     : "Off: edits are saved only in Cover Flow’s library and your audio files aren’t changed.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Your Library & Saved Data") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(media.keepOrganized
                         ? "New imports go into your media folder (see Media Folder above). If you move or rename a file there yourself, it will show as missing."
                         : "Cover Flow plays your audio files where they are — it never copies or moves them. If you move or rename a file, it will show as missing.")
                    Text("Library data saved on this Mac:")
                        .padding(.top, 4)
                    Text("• Collection, album edits and play history — Library.json")
                    Text("• Queue, playback position, shuffle, repeat and volume — Playback.json")
                    Text("• Artwork (originals, for sharp large covers) — Artwork folder")
                    Text("• Window layout and preferences — system preferences")
                }
                .font(.scaled(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Button("Show Data Folder in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([AppPaths.library.deletingLastPathComponent()])
                }
            }

            Section("Demo Collection") {
                Text("Five clearly labelled demo albums with original synthesized music and generated covers, made on this Mac. Remove them any time; your own music is unaffected.")
                    .font(.scaled(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(library.hasDemoContent ? "Rebuild Demo Collection" : "Add Demo Collection") { library.addDemoCollection() }
                        .disabled(library.isGeneratingDemo)
                    if library.hasDemoContent {
                        Button("Remove Demo Collection") { library.removeDemoCollection() }
                    }
                }
            }

            Section("Reset") {
                Button("Remove Everything from Collection…", role: .destructive) { confirmClear = true }
                    .disabled(library.albums.isEmpty)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 700)
        .confirmationDialog(organizeTitle, isPresented: $confirmOrganize) {
            if organizeCount > 0 {
                Button(media.mode == .copy ? "Copy Files" : "Move Files") { library.organizeExistingLibrary() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(organizeMessage)
        }
        .confirmationDialog("Remove every album from Cover Flow?", isPresented: $confirmClear) {
            Button("Remove All", role: .destructive) { library.removeAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your audio files stay on disk. You can import them again later.")
        }
        .preferredColorScheme(state.colorScheme)
    }
}
