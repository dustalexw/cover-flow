import SwiftUI

// Find Artwork Automatically, and artist and album logos, on iPhone and iPad: the
// Mac's LibraryStore logic over this app's collection. The sheet itself is the Mac's
// (Sources/CoverFlow/Views/AutoArtworkView.swift).

extension LibraryStore {
  /// Busy with an import or an artwork search (the Mac's import progress).
  var importProgress: String? { extraArtProgress ?? (importing ? importLabel : nil) }

  /// Albums by the same artist (names compared without case or punctuation).
  func albumIDs(byArtistOf id: UUID) -> [UUID] {
    guard let artist = album(id)?.artist else { return [] }
    let key = CoverLetteringText.comparable(artist)
    guard !key.isEmpty else { return [id] }
    return albums.filter { CoverLetteringText.comparable($0.artist) == key }.map(\.id)
  }

  /// Saves an artist logo for every album by that artist and shows it in place of the
  /// name; nil data removes it.
  func replaceArtistLogo(forArtistOf id: UUID, with data: Data?) async throws {
    let ids = albumIDs(byArtistOf: id)
    guard !ids.isEmpty else { throw MusicLookupError.itemRemoved }
    let store = artwork
    var saved: [UUID: AlbumImage] = [:]
    if let data {
      saved = try await Task.detached(priority: .userInitiated) { () throws -> [UUID: AlbumImage] in
        var result: [UUID: AlbumImage] = [:]
        for albumID in ids { result[albumID] = try store.saveExtra(data: data, albumID: albumID, kind: .logo) }
        return result
      }.value
    }
    var unused = Array(saved.values)
    for albumID in ids {
      guard let i = albums.firstIndex(where: { $0.id == albumID }) else { continue }
      if let old = albums[i].artistLogo { store.removeExtras([old]) }
      setLogo(i, artist: saved[albumID])
      unused.removeAll { $0.file == saved[albumID]?.file }
    }
    store.removeExtras(unused)
    saveNow()
  }

  /// Shows the artist's name instead of their logo (or the logo again) on every album
  /// by that artist.
  func setArtistLogoHidden(forArtistOf id: UUID, _ hidden: Bool) {
    for albumID in albumIDs(byArtistOf: id) {
      guard let i = albums.firstIndex(where: { $0.id == albumID }), albums[i].artistLogo != nil else { continue }
      setLogoHidden(i, artist: hidden)
    }
    saveNow()
  }

  /// Saves the album's title logo and shows it in place of the title; nil data removes it.
  func replaceAlbumLogo(_ id: UUID, with data: Data?) async throws {
    guard album(id) != nil else { throw MusicLookupError.itemRemoved }
    let store = artwork
    var saved: AlbumImage?
    if let data {
      saved = try await Task.detached(priority: .userInitiated) {
        try store.saveExtra(data: data, albumID: id, kind: .logo)
      }.value
    }
    guard let i = albums.firstIndex(where: { $0.id == id }) else {
      if let saved { store.removeExtras([saved]) }
      return
    }
    if let old = albums[i].albumLogo { store.removeExtras([old]) }
    setLogo(i, album: saved)
    saveNow()
  }

  func setAlbumLogoHidden(_ id: UUID, _ hidden: Bool) {
    guard let i = albums.firstIndex(where: { $0.id == id }), albums[i].albumLogo != nil else { return }
    setLogoHidden(i, album: hidden)
    saveNow()
  }

  /// Finds each album on MusicBrainz and saves the best image of each kind chosen, as
  /// Find Artwork Online would pick it. Only missing art unless `replace`.
  func findArtworkAutomatically(_ ids: [UUID], kinds: Set<AutoArtKind>, replace: Bool) {
    guard importProgress == nil else {
      notice = "Cover Flow is busy importing or finding artwork. Try again when it finishes."
      return
    }
    let targets = ids.compactMap { album($0) }.filter { !$0.isDemo }
    guard !targets.isEmpty, !kinds.isEmpty else { return }
    let fanartKey = ExtraArtSettings.fanartKey
    extraArtProgress = "Finding artwork…"
    Task {
      var improved = 0, unmatched = 0, failed = 0
      var artistsDone = Set<String>()
      search: for (n, target) in targets.enumerated() {
        extraArtProgress = "Artwork \(n + 1) of \(targets.count): \(target.title)"
        do {
          let added = try await autoArtwork(
            target.id, kinds: kinds, replace: replace, fanartKey: fanartKey, artistsDone: &artistsDone)
          if let added { if added > 0 { improved += 1 } } else { unmatched += 1 }
        } catch is CancellationError {
          break search
        } catch {
          failed += 1
          if case MusicLookupError.rateLimited = error { break search }
        }
      }
      extraArtProgress = nil
      var message =
        targets.count == 1
        ? (improved == 1
          ? "Found new artwork for “\(targets[0].title)”."
          : unmatched == 1
            ? "Couldn’t find “\(targets[0].title)” on MusicBrainz with that title and artist. Try Find Artwork Online… to search by hand."
            : "Nothing new found for “\(targets[0].title)”.")
        : "Found new artwork for \(improved) of \(targets.count) albums."
      if targets.count > 1 && unmatched > 0 { message += " \(unmatched) couldn’t be matched on MusicBrainz." }
      if failed > 0 { message += " \(failed) lookup\(failed == 1 ? "" : "s") failed; try again later." }
      notice = message
    }
  }

