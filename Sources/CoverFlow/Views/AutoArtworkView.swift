import SwiftUI

/// The kinds of art Find Artwork Automatically can fetch.
enum AutoArtKind: String, CaseIterable, Identifiable, Sendable {
    case front, back, spine, disc, vinyl, cassette, artistLogo, albumLogo
    var id: String { rawValue }
    var label: String {
        switch self {
        case .front: return "Front covers"
        case .back: return "Back covers"
        case .spine: return "Spines"
        case .disc: return "Disc art"
        case .vinyl: return "Vinyl edition art"
        case .cassette: return "Cassette edition art"
        case .artistLogo: return "Artist logos"
        case .albumLogo: return "Album logos (cut from the cover)"
        }
    }
    var detail: String {
        switch self {
        case .front: return "Also embedded in supported audio files."
        case .back: return "Scans first, from the Cover Art Archive."
        case .spine: return "Spine scans; spines in back photos need cropping by hand."
        case .disc: return "One image per disc."
        case .vinyl: return "Sleeve, back, record label and spine of a vinyl release."
        case .cassette: return "J-card, back, tape and spine of a cassette release."
        case .artistLogo: return "Shown in place of the artist’s name, on all their albums."
        case .albumLogo: return "The title’s lettering, shown in place of the title."
        }
    }
    var defaultsKey: String { "autoArtwork.\(rawValue)" }
    var onByDefault: Bool { self == .back || self == .spine || self == .disc }
}

/// Albums chosen for Find Artwork Automatically.
struct AutoArtworkRequest: Identifiable {
    let id = UUID()
    let albumIDs: [UUID]
}

/// Find Artwork Automatically for one or more albums: tick the kinds of art to fetch,
/// and Cover Flow finds each album on MusicBrainz and saves its best pick of each kind,
/// as Find Artwork Online would. Progress shows in the window's status banner.
struct AutoArtworkView: View {
    let request: AutoArtworkRequest
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("autoArtwork.replace") private var replace = false
    @AppStorage(ExtraArtSettings.fanartKeyDefaultsKey) private var fanartKey = ""
    @State private var chosen: Set<AutoArtKind> = []

    private var count: Int { request.albumIDs.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Find Artwork Automatically").font(Typography.albumTitle(22))
            Text(count == 1 ? "Cover Flow looks this album up on MusicBrainz and saves the best image of each kind you tick."
                            : "Cover Flow looks each of the \(count) albums up on MusicBrainz and saves the best image of each kind you tick.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(AutoArtKind.allCases) { kind in
                    Toggle(isOn: Binding(get: { chosen.contains(kind) },
                                         set: { on in if on { chosen.insert(kind) } else { chosen.remove(kind) } })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(kind.label)
                            Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
            HStack(spacing: 10) {
                Button("All") { chosen = Set(AutoArtKind.allCases) }
                Button("None") { chosen = [] }
            }
            .controlSize(.small)
            Divider()
            Toggle("Replace art the albums already have", isOn: $replace)
            #if os(macOS)
                .toggleStyle(.checkbox)
            #endif
            Text(replace ? "Existing images of the ticked kinds are replaced by what’s found."
                         : "Only missing art is filled in; what the albums have is kept.")
                .font(.caption).foregroundStyle(.secondary)
            if fanartKey.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("A free fanart.tv key (Settings › Back Covers & Disc Art) adds more disc art and logos.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(count == 1 ? "Find Artwork" : "Find Artwork for \(count) Albums") {
                    save()
                    library.findArtworkAutomatically(request.albumIDs, kinds: chosen, replace: replace)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty || library.importProgress != nil)
            }
            if library.importProgress != nil {
                Text("Cover Flow is busy with another task. Try again when it finishes.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 480)
        #endif
        .onAppear {
            let defaults = UserDefaults.standard
            chosen = Set(AutoArtKind.allCases.filter { kind in
                defaults.object(forKey: kind.defaultsKey) == nil ? kind.onByDefault : defaults.bool(forKey: kind.defaultsKey)
            })
        }
    }

    /// Remembers the ticks for next time.
    private func save() {
        for kind in AutoArtKind.allCases { UserDefaults.standard.set(chosen.contains(kind), forKey: kind.defaultsKey) }
    }
}
