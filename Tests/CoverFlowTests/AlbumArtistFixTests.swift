import XCTest
@testable import CoverFlow

final class AlbumArtistFixTests: XCTestCase {
    private struct Snapshot: Codable {
        var version = 1
        var albums: [Album]
        var tracks: [Track]
    }

    private func track(_ title: String, artist: String, albumArtist: String? = nil, number: Int?, disc: Int? = nil,
                       folder: String = "/Music/Album") -> Track {
        Track(id: UUID(), fileURL: URL(fileURLWithPath: folder + "/" + title + ".mp3"), title: title, artist: artist,
              albumTitle: "Album", albumArtist: albumArtist, trackNumber: number, discNumber: disc, duration: 100,
              dateAdded: Date(), isDemo: false, missingMetadata: false, fingerprint: title)
    }

    private func album(_ title: String, artist: String, tracks: [Track], userEdited: Bool = false,
                       added: Date = Date()) -> Album {
        Album(id: UUID(), groupKey: UUID().uuidString, title: title, artist: artist, trackIDs: tracks.map(\.id),
              artworkFile: nil, artworkVersion: 0, dateAdded: added, isDemo: false, missingMetadata: false,
              userEdited: userEdited)
    }

    private func index(_ tracks: [Track]) -> [UUID: Track] {
        Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
    }

    // MARK: Names

    func testPrimaryArtistDropsGuestsButKeepsBandNames() {
        XCTAssertEqual(AlbumArtistFixer.primaryArtist("Drake feat. Rihanna"), "Drake")
        XCTAssertEqual(AlbumArtistFixer.primaryArtist("Drake ft. Rihanna"), "Drake")
        XCTAssertEqual(AlbumArtistFixer.primaryArtist("Santana (featuring Rob Thomas)"), "Santana")
        XCTAssertEqual(AlbumArtistFixer.primaryArtist("Jay-Z [with Kanye West]"), "Jay-Z")
        XCTAssertEqual(AlbumArtistFixer.primaryArtist("Simon & Garfunkel"), "Simon & Garfunkel")
        XCTAssertEqual(AlbumArtistFixer.primaryArtist("Earth, Wind & Fire"), "Earth, Wind & Fire")
        XCTAssertEqual(AlbumArtistFixer.primaryArtist("Featherweight"), "Featherweight")
    }

    func testDiscSuffix() {
        XCTAssertEqual(AlbumArtistFixer.discSuffix("Mellon Collie (Disc 2)").base, "Mellon Collie")
        XCTAssertEqual(AlbumArtistFixer.discSuffix("Mellon Collie (Disc 2)").disc, 2)
        XCTAssertEqual(AlbumArtistFixer.discSuffix("Live [CD1]").disc, 1)
        XCTAssertEqual(AlbumArtistFixer.discSuffix("Live - Disc 3").base, "Live")
        XCTAssertNil(AlbumArtistFixer.discSuffix("1999").disc)
        XCTAssertEqual(AlbumArtistFixer.discSuffix("Disc 1").base, "Disc 1")
    }

    // MARK: Fixes

    func testGuestArtistsNoLongerMakeAnAlbumACompilation() throws {
        let tracks = [track("One", artist: "Drake", number: 1), track("Two", artist: "Drake feat. Rihanna", number: 2)]
        let record = album("Views", artist: "Various Artists", tracks: tracks)
        let fixes = AlbumArtistFixer.fixes(for: [record], allAlbums: [record], tracks: index(tracks))
        let fix = try XCTUnwrap(fixes.first)
        XCTAssertEqual(fix.proposedArtist, "Drake")
        XCTAssertEqual(fix.reason, "Guest artists made it look like a compilation")
        XCTAssertEqual(Set(fix.trackIDs), Set(tracks.map(\.id)))
    }

    func testRealCompilationGetsVariousArtists() throws {
        let tracks = [track("One", artist: "Blur", number: 1), track("Two", artist: "Pulp", number: 2)]
        let record = album("Britpop", artist: "Various Artists", tracks: tracks)
        let fix = try XCTUnwrap(AlbumArtistFixer.fixes(for: [record], allAlbums: [record], tracks: index(tracks)).first)
        XCTAssertEqual(fix.proposedArtist, "Various Artists")
    }

