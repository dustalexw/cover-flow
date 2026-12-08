import AppKit
import Foundation
import UniformTypeIdentifiers

struct ImportProgress: Equatable {
    var done: Int
    var total: Int
    var current: String
    /// "Importing", or "Copying"/"Moving" while files go into the media folder.
    var activity = "Importing"
}

struct ImportReport: Identifiable {
    let id = UUID()
    var added = 0
    var albums = Set<UUID>()
    var possibleTruncatedTitles: [UUID] = []
    var duplicates: [String] = []
    var unsupported: [String] = []
    var failed: [String] = []
    var scanned = 0
    /// Keep media organized: files brought into the media folder, and any that couldn't be.
    var organized = 0
    var organizeMode: MediaImportMode = .copy
    var organizeFailures: [String] = []

    var isProblemOnly: Bool { added == 0 }

    var headline: String {
        if added == 0 && duplicates.isEmpty && unsupported.isEmpty && failed.isEmpty {
            return "No audio files found there."
        }
        if added == 0 && !duplicates.isEmpty && unsupported.isEmpty && failed.isEmpty {
            return duplicates.count == 1 ? "That track is already in your collection." : "Those \(duplicates.count) tracks are already in your collection."
        }
        if added == 0 { return "Nothing new was imported." }
        let t = added == 1 ? "1 track" : "\(added) tracks"
        let a = albums.count == 1 ? "1 album" : "\(albums.count) albums"
        return "Imported \(t) into \(a)."
    }

    var details: [String] {
        var out: [String] = []
        if !duplicates.isEmpty && added > 0 {
            out.append("\(duplicates.count) duplicate\(duplicates.count == 1 ? "" : "s") skipped")
        }
        if !unsupported.isEmpty {
            let names = unsupported.prefix(3).joined(separator: ", ")
            let more = unsupported.count > 3 ? " and \(unsupported.count - 3) more" : ""
            out.append("Unsupported format: \(names)\(more)")
        }
        if !failed.isEmpty {
            let names = failed.prefix(2).joined(separator: "; ")
            out.append("Couldn’t read: \(names)\(failed.count > 2 ? " …" : "")")
        }
        if organized > 0 {
            out.append("\(organizeMode.pastTense) \(organized == 1 ? "1 file" : "\(organized) files") to your media folder")
        }
        if !organizeFailures.isEmpty {
            let names = organizeFailures.prefix(2).joined(separator: "; ")
            out.append("Left in place: \(names)\(organizeFailures.count > 2 ? " …" : "")")
        }
        return out
    }
}

/// One row of the artist list.
struct ArtistEntry: Identifiable, Hashable {
    let key: String
    let name: String
    let count: Int
    var id: String { key }
}

private struct LibraryFile: Codable, Sendable {
    var version: Int
    var albums: [Album]
    var tracks: [Track]
}

