import SwiftUI

// Vinyl, cassette and 8-track on iPhone and iPad: the Mac's media selector, album
// override, record jackets, cassettes and cartridges (shared from
// Sources/CoverFlow/Views/AnalogMedia.swift and EightTrack.swift), and the sound
// effects control beside the volume.

/// A cover in Cover Flow shown as a record, cassette or 8-track (`media` is never
/// `.cd` or `.auto`). The record or cassette comes out while its album plays in the
/// centre, when taken out by hand (`pulled`), and when the sleeve is turned over.
struct MobileMediaPackage: View {
  let album: Album
  let size: CGFloat
  let media: PhysicalMedia
  let look: AnalogLook
  var flipped = false
  var pulled = false
  /// In the centre of Cover Flow, or the album shown in Album View.
  var centred = false
  /// The record can be scratched and the tape scrubbed (Album View only: in Cover Flow
  /// a drag scrolls).
  var handsOn = false
  @EnvironmentObject private var player: PlayerEngine
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var isPlayingAlbum: Bool { player.currentAlbumID == album.id }
  private var playingHere: Bool { isPlayingAlbum && player.isPlaying && centred }
  private var out: Bool { media == .cassette && !look.cased ? flipped : pulled != playingHere }
  private var turnedOver: Bool { flipped && (media == .vinyl || media == .eightTrack || look.cased) }

  var body: some View {
    ZStack {
      switch media {
      case .vinyl:
        VinylPackage(
          album: album, size: size, look: look, out: out,
          spinning: isPlayingAlbum && player.isPlaying, reduceMotion: reduceMotion,
          scratchable: handsOn && isPlayingAlbum, flipped: turnedOver
        )
        .equatable()
        .background(
          Rectangle().fill(Color.black).frame(width: size * 0.98, height: size * 0.98)
            .shadow(color: .black.opacity(0.3), radius: 16, y: 12)
            .opacity(turnedOver ? 0 : 1))
      case .cassette:
        CassettePackage(
          album: album, size: size, look: look, out: out, isPlayingAlbum: isPlayingAlbum,
          reduceMotion: reduceMotion, scrubbable: handsOn && isPlayingAlbum, flipped: turnedOver
        )
        .equatable()
        .shadow(color: .black.opacity(0.3), radius: 16, y: 12)
      default:
        EightTrackTurning(album: album, size: size, flipped: flipped, reduceMotion: reduceMotion)
          .shadow(color: .black.opacity(0.3), radius: 16, y: 12)
          .overlay(alignment: .bottom) {
            if isPlayingAlbum && centred && !flipped {
              EightTrackProgramLamps(size: size).offset(y: -size * 0.04)
            }
          }
      }
    }
    .frame(width: size, height: size)
  }

  /// How far a record or cassette sticks out to the right, as a fraction of `size`, so
  /// a view can make room for it.
  static func overhang(media: PhysicalMedia, out: Bool) -> CGFloat {
    guard out else { return 0 }
    switch media {
    case .vinyl: return 0.55
    case .cassette: return 0.5
    default: return 0
    }
  }
}

/// The sleeve, case or cartridge alone, for Cover Flow's reflection.
struct MobileMediaSleeve: View {
  let album: Album
  let size: CGFloat
  let media: PhysicalMedia
  let look: AnalogLook
  var flipped = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    switch media {
    case .vinyl:
      VinylJacketTurning(
        album: album, size: size, finish: look.finish, innerSleeve: look.innerSleeve,
        flipped: flipped, reduceMotion: reduceMotion)
    case .cassette:
      if look.cased {
        CassetteCaseTurning(album: album, size: size, flipped: flipped, reduceMotion: reduceMotion)
      } else {
        CassetteBody(
          album: album, width: size, shell: look.shell, isPlayingAlbum: false, side: "A", onShelf: true
        ).equatable()
      }
    default:
      EightTrackTurning(album: album, size: size, flipped: flipped, reduceMotion: reduceMotion)
    }
  }
}