  /// One album's share: how many images were saved, or nil when it needed a
  /// MusicBrainz match and had none.
  private func autoArtwork(
    _ id: UUID, kinds: Set<AutoArtKind>, replace: Bool, fanartKey: String?, artistsDone: inout Set<String>
  ) async throws -> Int? {
    let client = MusicLookupClient.shared
    guard let album = album(id) else { return 0 }
    var saved = 0
    func download(_ candidate: ArtCandidate?) async -> Data? {
      guard let candidate else { return nil }
      guard let data = try? await client.image(candidate.url), ArtworkDownloadView.isImage(data) else { return nil }
      return data
    }

    let online: Set<AutoArtKind> = [.front, .back, .spine, .disc, .vinyl, .cassette]
    if !kinds.isDisjoint(with: online) {
      guard let match = try await client.bestMatch(title: album.title, artist: album.artist) else { return nil }
      if !kinds.isDisjoint(with: [.front, .back, .spine, .disc]) {
        let picks = MusicLookupClient.defaultChoices(await client.artCandidates(match, fanartKey: fanartKey))
        if kinds.contains(.front), replace || !album.hasArtwork, let data = await download(picks.front) {
          if (try? setArtwork(id, data: data)) != nil {
            MobileArtworkTagging.shared?.embed(data, album: id)
            saved += 1
          }
        }
        var extras: [(kind: AlbumImageKind, disc: Int?, data: Data)] = []
        if kinds.contains(.back), replace || album.backImage == nil, let data = await download(picks.back) {
          extras.append((.back, nil, data))
        }
        if kinds.contains(.disc) {
          let discs = discNumbers(of: album)
          let have = Set(album.discImages.compactMap(\.disc))
          for disc in discs.sorted() where replace || !have.contains(disc) {
            let pick =
              picks.discs[disc]
              ?? (discs == [1] ? picks.discs.keys.sorted().first.flatMap { picks.discs[$0] } : nil)
            if let data = await download(pick) { extras.append((.disc, disc, data)) }
          }
        }
        if !extras.isEmpty { saved += await replaceExtraImages(id, with: extras) }
        if kinds.contains(.spine), replace || album.spineImage(for: .cd) == nil, let data = await download(picks.spine) {
          try await replaceSpineImage(id, format: .cd, with: data)
          saved += 1
        }
      }
      for format in [PhysicalMedia.vinyl, .cassette] where kinds.contains(format == .vinyl ? .vinyl : .cassette) {
        let picks = MusicLookupClient.defaultChoices(
          await client.formatArtCandidates(match, format: format, fanartKey: fanartKey))
        var images: [(kind: AlbumImageKind, data: Data)] = []
        for (kind, pick) in [
          (AlbumImageKind.front, picks.front), (.back, picks.back), (.disc, picks.discs[1] ?? picks.discs.values.first),
        ] where replace || album.formatImage(format, kind) == nil {
          if let data = await download(pick) { images.append((kind, data)) }
        }
        if !images.isEmpty { saved += await replaceFormatImages(id, format: format, with: images) }
        if replace || album.spineImage(for: format) == nil, let data = await download(picks.spine) {
          try await replaceSpineImage(id, format: format, with: data)
          saved += 1
        }
      }
    }

    if kinds.contains(.artistLogo), replace || album.artistLogo == nil {
      let artist = CoverLetteringText.comparable(album.artist)
      if !artist.isEmpty, artistsDone.insert(artist).inserted,
        let logo = await client.artistLogos(artist: album.artist, fanartKey: fanartKey).first,
        let data = try? await client.image(logo.url)
      {
        try await replaceArtistLogo(forArtistOf: id, with: data)
        saved += 1
      }
    }
    if kinds.contains(.albumLogo), replace || album.albumLogo == nil, let file = self.album(id)?.artworkFile {
      let url = artwork.fileURL(file), title = album.title
      if let data = await Task.detached(
        priority: .utility, operation: { CoverLetteringMatcher.titleLogo(imageURL: url, title: title) }
      ).value {
        try await replaceAlbumLogo(id, with: data)
        saved += 1
      }
    }
    return saved
  }
}

/// A logo (artist or album) at a set height, in place of a caption line.
struct MobileLogoView: View {
  let logo: AlbumImage
  var height: CGFloat = 28
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    AlbumImageView(image: logo, pointSize: height * 6, cornerRadius: 0)
      .frame(maxWidth: 300, maxHeight: height)
      .shadow(color: .black.opacity(scheme == .light ? 0.55 : 0.25), radius: 1.5, y: 0.5)
  }
}

/// Show or hide an album's logos, and fetch them (album menu).
struct MobileLogoMenuItems: View {
  let album: Album
  @EnvironmentObject private var library: LibraryStore

  var body: some View {
    if album.albumLogo != nil {
      Button(album.hidesAlbumLogo == true ? "Show Album Logo" : "Show Album Title", systemImage: "textformat") {
        library.setAlbumLogoHidden(album.id, album.hidesAlbumLogo != true)
      }
    }
    if album.artistLogo != nil {
      Button(album.hidesArtistLogo == true ? "Show Artist Logo" : "Show Artist Name", systemImage: "person.text.rectangle") {
        library.setArtistLogoHidden(forArtistOf: album.id, album.hidesArtistLogo != true)
      }
    }
  }
}
