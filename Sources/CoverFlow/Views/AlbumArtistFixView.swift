import SwiftUI

/// Albums chosen for Fix Album Artists (nil: the whole collection).
struct AlbumArtistFixRequest: Identifiable {
    let id = UUID()
    let albumIDs: Set<UUID>?
}

/// Albums chosen to be merged into one.
struct MergeAlbumsRequest: Identifiable {
    let id = UUID()
    let albumIDs: [UUID]
}

enum AlbumArtistFixSettings {
    static let writeTagsKey = "albumArtistFix.writeTags"
}

/// Fix Album Artists: lists albums whose album artist is missing, inconsistent between
/// tracks or spelled differently than elsewhere, and albums that look split in two, each
/// with a tick box. Apply merges the ticked albums and writes the album artist tags.
struct AlbumArtistFixView: View {
    let request: AlbumArtistFixRequest
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AlbumArtistFixSettings.writeTagsKey) private var writeTags = true
    @State private var fixes: [AlbumArtistFixer.Fix] = []
    @State private var merges: [AlbumArtistFixer.MergeSuggestion] = []
    @State private var chosenFixes: Set<UUID> = []
    @State private var chosenMerges: Set<String> = []
    @State private var loaded = false

    private var chosenCount: Int { chosenFixes.count + chosenMerges.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Fix Album Artists").font(Typography.albumTitle(22))
            Text(request.albumIDs == nil
                 ? "Cover Flow checked every album’s album artist tags and looked for albums that were split apart."
                 : "Cover Flow checked the selected albums’ album artist tags and looked for albums that were split apart.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            } else if fixes.isEmpty && merges.isEmpty {
                Label("Every album artist looks right, and nothing looks split apart.", systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !merges.isEmpty {
                            sectionHeader("Albums that look like one", count: merges.count,
                                          all: { chosenMerges = Set(merges.map(\.id)) }, none: { chosenMerges = [] })
                            ForEach(merges) { mergeRow($0) }
                        }
                        if !fixes.isEmpty {
                            sectionHeader("Album artists to fix", count: fixes.count,
                                          all: { chosenFixes = Set(fixes.map(\.id)) }, none: { chosenFixes = [] })
                            ForEach($fixes) { $fix in fixRow($fix) }
                        }
                    }
                    .padding(.trailing, 8)
                }
                .frame(minHeight: 260, maxHeight: 420)
            }
            Divider()
            Toggle("Also write the album artist into the audio files", isOn: $writeTags).toggleStyle(.checkbox)
            Text(writeTags ? "The ALBUMARTIST tag of each changed track is updated (and the album and disc number when albums are merged), so other apps group them the same way."
                           : "Only Cover Flow’s library changes; the audio files keep their tags.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(chosenCount == 0 ? "Fix" : "Fix \(chosenCount) Album\(chosenCount == 1 ? "" : "s")") { apply() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosenCount == 0 || library.importProgress != nil)
            }
        }
        .padding(24)
        .frame(width: 620)
        .task {
            let review = library.albumArtistReview(request.albumIDs)
            fixes = review.fixes
            merges = review.merges
            chosenFixes = Set(fixes.map(\.id))
            chosenMerges = Set(merges.filter(\.confident).map(\.id))
            loaded = true
        }
    }

    private func sectionHeader(_ title: String, count: Int, all: @escaping () -> Void, none: @escaping () -> Void) -> some View {
        HStack {
            Text("\(title) (\(count))").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Button("All", action: all)
            Button("None", action: none)
        }
        .controlSize(.small)
        .padding(.top, 4)
    }

    private func fixRow(_ fix: Binding<AlbumArtistFixer.Fix>) -> some View {
        let value = fix.wrappedValue
        return HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { chosenFixes.contains(value.id) },
                                     set: { if $0 { chosenFixes.insert(value.id) } else { chosenFixes.remove(value.id) } }))
                .toggleStyle(.checkbox).labelsHidden()
            ArtworkView(album: library.album(value.albumID), pointSize: 36).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(value.albumTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(value.currentArtist).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary).font(.caption)
                    TextField("Album artist", text: fix.proposedArtist)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                        .accessibilityLabel("New album artist for \(value.albumTitle)")
                }
                Text(value.reason + (value.trackIDs.isEmpty ? "" : " · \(value.trackIDs.count) track\(value.trackIDs.count == 1 ? "" : "s")"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func mergeRow(_ merge: AlbumArtistFixer.MergeSuggestion) -> some View {
        let parts = merge.albumIDs.compactMap { library.album($0) }
        return HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { chosenMerges.contains(merge.id) },
                                     set: { if $0 { chosenMerges.insert(merge.id) } else { chosenMerges.remove(merge.id) } }))
                .toggleStyle(.checkbox).labelsHidden()
            HStack(spacing: -14) {
                ForEach(parts.prefix(3)) { ArtworkView(album: $0, pointSize: 36).frame(width: 36, height: 36) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("\(merge.title) — \(merge.artist)").font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(parts.map { "“\($0.title)” (\($0.artist), \($0.trackIDs.count) tracks)" }.joined(separator: " + "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text(merge.separateDiscs ? "Each becomes its own disc." : "Tracks are combined into one disc.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Choose…") {
                dismiss()
                let ids = merge.albumIDs
                let state = state
                // After this sheet has gone, so the merge sheet can be presented.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    state.mergeAlbums = MergeAlbumsRequest(albumIDs: ids)
                }
            }
            .controlSize(.small)
            .help("Pick the title, artist and artwork of the merged album yourself")
        }
    }

    private func apply() {
        var mergedAway = Set<UUID>()
        for merge in merges where chosenMerges.contains(merge.id) {
            let parts = merge.albumIDs.compactMap { library.album($0) }
            guard parts.count > 1 else { continue }
            let target = parts.first(where: \.hasArtwork) ?? parts[0]
            if library.mergeAlbums(parts.map(\.id), into: target.id, title: merge.title, artist: merge.artist,
                                   separateDiscs: merge.separateDiscs, writeToFiles: writeTags) != nil {
                mergedAway.formUnion(parts.map(\.id))
            }
        }
        // A merged album already has one album artist; its parts' fixes no longer apply.
        let chosen = fixes.filter { chosenFixes.contains($0.id) && !mergedAway.contains($0.albumID) }
        if !chosen.isEmpty { library.applyAlbumArtistFixes(chosen, writeToFiles: writeTags) }
        if !mergedAway.isEmpty { state.selection.clear() }
        dismiss()
    }
}

/// Merge Albums: puts the chosen albums' tracks into one album. The person picks its
/// title, artist, the artwork to keep and whether each album becomes its own disc.
struct MergeAlbumsView: View {
    let request: MergeAlbumsRequest
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AlbumArtistFixSettings.writeTagsKey) private var writeTags = true
    @State private var order: [UUID] = []
    @State private var title = ""
    @State private var artist = ""
    @State private var keepFrom: UUID?
    @State private var separateDiscs = false

    private var parts: [Album] { order.compactMap { library.album($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Merge \(parts.count) Albums").font(Typography.albumTitle(22))
            Text("Their tracks become one album. Pick the artwork to keep; art the others have that it lacks (back cover, discs, spines) comes along.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { index, album in
                    partRow(album, index: index)
                }
            }
            Form {
                HStack {
                    TextField("Title", text: $title)
                    namesMenu(Array(Set(parts.map { AlbumArtistFixer.discSuffix($0.title).base } + parts.map(\.title))).sorted()) { title = $0 }
                }
                HStack {
                    TextField("Album artist", text: $artist)
                    namesMenu(Array(Set(parts.map(\.artist) + [AlbumArtistFixer.variousArtists])).sorted()) { artist = $0 }
                }
            }
            .formStyle(.columns)
            Toggle("Each album becomes its own disc, in this order", isOn: $separateDiscs).toggleStyle(.checkbox)
            Text(separateDiscs ? "The first album’s tracks are disc 1, the next album’s disc 2, and so on."
                               : "Tracks keep their disc and track numbers.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Also write the changes into the audio files", isOn: $writeTags).toggleStyle(.checkbox)
                .disabled(parts.allSatisfy(\.isDemo))
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Merge") { merge() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(parts.count < 2 || title.nonEmpty == nil || artist.nonEmpty == nil || library.importProgress != nil)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear {
            guard order.isEmpty else { return }
            let albums = request.albumIDs.compactMap { library.album($0) }
            let suggestion = AlbumArtistFixer.suggestion(merging: albums, tracks: library.tracks)
            order = suggestion.albumIDs
            title = suggestion.title
            artist = suggestion.artist
            separateDiscs = suggestion.separateDiscs
            keepFrom = (albums.first(where: \.hasArtwork) ?? albums.first)?.id
        }
    }

    private func namesMenu(_ names: [String], pick: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(names, id: \.self) { name in Button(name) { pick(name) } }
        } label: { Image(systemName: "chevron.down") }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("Choose from the albums")
    }

    private func partRow(_ album: Album, index: Int) -> some View {
        HStack(spacing: 10) {
            Text(separateDiscs ? "Disc \(index + 1)" : "\(index + 1).")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
            ArtworkView(album: album, pointSize: 40).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).lineLimit(1)
                Text("\(album.artist) · \(album.trackIDs.count) track\(album.trackIDs.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button {
                keepFrom = album.id
            } label: {
                Label("Keep Artwork", systemImage: keepFrom == album.id ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.borderless)
            .help("Keep this album’s artwork, colours and scene")
            Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(index == 0).accessibilityLabel("Move up")
            Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(index == parts.count - 1).accessibilityLabel("Move down")
        }
    }

    private func move(_ index: Int, by step: Int) {
        let other = index + step
        guard order.indices.contains(index), order.indices.contains(other) else { return }
        order.swapAt(index, other)
    }

    private func merge() {
        guard let target = keepFrom ?? order.first,
              let id = library.mergeAlbums(order, into: target, title: title, artist: artist,
                                           separateDiscs: separateDiscs, writeToFiles: writeTags) else { return }
        state.selection.clear()
        if let browsed = state.browsedAlbumID, order.contains(browsed) { state.browsedAlbumID = id }
        dismiss()
    }
}
