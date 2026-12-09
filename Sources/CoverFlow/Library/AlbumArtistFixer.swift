import Foundation

/// Works out what each album's album artist should be, and which albums look like one
/// album split in two, for Fix Album Artists. Pure functions over albums and tracks, so
/// the rules are easy to test; LibraryStore applies the results.
enum AlbumArtistFixer {
    static let variousArtists = "Various Artists"
    private static let placeholders: Set<String> = ["unknown artist", ""]

    /// One album whose album artist is missing, inconsistent or spelled differently.
    struct Fix: Identifiable, Hashable {
        var id: UUID { albumID }
        let albumID: UUID
        let albumTitle: String
        /// The artist the album shows now.
        let currentArtist: String
        /// What its tracks' album artist tags will be set to (the person can edit it).
        var proposedArtist: String
        let reason: String
        /// Tracks whose album artist tag differs from the proposal.
        let trackIDs: [UUID]
    }

    /// Albums that look like parts of one album (discs imported separately, or tracks
    /// split off because only some had an album artist tag).
    struct MergeSuggestion: Identifiable, Hashable {
        var id: String { albumIDs.map(\.uuidString).joined(separator: "+") }
        /// In the order they will become discs or be appended.
        let albumIDs: [UUID]
        let title: String
        let artist: String
        /// Each album becomes its own disc (the parts are numbered discs, or their
        /// track numbers would collide).
        let separateDiscs: Bool
        /// The parts share a folder or are numbered discs, so merging is almost surely
        /// right; otherwise (same title and artist only) it is offered unticked.
        let confident: Bool
    }

    // MARK: Names

