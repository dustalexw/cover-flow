import XCTest
@testable import CoverFlow

final class TrackEditTests: XCTestCase {
    private struct Snapshot: Codable {
        var version = 1
        var albums: [Album]
        var tracks: [Track]
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TrackEditTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func track(_ title: String, number: Int, folder: URL) throws -> Track {
        let url = folder.appendingPathComponent(title + ".mp3")
        try Data("original \(title)".utf8).write(to: url)
        return Track(id: UUID(), fileURL: url, title: title, artist: "Artist", albumTitle: "Album",
                     trackNumber: number, duration: 120, dateAdded: Date(), isDemo: false,
                     missingMetadata: true, fingerprint: title)
    }

    @MainActor
    private func library(_ folder: URL, tracks: [Track], userEdited: Bool = false) throws -> (LibraryStore, Album) {
        let album = Album(id: UUID(), groupKey: "g", title: "Album", artist: "Artist",
                          trackIDs: tracks.map(\.id), artworkFile: nil, artworkVersion: 0,
                          dateAdded: Date(), isDemo: false, missingMetadata: false, userEdited: userEdited)
        let url = folder.appendingPathComponent("Library.json")
        try JSONEncoder().encode(Snapshot(albums: [album], tracks: tracks)).write(to: url)
        let store = LibraryStore(artwork: ArtworkStore(directory: folder), libraryURL: url)
        store.load()
        return (store, album)
    }

    @MainActor
    func testEditingOneTrackUpdatesItReordersTheAlbumAndPersists() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try track("First", number: 1, folder: folder)
        let second = try track("Second", number: 2, folder: folder)
        let (library, album) = try library(folder, tracks: [first, second])

        library.updateTrack(first.id, title: "  Renamed  ", artist: "Artist", trackNumber: "3", discNumber: "",
                            year: "1997", genre: "Britpop")

        let edited = try XCTUnwrap(library.track(first.id))
        XCTAssertEqual(edited.title, "Renamed")
        XCTAssertEqual(edited.trackNumber, 3)
        XCTAssertNil(edited.discNumber)
        XCTAssertEqual(edited.year, 1997)
        XCTAssertEqual(edited.genre, "Britpop")
        XCTAssertFalse(edited.missingMetadata)
        XCTAssertEqual(edited.fingerprint, first.fingerprint)          // re-imports are still recognised
        XCTAssertEqual(edited.fileURL, first.fileURL)
        XCTAssertEqual(try Data(contentsOf: first.fileURL), Data("original First".utf8))   // file untouched
        XCTAssertEqual(library.album(album.id)?.trackIDs, [second.id, first.id])           // re-sorted by number

        library.saveNow()
        let reloaded = LibraryStore(artwork: library.artwork, libraryURL: folder.appendingPathComponent("Library.json"))
        reloaded.load()
        XCTAssertEqual(reloaded.track(first.id)?.title, "Renamed")
        XCTAssertEqual(reloaded.album(album.id)?.trackIDs, [second.id, first.id])
    }

    @MainActor
    func testTrackEditInvalidatesSearchAndQuitFlushWinsOverAnEarlierSave() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try track("First", number: 1, folder: folder)
        let second = try track("Second", number: 2, folder: folder)
        let (library, album) = try library(folder, tracks: [first, second])
        XCTAssertTrue(library.visibleAlbums(sort: .title, search: "Renamed").isEmpty)

        library.removeTracks([second.id])
        library.updateTrack(first.id, title: "Renamed", artist: "Artist", trackNumber: "1",
                            discNumber: "", year: "", genre: "")
        XCTAssertEqual(library.visibleAlbums(sort: .title, search: "Renamed").map(\.id), [album.id])
        library.saveNow()

