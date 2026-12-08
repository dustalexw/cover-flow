import AppKit
import SwiftUI

/// A saved, named list of tracks. Tracks that later leave the collection are skipped when it plays.
struct Playlist: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    var dateCreated: Date
}

/// Owns the user's playlists and keeps them in Playlists.json beside the library.
@MainActor
final class PlaylistStore: ObservableObject {
    @Published private(set) var playlists: [Playlist] = []
    private let url: URL

    init(url: URL = AppPaths.root.appendingPathComponent("Playlists.json")) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([Playlist].self, from: data) {
            playlists = saved
        }
    }

    @discardableResult
    func create(name: String, trackIDs: [UUID]) -> Playlist {
        let playlist = Playlist(id: UUID(), name: name, trackIDs: trackIDs, dateCreated: Date())
        playlists.append(playlist)
        playlists.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
        return playlist
    }

    func add(_ trackIDs: [UUID], to id: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].trackIDs.append(contentsOf: trackIDs)
        save()
    }

    func rename(_ id: UUID, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = name
        playlists.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
    }

    func moveTracks(in id: UUID, from source: IndexSet, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].trackIDs.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func removeTracks(in id: UUID, at offsets: IndexSet) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        for offset in offsets.sorted(by: >) where playlists[index].trackIDs.indices.contains(offset) {
            playlists[index].trackIDs.remove(at: offset)
        }
        save()
    }

    func delete(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(playlists).write(to: url, options: .atomic)
        } catch {
            NSLog("Cover Flow couldn't save playlists: \(error.localizedDescription)")
        }
    }

    /// Asks for a playlist name in a small dialog. Returns nil when cancelled or left empty.
    static func promptForName(suggested: String, title: String = "New Playlist") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Name this playlist."
        let field = NSTextField(string: suggested)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.nonEmpty
    }
}

/// "Add to Playlist" for album and track context menus.
@MainActor
struct AddToPlaylistMenu: View {
    let trackIDs: [UUID]
    @ObservedObject private var store = AppEnvironment.shared.playlists

    var body: some View {
        Menu("Add to Playlist") {
            ForEach(store.playlists) { playlist in
                Button(playlist.name) { store.add(trackIDs, to: playlist.id) }
            }
            if !store.playlists.isEmpty { Divider() }
            Button("New Playlist…") {
                if let name = PlaylistStore.promptForName(suggested: "New Playlist") {
                    store.create(name: name, trackIDs: trackIDs)
                }
            }
        }
    }
}