    /// "Artist feat. Guest" and "Artist (with Guest)" → "Artist". Names joined with "&"
    /// or "," are left alone, since many bands are named that way.
    static func primaryArtist(_ name: String) -> String {
        let pattern = #"\s*[(\[]\s*(feat\.?|ft\.?|featuring|with)\s.*$|\s+(feat\.?|ft\.?|featuring)\s.*$"#
        guard let range = name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else {
            return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let primary = name[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return primary.isEmpty ? name.trimmingCharacters(in: .whitespacesAndNewlines) : primary
    }

    /// "Album (Disc 2)", "Album [CD 2]", "Album - Disc 2" → ("Album", 2).
    static func discSuffix(_ title: String) -> (base: String, disc: Int?) {
        let pattern = #"\s*(-|–|:)?\s*[(\[]?\s*\b(disc|disk|cd)\s*(\d{1,2})\s*[)\]]?\s*$"#
        guard let range = title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else {
            return (title.trimmingCharacters(in: .whitespacesAndNewlines), nil)
        }
        let base = title[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return (title.trimmingCharacters(in: .whitespacesAndNewlines), nil) }
        let digits = title[range].filter(\.isNumber)
        return (base, Int(digits))
    }

    private static func isPlaceholder(_ name: String?) -> Bool {
        placeholders.contains((name ?? "").normalizedKey)
    }

    private static func isVarious(_ name: String) -> Bool {
        let key = name.normalizedKey
        return key == "various artists" || key == "various" || key == "va"
    }

    /// The most common of the names (weighted), preferring a capitalised spelling on ties.
    private static func mostCommon(_ counts: [String: Int]) -> String? {
        counts.max { a, b in
            if a.value != b.value { return a.value < b.value }
            let aLower = a.key == a.key.lowercased(), bLower = b.key == b.key.lowercased()
            if aLower != bLower { return aLower }
            return a.key > b.key
        }?.key
    }

    /// For each spelling-insensitive artist name, the spelling used on the most tracks.
    static func canonicalSpellings(albums: [Album], tracks: [UUID: Track]) -> [String: String] {
        var counts: [String: [String: Int]] = [:]
        for album in albums where !album.isDemo {
            for track in album.trackIDs.compactMap({ tracks[$0] }) {
                for name in [track.albumArtist, track.artist, primaryArtist(track.artist)] {
                    guard let name = name?.nonEmpty, !isPlaceholder(name) else { continue }
                    counts[name.normalizedKey, default: [:]][name, default: 0] += 1
                }
            }
        }
        return counts.compactMapValues(mostCommon)
    }

    // MARK: Fixes

    /// The album artist an album should have, and why it differs from what it has now.
    static func proposal(for album: Album, tracks list: [Track], spellings: [String: String]) -> (artist: String, reason: String)? {
        guard !list.isEmpty else { return nil }
        func spelled(_ name: String) -> String { spellings[name.normalizedKey] ?? name }
        let tagged = list.compactMap { $0.albumArtist?.nonEmpty }.filter { !isPlaceholder($0) }
        let artist: String
        var reason: String
        if album.userEdited, let edited = album.artist.nonEmpty, !isPlaceholder(edited) {
            // The person chose this name in Edit Album Info; the tags should follow it.
            artist = edited
            reason = tagged.isEmpty ? "No album artist tags" : "Tags differ from the name you gave the album"
        } else if !tagged.isEmpty {
            var counts: [String: Int] = [:]
            for name in tagged { counts[spelled(name), default: 0] += 1 }
            let keys = Set(tagged.map(\.normalizedKey))
            artist = mostCommon(counts) ?? tagged[0]
            if keys.count > 1 { reason = "Tracks disagree on the album artist" }
            else if tagged.count < list.count { reason = "Some tracks have no album artist tag" }
            else { reason = "Spelled differently elsewhere in your collection" }
        } else {
            let primaries = list.map { primaryArtist($0.artist) }.filter { !isPlaceholder($0) }
            let keys = Set(primaries.map(\.normalizedKey))
            if keys.count == 1, let first = primaries.first {
                artist = spelled(first)
                let guests = Set(list.map { $0.artist.normalizedKey }).count > 1
                reason = guests ? "Guest artists made it look like a compilation" : "No album artist tags"
            } else if keys.isEmpty {
                return nil
            } else {
                artist = variousArtists
                reason = "No album artist tags on a compilation"
            }
            if isVarious(album.artist) && artist != variousArtists {
                reason = "Guest artists made it look like a compilation"
            }
        }
        return (artist, reason)
    }

    /// Albums whose album artist needs fixing, among `albums`.
    static func fixes(for albums: [Album], allAlbums: [Album], tracks: [UUID: Track]) -> [Fix] {
        let spellings = canonicalSpellings(albums: allAlbums, tracks: tracks)
        var result: [Fix] = []
        for album in albums where !album.isDemo {
            let list = album.trackIDs.compactMap { tracks[$0] }
            guard let proposed = proposal(for: album, tracks: list, spellings: spellings) else { continue }
            let artist = proposed.artist, reason = proposed.reason
            let changing = list.filter { $0.albumArtist != artist }.map(\.id)
            guard !changing.isEmpty || album.artist != artist else { continue }
            result.append(Fix(albumID: album.id, albumTitle: album.title, currentArtist: album.artist,
                              proposedArtist: artist, reason: reason, trackIDs: changing))
        }
        return result.sorted {
            $0.albumTitle.localizedStandardCompare($1.albumTitle) == .orderedAscending
        }
    }

    // MARK: Merging

    /// Whether the albums' tracks, appended as they are, would have clashing disc and
    /// track numbers, so each album should become its own disc.
    static func needsSeparateDiscs(_ parts: [[Track]]) -> Bool {
        guard parts.count > 1 else { return false }
        var seen = Set<String>()
        for part in parts {
            var own = Set<String>()
            for track in part {
                guard let number = track.trackNumber else { continue }
                own.insert("\(track.discNumber ?? 1)-\(number)")
            }
            if !seen.isDisjoint(with: own) { return true }
            seen.formUnion(own)
        }
        return false
    }

    /// Groups of albums that look like one album split apart: the same title (ignoring a
    /// "Disc 2" style suffix) and either the same main artist or a shared folder (tracks
    /// split off because only some had an album artist tag).
    static func mergeSuggestions(for albums: [Album], tracks: [UUID: Track]) -> [MergeSuggestion] {
        let candidates = albums.filter { !$0.isDemo && !$0.trackIDs.isEmpty }
        let byTitle = Dictionary(grouping: candidates) { discSuffix($0.title).base.normalizedKey }
        var result: [MergeSuggestion] = []
        for (_, group) in byTitle where group.count > 1 {
            let folders = group.map { album in
                Set(album.trackIDs.compactMap { tracks[$0]?.fileURL.deletingLastPathComponent().path })
            }
            let artistKeys = group.map { primaryArtist($0.artist).normalizedKey }
            // Union-find over the title group.
            var parent = Array(group.indices)
            func root(_ i: Int) -> Int { var i = i; while parent[i] != i { i = parent[i] }; return i }
            for i in group.indices {
                for j in group.indices where j > i {
                    let related = (artistKeys[i] == artistKeys[j] && !isVarious(group[i].artist))
                        || !folders[i].isDisjoint(with: folders[j])
                    if related { let rj = root(j), ri = root(i); parent[rj] = ri }
                }
            }
            let clusters = Dictionary(grouping: group.indices, by: root).values.filter { $0.count > 1 }
            for cluster in clusters {
                let shareFolder = cluster.contains { i in cluster.contains { j in j != i && !folders[i].isDisjoint(with: folders[j]) } }
                result.append(suggestion(merging: cluster.map { group[$0] }.sorted { $0.dateAdded < $1.dateAdded }, tracks: tracks, sharesFolder: shareFolder))
            }
        }
        return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// How albums chosen for merging are best put together: numbered discs first, the
    /// rest in the order given; the title without its disc suffix, and the artist
    /// most of them name (not "Various Artists").
    static func suggestion(merging albums: [Album], tracks: [UUID: Track], sharesFolder: Bool = false) -> MergeSuggestion {
        let members = albums.enumerated().sorted { a, b in
            let da = discSuffix(a.element.title).disc ?? 0, db = discSuffix(b.element.title).disc ?? 0
            if da != db { return da < db }
            return a.offset < b.offset
        }.map(\.element)
        guard let first = members.first else {
            return MergeSuggestion(albumIDs: [], title: "", artist: "", separateDiscs: false, confident: false)
        }
        let parts = members.map { $0.trackIDs.compactMap { tracks[$0] } }
        let named = members.map(\.artist).filter { !isVarious($0) && !isPlaceholder($0) }
        let artist = mostCommon(Dictionary(named.map { ($0, 1) }, uniquingKeysWith: +)) ?? first.artist
        let numbered = members.contains { discSuffix($0.title).disc != nil }
        return MergeSuggestion(albumIDs: members.map(\.id), title: discSuffix(first.title).base, artist: artist,
                               separateDiscs: numbered || needsSeparateDiscs(parts), confident: numbered || sharesFolder)
    }
}
