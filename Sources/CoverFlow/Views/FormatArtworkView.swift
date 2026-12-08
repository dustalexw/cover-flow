import SwiftUI
import AppKit

/// Which album and media the Format Artwork sheet is open for.
struct FormatArtworkRequest: Identifiable, Hashable {
    let albumID: UUID
    let media: PhysicalMedia
    var id: String { "\(albumID)-\(media.rawValue)" }
}

/// Album menu › Format Artwork: find an edition's art for one media, or remove it.
struct FormatArtworkMenu: View {
    let album: Album
    @Binding var request: FormatArtworkRequest?
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        Menu("Format Artwork") {
            ForEach([PhysicalMedia.vinyl, .cassette, .cd]) { media in
                Button("\(media.label) Edition Artwork…") { request = FormatArtworkRequest(albumID: album.id, media: media) }
            }
            let kept = Set((album.formatImages ?? []).compactMap(\.format))
            if !kept.isEmpty {
                Divider()
                ForEach([PhysicalMedia.vinyl, .cassette, .cd].filter { kept.contains($0) }) { media in
                    Button("Remove \(media.label) Artwork") { library.removeFormatImages(album.id, format: media) }
                }
            }
        }
        .disabled(album.isDemo)
    }
}

/// Finds artwork from editions released on vinyl, cassette or CD: the sleeve or J-card
/// front, the back, and the record label, tape or disc, from the Cover Art Archive
/// (and, for CDs, TheAudioDB's and fanart.tv's disc art). What you pick is shown when
/// the album is displayed as that media.
struct FormatArtworkView: View {
    let albumID: UUID
    @State private var media: PhysicalMedia
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ExtraArtSettings.fanartKeyDefaultsKey) private var fanartKey = ""

    @State private var title = ""
    @State private var artist = ""
    @State private var results: [ArtworkMatch] = []
    @State private var selected: ArtworkMatch?
    @State private var candidates: [ArtCandidate] = []
    @State private var previews: [URL: Data] = [:]
    @State private var failed: Set<URL> = []
    @State private var picks: [AlbumImageKind: ArtCandidate] = [:]
    @State private var loading = false
    @State private var saving = false
    @State private var message: String?
    @State private var work: Task<Void, Never>?
    @State private var previewWork: Task<Void, Never>?

    init(request: FormatArtworkRequest) {
        albumID = request.albumID
        _media = State(initialValue: request.media)
    }

    private var album: Album? { library.album(albumID) }
    private let slots: [AlbumImageKind] = [.front, .back, .disc]

    private func slotLabel(_ kind: AlbumImageKind) -> String {
        switch (media, kind) {
        case (.vinyl, .front): return "Sleeve Front"
        case (.vinyl, .disc): return "Record Label"
        case (.cassette, .front): return "J-Card Front"
        case (.cassette, .disc): return "Cassette"
        case (_, .front): return "Front Cover"
        case (_, .disc): return "Disc"
        default: return "Back"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Edition Artwork").font(.title3.weight(.semibold))
                Spacer()
                Picker("Media", selection: $media) {
                    ForEach([PhysicalMedia.vinyl, .cassette, .cd]) { Label($0.shortLabel, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(saving)
            }
            HStack {
                TextField("Album", text: $title).textFieldStyle(.roundedBorder)
                TextField("Artist", text: $artist).textFieldStyle(.roundedBorder)
                Button("Search") { search() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            }
            if results.count > 1 {
                Picker("Release", selection: Binding(get: { selected?.id }, set: { id in
                    if let match = results.first(where: { $0.id == id }) { load(match) }
                })) {
                    ForEach(results) { Text("\($0.title) — \($0.artist)\($0.year.isEmpty ? "" : " (\($0.year.prefix(4)))")").tag(Optional($0.id)) }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(slots, id: \.self) { kind in row(kind) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if loading { ProgressView("Looking for \(media.label.lowercased()) editions…") }
                else if selected != nil && candidates.isEmpty {
                    Text("No \(media.label.lowercased()) edition of this album has artwork in the Cover Art Archive yet.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            Text("Shown when this album is displayed as \(media.label): \(media == .vinyl ? "on the sleeve and the record’s label" : media == .cassette ? "on the J-card and the cassette’s label" : "on the cover and the disc").")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saving ? "Saving…" : "Use Artwork") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(picks.isEmpty || saving)
            }
        }
        .padding(18)
        .frame(width: 640, height: 600)
        .onAppear {
            guard let album else { return }
            title = MusicLookupClient.searchTitle(album.title)
            artist = album.artist
            search()
        }
        .onChange(of: media) {
            picks = [:]
            if let selected { let match = selected; self.selected = nil; load(match) }
        }
        .onDisappear { work?.cancel(); previewWork?.cancel() }
    }

    private func row(_ kind: AlbumImageKind) -> some View {
        let list = candidates.filter { $0.kind == kind.artworkKind }
        return VStack(alignment: .leading, spacing: 6) {
            Text(slotLabel(kind)).font(.headline)
            if list.isEmpty {
                Text(loading ? " " : "None found").font(.caption).foregroundStyle(.tertiary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(list) { tile($0, kind: kind) }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func tile(_ candidate: ArtCandidate, kind: AlbumImageKind) -> some View {
        let chosen = picks[kind] == candidate
        return Button {
            picks[kind] = chosen ? nil : candidate
        } label: {
            VStack(spacing: 3) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                    if let data = previews[candidate.url], let image = NSImage(data: data) {
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    } else if !failed.contains(candidate.url) {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 104, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 3))
                Text(candidate.source.rawValue).font(.caption2.weight(chosen ? .semibold : .regular)).lineLimit(1)
                Text(candidate.note.isEmpty ? " " : candidate.note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 116)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(saving)
        .help(candidate.note)
        .accessibilityLabel("\(slotLabel(kind)) from \(candidate.source.rawValue) \(candidate.note)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func search() {
        work?.cancel()
        message = nil
        let query = title, who = artist
        work = Task {
            do {
                let matches = try await MusicLookupClient.shared.artwork(title: query, artist: who)
                guard !Task.isCancelled else { return }
                results = matches
                if let match = MusicLookupClient.pickMatch(matches, title: query, artist: who) ?? matches.first { load(match) }
            } catch is CancellationError {
            } catch MusicLookupError.noResults {
                results = []; candidates = []
                message = "MusicBrainz has no album called “\(query)”. Try a shorter title."
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private func load(_ match: ArtworkMatch) {
        guard selected?.id != match.id else { return }
        selected = match
        candidates = []; picks = [:]; loading = true
        previewWork?.cancel()
        let format = media, key = fanartKey
        work?.cancel()
        work = Task {
            let found = await MusicLookupClient.shared.formatArtCandidates(match, format: format, fanartKey: key)
            guard !Task.isCancelled, selected?.id == match.id, media == format else { return }
            candidates = found
            loading = false
            // Start with the best edition's images; nothing is saved until Use Artwork.
            for kind in slots { picks[kind] = found.first { $0.kind == kind.artworkKind } }
            loadPreviews()
        }
    }

    private func loadPreviews() {
        let wanted = candidates.filter { previews[$0.url] == nil && !failed.contains($0.url) }
        previewWork = Task {
            await withTaskGroup(of: (URL, Data?).self) { group in
                for candidate in wanted {
                    group.addTask {
                        for url in [candidate.previewURL, candidate.url].compactMap({ $0 }) {
                            if Task.isCancelled { return (candidate.url, nil) }
                            if let bytes = try? await MusicLookupClient.shared.image(url), ArtworkDownloadView.isImage(bytes) {
                                return (candidate.url, bytes)
                            }
                        }
                        return (candidate.url, nil)
                    }
                }
                for await (url, data) in group {
                    if Task.isCancelled { return }
                    if let data { previews[url] = data } else { failed.insert(url) }
                }
            }
        }
    }

    private func save() {
        let chosen = picks
        let format = media
        saving = true; message = nil
        Task {
            defer { saving = false }
            var items: [(kind: AlbumImageKind, data: Data)] = []
            for (kind, candidate) in chosen {
                guard let data = try? await MusicLookupClient.shared.image(candidate.url), ArtworkDownloadView.isImage(data) else {
                    message = "Couldn’t download the \(slotLabel(kind).lowercased()) from \(candidate.source.rawValue)."
                    return
                }
                items.append((kind, data))
            }
            let count = await library.replaceFormatImages(albumID, format: format, with: items)
            if count == items.count { dismiss() } else { message = "Some images couldn’t be saved." }
        }
    }
}

private extension AlbumImageKind {
    /// The matching candidate kind in the artwork lookups.
    var artworkKind: ArtworkKind {
        switch self {
        case .front: return .front
        case .back: return .back
        case .disc: return .disc
        case .booklet: return .booklet
        }
    }
}