        let url = folder.appendingPathComponent("Library.json")
        let saved = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
        XCTAssertEqual(saved.tracks.map(\.title), ["Renamed"])
        XCTAssertEqual(saved.albums.first?.trackIDs, [first.id])
    }

    @MainActor
    func testEmptyTitleKeepsTheOldOneAndBadNumbersAreCleared() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let only = try track("Only", number: 4, folder: folder)
        let (library, _) = try library(folder, tracks: [only])

        library.updateTrack(only.id, title: "   ", artist: "", trackNumber: "four", discNumber: "0", year: "", genre: " ")

        let edited = try XCTUnwrap(library.track(only.id))
        XCTAssertEqual(edited.title, "Only")
        XCTAssertEqual(edited.artist, "Artist")
        XCTAssertNil(edited.trackNumber)
        XCTAssertNil(edited.discNumber)
        XCTAssertNil(edited.year)
        XCTAssertNil(edited.genre)
    }

    @MainActor
    func testChangingAnArtistSettlesTheAlbumArtistUnlessTheAlbumWasEdited() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = try track("A", number: 1, folder: folder)
        let b = try track("B", number: 2, folder: folder)
        let (library, album) = try library(folder, tracks: [a, b])
        library.updateTrack(b.id, title: "B", artist: "Guest", trackNumber: "2", discNumber: "", year: "", genre: "")
        XCTAssertEqual(library.album(album.id)?.artist, "Various Artists")

        let folder2 = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder2) }
        let c = try track("C", number: 1, folder: folder2)
        let d = try track("D", number: 2, folder: folder2)
        let (edited, album2) = try self.library(folder2, tracks: [c, d], userEdited: true)
        edited.updateTrack(d.id, title: "D", artist: "Guest", trackNumber: "2", discNumber: "", year: "", genre: "")
        XCTAssertEqual(edited.album(album2.id)?.artist, "Artist")
    }

    @MainActor
    func testUnknownTrackIsIgnored() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let only = try track("Only", number: 1, folder: folder)
        let (library, _) = try library(folder, tracks: [only])
        library.updateTrack(UUID(), title: "X", artist: "Y", trackNumber: "1", discNumber: "1", year: "2000", genre: "Z")
        XCTAssertEqual(library.track(only.id)?.title, "Only")
    }
    @MainActor
    func testAlbumArtistCorrectionJoinsSplitAlbumAndSurvivesReload() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try track("First", number: 1, folder: folder)
        var second = try track("Second", number: 2, folder: folder)
        second.albumArtist = "Super Furry Animals"
        let (library, album) = try library(folder, tracks: [first])
        let other = Album(id: UUID(), groupKey: "album:album|super furry animals", title: "Album", artist: "Super Furry Animals",
                      trackIDs: [second.id], artworkFile: "cover.jpg", artworkVersion: 1,
                      dateAdded: Date(), isDemo: false, missingMetadata: false, userEdited: false)
        let url = folder.appendingPathComponent("Library.json")
        try JSONEncoder().encode(Snapshot(albums: [album, other], tracks: [first, second])).write(to: url)
        library.load()
        library.updateAlbum(album.id, title: "Album", artist: "Artist", year: "", genre: "", trackEdits: [],
                            albumArtist: "  Super Furry Animals  ")
        XCTAssertEqual(library.albums.count, 1)
        XCTAssertEqual(library.album(album.id)?.trackIDs, [first.id, second.id])
        XCTAssertEqual(library.album(album.id)?.groupKey, "album:album|super furry animals")
        XCTAssertEqual(library.album(album.id)?.artworkFile, "cover.jpg")
        XCTAssertEqual(library.track(first.id)?.albumArtist, "Super Furry Animals")
        XCTAssertEqual(library.track(first.id)?.artist, "Artist")
        XCTAssertEqual(library.albumID(forTrack: second.id), album.id)
        XCTAssertEqual(try Data(contentsOf: first.fileURL), Data("original First".utf8))
        library.saveNow()
        library.load()
        XCTAssertEqual(library.albums.count, 1)
        XCTAssertEqual(library.track(first.id)?.albumArtist, "Super Furry Animals")
    }

    @MainActor
    func testOmittedAlbumArtistPreservesMixedValuesAndExplicitBlankClears() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var first = try track("First", number: 1, folder: folder)
        first.albumArtist = "Band"
        let second = try track("Second", number: 2, folder: folder)
        let (library, album) = try library(folder, tracks: [first, second])
        library.updateAlbum(album.id, title: "Album", artist: "Display Artist", year: "", genre: "", trackEdits: [])
        XCTAssertEqual(library.track(first.id)?.albumArtist, "Band")
        XCTAssertNil(library.track(second.id)?.albumArtist)
        library.updateAlbum(album.id, title: "Album", artist: "Display Artist", year: "", genre: "", trackEdits: [], albumArtist: "  ")
        XCTAssertNil(library.track(first.id)?.albumArtist)
        XCTAssertNil(library.track(second.id)?.albumArtist)
        XCTAssertTrue(library.album(album.id)?.groupKey.contains("|dir:") == true)
    }

    @MainActor
    func testTrackAlbumArtistEditsIndependentlyOfPerformingArtist() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let only = try track("Only", number: 1, folder: folder)
        let (library, album) = try library(folder, tracks: [only])
        library.updateTrack(only.id, title: "Only", artist: "Featured Guest", trackNumber: "1", discNumber: "1",
                            year: "2009", genre: "Rock", albumArtist: "  Band  ")
        XCTAssertEqual(library.track(only.id)?.albumArtist, "Band")
        XCTAssertEqual(library.track(only.id)?.artist, "Featured Guest")
        XCTAssertEqual(library.album(album.id)?.groupKey, "album:album|band")
        library.updateTrack(only.id, title: "Only", artist: "Featured Guest", trackNumber: "1", discNumber: "1",
                            year: "2009", genre: "Rock", albumArtist: "")
        XCTAssertNil(library.track(only.id)?.albumArtist)
    }

    @MainActor
    func testAlbumArtistSavesToAudioFilesOnlyWhenEnabledAndCanBeCleared() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let originalPreference = UserDefaults.standard.object(forKey: LibraryStore.writeEditsDefaultsKey)
        defer {
            if let originalPreference { UserDefaults.standard.set(originalPreference, forKey: LibraryStore.writeEditsDefaultsKey) }
            else { UserDefaults.standard.removeObject(forKey: LibraryStore.writeEditsDefaultsKey) }
        }
        let only = try track("Only", number: 1, folder: folder)
        try FileManager.default.removeItem(at: only.fileURL)
        try FileManager.default.copyItem(at: Bundle.module.resourceURL!.appendingPathComponent("Fixtures/tags.mp3"), to: only.fileURL)
        let (library, album) = try library(folder, tracks: [only])
        let original = try Data(contentsOf: only.fileURL)
        UserDefaults.standard.set(false, forKey: LibraryStore.writeEditsDefaultsKey)
        library.updateAlbum(album.id, title: "Album", artist: "Artist", year: "", genre: "", trackEdits: [], albumArtist: "Band")
        XCTAssertEqual(try Data(contentsOf: only.fileURL), original)
        UserDefaults.standard.set(true, forKey: LibraryStore.writeEditsDefaultsKey)
        // Saving the same library value must still repair a missing/outdated file tag.
        library.updateAlbum(album.id, title: "Album", artist: "Artist", year: "", genre: "", trackEdits: [], albumArtist: "Band")
        for _ in 0..<200 {
            if library.notice != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNotNil(library.notice)
        let saved = try await MetadataReader.read(only.fileURL)
        XCTAssertEqual(saved.albumArtist, "Band")
        library.notice = nil
        library.updateAlbum(album.id, title: "Album", artist: "Artist", year: "", genre: "", trackEdits: [], albumArtist: "")
        for _ in 0..<200 {
            if library.notice != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let cleared = try await MetadataReader.read(only.fileURL)
        XCTAssertNil(cleared.albumArtist)
    }

}