    func testMissingTagsAreFilledFromTheOthers() throws {
        let tracks = [track("One", artist: "Blur", albumArtist: "Blur", number: 1),
                      track("Two", artist: "Blur", albumArtist: "Blur", number: 2),
                      track("Three", artist: "Blur feat. Phil Daniels", number: 3)]
        let record = album("Parklife", artist: "Blur", tracks: tracks)
        let fix = try XCTUnwrap(AlbumArtistFixer.fixes(for: [record], allAlbums: [record], tracks: index(tracks)).first)
        XCTAssertEqual(fix.proposedArtist, "Blur")
        XCTAssertEqual(fix.trackIDs, [tracks[2].id])
    }

    func testConsistentAlbumNeedsNothing() {
        let tracks = [track("One", artist: "Blur", albumArtist: "Blur", number: 1)]
        let record = album("Parklife", artist: "Blur", tracks: tracks)
        XCTAssertTrue(AlbumArtistFixer.fixes(for: [record], allAlbums: [record], tracks: index(tracks)).isEmpty)
    }

    func testSpellingFollowsTheRestOfTheCollection() throws {
        let a = [track("One", artist: "The Beatles", albumArtist: "The Beatles", number: 1),
                 track("Two", artist: "The Beatles", albumArtist: "The Beatles", number: 2)]
        let b = [track("Three", artist: "the beatles", albumArtist: "the beatles", number: 1, folder: "/Music/Help")]
        let first = album("Abbey Road", artist: "The Beatles", tracks: a)
        let second = album("Help!", artist: "the beatles", tracks: b)
        let fixes = AlbumArtistFixer.fixes(for: [first, second], allAlbums: [first, second], tracks: index(a + b))
        XCTAssertEqual(fixes.map(\.albumID), [second.id])
        XCTAssertEqual(fixes.first?.proposedArtist, "The Beatles")
    }

    func testEditedAlbumNameWins() throws {
        let tracks = [track("One", artist: "Prince", albumArtist: "Prince & The Revolution", number: 1)]
        let record = album("Purple Rain", artist: "Prince", tracks: tracks, userEdited: true)
        let fix = try XCTUnwrap(AlbumArtistFixer.fixes(for: [record], allAlbums: [record], tracks: index(tracks)).first)
        XCTAssertEqual(fix.proposedArtist, "Prince")
    }

    // MARK: Merge suggestions

    func testDiscsImportedAsSeparateAlbumsAreSuggested() throws {
        let one = [track("A", artist: "Smashing Pumpkins", number: 1, folder: "/M/CD1")]
        let two = [track("B", artist: "Smashing Pumpkins", number: 1, folder: "/M/CD2")]
        let disc2 = album("Mellon Collie (Disc 2)", artist: "Smashing Pumpkins", tracks: two, added: Date(timeIntervalSince1970: 1))
        let disc1 = album("Mellon Collie (Disc 1)", artist: "Smashing Pumpkins", tracks: one, added: Date(timeIntervalSince1970: 2))
        let other = album("Siamese Dream", artist: "Smashing Pumpkins", tracks: [])
        let merges = AlbumArtistFixer.mergeSuggestions(for: [disc2, other, disc1], tracks: index(one + two))
        let merge = try XCTUnwrap(merges.first)
        XCTAssertEqual(merges.count, 1)
        XCTAssertEqual(merge.albumIDs, [disc1.id, disc2.id])
        XCTAssertEqual(merge.title, "Mellon Collie")
        XCTAssertTrue(merge.separateDiscs)
        XCTAssertTrue(merge.confident)
    }

    func testSameTitleByDifferentArtistsInDifferentFoldersIsLeftAlone() {
        let a = [track("A", artist: "Queen", number: 1, folder: "/M/Queen")]
        let b = [track("B", artist: "ABBA", number: 1, folder: "/M/ABBA")]
        let merges = AlbumArtistFixer.mergeSuggestions(
            for: [album("Greatest Hits", artist: "Queen", tracks: a), album("Greatest Hits", artist: "ABBA", tracks: b)],
            tracks: index(a + b))
        XCTAssertTrue(merges.isEmpty)
    }