/// Owns the collection: what's in it, how it's grouped, and how it's persisted.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var albums: [Album] = [] {
        didSet { visibleAlbumsCache = nil; artistKeys = nil; searchKeys = nil; artistEntries = nil }
    }
    @Published private(set) var tracks: [UUID: Track] = [:] {
        didSet { visibleAlbumsCache = nil; artistKeys = nil; searchKeys = nil; artistEntries = nil }
    }
    @Published private(set) var importProgress: ImportProgress?
    @Published var lastReport: ImportReport?
    @Published var notice: String?
    @Published var artworkWriteReport: ArtworkWriteReport?
    private var artworkReplacements = Set<UUID>()
    @Published private(set) var isGeneratingDemo = false

    let artwork: ArtworkStore
    /// Keep media organized (macOS). Nil means files are always referenced where they are.
    let media: MediaLibrarySettings?
    private let libraryURL: URL
    private var albumIndex: [UUID: Int] = [:]
    private var trackToAlbum: [UUID: UUID] = [:]
    private var pendingSave: DispatchWorkItem?
    private let saveQueue = DispatchQueue(label: "app.coverflow.library-save", qos: .utility)
    private var saveRevision = 0
    private var visibleAlbumsCache: (sort: SortOrder, query: String, result: [Album])?
    private var visibleIDs: [UUID] = []
    /// Bumped only when the visible albums or their order change, so views can watch
    /// one integer instead of comparing every album ID on each redraw.
    private(set) var visibleRevision = 0
    /// Folded artist names (for sorting) and folded album text (for searching), kept until
    /// the collection changes instead of being rebuilt per comparison or per keystroke.
    private var artistKeys: [UUID: String]?
    private var searchKeys: [UUID: String]?
    /// False only while the saved collection is still being read at launch. Nothing is
    /// saved or imported until then, so a half-loaded collection can't replace the file.
    @Published private(set) var isLoaded = true
    /// Collection filters, set from the toolbar's options menu.
    @Published var favoritesOnly = UserDefaults.standard.bool(forKey: "favoritesOnly") {
        didSet { UserDefaults.standard.set(favoritesOnly, forKey: "favoritesOnly"); visibleAlbumsCache = nil }
    }
    @Published var genreFilter: String? {
        didSet { visibleAlbumsCache = nil }
    }
    /// The first year of a decade (1970, 1980…), or nil for every year.
    @Published var decadeFilter: Int? {
        didSet { visibleAlbumsCache = nil }
    }
    /// The folded artist name to show (set from the artist list), or nil for every artist.
    @Published var artistFilter: String? {
        didSet { visibleAlbumsCache = nil }
    }
    private var artistEntries: [ArtistEntry]?
    /// Describes the last change that can still be undone ("Removed 3 albums"); nil when there is none.
    @Published private(set) var undoableAction: String?
    /// The collection as it was before that change. Artwork and demo audio of anything it removed
    /// stay on disk until the change is finalized, so Undo can put everything back.
    private struct UndoState {
        let albums: [Album]
        let tracks: [UUID: Track]
        var removedAlbums: [Album] = []
        var removedDemoTracks: [Track] = []
    }
    private var undoState: UndoState?
    /// Plays tracks that were opened from Finder once they are in the collection.
    var onOpened: (([UUID]) -> Void)?
    private var playWhenImported = false
    private var pendingOpen: [URL]?
    /// Identifies the running organize pass, so late progress updates from a finished one are ignored.
    private var organizeRun: UUID?
    /// Album/disc/folder combinations already searched for back and disc art in this import.
    private var extraArtworkChecked = Set<String>()
    /// Lets the player drop tracks that left the collection.
    var onTracksRemoved: ((Set<UUID>) -> Void)?

    init(artwork: ArtworkStore, libraryURL: URL = AppPaths.library, media: MediaLibrarySettings? = nil) {
        self.artwork = artwork
        self.libraryURL = libraryURL
        self.media = media
    }

    // MARK: Lookup

    func album(_ id: UUID?) -> Album? {
        guard let id, let i = albumIndex[id] else { return nil }
        return albums[i]
    }

    func track(_ id: UUID?) -> Track? {
        guard let id else { return nil }
        return tracks[id]
    }

    func albumID(forTrack id: UUID) -> UUID? { trackToAlbum[id] }

    func tracks(of album: Album) -> [Track] { album.trackIDs.compactMap { tracks[$0] } }

    var hasDemoContent: Bool { albums.contains { $0.isDemo } }

    func totalDuration(_ album: Album) -> Double {
        album.trackIDs.reduce(0) { $0 + (tracks[$1]?.duration ?? 0) }
    }

    func visibleAlbums(sort: SortOrder, search: String) -> [Album] {
        let q = search.normalizedKey
        if let cached = visibleAlbumsCache, cached.sort == sort, cached.query == q {
            return cached.result
        }
        var list = albums
        if favoritesOnly { list = list.filter { $0.favorite == true } }
        if let genreFilter { list = list.filter { $0.genre == genreFilter } }
        if let decadeFilter { list = list.filter { ($0.year ?? -1) / 10 * 10 == decadeFilter } }
        if let artistFilter {
            let names = albumArtistKeys()
            list = list.filter { names[$0.id] == artistFilter }
        }
        if !q.isEmpty {
            let keys = albumSearchKeys()
            list = list.filter { keys[$0.id]?.contains(q) ?? false }
        }
        let artists = albumArtistKeys()
        func byArtist(_ a: Album, _ b: Album) -> Bool {
            let ka = artists[a.id] ?? "", kb = artists[b.id] ?? ""
            if ka != kb { return ka.localizedStandardCompare(kb) == .orderedAscending }
            if a.year != b.year { return (a.year ?? 9999) < (b.year ?? 9999) }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        switch sort {
        case .artist:
            list.sort(by: byArtist)
        case .title:
            list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .recentlyAdded:
            list.sort { $0.dateAdded != $1.dateAdded ? $0.dateAdded > $1.dateAdded : byArtist($0, $1) }
        case .recentlyPlayed:
            list.sort {
                switch ($0.lastPlayed, $1.lastPlayed) {
                case let (a?, b?): return a > b
                case (_?, nil): return true
                case (nil, _?): return false
                default: return byArtist($0, $1)
                }
            }
        }
        visibleAlbumsCache = (sort, q, list)
        let ids = list.map(\.id)
        if ids != visibleIDs { visibleIDs = ids; visibleRevision += 1 }
        return list
    }

    /// Genres present in the collection, for the filter menu.
    var genres: [String] {
        Set(albums.compactMap { $0.genre?.nonEmpty }).filter { $0 != "Demo" }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Every album artist with its album count, for the artist list.
    var artists: [ArtistEntry] {
        if let artistEntries { return artistEntries }
        let keys = albumArtistKeys()
        var names: [String: String] = [:], counts: [String: Int] = [:]
        for album in albums {
            let key = keys[album.id] ?? ""
            if names[key] == nil { names[key] = album.artist }
            counts[key, default: 0] += 1
        }
        let entries = names.map { ArtistEntry(key: $0.key, name: $0.value.isEmpty ? "Unknown Artist" : $0.value, count: counts[$0.key] ?? 0) }
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        artistEntries = entries
        return entries
    }

    /// Decades present in the collection, for the filter menu.
    var decades: [Int] {
        Set(albums.compactMap { $0.year }.filter { $0 > 0 }.map { $0 / 10 * 10 }).sorted()
    }

    func setFavorite(_ ids: [UUID], _ favorite: Bool) {
        for id in ids {
            if let index = albumIndex[id] { albums[index].favorite = favorite ? true : nil }
        }
        scheduleSave()
    }

    /// Points a track whose file moved or was renamed at its new location.
    func locateFile(for id: UUID) {
        guard let track = tracks[id] else { return }
        let panel = NSOpenPanel()
        panel.title = "Locate “\(track.title)”"
        panel.message = "Choose the audio file for this track."
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        tracks[id]?.fileURL = url
        scheduleSave()
    }

    private func tracksToPlay(opened urls: [URL], report: ImportReport) -> [UUID] {
        let paths = Set(urls.map { $0.standardizedFileURL.path })
        let direct = tracks.values.filter { paths.contains($0.fileURL.standardizedFileURL.path) }
            .sorted { $0.sortKey < $1.sortKey }.map(\.id)
        if !direct.isEmpty { return direct }
        return report.albums.compactMap { album($0) }.first?.trackIDs ?? []
    }

    private func albumArtistKeys() -> [UUID: String] {
        if let artistKeys { return artistKeys }
        var keys: [UUID: String] = [:]
        keys.reserveCapacity(albums.count)
        for album in albums { keys[album.id] = album.artist.normalizedKey }
        artistKeys = keys
        return keys
    }

    /// One folded string per album: its title, artist, and every track's title and artist.
    private func albumSearchKeys() -> [UUID: String] {
        if let searchKeys { return searchKeys }
        var keys: [UUID: String] = [:]
        keys.reserveCapacity(albums.count)
        for album in albums {
            var parts = [album.title.normalizedKey, album.artist.normalizedKey]
            for id in album.trackIDs {
                guard let track = tracks[id] else { continue }
                parts.append(track.title.normalizedKey)
                parts.append(track.artist.normalizedKey)
            }
            keys[album.id] = parts.joined(separator: "\n")
        }
        searchKeys = keys
        return keys
    }

    // MARK: Persistence

    func load() {
        let url = libraryURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            let file = try JSONDecoder().decode(LibraryFile.self, from: data)
            tracks = Dictionary(uniqueKeysWithValues: file.tracks.map { ($0.id, $0) })
            albums = file.albums
            rebuildIndex()
        } catch {
            // Keep the unreadable file so nothing is lost, and start fresh.
            let backup = libraryURL.deletingLastPathComponent().appendingPathComponent("Library-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            notice = "Your saved collection couldn’t be read, so Cover Flow started fresh. The old file was kept as \(backup.lastPathComponent)."
        }
    }

    /// Reads the saved collection off the main thread so the window can appear first.
    func loadInBackground(completion: @escaping @MainActor () -> Void) {
        let url = libraryURL
        guard FileManager.default.fileExists(atPath: url.path) else { completion(); return }
        isLoaded = false
        Task {
            let file = await Task.detached(priority: .userInitiated) { () -> LibraryFile? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(LibraryFile.self, from: data)
            }.value
            if let file {
                tracks = Dictionary(uniqueKeysWithValues: file.tracks.map { ($0.id, $0) })
                albums = file.albums
                rebuildIndex()
            } else {
                // The ordinary path keeps an unreadable file aside and explains what happened.
                load()
            }
            isLoaded = true
            completion()
            // Files opened from Finder while the collection was still loading.
            if let urls = pendingOpen {
                pendingOpen = nil
                importURLs(urls, thenPlay: true)
            }
        }
    }

    func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveInBackground() }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Flush on quit, after all queued saves, while the app can still finish a write.
    func saveNow() {
        let write = prepareSave()
        if let error = saveQueue.sync(execute: write) { notice = error }
    }

    private func saveInBackground(completion: (@MainActor @Sendable () -> Void)? = nil) {
        let write = prepareSave()
        let revision = saveRevision
        saveQueue.async { [weak self] in
            let error = write()
            Task { @MainActor in
                if let self, self.saveRevision == revision, let error { self.notice = error }
                completion?()
            }
        }
    }

    private func prepareSave() -> @Sendable () -> String? {
        guard isLoaded else { return { nil } }
        pendingSave?.cancel()
        pendingSave = nil
        saveRevision += 1
        let albums = albums
        let tracks = tracks
        let url = libraryURL
        return {
            do {
                let file = LibraryFile(version: 1, albums: albums, tracks: Array(tracks.values))
                try JSONEncoder().encode(file).write(to: url, options: .atomic)
                return nil
            } catch {
                return "Couldn’t save your collection: \(error.localizedDescription)"
            }
        }
    }

    private func finishBackgroundSave() async {
        await withCheckedContinuation { continuation in
            saveInBackground { continuation.resume() }
        }
    }

    private func rebuildIndex() {
        albumIndex = [:]
        trackToAlbum = [:]
        for (i, a) in albums.enumerated() {
            albumIndex[a.id] = i
            for t in a.trackIDs { trackToAlbum[t] = a.id }
        }
    }

    // MARK: Import

    func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Music"
        if let media, media.keepOrganized {
            let verb = media.mode == .copy ? "copied" : "moved"
            panel.message = "Choose audio files or folders. They’ll be \(verb) into \(media.displayPath) and organized by artist and album."
        } else {
            panel.message = "Choose audio files or folders. Cover Flow reads them where they are — nothing is copied or moved."
        }
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            let urls = panel.urls
            MainActor.assumeIsolated { self?.importURLs(urls) }
        }
    }

    /// `thenPlay` is for files opened from Finder: they are added (if new) and then played.
    func importURLs(_ urls: [URL], thenPlay: Bool = false) {
        guard isLoaded else {
            if thenPlay { pendingOpen = urls } else { notice = "Your collection is still opening. Try again in a moment." }
            return
        }
        guard importProgress == nil else {
            notice = "An import is already running. Try again when it finishes."
            return
        }
        // Re-importing removed music would otherwise collide with an Undo.
        finalizeUndo()
        playWhenImported = thenPlay
        importProgress = ImportProgress(done: 0, total: 0, current: "Looking for audio files…")
        Task { await runImport(urls) }
    }

    nonisolated private static func enumerate(_ urls: [URL]) -> (audio: [URL], unsupported: [URL]) {
        var audio: [URL] = []
        var unsupported: [URL] = []
        let fm = FileManager.default
        func consider(_ url: URL, explicit: Bool) {
            let ext = url.pathExtension.lowercased()
            if MetadataReader.supportedExtensions.contains(ext) {
                audio.append(url)
            } else if MetadataReader.knownUnsupported.contains(ext) {
                unsupported.append(url)
            } else if explicit {
                if let type = UTType(filenameExtension: ext), type.conforms(to: .audio) || type.conforms(to: .audiovisualContent) {
                    unsupported.append(url)
                } else if !ext.isEmpty {
                    unsupported.append(url)
                }
            }
        }
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let keys: [URLResourceKey] = [.isRegularFileKey]
                guard let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let file as URL in e {
                    let resolved = file.resolvingSymlinksInPath()
                    if (try? resolved.resourceValues(forKeys: Set(keys)).isRegularFile) == true {
                        consider(file, explicit: false)
                    }
                }
            } else {
                consider(url, explicit: true)
            }
        }
        audio.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return (audio, unsupported)
    }

    private func runImport(_ urls: [URL]) async {
        let playAfter = playWhenImported
        playWhenImported = false
        extraArtworkChecked = []
        defer { extraArtworkChecked = [] }
        let found = await Task.detached(priority: .userInitiated) { Self.enumerate(urls) }.value
        var report = ImportReport()
        report.unsupported = found.unsupported.map(\.lastPathComponent)
        report.scanned = found.audio.count + found.unsupported.count

        var knownPaths = Set(tracks.values.map { $0.fileURL.resolvingSymlinksInPath().standardizedFileURL.path })
        var knownFingerprints = Set(tracks.values.map(\.fingerprint))
        let total = found.audio.count
        var touchedAlbums = Set<UUID>()
        var addedTracks = Set<UUID>()

        for (i, url) in found.audio.enumerated() {
            importProgress = ImportProgress(done: i, total: total, current: url.lastPathComponent)
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            if knownPaths.contains(path) {
                report.duplicates.append(url.lastPathComponent)
                continue
            }
            do {
                let meta = try await MetadataReader.read(url)
                let fingerprint = Self.fingerprint(meta)
                if knownFingerprints.contains(fingerprint) {
                    report.duplicates.append(url.lastPathComponent)
                    continue
                }
                knownPaths.insert(path)
                knownFingerprints.insert(fingerprint)
                let (albumID, trackID) = await add(meta: meta, url: url, isDemo: false)
                if meta.titleMayBeTruncated { report.possibleTruncatedTitles.append(trackID) }
                addedTracks.insert(trackID)
                touchedAlbums.insert(albumID)
                report.albums.insert(albumID)
                report.added += 1
            } catch MetadataError.notPlayable {
                report.unsupported.append(url.lastPathComponent)
            } catch {
                report.failed.append("\(url.lastPathComponent) (\(error.localizedDescription))")
            }
        }
        for id in touchedAlbums { finalizeAlbum(id) }
        rebuildIndex()
        await finishBackgroundSave()
        // Organize after the albums are settled, so folders use the final album artist
        // (for example "Various Artists") rather than each track's own.
        if let media, media.keepOrganized, !addedTracks.isEmpty {
            let outcome = await organize(addedTracks, into: media.folder, mode: media.mode)
            report.organized = outcome.moved.count
            report.organizeMode = outcome.copiedInstead > 0 && outcome.copiedInstead == outcome.moved.count ? .copy : media.mode
            report.organizeFailures = outcome.failures
        }
        importProgress = nil
        lastReport = report
        if report.added > 0 { Announcer.announce(report.headline) }
        if playAfter {
            let ids = tracksToPlay(opened: urls, report: report)
            if !ids.isEmpty { onOpened?(ids) }
        }
    }

    nonisolated static func fingerprint(_ m: ParsedMetadata) -> String {
        let d = Int(m.duration.rounded())
        return [m.title?.normalizedKey ?? "", m.artist?.normalizedKey ?? "", m.album?.normalizedKey ?? "", String(d)].joined(separator: "|")
    }

    /// Adds one track, creating or extending its album. Returns the album and track ids.
    @discardableResult
    private func add(meta: ParsedMetadata, url: URL, isDemo: Bool) async -> (album: UUID, track: UUID) {
        let artist = meta.artist ?? meta.albumArtist ?? "Unknown Artist"
        let folder = url.deletingLastPathComponent()
        let albumTitle = meta.album ?? folder.lastPathComponent
        let groupKey: String
        if let album = meta.album {
            let who = meta.albumArtist?.normalizedKey ?? "dir:" + folder.path
            groupKey = "album:" + album.normalizedKey + "|" + who
        } else {
            groupKey = "folder:" + folder.path
        }

        let track = Track(
            id: UUID(), fileURL: url, title: meta.title ?? url.deletingPathExtension().lastPathComponent,
            artist: artist, albumTitle: albumTitle, albumArtist: meta.albumArtist,
            trackNumber: meta.trackNumber, discNumber: meta.discNumber, duration: meta.duration,
            year: meta.year, genre: meta.genre, dateAdded: Date(), isDemo: isDemo,
            missingMetadata: meta.usedFallback, fingerprint: Self.fingerprint(meta))
        tracks[track.id] = track

        let albumID: UUID
        if let idx = albums.firstIndex(where: { $0.groupKey == groupKey }) {
            albums[idx].trackIDs.append(track.id)
            if albums[idx].year == nil { albums[idx].year = meta.year }
            if albums[idx].genre == nil { albums[idx].genre = meta.genre }
            albumID = albums[idx].id
        } else {
            let album = Album(
                id: UUID(), groupKey: groupKey, title: albumTitle, artist: meta.albumArtist ?? artist,
                year: meta.year, genre: meta.genre, trackIDs: [track.id], artworkFile: nil,
                artworkPixelWidth: nil, artworkPixelHeight: nil, artworkVersion: 0, tintHex: nil,
                dateAdded: Date(), lastPlayed: nil, isDemo: isDemo, missingMetadata: meta.album == nil,
                userEdited: false)
            albums.append(album)
            albumID = album.id
            albumIndex[album.id] = albums.count - 1
        }
        trackToAlbum[track.id] = albumID

        if let data = meta.artwork, let i = albums.firstIndex(where: { $0.id == albumID }), albums[i].artworkFile == nil {
            let store = artwork
            let saved = await Task.detached(priority: .utility) { try? store.save(data: data, albumID: albumID) }.value
            if let saved, let j = albums.firstIndex(where: { $0.id == albumID }) {
                albums[j].artworkFile = saved.file
                albums[j].artworkPixelWidth = saved.pixelWidth
                albums[j].artworkPixelHeight = saved.pixelHeight
                albums[j].tintHex = saved.tintHex
                albums[j].artworkVersion += 1
            }
        }
        if !isDemo { await addExtraArtwork(albumID: albumID, audio: url, disc: meta.discNumber ?? 1) }
        return (albumID, track.id)
    }

    /// Back cover and disc art from the track's folder or tags, for kinds/discs the album lacks.
    private func addExtraArtwork(albumID: UUID, audio: URL, disc: Int) async {
        let key = "\(albumID.uuidString)|\(disc)|\(audio.deletingLastPathComponent().path)"
        guard extraArtworkChecked.insert(key).inserted else { return }
        await addLocalExtraArtwork(albumID: albumID, audio: audio, disc: disc)
    }

    @discardableResult
    private func addLocalExtraArtwork(albumID: UUID, audio: URL, disc: Int) async -> Int {
        guard let album = album(albumID) else { return 0 }
        let have = Set((album.extraImages ?? []).map { "\($0.kind.rawValue)\($0.disc ?? 0)" })
        let store = artwork
        let saved = await Task.detached(priority: .utility) { () -> [AlbumImage] in
            ExtraArtworkReader.read(for: audio, trackDisc: disc)
                .filter { !have.contains("\($0.kind.rawValue)\($0.disc ?? 0)") }
                .compactMap { try? store.saveExtra(data: $0.data, albumID: albumID, kind: $0.kind, disc: $0.disc) }
        }.value
        guard !saved.isEmpty else { return 0 }
        guard let i = albums.firstIndex(where: { $0.id == albumID }) else { store.removeExtras(saved); return 0 }
        albums[i].extraImages = (albums[i].extraImages ?? []) + saved
        return saved.count
    }

    // MARK: Back cover and disc art for albums already in the collection

    /// Disc numbers of the album's tracks (1 when untagged).
    func discNumbers(of album: Album) -> Set<Int> {
        let discs = Set(tracks(of: album).map { max(1, $0.discNumber ?? 1) })
        return discs.isEmpty ? [1] : discs
    }

    /// Whether the album still lacks a back cover or art for one of its discs.
    func needsExtraArt(_ album: Album) -> Bool {
        guard !album.isDemo else { return false }
        let haveDiscs = Set(album.discImages.compactMap(\.disc))
        return album.backImage == nil || !discNumbers(of: album).isSubset(of: haveDiscs)
    }

    /// Looks beside each of the album's tracks (and in their artwork folders) for back
    /// and disc images the album doesn't have yet. Returns how many were added.
    @discardableResult
    func scanLocalExtraArt(_ id: UUID) async -> Int {
        guard let album = album(id), !album.isDemo else { return 0 }
        var seen = Set<String>(), added = 0
        for track in tracks(of: album) where !track.isDemo {
            let disc = max(1, track.discNumber ?? 1)
            guard seen.insert("\(disc)|\(track.fileURL.deletingLastPathComponent().path)").inserted else { continue }
            added += await addLocalExtraArtwork(albumID: id, audio: track.fileURL, disc: disc)
        }
        if added > 0 { scheduleSave() }
        return added
    }

    /// Albums imported before back and disc art existed get one look through their folders.
    func scanLibraryForLocalExtraArtOnce() {
        let key = "extraArt.localScanVersion"
        guard UserDefaults.standard.integer(forKey: key) < 2 else { return }
        let ids = albums.filter { !$0.isDemo && needsExtraArt($0) }.map(\.id)
        Task {
            var found = 0
            for id in ids where !Task.isCancelled {
                if await scanLocalExtraArt(id) > 0 { found += 1 }
            }
            UserDefaults.standard.set(2, forKey: key)
            if found > 0 {
                notice = "Found back covers or disc art for \(found) album\(found == 1 ? "" : "s") in your music folders. Flip a cover in Cover Flow (F) to see it."
            }
        }
    }

    /// Fills in missing back covers and disc art: first from the albums' folders and
    /// tags, then online (Cover Art Archive, TheAudioDB, and fanart.tv with a key), for
    /// albums MusicBrainz matches confidently. Existing images are kept.
    func findExtraArt(_ ids: [UUID]) {
        guard importProgress == nil else {
            notice = "Cover Flow is busy importing or organizing. Try again when it finishes."
            return
        }
        let targets = ids.compactMap { album($0) }.filter { needsExtraArt($0) }
        guard !targets.isEmpty else {
            notice = ids.count == 1 ? "This album already has a back cover and disc art. Use Find Artwork Online… to replace them."
                                    : "Every album already has a back cover and disc art."
            return
        }
        let fanartKey = ExtraArtSettings.fanartKey
        importProgress = ImportProgress(done: 0, total: targets.count, current: targets[0].title, activity: "Finding back & disc art")
        Task {
            var improved = 0, unmatched = 0, failed = 0
            search: for (n, target) in targets.enumerated() {
                importProgress = ImportProgress(done: n, total: targets.count, current: target.title, activity: "Finding back & disc art")
                var added = await scanLocalExtraArt(target.id)
                if let album = album(target.id), needsExtraArt(album) {
                    do {
                        if let count = try await downloadExtraArt(album, fanartKey: fanartKey) { added += count } else { unmatched += 1 }
                    } catch {
                        failed += 1
                        // A long rate limit applies to every album after this one too.
                        if case MusicLookupError.rateLimited = error { break search }
                    }
                }
                if added > 0 { improved += 1 }
            }
            importProgress = nil
            var message = targets.count == 1
                ? (improved == 1 ? "Added back cover or disc art to “\(targets[0].title)”. Flip the cover in Cover Flow (F) to see it."
                                 : unmatched == 1 ? "Couldn’t find “\(targets[0].title)” on MusicBrainz with that title and artist. Try Find Artwork Online… to search by hand."
                                 : "No back cover or disc art found for “\(targets[0].title)”.")
                : "Added back covers or disc art to \(improved) of \(targets.count) albums."
            if targets.count > 1 && unmatched > 0 { message += " \(unmatched) couldn’t be matched on MusicBrainz." }
            if failed > 0 { message += " \(failed) lookup\(failed == 1 ? "" : "s") failed; try again later." }
            notice = message
        }
    }

    // MARK: Volume analysis and leveling (mp3gain / aacgain)

    /// True while volume work is running, which can be stopped between songs.
    @Published private(set) var volumeWorkRunning = false
    private var volumeStopRequested = false

    /// Measures the albums' MP3 and AAC files with the installed mp3gain and aacgain
    /// tools, changes the volume stored in them, or undoes earlier changes. Anything
    /// that rewrites the user's audio files asks first; analysis only reads them.
    func levelVolume(_ ids: [UUID], _ action: VolumeGain.Action) {
        runVolume(ids.compactMap { album($0) }.filter { !$0.isDemo }.map { (title: $0.title, tracks: tracks(of: $0)) }, action)
    }

    /// The same for songs on their own, each one by itself.
    func levelVolume(tracks ids: [UUID], _ action: VolumeGain.Action) {
        runVolume(ids.compactMap { tracks[$0] }.filter { !$0.isDemo }.map { (title: $0.title, tracks: [$0]) }, action)
    }

    func stopVolumeWork() {
        if volumeWorkRunning { volumeStopRequested = true }
    }

    private func runVolume(_ groups: [(title: String, tracks: [Track])], _ action: VolumeGain.Action) {
        guard importProgress == nil else {
            notice = "Cover Flow is busy importing or organizing. Try again when it finishes."
            return
        }
        let tools = VolumeGain.installedTools()
        guard !tools.isEmpty else {
            notice = "Volume analysis and leveling use the rsgain, mp3gain and aacgain tools, and none is installed. \(VolumeGain.installHint)"
            return
        }
        let plan = VolumeGain.plan(albums: groups.map { (title: $0.title, files: $0.tracks.map(\.fileURL)) }, action: action, tools: tools)
        let target = VolumeGain.target
        guard !plan.jobs.isEmpty else {
            notice = VolumeGain.summary(action, plan: plan, outcome: VolumeGain.Outcome(), target: target)
            return
        }
        guard VolumeGain.confirm(action, plan: plan, target: target) else { return }
        var owners: [URL: [UUID]] = [:]
        for track in groups.flatMap(\.tracks) { owners[track.fileURL, default: []].append(track.id) }
        // Analysis only reads, so a few albums are measured at once. Changes go one at a time.
        let width = action == .analyze ? max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)) : 1
        let jobs = plan.jobs
        volumeStopRequested = false
        volumeWorkRunning = true
        importProgress = ImportProgress(done: 0, total: jobs.count, current: jobs[0].name, activity: action.activity)
        Task {
            var outcome = VolumeGain.Outcome()
            var done = 0
            while done < jobs.count, !volumeStopRequested {
                let batch = Array(jobs[done..<min(done + width, jobs.count)])
                let runs = batch.map { job in Task.detached { VolumeGain.run(job, action: action, target: target) } }
                for (job, run) in zip(batch, runs) {
                    importProgress = ImportProgress(done: done, total: jobs.count, current: job.name, activity: action.activity)
                    let report = await run.value
                    outcome = outcome + report.outcome
                    recordVolume(report, files: job.files, action: action, owners: owners)
                    done += 1
                }
            }
            importProgress = nil
            volumeWorkRunning = false
            let summary = VolumeGain.summary(action, plan: plan, outcome: outcome, target: target)
            notice = done < jobs.count ? "Stopped after \(done) of \(jobs.count). \(summary)" : summary
        }
    }

    /// Keeps what a run measured, and carries its changes into what was measured before.
    private func recordVolume(_ report: VolumeGain.Report, files: [URL], action: VolumeGain.Action, owners: [URL: [UUID]]) {
        var updated = tracks
        var changed = false
        var movedAlbums = Set<UUID>()
        for file in files {
            for id in owners[file] ?? [] {
                guard var track = updated[id] else { continue }
                let reading = report.reading(for: file, old: track.volume)
                if reading != track.volume {
                    track.volume = reading
                    updated[id] = track
                    changed = true
                }
                if report.movedAlone(file, action: action), let albumID = trackToAlbum[id] { movedAlbums.insert(albumID) }
            }
        }
        // A song that moved on its own no longer stands where its album was measured.
        for id in movedAlbums.flatMap({ album($0)?.trackIDs ?? [] }) {
            guard var track = updated[id], track.volume?.albumGain != nil || track.volume?.albumPeak != nil else { continue }
            track.volume?.albumGain = nil
            track.volume?.albumPeak = nil
            updated[id] = track
            changed = true
        }
        guard changed else { return }
        tracks = updated
        scheduleSave()
    }

    /// Downloads online back/disc art the album lacks. Nil when no confident match.
    private func downloadExtraArt(_ album: Album, fanartKey: String?) async throws -> Int? {
        let client = MusicLookupClient.shared
        guard let match = try await client.bestMatch(title: album.title, artist: album.artist) else { return nil }
        let haveDiscs = Set(album.discImages.compactMap(\.disc))
        let albumDiscs = discNumbers(of: album)
        var found = await client.albumExtras(match, fanartKey: fanartKey)
        // Only the album's own discs; a single-disc album takes the first disc image.
        if albumDiscs == [1], !found.contains(where: { $0.kind == .disc && $0.disc == 1 }),
           let first = found.first(where: { $0.kind == .disc }) {
            found.append(CoverArtExtra(kind: .disc, disc: 1, url: first.url, source: first.source))
        }
        let wanted = found.filter { extra in
            extra.kind == .back ? album.backImage == nil
                : albumDiscs.contains(extra.disc ?? 1) && !haveDiscs.contains(extra.disc ?? 1)
        }
        var images: [(kind: AlbumImageKind, disc: Int?, data: Data)] = []
        for extra in wanted {
            try Task.checkCancellation()
            if let data = try? await client.extraImage(extra) { images.append((extra.kind, extra.disc, data)) }
        }
        return images.isEmpty ? 0 : await replaceExtraImages(album.id, with: images)
    }

    /// Orders tracks by disc and track number and settles the album's display artist.
    private func finalizeAlbum(_ id: UUID) {
        guard let i = albums.firstIndex(where: { $0.id == id }) else { return }
        var album = albums[i]
        let list = album.trackIDs.compactMap { tracks[$0] }
        album.trackIDs = list.sorted { a, b in
            let ka = a.sortKey, kb = b.sortKey
            if ka.0 != kb.0 { return ka.0 < kb.0 }
            if ka.1 != kb.1 { return ka.1 < kb.1 }
            return ka.2.localizedStandardCompare(kb.2) == .orderedAscending
        }.map(\.id)
        if !album.userEdited {
            if let aa = list.compactMap(\.albumArtist).first {
                album.artist = aa
            } else {
                let artists = Set(list.map { $0.artist.normalizedKey })
                if artists.count > 1 {
                    album.artist = "Various Artists"
                } else if let first = list.first {
                    album.artist = first.artist
                }
            }
        }
        albums[i] = album
    }

    // MARK: Keep media organized

    /// Brings the given tracks' files into the media folder and points the tracks at
    /// the new locations. Demo tracks and files already in the folder are skipped.
    @discardableResult
    func organize(_ ids: Set<UUID>, into folder: URL, mode: MediaImportMode) async -> MediaOrganizer.Outcome {
        var items: [MediaOrganizer.Item] = []
        for album in albums {
            let list = album.trackIDs.compactMap { tracks[$0] }
            let multiDisc = Set(list.map { $0.discNumber ?? 1 }).count > 1
            for track in list where ids.contains(track.id) && !track.isDemo {
                items.append(MediaOrganizer.Item(
                    trackID: track.id, source: track.fileURL, artist: album.artist, album: album.title,
                    title: track.title, discNumber: track.discNumber, trackNumber: track.trackNumber,
                    multiDisc: multiDisc))
            }
        }
        guard !items.isEmpty else { return MediaOrganizer.Outcome() }
        let verb = mode == .copy ? "Copying" : "Moving"
        let run = UUID()
        organizeRun = run
        let outcome = await Task.detached(priority: .userInitiated) {
            MediaOrganizer.perform(items, into: folder, mode: mode) { done, total, name in
                Task { @MainActor [weak self] in
                    guard let self, self.organizeRun == run, done < total else { return }
                    self.importProgress = ImportProgress(done: done, total: total, current: name, activity: verb)
                }
            }
        }.value
        organizeRun = nil
        for (id, url) in outcome.moved {
            tracks[id]?.fileURL = url
        }
        if !outcome.moved.isEmpty { await finishBackgroundSave() }
        return outcome
    }

    /// Tracks whose files would be brought in by "Organize Existing Music".
    func tracksOutsideMediaFolder() -> Set<UUID> {
        guard let media else { return [] }
        return Set(tracks.values.filter {
            !$0.isDemo && !MediaOrganizer.isInside($0.fileURL, folder: media.folder) && fileExists($0)
        }.map(\.id))
    }

    /// Settings ▸ Organize Existing Music: brings everything already in the collection
    /// into the media folder using the current copy/move choice.
    func organizeExistingLibrary() {
        guard let media, importProgress == nil else {
            if importProgress != nil { notice = "An import is already running. Try again when it finishes." }
            return
        }
        let ids = tracksOutsideMediaFolder()
        guard !ids.isEmpty else {
            notice = "Everything in your collection is already in your media folder."
            return
        }
        importProgress = ImportProgress(done: 0, total: ids.count, current: "Preparing…", activity: media.mode == .copy ? "Copying" : "Moving")
        Task {
            let outcome = await organize(ids, into: media.folder, mode: media.mode)
            importProgress = nil
            let count = outcome.moved.count
            let verb = outcome.copiedInstead > 0 && outcome.copiedInstead == count ? MediaImportMode.copy.pastTense : media.mode.pastTense
            var message = "\(verb) \(count == 1 ? "1 file" : "\(count) files") to \(media.displayPath)."
            if outcome.copiedInstead > 0 && outcome.copiedInstead < count {
                message += " \(outcome.copiedInstead) couldn’t be moved, so they were copied."
            }
            if !outcome.failures.isEmpty {
                message += " \(outcome.failures.count) couldn’t be organized and stay where they were: " + outcome.failures.prefix(2).joined(separator: "; ") + (outcome.failures.count > 2 ? " …" : "")
            }
            notice = message
            Announcer.announce(message)
        }
    }

    // MARK: Editing

    func updateAppearance(_ id: UUID, appearance: AlbumAppearance) {
        guard let i = albumIndex[id] else { return }
        albums[i].appearance = appearance == AlbumAppearance() ? nil : appearance
        scheduleSave()
    }

    struct TrackEdit: Identifiable, Hashable {
        let id: UUID
        var title: String
        var trackNumber: String
        var discNumber: String
    }

    // MARK: Saving edits to the audio files

    static let writeEditsDefaultsKey = "tags.writeEditsToFiles"
    /// Settings › Editing: also save album and track edits into the audio files' tags.
    var writesEditsToFiles: Bool { UserDefaults.standard.bool(forKey: Self.writeEditsDefaultsKey) }
    private static let placeholders: Set<String> = ["Unknown Artist", "Unknown Album"]

    /// Adds a tag change: the new value, or a removal when the user cleared a value.
    /// Placeholder names are never written.
    private static func put(_ key: String, _ new: String?, was old: String?, into fields: inout [String: String]) {
        let value = (new ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            if !(old ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { fields[key] = "" }
        } else if !placeholders.contains(value) {
            fields[key] = value
        }
    }

    private func saveTagsToFiles(_ changes: [(url: URL, fields: [String: String])]) {
        let changes = changes.filter { !$0.fields.isEmpty }
        guard !changes.isEmpty else { return }
        artworkWriteReport = nil
        Task {
            let report = await ArtworkTagWriter.shared.writeTags(changes)
            notice = report.summary
            if !report.failures.isEmpty { artworkWriteReport = report }
        }
    }

    func updateAlbum(_ id: UUID, title: String, artist: String, year: String, genre: String, trackEdits: [TrackEdit],
                     albumArtist: String? = nil) {
        guard let i = albumIndex[id] else { return }
        beginUndoable("Edited album info")
        let oldAlbum = albums[i]
        let oldTracks = Dictionary(uniqueKeysWithValues: tracks(of: oldAlbum).map { ($0.id, $0) })
        albums[i].title = title.nonEmpty ?? albums[i].title
        albums[i].artist = artist.nonEmpty ?? albums[i].artist
        albums[i].year = Int(year.trimmingCharacters(in: .whitespaces))
        albums[i].genre = genre.nonEmpty
        albums[i].userEdited = true
        albums[i].missingMetadata = false
        for edit in trackEdits where oldTracks[edit.id] != nil {
            guard var t = tracks[edit.id] else { continue }
            t.title = edit.title.nonEmpty ?? t.title
            t.trackNumber = Int(edit.trackNumber.trimmingCharacters(in: .whitespaces))
            t.discNumber = Int(edit.discNumber.trimmingCharacters(in: .whitespaces))
            t.albumTitle = albums[i].title
            if t.artist == "Unknown Artist" && albums[i].artist != "Various Artists" { t.artist = albums[i].artist }
            t.missingMetadata = false
            tracks[t.id] = t
        }
        if let albumArtist {
            for trackID in oldAlbum.trackIDs {
                tracks[trackID]?.albumArtist = albumArtist.nonEmpty
            }
            regroupAlbum(id)
        }
        finalizeAlbum(id)
        rebuildIndex()
        scheduleSave()
        guard writesEditsToFiles, let album = album(id) else { return }
        // Album-wide details only when changed (tracks may differ in year or genre);
        // each track's title and numbers as shown in the editor.
        let edited = Set(trackEdits.map(\.id))
        var changes: [(url: URL, fields: [String: String])] = []
        for track in tracks(of: album) where !track.isDemo && oldTracks[track.id] != nil {
            let old = oldTracks[track.id]
            var fields: [String: String] = [:]
            if album.title != oldAlbum.title { Self.put("ALBUM", album.title, was: oldAlbum.title, into: &fields) }
            if albumArtist != nil { Self.put("ALBUMARTIST", track.albumArtist, was: old?.albumArtist, into: &fields) }
            if album.year != oldAlbum.year { Self.put("DATE", album.year.map(String.init), was: oldAlbum.year.map(String.init), into: &fields) }
            if album.genre != oldAlbum.genre { Self.put("GENRE", album.genre, was: oldAlbum.genre, into: &fields) }
            if track.artist != old?.artist { Self.put("ARTIST", track.artist, was: old?.artist, into: &fields) }
            if edited.contains(track.id) {
                Self.put("TITLE", track.title, was: old?.title, into: &fields)
                Self.put("TRACKNUMBER", track.trackNumber.map(String.init), was: old?.trackNumber.map(String.init), into: &fields)
                Self.put("DISCNUMBER", track.discNumber.map(String.init), was: old?.discNumber.map(String.init), into: &fields)
            }
            changes.append((track.fileURL, fields))
        }
        saveTagsToFiles(changes)
    }

    /// Re-key explicitly edited album artists and join entries with the same title/artist.
    /// Retains the edited entry’s identity and artwork, and preserves the other entry’s extras.
    private func regroupAlbum(_ id: UUID) {
        guard let i = albums.firstIndex(where: { $0.id == id }),
              let first = albums[i].trackIDs.first.flatMap({ tracks[$0] }) else { return }
        let artist = first.albumArtist?.nonEmpty
        guard albums[i].trackIDs.allSatisfy({ tracks[$0]?.albumArtist?.nonEmpty?.normalizedKey == artist?.normalizedKey }) else { return }
        let who = artist?.normalizedKey ?? "dir:" + first.fileURL.deletingLastPathComponent().path
        let key = "album:" + albums[i].title.normalizedKey + "|" + who
        var merged = albums[i]
        merged.groupKey = key
        let matches = albums.filter { candidate in
            candidate.id != id && candidate.groupKey == key && candidate.isDemo == merged.isDemo
                && candidate.title.normalizedKey == merged.title.normalizedKey
                && candidate.trackIDs.allSatisfy { tracks[$0]?.albumArtist?.nonEmpty?.normalizedKey == artist?.normalizedKey }
        }
        for other in matches {
            merged.trackIDs.append(contentsOf: other.trackIDs.filter { !merged.trackIDs.contains($0) })
            if merged.artworkFile == nil {
                merged.artworkFile = other.artworkFile
                merged.artworkPixelWidth = other.artworkPixelWidth
                merged.artworkPixelHeight = other.artworkPixelHeight
                merged.artworkVersion = other.artworkVersion
                merged.tintHex = other.tintHex
            }
            merged.appearance = merged.appearance ?? other.appearance
            let extras = merged.extraImages ?? []
            merged.extraImages = extras + (other.extraImages ?? []).filter { !extras.contains($0) }
            merged.dateAdded = min(merged.dateAdded, other.dateAdded)
            merged.lastPlayed = [merged.lastPlayed, other.lastPlayed].compactMap { $0 }.max()
        }
        albums[i] = merged
        let removed = Set(matches.map(\.id))
        albums.removeAll { removed.contains($0.id) }
    }

    /// Edit Track Info: changes one track in the library, and in the audio file's tags
    /// when "Save edits to audio files" is on.
    /// Empty title or artist keeps the current value; numbers that don't parse are cleared.
    func updateTrack(_ id: UUID, title: String, artist: String, trackNumber: String, discNumber: String,
                     year: String, genre: String, albumArtist: String? = nil) {
        guard var t = tracks[id] else { return }
        beginUndoable("Edited track info")
        let old = t
        func number(_ s: String) -> Int? {
            Int(s.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
        }
        t.title = title.nonEmpty ?? t.title
        t.artist = artist.nonEmpty ?? t.artist
        if let albumArtist { t.albumArtist = albumArtist.nonEmpty }
        t.trackNumber = number(trackNumber)
        t.discNumber = number(discNumber)
        t.year = number(year)
        t.genre = genre.nonEmpty
        t.missingMetadata = false
        tracks[id] = t
        if let albumID = trackToAlbum[id] {
            if albumArtist != nil { regroupAlbum(albumID) }
            // Re-sort by the new numbers and settle the album artist (it becomes
            // "Various Artists" if the tracks now disagree, unless the album was edited).
            finalizeAlbum(albumID)
        }
        rebuildIndex()
        scheduleSave()
        guard writesEditsToFiles, !t.isDemo else { return }
        var fields: [String: String] = [:]
        Self.put("TITLE", t.title, was: old.title, into: &fields)
        Self.put("ARTIST", t.artist, was: old.artist, into: &fields)
        if albumArtist != nil { Self.put("ALBUMARTIST", t.albumArtist, was: old.albumArtist, into: &fields) }
        Self.put("TRACKNUMBER", t.trackNumber.map(String.init), was: old.trackNumber.map(String.init), into: &fields)
        Self.put("DISCNUMBER", t.discNumber.map(String.init), was: old.discNumber.map(String.init), into: &fields)
        Self.put("DATE", t.year.map(String.init), was: old.year.map(String.init), into: &fields)
        Self.put("GENRE", t.genre, was: old.genre, into: &fields)
        saveTagsToFiles([(t.fileURL, fields)])
    }

    func chooseReplacementArtwork(for id: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Choose Artwork"
        panel.message = "Choose this album’s cover. It will also be embedded in the album’s audio files."
        panel.prompt = "Use Image"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { self?.replaceArtwork(id, with: url) }
        }
    }

    /// Choose Artwork from File › Back Cover / Disc Art: saves the image for the album,
    /// replacing any it had for that kind and disc.
    func chooseExtraArtwork(for id: UUID, kind: AlbumImageKind, disc: Int?) {
        guard let album = album(id) else { return }
        let what = kind == .back ? "back cover" : (discNumbers(of: album).count > 1 ? "art for disc \(disc ?? 1)" : "disc art")
        let panel = NSOpenPanel()
        panel.title = "Choose \(kind == .back ? "Back Cover" : "Disc Art")"
        panel.message = "Choose an image to use as the \(what) of “\(album.title)”. It’s shown when you flip the cover in Cover Flow."
        panel.prompt = "Use Image"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                Task {
                    let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
                    guard let data, data.count <= 40 * 1024 * 1024 else {
                        self.notice = "Couldn’t read that image file."
                        return
                    }
                    let saved = await self.replaceExtraImages(id, with: [(kind: kind, disc: kind == .disc ? (disc ?? 1) : nil, data: data)])
                    self.notice = saved > 0
                        ? "Saved the \(what). Flip the cover in Cover Flow (F) to see it."
                        : "Couldn’t use that file as artwork. Choose a JPEG, PNG, HEIC or other image."
                }
            }
        }
    }

    /// Choose Artwork from File › Booklet Pages: the chosen images, in name order,
    /// become the album's booklet (replacing any it had). It's shown inside the lid
    /// when a cover opens like a jewel case.
    func chooseBookletPages(for id: UUID) {
        guard let album = album(id) else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Booklet Pages"
        panel.message = "Choose the scanned pages of the booklet for “\(album.title)”, in any order; they’re sorted by name (page 1 first)."
        panel.prompt = "Use Pages"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            let urls = panel.urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            MainActor.assumeIsolated {
                guard let self else { return }
                Task {
                    let pages = await Task.detached(priority: .userInitiated) { () -> [Data] in
                        urls.prefix(40).compactMap { url in
                            guard let data = try? Data(contentsOf: url), data.count <= 40 * 1024 * 1024 else { return nil }
                            return data
                        }
                    }.value
                    guard !pages.isEmpty else { self.notice = "Couldn’t read those image files."; return }
                    let old = self.album(id)?.bookletPages.compactMap(\.disc) ?? []
                    let saved = await self.replaceExtraImages(id, with: pages.enumerated().map { (kind: AlbumImageKind.booklet, disc: Optional($0.offset + 1), data: $0.element) })
                    let extra = old.filter { $0 > pages.count }.map { (kind: AlbumImageKind.booklet, disc: Optional($0)) }
                    self.removeExtraImages(id, only: extra)
                    self.notice = saved > 0
                        ? "Saved a \(saved)-page booklet. Open the cover like a jewel case (View › Turning Covers Over) to see it."
                        : "Couldn’t use those files as booklet pages."
                }
            }
        }
    }

    func replaceArtwork(_ id: UUID, with url: URL) {
        replaceArtwork(id, load: { try Data(contentsOf: url) })
    }

    func replaceArtwork(_ id: UUID, with data: Data) {
        replaceArtwork(id, load: { data })
    }

    private func replaceArtwork(_ id: UUID, load: @escaping @Sendable () throws -> Data) {
        guard let album = album(id), artworkReplacements.insert(id).inserted else { return }
        let files = tracks(of: album).map(\.fileURL)
        artworkWriteReport = nil
        notice = "Updating artwork and embedding it in \(files.count) audio files…"
        Task {
            defer { artworkReplacements.remove(id) }
            let store = artwork
            let result: Result<(SavedArtwork, EmbeddedArtwork), Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let data = try load()
                    let embedded = try EmbeddedArtwork.prepare(data)
                    return .success((try store.save(data: data, albumID: id), embedded))
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let (saved, embedded)):
                guard let i = albumIndex[id] else { return }
                albums[i].artworkFile = saved.file
                albums[i].artworkPixelWidth = saved.pixelWidth
                albums[i].artworkPixelHeight = saved.pixelHeight
                albums[i].tintHex = saved.tintHex
                albums[i].artworkVersion += 1
                scheduleSave()
                let report = await ArtworkTagWriter.shared.embed(embedded, in: files)
                notice = report.summary
                if !report.failures.isEmpty { artworkWriteReport = report }
                if saved.pixelWidth < 600 {
                    notice = report.summary + " The \(saved.pixelWidth)×\(saved.pixelHeight) cover will appear smaller in Album View to stay sharp."
                }
            case .failure(let error):
                notice = "Couldn’t use that image: \(error.localizedDescription)"
            }
        }
    }

    /// Saves downloaded back/disc art, replacing the album's existing image of the same
    /// kind and disc. Returns how many images were saved.
    @discardableResult
    func replaceExtraImages(_ id: UUID, with items: [(kind: AlbumImageKind, disc: Int?, data: Data)]) async -> Int {
        guard album(id) != nil, !items.isEmpty else { return 0 }
        let store = artwork
        let payload = items.map { ($0.kind, $0.disc, $0.data) }
        let saved = await Task.detached(priority: .userInitiated) { () -> [AlbumImage] in
            payload.compactMap { try? store.saveExtra(data: $0.2, albumID: id, kind: $0.0, disc: $0.1) }
        }.value
        guard let i = albumIndex[id] else { store.removeExtras(saved); return 0 }
        let replaced = Set(saved.map { "\($0.kind.rawValue)\($0.disc ?? 0)" })
        let old = (albums[i].extraImages ?? []).filter { replaced.contains("\($0.kind.rawValue)\($0.disc ?? 0)") }
        albums[i].extraImages = (albums[i].extraImages ?? []).filter { !replaced.contains("\($0.kind.rawValue)\($0.disc ?? 0)") } + saved
        store.removeExtras(old)
        scheduleSave()
        return saved.count
    }

    /// Removes the album's back cover and disc art from the library (audio files untouched).
    func removeExtraImages(_ id: UUID) {
        guard let i = albumIndex[id], let images = albums[i].extraImages else { return }
        artwork.removeExtras(images)
        albums[i].extraImages = nil
        scheduleSave()
    }

    /// Removes particular back/disc images (a nil disc matches disc 1).
    func removeExtraImages(_ id: UUID, only items: [(kind: AlbumImageKind, disc: Int?)]) {
        guard let i = albumIndex[id], let images = albums[i].extraImages, !items.isEmpty else { return }
        let keys = Set(items.map { "\($0.kind.rawValue)\($0.kind == .back ? 0 : ($0.disc ?? 1))" })
        let gone = images.filter { keys.contains("\($0.kind.rawValue)\($0.kind == .back ? 0 : ($0.disc ?? 1))") }
        guard !gone.isEmpty else { return }
        artwork.removeExtras(gone)
        let rest = images.filter { image in !gone.contains { $0.file == image.file } }
        albums[i].extraImages = rest.isEmpty ? nil : rest
        scheduleSave()
    }

    func removeArtwork(_ id: UUID) {
        guard let i = albumIndex[id] else { return }
        artwork.remove(file: albums[i].artworkFile)
        albums[i].artworkFile = nil
        albums[i].tintHex = nil
        albums[i].artworkVersion += 1
        scheduleSave()
    }

    /// Removes collection entries without deleting the user's original audio files.
    func removeTracks(_ ids: Set<UUID>, undoable: Bool = false) {
        let removed = ids.intersection(tracks.keys)
        guard !removed.isEmpty else { return }
        if undoable {
            let only = removed.count == 1 ? removed.first.flatMap { tracks[$0] } : nil
            beginUndoable(only.map { "Removed “\($0.title)”" } ?? "Removed \(removed.count) tracks")
        } else {
            finalizeUndo()
        }
        let affectedAlbums = Set(removed.compactMap { trackToAlbum[$0] })
        for id in removed {
            if let track = tracks[id], track.isDemo {
                if undoable { undoState?.removedDemoTracks.append(track) }
                else { try? FileManager.default.removeItem(at: track.fileURL) }
            }
            tracks[id] = nil
        }
        for index in albums.indices where affectedAlbums.contains(albums[index].id) {
            albums[index].trackIDs.removeAll { removed.contains($0) }
            if albums[index].trackIDs.isEmpty {
                if undoable {
                    undoState?.removedAlbums.append(albums[index])
                } else {
                    artwork.remove(file: albums[index].artworkFile)
                    artwork.removeExtras(albums[index].extraImages ?? [])
                }
            }
        }
        albums.removeAll { affectedAlbums.contains($0.id) && $0.trackIDs.isEmpty }
        for id in affectedAlbums { finalizeAlbum(id) }
        rebuildIndex()
        saveInBackground()
        onTracksRemoved?(removed)
    }

    /// Removes albums from the collection. Audio files on disk are not touched (except generated demo audio).
    /// With `undoable`, artwork and demo audio are kept until the removal is finalized,
    /// so `undoLastAction()` can restore the albums exactly as they were.
    func removeAlbums(_ ids: Set<UUID>, deleteDemoAudio: Bool = true, undoable: Bool = false) {
        let removing = albums.filter { ids.contains($0.id) }
        if undoable, !removing.isEmpty {
            beginUndoable(removing.count == 1 ? "Removed “\(removing[0].title)”" : "Removed \(removing.count) albums")
            undoState?.removedAlbums = removing
        } else {
            finalizeUndo()
        }
        var removedTracks = Set<UUID>()
        for album in removing {
            if !undoable {
                artwork.remove(file: album.artworkFile)
                artwork.removeExtras(album.extraImages ?? [])
            }
            for t in album.trackIDs {
                if let track = tracks[t], track.isDemo, deleteDemoAudio {
                    if undoable { undoState?.removedDemoTracks.append(track) }
                    else { try? FileManager.default.removeItem(at: track.fileURL) }
                }
                tracks[t] = nil
                removedTracks.insert(t)
            }
        }
        albums.removeAll { ids.contains($0.id) }
        rebuildIndex()
        saveInBackground()
        if !removedTracks.isEmpty { onTracksRemoved?(removedTracks) }
    }

    private func beginUndoable(_ label: String) {
        finalizeUndo()
        undoState = UndoState(albums: albums, tracks: tracks)
        undoableAction = label
    }

    /// Puts the collection back as it was before the last undoable change (a removal or an edit).
    /// The queue is not restored, and tags already written into audio files stay as written.
    func undoLastAction() {
        guard let state = undoState else { return }
        undoState = nil
        undoableAction = nil
        // Artwork that changed since stays as it is now: a replaced cover's old file is already gone.
        var restored = state.albums
        for index in restored.indices {
            guard let current = album(restored[index].id) else { continue }
            restored[index].artworkFile = current.artworkFile
            restored[index].artworkPixelWidth = current.artworkPixelWidth
            restored[index].artworkPixelHeight = current.artworkPixelHeight
            restored[index].artworkVersion = current.artworkVersion
            restored[index].tintHex = current.tintHex
            restored[index].extraImages = current.extraImages
            restored[index].appearance = current.appearance
        }
        tracks = state.tracks
        albums = restored
        rebuildIndex()
        saveInBackground()
        Announcer.announce("Undone")
    }

    /// Makes the last change permanent: deletes the artwork and generated demo audio of anything it removed.
    func finalizeUndo() {
        guard let state = undoState else { return }
        undoState = nil
        undoableAction = nil
        for album in state.removedAlbums {
            artwork.remove(file: album.artworkFile)
            artwork.removeExtras(album.extraImages ?? [])
        }
        for track in state.removedDemoTracks { try? FileManager.default.removeItem(at: track.fileURL) }
    }

    func removeAll() {
        removeAlbums(Set(albums.map(\.id)))
    }

    func markPlayed(trackID: UUID) {
        guard let a = trackToAlbum[trackID], let i = albumIndex[a] else { return }
        albums[i].lastPlayed = Date()
        scheduleSave()
    }

    func fileExists(_ track: Track) -> Bool {
        FileManager.default.fileExists(atPath: track.fileURL.path)
    }

    // MARK: Demo collection

    func addDemoCollection() {
        guard !isGeneratingDemo else { return }
        finalizeUndo()
        isGeneratingDemo = true
        Task {
            let store = artwork
            let output = await Task.detached(priority: .userInitiated) { () -> [DemoLibrary.GeneratedAlbum]? in
                try? DemoLibrary.generate(into: AppPaths.demo, artwork: store)
            }.value
            isGeneratingDemo = false
            guard let output else {
                notice = "The demo collection couldn’t be created."
                return
            }
            // Replace any previous demo content.
            removeAlbums(Set(albums.filter(\.isDemo).map(\.id)), deleteDemoAudio: false)
            for generated in output {
                var album = generated.album
                for t in generated.tracks { tracks[t.id] = t }
                album.trackIDs = generated.tracks.map(\.id)
                albums.append(album)
            }
            rebuildIndex()
            await finishBackgroundSave()
        }
    }

    func removeDemoCollection() {
        removeAlbums(Set(albums.filter(\.isDemo).map(\.id)))
    }
}