/// Album View's artwork when the playing album is shown as vinyl, cassette or 8-track:
/// the record turns and can be scratched, the tape can be scrubbed. Tap to take the
/// record or cassette out or put it away; touch and hold to turn it over.
struct MobileMediaArtwork: View {
  let album: Album
  let size: CGFloat
  let media: PhysicalMedia
  let look: AnalogLook
  @State private var flipped = false
  @State private var pulled = false
  @EnvironmentObject private var player: PlayerEngine
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var out: Bool {
    let playing = player.currentAlbumID == album.id && player.isPlaying
    return media == .cassette && !look.cased ? flipped : pulled != playing
  }

  var body: some View {
    MobileMediaPackage(
      album: album, size: size, media: media, look: look, flipped: flipped, pulled: pulled,
      centred: true, handsOn: true
    )
    .offset(x: -size * MobileMediaPackage.overhang(media: media, out: out) / 2)
    .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.86), value: out)
    .frame(width: size, height: size)
    .contentShape(Rectangle())
    .onTapGesture { animate { pulled.toggle() } }
    .onChange(of: album.id) { _, _ in flipped = false; pulled = false }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(album.title) on \(media.label.lowercased())")
    .accessibilityAction(named: out ? "Put Away" : "Take Out") { animate { pulled.toggle() } }
    .accessibilityAction(named: flipped ? "Show Front" : "Turn Over") { animate { flipped.toggle() } }
    .contextMenu {
      Button(out ? "Put Away" : (media == .vinyl ? "Take Out the Record" : "Take Out")) { animate { pulled.toggle() } }
      Button(flipped ? "Show Front" : "Turn Over") { animate { flipped.toggle() } }
      AlbumMediaPicker(albumID: album.id)
    }
  }

  private func animate(_ change: () -> Void) {
    withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.6, dampingFraction: 0.86)) {
      change()
    }
  }
}

/// The collection toolbar's media menu: CD, Vinyl, Cassette, 8-Track or Auto.
struct MobileMediaMenu: View {
  @AppStorage(AnalogSettings.Key.media) private var media: PhysicalMedia = .cd

  var body: some View {
    Menu {
      Picker("Show Albums As", selection: $media) {
        ForEach(PhysicalMedia.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
      }
    } label: {
      Label("Media: \(media.label)", systemImage: media.symbol)
    }
    .accessibilityLabel("Physical media")
    .accessibilityValue(media.label)
  }
}

/// Beside the volume in Album View: the playing record's or tape's sound effects, lit
/// while sounding and struck through when off. Tap for the Mac's quick controls.
struct MobileAnalogFXButton: View {
  @EnvironmentObject private var player: PlayerEngine
  @State private var showControls = false

  var body: some View {
    if let status = player.analogFXStatus {
      Button {
        showControls = true
      } label: {
        Image(
          systemName: status.media == .vinyl
            ? "record.circle" : status.media == .eightTrack ? "8.square" : "recordingtape"
        )
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(status.sounding ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        .overlay {
          if !status.enabled { Rectangle().frame(width: 26, height: 2).rotationEffect(.degrees(-45)) }
        }
        .frame(width: 44, height: 44)
      }
      .accessibilityLabel("\(status.media.shortLabel) sound effects")
      .accessibilityValue(status.enabled ? (status.sounding ? "On, playing" : "On, quiet") : "Off")
      .sheet(isPresented: $showControls) {
        NavigationStack {
          AnalogQuickControls(media: status.media)
            .safeAreaInset(edge: .bottom) {
              if status.media == .cassette {
                TapeTransportButtons().padding()
              } else if status.media == .eightTrack {
                EightTrackProgramButton().padding()
              }
            }
            .navigationTitle("\(status.media.shortLabel) Sound").navigationBarTitleDisplayMode(.inline)
            .toolbar {
              ToolbarItem(placement: .confirmationAction) { Button("Done") { showControls = false } }
            }
        }
        .presentationDetents([.medium, .large])
      }
    }
  }
}