    func testTracksSplitByAMissingTagInOneFolderAreSuggested() throws {
        let tagged = [track("A", artist: "Blur", albumArtist: "Blur", number: 1)]
        let untagged = [track("B", artist: "Blur feat. Phil Daniels", number: 2)]
        let merges = AlbumArtistFixer.mergeSuggestions(
            for: [album("Parklife", artist: "Blur", tracks: tagged),
                  album("Parklife", artist: "Blur feat. Phil Daniels", tracks: untagged)],
            tracks: index(tagged + untagged))
        let merge = try XCTUnwrap(merges.first)
        XCTAssertFalse(merge.separateDiscs)
        XCTAssertTrue(merge.confident)
    }

    // MARK: Applying

    @MainActor
    private func store(albums: [Album], tracks: [Track]) throws -> (LibraryStore, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AlbumArtistFixTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Library.json")
        try JSONEncoder().encode(Snapshot(albums: albums, tracks: tracks)).write(to: url)
        let store = LibraryStore(artwork: ArtworkStore(directory: folder), libraryURL: url)
        store.load()
        return (store, folder)
    }

    @MainActor
    func testApplyingAFixSetsTheAlbumAndTrackArtist() throws {
        let tracks = [track("One", artist: "Drake", number: 1), track("Two", artist: "Drake feat. Rihanna", number: 2)]
        let record = album("Views", artist: "Various Artists", tracks: tracks)
        let (library, folder) = try store(albums: [record], tracks: tracks)
        defer { try? FileManager.default.removeItem(at: folder) }

        library.applyAlbumArtistFixes(library.albumArtistReview(nil).fixes, writeToFiles: false)

        XCTAssertEqual(library.album(record.id)?.artist, "Drake")
        XCTAssertEqual(tracks.map { library.track($0.id)?.albumArtist }, ["Drake", "Drake"])
        XCTAssertTrue(library.albumArtistReview(nil).fixes.isEmpty)
    }

    @MainActor
    func testMergingMakesEachAlbumADiscAndPersists() throws {
        let one = [track("A1", artist: "Band", number: 1, folder: "/M/CD1"), track("A2", artist: "Band", number: 2, folder: "/M/CD1")]
        let two = [track("B1", artist: "Band", number: 1, folder: "/M/CD2")]
        let first = album("Live (Disc 1)", artist: "Band", tracks: one)
        let second = album("Live (Disc 2)", artist: "Band", tracks: two)
        let (library, folder) = try store(albums: [first, second], tracks: one + two)
        defer { try? FileManager.default.removeItem(at: folder) }

        let merged = library.mergeAlbums([first.id, second.id], into: first.id, title: "Live", artist: "Band",
                                         separateDiscs: true, writeToFiles: false)

        XCTAssertEqual(merged, first.id)
        XCTAssertEqual(library.albums.count, 1)
        let album = try XCTUnwrap(library.album(first.id))
        XCTAssertEqual(album.title, "Live")
        XCTAssertEqual(album.trackIDs, (one + two).map(\.id))
        XCTAssertEqual((one + two).map { library.track($0.id)?.discNumber }, [1, 1, 2])
        XCTAssertEqual(library.track(two[0].id)?.albumTitle, "Live")
        XCTAssertEqual(library.albumID(forTrack: two[0].id), first.id)
        XCTAssertEqual(album.mergedGroupKeys, [second.groupKey])

        let reloaded = LibraryStore(artwork: library.artwork, libraryURL: folder.appendingPathComponent("Library.json"))
        reloaded.load()
        XCTAssertEqual(reloaded.albums.count, 1)
        XCTAssertEqual(reloaded.album(first.id)?.trackIDs.count, 3)
    }

    @MainActor
    func testMergeNeedsTwoAlbumsIncludingTheTarget() throws {
        let one = [track("A1", artist: "Band", number: 1)]
        let first = album("Live", artist: "Band", tracks: one)
        let (library, folder) = try store(albums: [first], tracks: one)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(library.mergeAlbums([first.id], into: first.id, title: "Live", artist: "Band",
                                         separateDiscs: false, writeToFiles: false))
        XCTAssertNil(library.mergeAlbums([first.id, UUID()], into: first.id, title: "Live", artist: "Band",
                                         separateDiscs: false, writeToFiles: false))
    }
}
