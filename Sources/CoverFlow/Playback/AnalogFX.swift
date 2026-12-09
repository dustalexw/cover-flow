import AVFoundation
import AudioToolbox
import Foundation
import os

// MARK: - Media and settings

/// The physical format an album is shown (and heard) as.
enum PhysicalMedia: String, CaseIterable, Identifiable, Codable, Sendable {
    case cd, vinyl, cassette
    /// The endless-loop 8-track cartridge: four programs, each a quarter of the album.
    case eightTrack
    /// Pick from the album's genre tag ("Vinyl", "LP", "Cassette", "Tape", "CD"), or else its release decade.
    case auto

    var id: String { rawValue }
    var label: String {
        switch self {
        case .cd: return "Compact Disc"
        case .vinyl: return "Vinyl LP"
        case .cassette: return "Cassette"
        case .eightTrack: return "8-Track Cartridge"
        case .auto: return "Auto (from Metadata)"
        }
    }
    var shortLabel: String {
        switch self {
        case .cd: return "CD"
        case .vinyl: return "Vinyl"
        case .cassette: return "Cassette"
        case .eightTrack: return "8-Track"
        case .auto: return "Auto"
        }
    }

    /// Auto's choice: a genre tag naming the format wins, then the decade
    /// (before 1980 vinyl, the 1980s cassette, later or unknown CD).
    static func automatic(year: Int?, genre: String?) -> PhysicalMedia {
        if let genre {
            let lower = genre.lowercased()
            let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
            if lower.contains("8-track") || lower.contains("8 track") || lower.contains("eight-track")
                || lower.contains("eight track") || !words.isDisjoint(with: ["8track", "eighttrack", "stereo8"]) { return .eightTrack }
            if !words.isDisjoint(with: ["vinyl", "lp", "lps", "45", "78", "record", "records"]) { return .vinyl }
            if !words.isDisjoint(with: ["cassette", "cassettes", "tape", "tapes", "mixtape", "k7"]) { return .cassette }
            if !words.isDisjoint(with: ["cd", "cds"]) { return .cd }
        }
        guard let year, year > 1800 else { return .cd }
        if year < 1980 { return .vinyl }
        if year < 1990 { return .cassette }
        return .cd
    }
}

enum VinylSpeed: String, CaseIterable, Identifiable, Sendable {
    case rpm33 = "33", rpm45 = "45"
    /// A shellac 78: mono, narrow-band and noisier.
    case rpm78 = "78"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .rpm33: return "33⅓ RPM"
        case .rpm45: return "45 RPM"
        case .rpm78: return "78 RPM"
        }
    }
    var rpm: Double {
        switch self {
        case .rpm33: return 100.0 / 3.0
        case .rpm45: return 45
        case .rpm78: return 78
        }
    }
    /// Seconds per turn: 1.8 s at 33⅓, 1.33 s at 45, 0.77 s at 78.
    var rotationSeconds: Double { 60 / rpm }
    var shortLabel: String { self == .rpm33 ? "33⅓" : rawValue }

    /// The speed a record was cut at: a genre tag naming 78s or shellac, otherwise a
    /// single or EP (four tracks or fewer) at 45, and an LP at 33⅓.
    static func record(for album: Album?) -> VinylSpeed {
        guard let album else { return .rpm33 }
        if let genre = album.genre {
            let words = Set(genre.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
            if !words.isDisjoint(with: ["78", "78rpm", "shellac"]) { return .rpm78 }
            if !words.isDisjoint(with: ["45", "45rpm", "single", "7inch"]) { return .rpm45 }
        }
        return album.trackIDs.count <= 4 && !album.trackIDs.isEmpty ? .rpm45 : .rpm33
    }
}

/// How far the pitch fader goes either way.
enum PitchRange: String, CaseIterable, Identifiable, Sendable {
    case narrow = "8", wide = "16", extreme = "50"
    var id: String { rawValue }
    var label: String { "±\(rawValue) %" }
    var fraction: Double { (Double(rawValue) ?? 8) / 100 }
}

/// The pickup on the tone arm, which sets the record's tone.
enum Cartridge: String, CaseIterable, Identifiable, Sendable {
    case movingMagnet, movingCoil, ceramic
    var id: String { rawValue }
    var label: String {
        switch self {
        case .movingMagnet: return "Moving Magnet (warm)"
        case .movingCoil: return "Moving Coil (detailed)"
        case .ceramic: return "Ceramic (portable player)"
        }
    }
    /// Low shelf-ish bump (dB at ~110 Hz), presence peak (dB, Hz, Q), top cut-off (Hz),
    /// and how much more groove distortion it adds.
    var bassDB: Double { self == .movingMagnet ? 1.2 : self == .movingCoil ? 0 : -3 }
    var presence: (db: Double, frequency: Double, q: Double) {
        switch self {
        case .movingMagnet: return (1.5, 11_000, 1.2)
        case .movingCoil: return (2.5, 14_000, 0.9)
        case .ceramic: return (4, 3_200, 0.8)
        }
    }
    var topCutoff: Double { self == .movingMagnet ? 18_500 : self == .movingCoil ? 21_000 : 8_000 }
    var distortion: Float { self == .ceramic ? 2.5 : self == .movingCoil ? 0.8 : 1 }
}

/// Cassette noise reduction: less hiss, which then rises and falls with the music
/// ("breathing"), as a real deck's does.
enum NoiseReduction: String, CaseIterable, Identifiable, Sendable {
    case off, dolbyB, dolbyC
    var id: String { rawValue }
    var label: String { self == .off ? "Off" : self == .dolbyB ? "Dolby B" : "Dolby C" }
    /// Hiss left at rest: −10 dB for B, −20 dB for C.
    var hissFloor: Float { self == .off ? 1 : self == .dolbyB ? 0.32 : 0.1 }
}

/// The digital-to-analogue converter a CD player was built around.
enum CDConverter: String, CaseIterable, Identifiable, Sendable {
    case modern, early, philips14
    var id: String { rawValue }
    var label: String {
        switch self {
        case .modern: return "Modern (Clean)"
        case .early: return "Early 16-bit (1983 Brick-wall Filter)"
        case .philips14: return "14-bit (First-generation Philips)"
        }
    }
}

/// One-click settings for how scratched a disc is.
enum CDCondition: String, CaseIterable, Identifiable, Sendable {
    case pristine, light, library, coaster
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pristine: return "Pristine (Default)"
        case .light: return "Light Scratches"
        case .library: return "Library Copy"
        case .coaster: return "Coaster"
        }
    }
    var scratches: Double {
        switch self {
        case .pristine: return 0
        case .light: return 0.2
        case .library: return 0.6
        case .coaster: return 1.5
        }
    }
    func apply(to defaults: UserDefaults = .standard) { defaults.set(scratches, forKey: AnalogSettings.Key.cdScratches) }
    static func matching(_ settings: AnalogSettings) -> CDCondition? {
        allCases.first { abs($0.scratches - settings.cdScratches) < 0.005 }
    }
}

/// The mains frequency a ground-loop hum sits on.
enum HumFrequency: String, CaseIterable, Identifiable, Sendable {
    case hz50 = "50", hz60 = "60"
    var id: String { rawValue }
    var label: String { self == .hz50 ? "50 Hz" : "60 Hz" }
    var hertz: Double { self == .hz50 ? 50 : 60 }
}

enum TapeType: String, CaseIterable, Identifiable, Sendable {
    case typeI, typeII, typeIV
    var id: String { rawValue }
    var label: String {
        switch self {
        case .typeI: return "Type I Normal"
        case .typeII: return "Type II CrO₂"
        case .typeIV: return "Type IV Metal"
        }
    }
    /// Hiss level relative to Type I, the boost of its 6–12 kHz band (dB), and how
    /// hard the tape saturates.
    var hissLevel: Float { self == .typeI ? 1 : self == .typeII ? 0.55 : 0.42 }
    var hissPresenceDB: Double { self == .typeI ? 6 : self == .typeII ? 2.5 : 1.5 }
    /// Where the treble falls away: ferric tape loses the top first, metal keeps the most.
    var rollOff: Double { self == .typeI ? 11_000 : self == .typeII ? 14_000 : 16_500 }
    var saturation: Float { self == .typeI ? 0.9 : self == .typeII ? 0.7 : 0.5 }
}

enum CassetteShell: String, CaseIterable, Identifiable, Sendable {
    case smoked, white, black
    var id: String { rawValue }
    var label: String { self == .smoked ? "Smoked Clear" : self == .white ? "White" : "Black" }
}

enum VinylColor: String, CaseIterable, Identifiable, Sendable {
    case black, album
    var id: String { rawValue }
    var label: String { self == .black ? "Black" : "Coloured (from the Album)" }
}

enum SleeveFinish: String, CaseIterable, Identifiable, Sendable {
    case matte, gloss
    var id: String { rawValue }
    var label: String { self == .matte ? "Matte" : "Gloss" }
}

/// Every "Analog Emulation" preference, stored in UserDefaults so the SwiftUI
/// settings (@AppStorage) and the audio engine share them.
struct AnalogSettings: Equatable {
    enum Key {
        static let media = "analog.media"
        static let albumMedia = "analog.albumMedia"
        static let enabled = "analog.fx.enabled"
        static let surfaceNoise = "analog.vinyl.surfaceNoise"
        static let dust = "analog.vinyl.dust"
        static let speed = "analog.vinyl.speed"
        static let vinylColor = "analog.vinyl.color"
        static let sleeveFinish = "analog.vinyl.sleeveFinish"
        static let innerSleeve = "analog.vinyl.innerSleeve"
        static let hiss = "analog.cassette.hiss"
        static let tapeType = "analog.cassette.tapeType"
        static let wowFlutter = "analog.cassette.wowFlutter"
        static let shell = "analog.cassette.shell"
        static let cased = "analog.cassette.cased"
        static let autoMute = "analog.autoMute"
        static let fadeSeconds = "analog.fadeSeconds"
        // Vinyl sound
        static let rumble = "analog.vinyl.rumble"
        static let crackle = "analog.vinyl.crackle"
        static let warp = "analog.vinyl.warp"
        static let grooveWear = "analog.vinyl.grooveWear"
        static let stereoWidth = "analog.vinyl.stereoWidth"
        static let cartridge = "analog.vinyl.cartridge"
        static let needleDrop = "analog.vinyl.needleDrop"
        // Cassette sound
        static let flutter = "analog.cassette.flutter"
        static let saturation = "analog.cassette.saturation"
        static let dropouts = "analog.cassette.dropouts"
        static let azimuth = "analog.cassette.azimuth"
        static let tapeAge = "analog.cassette.tapeAge"
        static let printThrough = "analog.cassette.printThrough"
        static let noiseReduction = "analog.cassette.noiseReduction"
        // Both
        static let hum = "analog.hum"
        static let humFrequency = "analog.humFrequency"
        // Transport
        static let intensity = "analog.intensity"
        static let autoSpeed = "analog.vinyl.autoSpeed"
        static let pitch = "analog.pitch"
        static let pitchRange = "analog.pitchRange"
        static let motor = "analog.motor"
        static let motorSeconds = "analog.motorSeconds"
        static let innerGroove = "analog.vinyl.innerGroove"
        static let runout = "analog.vinyl.runout"
        static let transportNoise = "analog.cassette.transportNoise"
        static let autoReverse = "analog.cassette.autoReverse"
        // 8-track
        static let eightHiss = "analog.eight.hiss"
        static let eightWow = "analog.eight.wowFlutter"
        static let crosstalk = "analog.eight.crosstalk"
        static let trackWander = "analog.eight.trackWander"
        static let squeal = "analog.eight.squeal"
        static let programChange = "analog.eight.programChange"
        // Compact Disc
        static let cdEnabled = "analog.cd.enabled"
        static let cdDrive = "analog.cd.drive"
        static let cdScratches = "analog.cd.scratches"
        static let cdAntiSkip = "analog.cd.antiSkip"
        static let cdConverter = "analog.cd.converter"
        static let cdMegaBass = "analog.cd.megaBass"
        static let cdPreEmphasis = "analog.cd.preEmphasis"
        static let cdMechanics = "analog.cd.mechanics"
    }

    enum Default {
        static let surfaceNoise = 0.25
        static let dust = 0.15
        static let hiss = 0.20
        static let wowFlutter = 0.10
        static let fadeSeconds = 0.5
        static let rumble = 0.5
        static let crackle = 0.0
        static let warp = 0.35
        static let grooveWear = 0.25
        static let stereoWidth = 0.94
        static let flutter = 0.5
        static let saturation = 0.5
        static let dropouts = 0.10
        static let azimuth = 0.3
        static let tapeAge = 0.0
        static let printThrough = 0.0
        static let hum = 0.0
        /// Every noise, click and wobble is scaled by this (0…3).
        static let intensity = 1.5
        static let motorSeconds = 0.8
        static let innerGroove = 0.3
        static let transportNoise = 0.2
        static let eightHiss = 0.35
        static let eightWow = 0.25
        static let crosstalk = 0.3
        static let trackWander = 0.3
        static let squeal = 0.1
        static let cdDrive = 0.15
        static let cdScratches = 0.0
        /// The most a sound slider goes to (200 %).
        static let sliderMax = 2.0
    }

    var media: PhysicalMedia = .cd
    var albumMedia: [String: String] = [:]
    var enabled = true
    var surfaceNoise = Default.surfaceNoise
    var dust = Default.dust
    var speed: VinylSpeed = .rpm33
    var hiss = Default.hiss
    var tapeType: TapeType = .typeI
    var wowFlutter = Default.wowFlutter
    var autoMute = true
    var fadeSeconds = Default.fadeSeconds
    var rumble = Default.rumble
    var crackle = Default.crackle
    var warp = Default.warp
    var grooveWear = Default.grooveWear
    var stereoWidth = Default.stereoWidth
    var cartridge: Cartridge = .movingMagnet
    var needleDrop = true
    var flutter = Default.flutter
    var saturation = Default.saturation
    var dropouts = Default.dropouts
    var azimuth = Default.azimuth
    var tapeAge = Default.tapeAge
    var printThrough = Default.printThrough
    var noiseReduction: NoiseReduction = .off
    var hum = Default.hum
    var humFrequency: HumFrequency = .hz60
    var intensity = Default.intensity
    /// The turntable switches to each record's own speed, as an automatic one does.
    var autoSpeed = true
    /// The pitch fader, −0.5…+0.5 (a fraction of speed).
    var pitch = 0.0
    var pitchRange: PitchRange = .narrow
    /// Records spin up when played and brake when paused; tapes settle in and out.
    var motor = true
    var motorSeconds = Default.motorSeconds
    var innerGroove = Default.innerGroove
    /// A record left playing at the end lands in the locked run-out groove for a few turns.
    var runout = true
    var transportNoise = Default.transportNoise
    /// A cassette flips to side B halfway through the album with a clunk.
    var autoReverse = true
    var eightHiss = Default.eightHiss
    var eightWow = Default.eightWow
    /// The neighbouring program bleeding through.
    var crosstalk = Default.crosstalk
    /// The head drifting between tracks: level and treble swaying.
    var trackWander = Default.trackWander
    /// Now and then the pinch roller or pad chirps.
    var squeal = Default.squeal
    /// The ka-chunk and gap when the cartridge changes program.
    var programChange = true
    /// CD effects: the player's mechanics and character (a clean disc stays bit-perfect
    /// apart from what is switched on here).
    var cdEnabled = true
    /// Spindle whine and laser servo noise.
    var cdDrive = Default.cdDrive
    /// How scratched the disc is: skips, stutters and read errors.
    var cdScratches = Default.cdScratches
    /// A portable player's anti-skip memory: skips become short dropouts.
    var cdAntiSkip = false
    var cdConverter: CDConverter = .modern
    var cdMegaBass = false
    /// A pre-emphasised disc on a player that doesn't decode it: bright and sizzly.
    var cdPreEmphasis = false
    /// Tray, spin-up and laser seek sounds.
    var cdMechanics = true

    /// The speed playback runs at (1 is normal) for this media and record: the deck's
    /// speed against the record's, and the pitch fader.
    func transportRate(media: PhysicalMedia, recordSpeed: VinylSpeed) -> Double {
        guard enabled else { return 1 }
        let fader = 1 + max(-pitchRange.fraction, min(pitchRange.fraction, pitch))
        switch media {
        case .vinyl: return speed.rpm / recordSpeed.rpm * fader
        case .cassette, .eightTrack: return fader
        case .cd, .auto: return 1
        }
    }

    static func load(_ defaults: UserDefaults = .standard) -> AnalogSettings {
        func number(_ key: String, _ fallback: Double) -> Double {
            guard let value = defaults.object(forKey: key) as? Double, value.isFinite else { return fallback }
            return value
        }
        var s = AnalogSettings()
        s.media = defaults.string(forKey: Key.media).flatMap(PhysicalMedia.init) ?? .cd
        s.albumMedia = decodeAlbumMedia(defaults.string(forKey: Key.albumMedia))
        s.enabled = defaults.object(forKey: Key.enabled) as? Bool ?? true
        s.surfaceNoise = number(Key.surfaceNoise, Default.surfaceNoise)
        s.dust = number(Key.dust, Default.dust)
        s.speed = defaults.string(forKey: Key.speed).flatMap(VinylSpeed.init) ?? .rpm33
        s.hiss = number(Key.hiss, Default.hiss)
        s.tapeType = defaults.string(forKey: Key.tapeType).flatMap(TapeType.init) ?? .typeI
        s.wowFlutter = number(Key.wowFlutter, Default.wowFlutter)
        s.autoMute = defaults.object(forKey: Key.autoMute) as? Bool ?? true
        s.fadeSeconds = number(Key.fadeSeconds, Default.fadeSeconds)
        s.rumble = number(Key.rumble, Default.rumble)
        s.crackle = number(Key.crackle, Default.crackle)
        s.warp = number(Key.warp, Default.warp)
        s.grooveWear = number(Key.grooveWear, Default.grooveWear)
        s.stereoWidth = number(Key.stereoWidth, Default.stereoWidth)
        s.cartridge = defaults.string(forKey: Key.cartridge).flatMap(Cartridge.init) ?? .movingMagnet
        s.needleDrop = defaults.object(forKey: Key.needleDrop) as? Bool ?? true
        s.flutter = number(Key.flutter, Default.flutter)
        s.saturation = number(Key.saturation, Default.saturation)
        s.dropouts = number(Key.dropouts, Default.dropouts)
        s.azimuth = number(Key.azimuth, Default.azimuth)
        s.tapeAge = number(Key.tapeAge, Default.tapeAge)
        s.printThrough = number(Key.printThrough, Default.printThrough)
        s.noiseReduction = defaults.string(forKey: Key.noiseReduction).flatMap(NoiseReduction.init) ?? .off
        s.hum = number(Key.hum, Default.hum)
        s.humFrequency = defaults.string(forKey: Key.humFrequency).flatMap(HumFrequency.init) ?? .hz60
        s.intensity = number(Key.intensity, Default.intensity)
        s.autoSpeed = defaults.object(forKey: Key.autoSpeed) as? Bool ?? true
        s.pitch = number(Key.pitch, 0)
        s.pitchRange = defaults.string(forKey: Key.pitchRange).flatMap(PitchRange.init) ?? .narrow
        s.motor = defaults.object(forKey: Key.motor) as? Bool ?? true
        s.motorSeconds = number(Key.motorSeconds, Default.motorSeconds)
        s.innerGroove = number(Key.innerGroove, Default.innerGroove)
        s.runout = defaults.object(forKey: Key.runout) as? Bool ?? true
        s.transportNoise = number(Key.transportNoise, Default.transportNoise)
        s.autoReverse = defaults.object(forKey: Key.autoReverse) as? Bool ?? true
        s.eightHiss = number(Key.eightHiss, Default.eightHiss)
        s.eightWow = number(Key.eightWow, Default.eightWow)
        s.crosstalk = number(Key.crosstalk, Default.crosstalk)
        s.trackWander = number(Key.trackWander, Default.trackWander)
        s.squeal = number(Key.squeal, Default.squeal)
        s.programChange = defaults.object(forKey: Key.programChange) as? Bool ?? true
        s.cdEnabled = defaults.object(forKey: Key.cdEnabled) as? Bool ?? true
        s.cdDrive = number(Key.cdDrive, Default.cdDrive)
        s.cdScratches = number(Key.cdScratches, Default.cdScratches)
        s.cdAntiSkip = defaults.object(forKey: Key.cdAntiSkip) as? Bool ?? false
        s.cdConverter = defaults.string(forKey: Key.cdConverter).flatMap(CDConverter.init) ?? .modern
        s.cdMegaBass = defaults.object(forKey: Key.cdMegaBass) as? Bool ?? false
        s.cdPreEmphasis = defaults.object(forKey: Key.cdPreEmphasis) as? Bool ?? false
        s.cdMechanics = defaults.object(forKey: Key.cdMechanics) as? Bool ?? true
        return s
    }

    /// The album's own choice (set from its menu), if it has one.
    func override(for albumID: UUID) -> PhysicalMedia? {
        albumMedia[albumID.uuidString].flatMap(PhysicalMedia.init)
    }

    /// The concrete media (never `.auto`) the album is shown as.
    func media(for album: Album?) -> PhysicalMedia {
        guard let album else { return media == .auto ? .cd : media }
        let chosen = override(for: album.id) ?? media
        return chosen == .auto ? PhysicalMedia.automatic(year: album.year, genre: album.genre) : chosen
    }

    /// Per-album choices are kept as a JSON object string (album UUID → media), so
    /// SwiftUI's @AppStorage can observe them.
    static func decodeAlbumMedia(_ json: String?) -> [String: String] {
        guard let data = json?.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    static func encodeAlbumMedia(_ map: [String: String]) -> String {
        guard let data = try? JSONEncoder().encode(map), let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// Sets (or with nil clears) the album's own media choice.
    static func setOverride(_ media: PhysicalMedia?, for albumID: UUID, defaults: UserDefaults = .standard) {
        var map = decodeAlbumMedia(defaults.string(forKey: Key.albumMedia))
        map[albumID.uuidString] = media?.rawValue
        defaults.set(encodeAlbumMedia(map), forKey: Key.albumMedia)
    }
}

// MARK: - Condition presets

/// One-click settings for how worn a record is. Writes the vinyl sound sliders.
enum VinylCondition: String, CaseIterable, Identifiable, Sendable {
    case mint, good, worn, thrift
    var id: String { rawValue }
    var label: String {
        switch self {
        case .mint: return "Mint"
        case .good: return "Good (Default)"
        case .worn: return "Well Played"
        case .thrift: return "Thrift Store Find"
        }
    }
    /// Surface noise, dust, rumble, crackle, warp, groove wear.
    var values: [String: Double] {
        typealias K = AnalogSettings.Key
        let v: (Double, Double, Double, Double, Double, Double)
        switch self {
        case .mint: v = (0.08, 0.04, 0.3, 0, 0.1, 0.1)
        case .good: v = (0.25, 0.15, 0.5, 0, 0.35, 0.25)
        case .worn: v = (0.45, 0.4, 0.6, 0.3, 0.55, 0.55)
        case .thrift: v = (0.7, 0.7, 0.75, 0.65, 0.8, 0.85)
        }
        return [K.surfaceNoise: v.0, K.dust: v.1, K.rumble: v.2, K.crackle: v.3, K.warp: v.4, K.grooveWear: v.5]
    }
    func apply(to defaults: UserDefaults = .standard) {
        for (key, value) in values { defaults.set(value, forKey: key) }
    }
    /// The preset the current settings match, if any.
    static func matching(_ settings: AnalogSettings) -> VinylCondition? {
        let current: [String: Double] = [AnalogSettings.Key.surfaceNoise: settings.surfaceNoise, AnalogSettings.Key.dust: settings.dust,
                                         AnalogSettings.Key.rumble: settings.rumble, AnalogSettings.Key.crackle: settings.crackle,
                                         AnalogSettings.Key.warp: settings.warp, AnalogSettings.Key.grooveWear: settings.grooveWear]
        return allCases.first { preset in preset.values.allSatisfy { abs((current[$0.key] ?? -1) - $0.value) < 0.005 } }
    }
}

/// One-click settings for how worn a tape (and the deck) is. Writes the cassette sound sliders.
enum CassetteCondition: String, CaseIterable, Identifiable, Sendable {
    case fresh, played, worn, dashboard
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fresh: return "Fresh from the Shrink-wrap"
        case .played: return "Played (Default)"
        case .worn: return "Worn Out"
        case .dashboard: return "Left on the Dashboard"
        }
    }
    /// Hiss, wow, flutter, saturation, dropouts, azimuth, tape age.
    var values: [String: Double] {
        typealias K = AnalogSettings.Key
        let v: (Double, Double, Double, Double, Double, Double, Double)
        switch self {
        case .fresh: v = (0.12, 0.04, 0.4, 0.4, 0, 0.1, 0)
        case .played: v = (0.2, 0.1, 0.5, 0.5, 0.1, 0.3, 0)
        case .worn: v = (0.35, 0.3, 0.6, 0.65, 0.35, 0.55, 0.4)
        case .dashboard: v = (0.45, 0.6, 0.8, 0.8, 0.55, 0.8, 0.65)
        }
        return [K.hiss: v.0, K.wowFlutter: v.1, K.flutter: v.2, K.saturation: v.3, K.dropouts: v.4, K.azimuth: v.5, K.tapeAge: v.6]
    }
    func apply(to defaults: UserDefaults = .standard) {
        for (key, value) in values { defaults.set(value, forKey: key) }
    }
    static func matching(_ settings: AnalogSettings) -> CassetteCondition? {
        typealias K = AnalogSettings.Key
        let current: [String: Double] = [K.hiss: settings.hiss, K.wowFlutter: settings.wowFlutter, K.flutter: settings.flutter,
                                         K.saturation: settings.saturation, K.dropouts: settings.dropouts,
                                         K.azimuth: settings.azimuth, K.tapeAge: settings.tapeAge]
        return allCases.first { preset in preset.values.allSatisfy { abs((current[$0.key] ?? -1) - $0.value) < 0.005 } }
    }
}

// MARK: - Parameters handed to the audio thread

struct AnalogFXParameters: Equatable, Sendable {
    /// Vinyl rumble and surface drag, 0…1.
    var surfaceNoise: Float = 0
    /// Vinyl clicks, pops and the once-a-turn scratch tick, 0…1.
    var dust: Float = 0
    var rotationSeconds: Double = VinylSpeed.rpm33.rotationSeconds
    /// Cassette hiss, 0…1.
    var hiss: Float = 0
    var tapeType: TapeType = .typeI
    /// Cassette wow and flutter, 0…1.
    var wowFlutter: Float = 0
    /// Tape saturation and high-frequency roll-off (1 for cassettes).
    var tapeColor: Float = 0
    /// The sound of a record on a turntable (1 for vinyl): the cartridge's tone, bass
    /// cut to mono and a little crosstalk, a trace of groove distortion, and the gentle
    /// once-a-turn pitch sway of a slightly warped, off-centre pressing.
    var vinylColor: Float = 0
    /// Whether noise should sound: playing, or paused with auto-mute off.
    var noiseOn = false
    var fadeSeconds: Double = AnalogSettings.Default.fadeSeconds
    /// Tape winding: signed multiple of play speed (+16 fast forward, −16 rewind), 0 when not.
    var windSpeed: Double = 0
    /// The record is held by hand; noise keeps going although the player is paused.
    var scratching = false

    // Finer control. Each scale is 1 for the standard sound.
    /// Turntable rumble, relative to the surface noise.
    var rumbleScale: Float = 1
    /// A fine, continuous crackle under the clicks, 0…1.
    var crackle: Float = 0
    /// How warped the record is (pitch sway once a turn).
    var warpScale: Float = 1
    /// Groove distortion, and past the standard amount (0…1) the treble a worn groove loses.
    var grooveWear: Float = 1
    var trebleWear: Float = 0
    /// Stereo kept above the mono bass (0 mono … 1 full).
    var stereoWidth: Float = 0.94
    var cartridge: Cartridge = .movingMagnet
    /// A 78: mono, narrow-band, noisier.
    var shellac = false
    /// The thump and tick when a record starts.
    var needleDrop = true
    /// Flutter relative to wow.
    var flutterScale: Float = 1
    /// How hard the tape saturates.
    var saturationScale: Float = 1
    /// How often worn oxide drops out, 0…1.
    var dropouts: Float = 0
    /// How far the head is off azimuth.
    var azimuthScale: Float = 1
    /// Treble lost to an old, stretched tape, 0…1.
    var tapeAge: Float = 0
    /// A faint echo of what played a second ago, bled through from the next layer of tape, 0…1.
    var printThrough: Float = 0
    var noiseReduction: NoiseReduction = .off
    /// Ground-loop hum, 0…1, and its mains frequency.
    var hum: Float = 0
    var humFrequency: Double = 60

    // Immersion.
    /// Playback runs this much faster than normal after this unit (the turntable's speed
    /// and pitch), so electrical hum is lowered to stay on the mains note.
    var transportRate: Double = 1
    /// Distortion added toward the end of a record side, 0…1 (already scaled by how far in).
    var innerGroove: Float = 0
    /// The stylus is in the locked run-out groove: a thump every turn.
    var runout = false
    /// Cassette capstan motor and mechanism, 0…1.
    var transportNoise: Float = 0
    /// Bumped each time the cassette turns to its other side (auto-reverse clunk).
    var sideFlips = 0
    // 8-track.
    /// Another program bleeding through, 0…1.
    var crosstalk: Float = 0
    /// The head wandering between tracks, 0…1.
    var trackWander: Float = 0
    /// Occasional chirps from the pinch roller and pad, 0…1.
    var squeal: Float = 0
    /// Bumped each time the cartridge changes program (the ka-chunk).
    var programChanges = 0
    // Compact Disc.
    /// CD effects on (1) for a CD.
    var cdColor: Float = 0
    var cdDrive: Float = 0
    var cdScratches: Float = 0
    var cdAntiSkip = false
    var cdConverter: CDConverter = .modern
    var cdMegaBass = false
    var cdPreEmphasis = false
    /// Bumped when the disc starts spinning (and when a new disc goes in the tray).
    var cdSpinUps = 0
    var cdTrayLoads = 0
    /// Bumped when the laser seeks (a track skip or a jump within one).
    var cdSeeks = 0

    /// How much faster than playing the tape winds.
    static let windSpeed = 16.0

    /// The player's volume isn't part of this: it is applied after the emulation (see
    /// GaplessAudioPlayer.updateVolume), so every sound here follows it like the music does.
    /// `recordSpeed` is the speed the record was cut at (the turntable's own speed when
    /// not given); `sidePosition` is how far through the record side playback is (0…1);
    /// `runningOut` is the stylus sitting in the run-out groove after the last track.
    static func make(settings: AnalogSettings, media: PhysicalMedia, playing: Bool,
                     windSpeed: Double = 0, scratching: Bool = false, recordSpeed: VinylSpeed? = nil,
                     sidePosition: Double = 0, runningOut: Bool = false, sideFlips: Int = 0,
                     programChanges: Int = 0, cdSpinUps: Int = 0, cdTrayLoads: Int = 0,
                     cdSeeks: Int = 0) -> AnalogFXParameters {
        var p = AnalogFXParameters()
        let record = recordSpeed ?? settings.speed
        p.scratching = scratching
        p.windSpeed = settings.enabled ? windSpeed : 0
        p.rotationSeconds = record.rotationSeconds
        p.tapeType = settings.tapeType
        p.fadeSeconds = max(0.02, min(3, settings.fadeSeconds))
        let runout = runningOut && settings.runout && media == .vinyl
        p.noiseOn = playing || scratching || runout || !settings.autoMute
        guard settings.enabled else { return p }
        func unit(_ v: Double) -> Float { Float(max(0, min(1, v))) }
        /// A sound slider (up to 200 %), times the overall intensity.
        let intensity = max(0, min(3, settings.intensity.isFinite ? settings.intensity : 1))
        func amount(_ v: Double) -> Float { Float(max(0, min(AnalogSettings.Default.sliderMax, v)) * intensity) }
        func scale(_ v: Double, standard: Double) -> Float { Float(max(0, min(AnalogSettings.Default.sliderMax, v)) / standard) }
        p.transportRate = settings.transportRate(media: media, recordSpeed: record)
        switch media {
        case .vinyl:
            p.surfaceNoise = amount(settings.surfaceNoise)
            p.dust = amount(settings.dust)
            p.vinylColor = 1
            p.rumbleScale = scale(settings.rumble, standard: AnalogSettings.Default.rumble)
            p.crackle = amount(settings.crackle)
            p.warpScale = scale(settings.warp, standard: AnalogSettings.Default.warp) * Float(intensity)
            p.grooveWear = scale(settings.grooveWear, standard: AnalogSettings.Default.grooveWear)
            p.trebleWear = unit((settings.grooveWear - AnalogSettings.Default.grooveWear) / (1 - AnalogSettings.Default.grooveWear))
            p.stereoWidth = unit(settings.stereoWidth)
            p.cartridge = settings.cartridge
            p.shellac = record == .rpm78
            p.needleDrop = settings.needleDrop
            p.hum = amount(settings.hum)
            // Inner-groove distortion grows over the last part of a side.
            let late = max(0, min(1, (sidePosition - 0.5) / 0.5))
            p.innerGroove = Float(late * late) * amount(settings.innerGroove)
            p.runout = runout
        case .cassette:
            p.hiss = amount(settings.hiss)
            p.wowFlutter = amount(settings.wowFlutter)
            p.tapeColor = 1
            p.flutterScale = scale(settings.flutter, standard: AnalogSettings.Default.flutter)
            p.saturationScale = scale(settings.saturation, standard: AnalogSettings.Default.saturation)
            p.dropouts = amount(settings.dropouts)
            p.azimuthScale = scale(settings.azimuth, standard: AnalogSettings.Default.azimuth)
            p.tapeAge = unit(settings.tapeAge)
            p.printThrough = amount(settings.printThrough)
            p.noiseReduction = settings.noiseReduction
            p.hum = amount(settings.hum)
            p.transportNoise = amount(settings.transportNoise)
            p.sideFlips = settings.autoReverse ? sideFlips : 0
        case .eightTrack:
            // 3¾ ips on a quarter of the tape's width: hissier, wobblier and duller than a
            // cassette, with the next program bleeding through.
            p.hiss = amount(settings.eightHiss)
            p.wowFlutter = amount(settings.eightWow)
            p.tapeColor = 1
            p.tapeType = .typeI
            p.flutterScale = 1.4
            p.saturationScale = scale(settings.saturation, standard: AnalogSettings.Default.saturation) * 1.2
            p.dropouts = amount(settings.dropouts) * 1.5
            p.azimuthScale = 1.5
            p.tapeAge = max(0.35, unit(settings.tapeAge))
            p.hum = amount(settings.hum)
            p.transportNoise = amount(settings.transportNoise) * 1.3
            p.crosstalk = amount(settings.crosstalk)
            p.trackWander = amount(settings.trackWander)
            p.squeal = amount(settings.squeal)
            p.programChanges = settings.programChange ? programChanges : 0
        case .cd:
            guard settings.cdEnabled else { break }
            p.cdColor = 1
            p.cdDrive = amount(settings.cdDrive)
            p.cdScratches = amount(settings.cdScratches)
            p.cdAntiSkip = settings.cdAntiSkip
            p.cdConverter = settings.cdConverter
            p.cdMegaBass = settings.cdMegaBass
            p.cdPreEmphasis = settings.cdPreEmphasis
            if settings.cdMechanics {
                p.cdSpinUps = cdSpinUps; p.cdTrayLoads = cdTrayLoads; p.cdSeeks = cdSeeks
            }
            p.hum = amount(settings.hum)
        case .auto:
            break
        }
        p.humFrequency = settings.humFrequency.hertz
        return p
    }

    var isActive: Bool { surfaceNoise > 0 || dust > 0 || hiss > 0 || wowFlutter > 0 || tapeColor > 0 || vinylColor > 0 || cdColor > 0 }
}

/// What the vinyl / cassette indicator in the player shows.
struct AnalogFXStatus: Equatable, Sendable {
    /// Vinyl or cassette (never CD or auto).
    var media: PhysicalMedia
    /// The emulation is switched on (Settings ▸ Analog Emulation, or the indicator itself).
    var enabled: Bool
    /// Its sound is in the output right now: noise playing (or scratching, or winding)
    /// and the player not muted or at zero volume.
    var sounding: Bool
    /// Vinyl: the speed the record was cut at, so the turntable's selector can show a mismatch.
    var recordSpeed: VinylSpeed? = nil
    /// The speed playback runs at (1 normal), from the selector and pitch fader.
    var rate: Double = 1

    /// nil when there's nothing to show: no track, or a CD.
    static func make(media: PhysicalMedia, settings: AnalogSettings, parameters: AnalogFXParameters,
                     hasTrack: Bool, audible: Bool, recordSpeed: VinylSpeed? = nil, rate: Double = 1) -> AnalogFXStatus? {
        guard hasTrack, media != .auto else { return nil }
        // A CD only shows when its effects are on: otherwise it is just the music.
        if media == .cd && !(settings.enabled && settings.cdEnabled) { return nil }
        let on = settings.enabled && parameters.isActive
        let making = parameters.noiseOn || parameters.windSpeed != 0 || parameters.scratching
        return AnalogFXStatus(media: media, enabled: settings.enabled, sounding: on && making && audible,
                              recordSpeed: media == .vinyl ? recordSpeed : nil, rate: rate)
    }
}

// MARK: - DSP

/// Decoded music just after where the record was grabbed. Made on the main side; the
/// audio thread only reads it.
final class ScratchFuture: @unchecked Sendable {
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    let count: Int

    init(left: [Float], right: [Float]) {
        count = min(left.count, right.count)
        self.left = .allocate(capacity: max(1, count))
        self.right = .allocate(capacity: max(1, count))
        let n = count
        left.withUnsafeBufferPointer { if let from = $0.baseAddress, n > 0 { self.left.initialize(from: from, count: n) } }
        right.withUnsafeBufferPointer { if let from = $0.baseAddress, n > 0 { self.right.initialize(from: from, count: n) } }
    }

    deinit { left.deallocate(); right.deallocate() }
}

/// Where the hand holds the record (see AnalogDSP.setScratch).
struct ScratchControl: Equatable, Sendable {
    var active = false
    var offsetSeconds = 0.0
    /// Scrub tape past a head (muffled when slow, hiss) instead of a stylus in a groove.
    var tape = false
    /// How fast the music was moving when grabbed (1 while playing): the hand brakes it.
    var fromSpeed = 0.0
}

/// A transposed direct form II biquad (RBJ cookbook coefficients).
struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    private var z1: Float = 0, z2: Float = 0

    enum Kind { case lowPass, highPass, bandPass, peaking(db: Double) }

    init() {}
    init(_ kind: Kind, frequency: Double, q: Double, sampleRate: Double) { set(kind, frequency: frequency, q: q, sampleRate: sampleRate) }

    mutating func set(_ kind: Kind, frequency: Double, q: Double, sampleRate: Double) {
        let w0 = 2 * Double.pi * min(frequency, sampleRate * 0.49) / sampleRate
        let cw = cos(w0), alpha = sin(w0) / (2 * q)
        let c: (Double, Double, Double, Double, Double, Double)
        switch kind {
        case .lowPass: c = ((1 - cw) / 2, 1 - cw, (1 - cw) / 2, 1 + alpha, -2 * cw, 1 - alpha)
        case .highPass: c = ((1 + cw) / 2, -(1 + cw), (1 + cw) / 2, 1 + alpha, -2 * cw, 1 - alpha)
        case .bandPass: c = (alpha, 0, -alpha, 1 + alpha, -2 * cw, 1 - alpha)
        case .peaking(let db):
            let a = pow(10, db / 40)
            c = (1 + alpha * a, -2 * cw, 1 - alpha * a, 1 + alpha / a, -2 * cw, 1 - alpha / a)
        }
        b0 = Float(c.0 / c.3); b1 = Float(c.1 / c.3); b2 = Float(c.2 / c.3)
        a1 = Float(c.4 / c.3); a2 = Float(c.5 / c.3)
    }

    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// xorshift64* noise; allocation- and lock-free for the render thread.
struct NoiseSource {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    /// Uniform in [0, 1).
    @inline(__always) mutating func unit() -> Float {
        state ^= state >> 12; state ^= state << 25; state ^= state >> 27
        return Float((state &* 2685821657736338717) >> 40) / Float(1 << 24)
    }
    /// Uniform in [-1, 1).
    @inline(__always) mutating func bipolar() -> Float { unit() * 2 - 1 }
    /// Roughly Gaussian (sum of three uniforms), unit variance.
    @inline(__always) mutating func gaussian() -> Float { (bipolar() + bipolar() + bipolar()) }
}

/// The analog playback chain, run on the render thread: wow and flutter (a modulated
/// delay), tape saturation and roll-off, then vinyl surface noise, clicks and the
/// scratch tick, or tape hiss, mixed on top. Every amount glides, so changes never click.
final class AnalogDSP {
    private(set) var sampleRate: Double
    private(set) var parameters = AnalogFXParameters()

    // Smoothed amounts.
    private var surface: Float = 0, dust: Float = 0, hiss: Float = 0, wow: Float = 0, color: Float = 0
    private var vinyl: Float = 0

    // Tape: the playback head's low-frequency bump, treble that saturates first
    // (emphasised into the tape, de-emphasised after), a head slightly off azimuth, and
    // now and then a dropout where the oxide is worn.
    private var headBump = (Biquad(), Biquad()), tapeSubsonic = (Biquad(), Biquad())
    private var preEmphasis = (Biquad(), Biquad()), deEmphasis = (Biquad(), Biquad())
    private var rollOffType: TapeType?
    private var rollOffAge: Float = 0
    private var azimuth = 0.0
    private var dropoutPhase = 0.0, dropoutStep = 0.0
    private var dropoutDepth: (Float, Float) = (0, 0)
    private var dropoutLow: (Float, Float) = (0, 0), dropoutCoefficient: Float = 0

    // Vinyl: pickup tone, mono bass, groove distortion and the warp.
    private var cartridgeBass = Biquad(), cartridgePresence = (Biquad(), Biquad()), cartridgeTop = (Biquad(), Biquad())
    private var sideHighPass = Biquad()
    /// The cartridge, wear and 78 the tone filters are set for.
    private var toneKey: (Cartridge, Float, Bool)?
    // Fine crackle: tiny impulses through a band-pass, panned at random.
    private var crackleBand = (Biquad(), Biquad())
    // Mains hum.
    private var humPhase = 0.0
    // Cassette mechanism: capstan motor whine and the transport's rumble.
    private var motorPhase = 0.0, motorWobble = 0.0
    private var mechanismBand = (Biquad(), Biquad())
    // Auto-reverse: the music drops out while the head turns over.
    private var flipRemaining = 0, flipLength = 1
    // 8-track: the other program bleeding through, the head wandering, chirps.
    private var crossBand = Biquad(), crossLow = Biquad()
    private var wander = 0.0, wanderCounter = 0
    private var chirpLevel: Float = 0, chirpPhase = 0.0, chirpPitch = 2_800.0, chirpDecay: Float = 0
    // Compact Disc: converter filters, Mega Bass, undecoded emphasis.
    private var cdFilter = (Biquad(), Biquad(), Biquad(), Biquad())
    private var megaBass = (Biquad(), Biquad()), emphasis = (Biquad(), Biquad())
    // The drive: spindle whine and the laser's servo.
    private var spindlePhase = 0.0, servoBand = Biquad()
    // Spin-up (and the tray), laser seeks.
    private var spinRemaining = 0, spinLength = 1, spinPhase = 0.0
    private var seekRemaining = 0, seekLength = 1, seekBand = Biquad()
    // Skips on a scratched disc: a stutter replays a bit of the past; a read error holds
    // samples (the player concealing what it can't read); anti-skip just drops out.
    private enum CDError { case none, stutter, glitch, dropout }
    private var cdError = CDError.none
    private var errorRemaining = 0, errorTotal = 0
    private var stutterStart = 0, stutterLength = 1, stutterPosition = 0
    private var holdEvery = 8, holdCounter = 0, heldL: Float = 0, heldR: Float = 0
    // Print-through echo, one-pole low-passed.
    private var printLow: (Float, Float) = (0, 0), printCoefficient: Float = 0
    // Noise reduction "breathing": a follower of the music's level.
    private var musicLevel: Float = 0, musicLevelCoefficient: Float = 0
    private var grooveDC: (Float, Float) = (0, 0)
    private var warpPhase = 0.0
    /// Pitch sway of a warped record: ±0.07 % once a turn, a little twice a turn.
    static let warpDepth = 0.0007
    /// The noise fade (0 silent … 1 full), ramped over the fade time.
    private(set) var noiseEnvelope: Float = 0
    private var smoothing: Float = 0

    // Modulated delay line (wow and flutter).
    private static let delayLength = 4096
    private var delay: UnsafeMutablePointer<Float>
    private var writeIndex = 0
    private var baseDelay: Float = 0
    private var wowPhase = 0.0, wowRate = 0.9
    private var flutterPhases: (Double, Double, Double) = (0, 1.7, 4.1)
    private var flutterRates: (Double, Double, Double) = (6.3, 8.9, 11.2)
    private var modulationCounter = 0

    // Tape tone.
    private var tapeLowPass = (Biquad(), Biquad())
    private var hissHighPass = (Biquad(), Biquad())
    private var hissPresence = (Biquad(), Biquad())
    private var hissTapeType: TapeType?

    // Vinyl noise.
    private var rumble = Biquad()
    private var dragHighPass = (Biquad(), Biquad())
    private var dragLowPass = (Biquad(), Biquad())
    private var rotationPhase = 0.0
    private var noise = NoiseSource(seed: 0x5EED_C0FF_EE12_3457)

    private struct Click {
        var amplitude: Float = 0
        var decay: Float = 0
        var left: Float = 1, right: Float = 1
        var first = true
    }
    private var clicks = [Click](repeating: Click(), count: 12)
    private var nextClick = 0
    private var scratchSeed: UInt64 = 0xC1C4_0000_1234_ABCD
    private var scratchNoise = NoiseSource(seed: 1)
    private var scratch = Click()
    /// Needle-drop thump: a decaying low sine.
    private var thumpAmplitude: Float = 0, thumpDecay: Float = 0, thumpPhase: Float = 0

    // Scratching: the last ~11 s of music, read back at the hand's speed.
    static let historyLength = 1 << 19
    private let historyMask = (1 << 19) - 1
    private var historyL: UnsafeMutablePointer<Float>, historyR: UnsafeMutablePointer<Float>
    private var historyWrite = 0, historyCount = 0
    private(set) var scratchActive = false
    /// Frames from where the record was grabbed (negative is back): where the hand
    /// wants it, and where it is.
    private var scratchTarget = 0.0
    private(set) var scratchPosition = 0.0
    /// The newest history sample when the record was grabbed (history stops while held).
    private var scratchGrab = 0
    /// Music just ahead of the grab, so the record can be pushed forward as well.
    var scratchFuture: ScratchFuture?
    private var scratchGain: Float = 0, scratchFadeStep: Float = 0
    /// The record follows the hand like a critically damped spring, so the coarse steps
    /// of a mouse turn into a smooth speed. Speed 1 is normal playback.
    private var scratchOmega = 0.0
    private(set) var scratchVelocity = 0.0
    private var scratchLimits = (0.0, 0.0)
    private var scratchTape = false
    /// The sound of the hand on the record: how loud the pickup is at this speed (a
    /// magnetic cartridge, like a tape head, puts out more the faster it moves), a
    /// low-pass that follows the speed, and the needle's grit.
    private var scratchLevel: Float = 0, scratchLevelStep: Float = 0
    private var scratchTone: (Float, Float, Float, Float) = (0, 0, 0, 0)
    private var scratchToneCoefficient: Float = 1
    private var scratchCounter = 0
    private var scratchGrit = Biquad(), scratchRub = Biquad()
    private var scratchCrackle: Float = 0, scratchCrackleDecay: Float = 0
    private var scratchDirection = 0.0, scratchPeak = 0.0
    private var scratchDC: (Float, Float, Float, Float) = (0, 0, 0, 0)

    // Tape winding.
    private var windTarget: Float = 0, windLevel: Float = 0, windRise: Float = 0, windFall: Float = 0
    private var windMotorPhase = 0.0, windReelPhase = 0.0, windCounter = 0
    private var windBand = Biquad()
    private var windAir = Biquad()
    private var windReelPhase2 = 0.0
    private var windWobble = 0.0, windColour = 1.0
    private var windSwell: Float = 1
    private var windSqueal: Float = 0, windSquealDecay: Float = 0, windSquealLevel: Float = 0
    private var windSquealPitch = 3_000.0, windSquealPhase = 0.0
    /// Each wind sounds a little different: its own motor note, tape colour, reel
    /// imbalance, how often it ticks and how likely it is to squeal.
    private struct WindCharacter {
        var motor = 50.0, colour = 1.0, reelRatio = 1.0
        var imbalance: Float = 0.35, ticks: Float = 1
        var squeal = 0.15
    }
    private var windCharacter = WindCharacter()

    // Level calibration: each noise at 100 % (the player volume is applied after this unit).
    static let rumbleGain: Float = 0.22       // ≈ −40 dBFS RMS, 20–40 Hz
    static let dragGain: Float = 0.022        // ≈ −40 dBFS RMS surface friction
    static let hissGain: Float = 0.0077       // ≈ −40 dBFS RMS for Type I
    static let clicksPerSecondAtFull: Float = 5   // 300 a minute

    init(sampleRate: Double = 48_000) {
        self.sampleRate = sampleRate
        delay = .allocate(capacity: Self.delayLength * 2)
        delay.initialize(repeating: 0, count: Self.delayLength * 2)
        historyL = .allocate(capacity: Self.historyLength)
        historyL.initialize(repeating: 0, count: Self.historyLength)
        historyR = .allocate(capacity: Self.historyLength)
        historyR.initialize(repeating: 0, count: Self.historyLength)
        configure(sampleRate: sampleRate)
    }

    deinit { delay.deallocate(); historyL.deallocate(); historyR.deallocate() }

    /// Call off the render thread (from allocateRenderResources).
    func configure(sampleRate: Double) {
        self.sampleRate = sampleRate
        smoothing = Float(1 - exp(-1 / (0.05 * sampleRate)))
        baseDelay = Float(0.004 * sampleRate)
        delay.update(repeating: 0, count: Self.delayLength * 2)
        writeIndex = 0
        historyL.update(repeating: 0, count: Self.historyLength)
        historyR.update(repeating: 0, count: Self.historyLength)
        historyWrite = 0; historyCount = 0
        scratchFadeStep = Float(1 / (0.005 * sampleRate))
        scratchOmega = 1 / (0.006 * sampleRate)
        scratchLevelStep = Float(1 - exp(-1 / (0.0015 * sampleRate)))
        scratchCrackleDecay = Float(exp(-1 / (0.0004 * sampleRate)))
        scratchGrit = Biquad(.bandPass, frequency: 2_500, q: 0.8, sampleRate: sampleRate)
        scratchRub = Biquad(.highPass, frequency: 2_000, q: 0.7, sampleRate: sampleRate)
        windRise = Float(1 - exp(-1 / (0.35 * sampleRate)))
        windFall = Float(1 - exp(-1 / (0.2 * sampleRate)))
        windBand = Biquad(.bandPass, frequency: 500, q: 1.4, sampleRate: sampleRate)
        windAir = Biquad(.highPass, frequency: 6_000, q: 0.7, sampleRate: sampleRate)
        tapeLowPass = (Biquad(.lowPass, frequency: 15_000, q: 0.6, sampleRate: sampleRate),
                       Biquad(.lowPass, frequency: 15_000, q: 0.6, sampleRate: sampleRate))
        headBump = (Biquad(.peaking(db: 1.8), frequency: 65, q: 1.4, sampleRate: sampleRate),
                    Biquad(.peaking(db: 1.8), frequency: 65, q: 1.4, sampleRate: sampleRate))
        tapeSubsonic = (Biquad(.highPass, frequency: 28, q: 0.7, sampleRate: sampleRate),
                        Biquad(.highPass, frequency: 28, q: 0.7, sampleRate: sampleRate))
        preEmphasis = (Biquad(.peaking(db: 6), frequency: 6_000, q: 0.5, sampleRate: sampleRate),
                       Biquad(.peaking(db: 6), frequency: 6_000, q: 0.5, sampleRate: sampleRate))
        deEmphasis = (Biquad(.peaking(db: -6), frequency: 6_000, q: 0.5, sampleRate: sampleRate),
                      Biquad(.peaking(db: -6), frequency: 6_000, q: 0.5, sampleRate: sampleRate))
        rollOffType = nil
        azimuth = 0.00006 * sampleRate
        dropoutCoefficient = Float(1 - exp(-2 * Double.pi * 2_000 / sampleRate))
        cartridgeBass = Biquad(.peaking(db: 1.2), frequency: 110, q: 0.7, sampleRate: sampleRate)
        cartridgePresence = (Biquad(.peaking(db: 1.5), frequency: 11_000, q: 1.2, sampleRate: sampleRate),
                             Biquad(.peaking(db: 1.5), frequency: 11_000, q: 1.2, sampleRate: sampleRate))
        cartridgeTop = (Biquad(.lowPass, frequency: 18_500, q: 0.7, sampleRate: sampleRate),
                        Biquad(.lowPass, frequency: 18_500, q: 0.7, sampleRate: sampleRate))
        sideHighPass = Biquad(.highPass, frequency: 150, q: 0.7, sampleRate: sampleRate)
        hissHighPass = (Biquad(.highPass, frequency: 1_800, q: 0.6, sampleRate: sampleRate),
                        Biquad(.highPass, frequency: 1_800, q: 0.6, sampleRate: sampleRate))
        hissTapeType = nil
        updateHissContour(parameters.tapeType)
        rumble = Biquad(.bandPass, frequency: 30, q: 0.9, sampleRate: sampleRate)
        crackleBand = (Biquad(.bandPass, frequency: 3_500, q: 0.7, sampleRate: sampleRate),
                       Biquad(.bandPass, frequency: 3_500, q: 0.7, sampleRate: sampleRate))
        printCoefficient = Float(1 - exp(-2 * Double.pi * 4_000 / sampleRate))
        cdFilter = (Biquad(.lowPass, frequency: 18_500, q: 1.3, sampleRate: sampleRate),
                    Biquad(.lowPass, frequency: 18_500, q: 1.3, sampleRate: sampleRate),
                    Biquad(.lowPass, frequency: 19_500, q: 0.6, sampleRate: sampleRate),
                    Biquad(.lowPass, frequency: 19_500, q: 0.6, sampleRate: sampleRate))
        megaBass = (Biquad(.peaking(db: 9), frequency: 70, q: 0.7, sampleRate: sampleRate),
                    Biquad(.peaking(db: 9), frequency: 70, q: 0.7, sampleRate: sampleRate))
        emphasis = (Biquad(.peaking(db: 7), frequency: 10_000, q: 0.6, sampleRate: sampleRate),
                    Biquad(.peaking(db: 7), frequency: 10_000, q: 0.6, sampleRate: sampleRate))
        servoBand = Biquad(.bandPass, frequency: 3_200, q: 1.5, sampleRate: sampleRate)
        seekBand = Biquad(.bandPass, frequency: 2_600, q: 2.5, sampleRate: sampleRate)
        crossBand = Biquad(.highPass, frequency: 250, q: 0.7, sampleRate: sampleRate)
        crossLow = Biquad(.lowPass, frequency: 3_500, q: 0.7, sampleRate: sampleRate)
        mechanismBand = (Biquad(.bandPass, frequency: 260, q: 1.2, sampleRate: sampleRate),
                         Biquad(.bandPass, frequency: 310, q: 1.2, sampleRate: sampleRate))
        musicLevelCoefficient = Float(1 - exp(-1 / (0.04 * sampleRate)))
        toneKey = nil
        updateTone(parameters)
        dragHighPass = (Biquad(.highPass, frequency: 350, q: 0.7, sampleRate: sampleRate),
                        Biquad(.highPass, frequency: 350, q: 0.7, sampleRate: sampleRate))
        dragLowPass = (Biquad(.lowPass, frequency: 5_000, q: 0.7, sampleRate: sampleRate),
                       Biquad(.lowPass, frequency: 5_000, q: 0.7, sampleRate: sampleRate))
    }

    private func updateHissContour(_ type: TapeType) {
        guard type != hissTapeType else { return }
        hissTapeType = type
        let peak = Biquad(.peaking(db: type.hissPresenceDB), frequency: 8_500, q: 0.8, sampleRate: sampleRate)
        hissPresence.0.b0 = peak.b0; hissPresence.0.b1 = peak.b1; hissPresence.0.b2 = peak.b2
        hissPresence.0.a1 = peak.a1; hissPresence.0.a2 = peak.a2
        hissPresence.1.b0 = peak.b0; hissPresence.1.b1 = peak.b1; hissPresence.1.b2 = peak.b2
        hissPresence.1.a1 = peak.a1; hissPresence.1.a2 = peak.a2
    }

    /// Points the tape roll-off and the cartridge's filters at the settings, when they change.
    private func updateTone(_ next: AnalogFXParameters) {
        let key = (next.cartridge, next.trebleWear, next.shellac)
        if let toneKey, toneKey.0 == key.0, toneKey.1 == key.1, toneKey.2 == key.2 { return }
        toneKey = key
        let c = next.cartridge
        var top = c.topCutoff * (1 - 0.55 * Double(next.trebleWear))
        if next.shellac { top = min(top, 6_000) }
        cartridgeBass.set(.peaking(db: c.bassDB), frequency: 110, q: 0.7, sampleRate: sampleRate)
        cartridgePresence.0.set(.peaking(db: c.presence.db), frequency: c.presence.frequency, q: c.presence.q, sampleRate: sampleRate)
        cartridgePresence.1.set(.peaking(db: c.presence.db), frequency: c.presence.frequency, q: c.presence.q, sampleRate: sampleRate)
        cartridgeTop.0.set(.lowPass, frequency: top, q: 0.7, sampleRate: sampleRate)
        cartridgeTop.1.set(.lowPass, frequency: top, q: 0.7, sampleRate: sampleRate)
    }

    /// Takes new settings. Real-time safe (no allocation).
    func apply(_ next: AnalogFXParameters) {
        let wasOn = parameters.noiseOn
        let wasWinding = parameters.windSpeed
        let wasFlips = parameters.sideFlips
        let wasPrograms = parameters.programChanges
        let wasSpins = parameters.cdSpinUps, wasTray = parameters.cdTrayLoads, wasSeeks = parameters.cdSeeks
        parameters = next
        windTarget = Float(min(1, abs(next.windSpeed) / AnalogFXParameters.windSpeed))
        // The transport's buttons latch and release with a clunk.
        if wasWinding == 0 && next.windSpeed != 0 || wasWinding * next.windSpeed < 0 {
            // A new wind: roll its character.
            windCharacter = WindCharacter(motor: 42 + 22 * Double(noise.unit()), colour: 0.8 + 0.45 * Double(noise.unit()),
                                          reelRatio: 0.8 + 0.4 * Double(noise.unit()), imbalance: 0.15 + 0.4 * noise.unit(),
                                          ticks: 0.4 + 1.2 * noise.unit(), squeal: 0.05 + 0.35 * Double(noise.unit()))
            windSqueal = 0
        }
        if (wasWinding == 0) != (next.windSpeed == 0) || wasWinding * next.windSpeed < 0 {
            thumpAmplitude = 0.08
            thumpDecay = Float(exp(-1 / (0.02 * sampleRate)))
            thumpPhase = 0
            trigger(amplitude: 0.12, decayMs: 4, pan: -0.2)
        }
        updateHissContour(next.tapeType)
        if rollOffType != next.tapeType || rollOffAge != next.tapeAge {
            rollOffType = next.tapeType; rollOffAge = next.tapeAge
            // An old tape loses up to half its top end.
            let rollOff = next.tapeType.rollOff * (1 - 0.5 * Double(next.tapeAge))
            tapeLowPass.0.set(.lowPass, frequency: rollOff, q: 0.6, sampleRate: sampleRate)
            tapeLowPass.1.set(.lowPass, frequency: rollOff, q: 0.6, sampleRate: sampleRate)
        }
        updateTone(next)
        // The cassette turns over to side B: a clunk, and the music drops out a moment.
        if next.sideFlips != wasFlips && next.sideFlips != 0 && next.tapeColor > 0 {
            thumpAmplitude = 0.09
            thumpDecay = Float(exp(-1 / (0.025 * sampleRate)))
            thumpPhase = 0
            trigger(amplitude: 0.14, decayMs: 5, pan: 0.15)
            trigger(amplitude: 0.06, decayMs: 2, pan: -0.3)
            flipLength = Int(0.45 * sampleRate); flipRemaining = flipLength
        }
        // An 8-track changing program: the foil splice ticks past the sensor, the
        // solenoid throws the head over with a ka-chunk, and the music is gone a moment.
        if next.programChanges != wasPrograms && next.programChanges != 0 && next.tapeColor > 0 {
            trigger(amplitude: 0.05, decayMs: 1, pan: 0.4)
            thumpAmplitude = 0.14
            thumpDecay = Float(exp(-1 / (0.04 * sampleRate)))
            thumpPhase = 0
            trigger(amplitude: 0.2, decayMs: 6, pan: -0.1)
            trigger(amplitude: 0.09, decayMs: 3, pan: 0.2)
            flipLength = Int(0.8 * sampleRate); flipRemaining = flipLength
        }
        // A CD: the tray pulls in with a clunk, the disc spins up with a rising whine
        // and the laser focuses with a couple of ticks; a seek is a quick servo buzz.
        if next.cdColor > 0 {
            if next.cdTrayLoads != wasTray && next.cdTrayLoads != 0 {
                thumpAmplitude = 0.07
                thumpDecay = Float(exp(-1 / (0.03 * sampleRate)))
                thumpPhase = 0
                trigger(amplitude: 0.09, decayMs: 4, pan: 0)
            }
            if next.cdSpinUps != wasSpins && next.cdSpinUps != 0 {
                spinLength = Int(1.1 * sampleRate); spinRemaining = spinLength
                trigger(amplitude: 0.02, decayMs: 0.8, pan: 0.1)
            }
            if next.cdSeeks != wasSeeks && next.cdSeeks != 0 {
                seekLength = Int(0.14 * sampleRate); seekRemaining = seekLength
                trigger(amplitude: 0.015, decayMs: 0.6, pan: -0.1)
            }
        }
        // The arm lifting when a record stops.
        if next.needleDrop && wasOn && !next.noiseOn && next.vinylColor > 0 {
            trigger(amplitude: 0.025 + 0.04 * min(1, next.dust), decayMs: 1.5, pan: 0)
        }
        // Needle drop when a record starts playing.
        if next.needleDrop && next.noiseOn && !wasOn && (next.surfaceNoise > 0 || next.dust > 0) {
            thumpAmplitude = 0.04 + 0.08 * max(next.surfaceNoise, next.dust)
            thumpDecay = Float(exp(-1 / (0.03 * sampleRate)))
            thumpPhase = 0
            trigger(amplitude: 0.05 + 0.1 * next.dust, decayMs: 2.5, pan: 0)
        }
    }

    /// Grab (or move, or let go of) the record. `offsetSeconds` is where the hand has
    /// moved it, relative to where it was grabbed: negative is backwards. It can't go
    /// past the newest music or further back than the history holds.
    func setScratch(_ control: ScratchControl) {
        if control.active && !scratchActive {
            scratchPosition = 0; scratchDC = (0, 0, 0, 0)
            scratchVelocity = min(2, max(0, control.fromSpeed.isFinite ? control.fromSpeed : 0))
            scratchLevel = Float(scratchVelocity)
            scratchTone = (0, 0, 0, 0)
            scratchDirection = 0; scratchPeak = 0; scratchCounter = 0
            scratchGrab = (historyWrite - 1) & historyMask
        }
        scratchActive = control.active
        guard control.active else { return }
        scratchTape = control.tape
        let wanted = control.offsetSeconds * sampleRate
        let back = -Double(max(0, historyCount - 4))
        let ahead = Double(max(0, (scratchFuture?.count ?? 0) - 3))
        scratchLimits = (back, max(ahead, 0))
        scratchTarget = min(max(back, wanted.isFinite ? wanted : 0), ahead)
    }

    /// One sample `i` frames from the grab: the past from history, the future (when
    /// decoded) beyond it.
    @inline(__always) private func scratchSample(_ i: Int) -> (Float, Float) {
        if i <= 0 {
            let index = (scratchGrab + i) & historyMask
            return (historyL[index], historyR[index])
        }
        if let future = scratchFuture, future.count > 0 {
            let j = min(i - 1, future.count - 1)
            return (future.left[j], future.right[j])
        }
        return (historyL[scratchGrab], historyR[scratchGrab])
    }

    /// Wow and flutter as pitch deviations at full wear: wow 0.05–0.15 %, flutter 0.02–0.08 %.
    static func wowDepth(_ amount: Float) -> Double {
        amount <= 0 ? 0 : (0.0005 + 0.001 * Double(amount)) * min(1, Double(amount) * 10)
    }
    static func flutterDepth(_ amount: Float) -> Double {
        amount <= 0 ? 0 : (0.0002 + 0.0006 * Double(amount)) * min(1, Double(amount) * 10)
    }

    private func trigger(amplitude: Float, decayMs: Float, pan: Float) {
        var click = Click()
        click.amplitude = amplitude
        click.decay = Float(exp(-1 / (Double(decayMs) * 0.001 * sampleRate)))
        click.left = min(1, 1 - pan * 0.7)
        click.right = min(1, 1 + pan * 0.7)
        clicks[nextClick] = click
        nextClick = (nextClick + 1) % clicks.count
    }

    @inline(__always) private func render(_ click: inout Click, noise: inout NoiseSource) -> Float {
        guard click.amplitude > 0.00001 else { return 0 }
        // A Dirac-like spike, then exponentially decaying crackle.
        let s = click.first ? click.amplitude : click.amplitude * noise.bipolar()
        click.first = false
        click.amplitude *= click.decay
        return s
    }

    /// Processes non-interleaved stereo in place.
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let p = parameters
        let k = smoothing
        let fadeStep = Float(1 / (max(0.02, p.noiseOn ? min(p.fadeSeconds, 0.25) : p.fadeSeconds) * sampleRate))
        let envelopeTarget: Float = p.noiseOn ? 1 : 0
        let clickChance = Self.clicksPerSecondAtFull * p.dust / Float(sampleRate)
        let rotationStep = 1 / (p.rotationSeconds * sampleRate)
        let mask = Self.delayLength - 1
        let delayL = delay, delayR = delay + Self.delayLength
        let saturation = max(0.05, p.tapeType.saturation * p.saturationScale)
        let crackleChance = (60 + 900 * p.crackle) / Float(sampleRate)
        // Hum is electrical, so it stays on the mains note whatever speed the platter runs at.
        let humStep = 2 * Double.pi * p.humFrequency / max(0.25, p.transportRate) / sampleRate
        let motorStep = 2 * Double.pi * 175 / sampleRate
        let printDelay = Int(1.2 * sampleRate)
        let crossDelay = Int(7.3 * sampleRate)
        // A scratched disc errs this often: up to one a second at 100 %.
        let errorChance = p.cdScratches * 0.6 / Float(sampleRate)
        let spindleStep = 2 * Double.pi * 1_250 / sampleRate
        let chirpChance = p.squeal * 0.08 / Float(sampleRate)
        let surfaceBoost: Float = p.shellac ? 1.7 : 1
        let width = p.shellac ? 0 : p.stereoWidth
        let grooveDistortion = 0.035 * (p.grooveWear + 6 * p.innerGroove) * p.cartridge.distortion * (p.shellac ? 1.5 : 1)
        let fs = sampleRate

        for i in 0..<frames {
            // Glide every amount.
            surface += (p.surfaceNoise - surface) * k
            dust += (p.dust - dust) * k
            hiss += (p.hiss - hiss) * k
            wow += (p.wowFlutter - wow) * k
            color += (p.tapeColor - color) * k
            vinyl += (p.vinylColor - vinyl) * k
            if noiseEnvelope < envelopeTarget { noiseEnvelope = min(envelopeTarget, noiseEnvelope + fadeStep) }
            else if noiseEnvelope > envelopeTarget { noiseEnvelope = max(envelopeTarget, noiseEnvelope - fadeStep) }

            // Wow and flutter: pitch deviation d(t) = A·sin(φ) needs a delay of (A/ω)·cos(φ).
            delayL[writeIndex] = left[i]
            delayR[writeIndex] = right[i]
            var offset = Double(baseDelay)
            if wow > 0.0001 {
                let wowDepth = Self.wowDepth(wow), flutterDepth = Self.flutterDepth(wow) * Double(p.flutterScale)
                let w = 2 * Double.pi
                offset += fs * wowDepth / (w * wowRate) * cos(wowPhase)
                offset += fs * flutterDepth * (0.5 / (w * flutterRates.0) * cos(flutterPhases.0)
                                               + 0.3 / (w * flutterRates.1) * cos(flutterPhases.1)
                                               + 0.2 / (w * flutterRates.2) * cos(flutterPhases.2))
            }
            if vinyl > 0.0001 {
                // The warp: a slow sway once a turn (and a little twice a turn).
                let w = 2 * Double.pi / p.rotationSeconds
                offset += fs * Self.warpDepth * Double(vinyl * p.warpScale) / w * (cos(warpPhase) + 0.25 * cos(2 * warpPhase))
            }
            warpPhase += 2 * Double.pi / (p.rotationSeconds * fs)
            if warpPhase > 2 * Double.pi { warpPhase -= 2 * Double.pi }
            wowPhase += 2 * Double.pi * wowRate / fs
            flutterPhases.0 += 2 * Double.pi * flutterRates.0 / fs
            flutterPhases.1 += 2 * Double.pi * flutterRates.1 / fs
            flutterPhases.2 += 2 * Double.pi * flutterRates.2 / fs
            modulationCounter += 1
            if modulationCounter >= 512 {
                // Let the rates wander: slow wow 0.5–1.5 Hz, stochastic flutter 5–12 Hz.
                modulationCounter = 0
                wowRate = min(1.5, max(0.5, wowRate + Double(noise.bipolar()) * 0.01))
                flutterRates.0 = min(12, max(5, flutterRates.0 + Double(noise.bipolar()) * 0.15))
                flutterRates.1 = min(12, max(5, flutterRates.1 + Double(noise.bipolar()) * 0.15))
                flutterRates.2 = min(12, max(5, flutterRates.2 + Double(noise.bipolar()) * 0.15))
                if wowPhase > 2 * Double.pi { wowPhase -= 2 * Double.pi }
                if flutterPhases.0 > 2 * Double.pi { flutterPhases.0 -= 2 * Double.pi }
                if flutterPhases.1 > 2 * Double.pi { flutterPhases.1 -= 2 * Double.pi }
                if flutterPhases.2 > 2 * Double.pi { flutterPhases.2 -= 2 * Double.pi }
            }
            var l = Self.hermite(delayL, writeIndex, offset, mask)
            // A tape head a hair off azimuth: the right track lags a few hundredths of a ms.
            var r = Self.hermite(delayR, writeIndex, offset + azimuth * Double(color * p.azimuthScale), mask)
            writeIndex = (writeIndex + 1) & mask

            // Tape: the head bump, treble emphasised into saturation and back out (so loud
            // highs compress first), then the tape type's roll-off.
            if color > 0.0001 {
                var tl = headBump.0.process(tapeSubsonic.0.process(l)), tr = headBump.1.process(tapeSubsonic.1.process(r))
                tl = preEmphasis.0.process(tl); tr = preEmphasis.1.process(tr)
                tl = tanhf(saturation * tl) / saturation; tr = tanhf(saturation * tr) / saturation
                tl = deEmphasis.0.process(tl); tr = deEmphasis.1.process(tr)
                l += (tl - l) * color; r += (tr - r) * color
                // Dropouts: worn oxide briefly loses the treble (and a little level).
                if dropoutStep == 0, p.dropouts > 0, noise.unit() < 0.15 * p.dropouts / Float(fs) {
                    dropoutPhase = 0
                    dropoutStep = 1 / ((0.03 + 0.09 * Double(noise.unit())) * fs)
                    let depth = 0.35 + 0.5 * noise.unit()
                    dropoutDepth = (depth, min(0.9, depth * (0.6 + 0.8 * noise.unit())))
                }
                dropoutLow.0 += (l - dropoutLow.0) * dropoutCoefficient
                dropoutLow.1 += (r - dropoutLow.1) * dropoutCoefficient
                if dropoutStep > 0 {
                    let shape = Float(sin(Double.pi * dropoutPhase)); let dip = shape * shape * color
                    l = dropoutLow.0 * (1 - 0.3 * dropoutDepth.0 * dip) + (l - dropoutLow.0) * (1 - dropoutDepth.0 * dip)
                    r = dropoutLow.1 * (1 - 0.3 * dropoutDepth.1 * dip) + (r - dropoutLow.1) * (1 - dropoutDepth.1 * dip)
                    dropoutPhase += dropoutStep
                    if dropoutPhase >= 1 { dropoutStep = 0 }
                }
            }
            let fl = tapeLowPass.0.process(l), fr = tapeLowPass.1.process(r)
            l += (fl - l) * color; r += (fr - r) * color

            // Vinyl: bass cut to mono (as records are), a little crosstalk, a trace of
            // second-harmonic groove distortion, and a moving-magnet cartridge's tone.
            if vinyl > 0.0001 {
                let mid = (l + r) * 0.5, side = (l - r) * 0.5
                let narrowed = sideHighPass.process(side) * width
                var m = mid + grooveDistortion * mid * mid
                // Block the distortion's DC.
                let blocked = m - grooveDC.0 + 0.9987 * grooveDC.1
                grooveDC = (m, blocked); m = cartridgeBass.process(blocked)
                var vl = m + narrowed, vr = m - narrowed
                vl = cartridgeTop.0.process(cartridgePresence.0.process(vl))
                vr = cartridgeTop.1.process(cartridgePresence.1.process(vr))
                l += (vl - l) * vinyl; r += (vr - r) * vinyl
            }

            // The record held by hand: play the recent past at the hand's speed.
            if !scratchActive {
                historyL[historyWrite] = l; historyR[historyWrite] = r
                historyWrite = (historyWrite + 1) & historyMask
                if historyCount < Self.historyLength { historyCount += 1 }
            }
            // Print-through: the layer of tape wound against this one magnetised it a
            // little, so what played a second ago sounds again, faint and dull.
            if p.printThrough > 0, color > 0.0001, historyCount > printDelay {
                let index = (historyWrite - 1 - printDelay) & historyMask
                printLow.0 += (historyL[index] - printLow.0) * printCoefficient
                printLow.1 += (historyR[index] - printLow.1) * printCoefficient
                let level = 0.04 * p.printThrough * color
                l += printLow.0 * level; r += printLow.1 * level
            }
            // 8-track: the next program faintly underneath, and the head drifting between
            // tracks (the level and treble sway).
            if p.crosstalk > 0, color > 0.0001, historyCount > crossDelay {
                let index = (historyWrite - 1 - crossDelay) & historyMask
                let bleed = crossLow.process(crossBand.process((historyL[index] + historyR[index]) * 0.5))
                let level = 0.03 * p.crosstalk * color
                l += bleed * level; r += bleed * level * 0.8
            }
            if p.trackWander > 0 {
                wanderCounter += 1
                if wanderCounter >= 256 {
                    wanderCounter = 0
                    wander = min(1, max(-1, wander * 0.998 + Double(noise.bipolar()) * 0.03))
                }
                let g = 1 + 0.17 * p.trackWander * Float(wander)
                l *= g; r *= g
            }
            // Compact Disc: the converter, Mega Bass, undecoded emphasis, and errors.
            if p.cdColor > 0 {
                if p.cdConverter != .modern {
                    if p.cdConverter == .philips14 {
                        // 14 bits without dither: a grainy quantisation in quiet passages.
                        let step: Float = 2 / 16_384
                        l = (l / step).rounded() * step; r = (r / step).rounded() * step
                    }
                    // A steep analogue brick-wall filter just under 20 kHz, ringing a little.
                    l = cdFilter.2.process(cdFilter.0.process(l)); r = cdFilter.3.process(cdFilter.1.process(r))
                }
                if p.cdPreEmphasis { l = emphasis.0.process(l); r = emphasis.1.process(r) }
                if p.cdMegaBass {
                    l = megaBass.0.process(l); r = megaBass.1.process(r)
                    l = tanhf(l * 0.9) / 0.9; r = tanhf(r * 0.9) / 0.9
                }
                if cdError == .none, p.cdScratches > 0, noiseEnvelope > 0.5, historyCount > Int(0.3 * fs),
                   noise.unit() < errorChance {
                    let u = noise.unit()
                    if p.cdAntiSkip {
                        cdError = .dropout
                        errorTotal = Int((0.01 + 0.03 * Double(noise.unit())) * fs)
                    } else if u < 0.6 {
                        // The laser jumps back a moment and repeats it.
                        cdError = .stutter
                        stutterLength = max(64, Int((0.04 + 0.11 * Double(noise.unit())) * fs))
                        stutterStart = (historyWrite - 1 - stutterLength) & historyMask
                        stutterPosition = 0
                        errorTotal = stutterLength * (1 + Int(noise.unit() * 3.99))
                    } else {
                        cdError = .glitch
                        holdEvery = 6 + Int(noise.unit() * 26)
                        holdCounter = 0
                        errorTotal = Int((0.03 + 0.06 * Double(noise.unit())) * fs)
                        trigger(amplitude: 0.03, decayMs: 0.4, pan: noise.bipolar())
                    }
                    errorRemaining = errorTotal
                }
                if errorRemaining > 0 {
                    switch cdError {
                    case .stutter:
                        let index = (stutterStart + stutterPosition % stutterLength) & historyMask
                        l = historyL[index]; r = historyR[index]
                        stutterPosition += 1
                    case .glitch:
                        if holdCounter == 0 { heldL = l; heldR = r }
                        holdCounter = (holdCounter + 1) % holdEvery
                        l = heldL; r = heldR
                    case .dropout:
                        // Out and back in over 2 ms each.
                        let edge = Float(min(errorTotal - errorRemaining, errorRemaining)) / Float(0.002 * fs)
                        let g = 1 - min(1, edge)
                        l *= g; r *= g
                    case .none:
                        break
                    }
                    errorRemaining -= 1
                    if errorRemaining == 0 { cdError = .none }
                }
            }
            if p.noiseReduction != .off {
                musicLevel += (min(1, abs(l) + abs(r)) - musicLevel) * musicLevelCoefficient
            }
            if scratchActive || scratchGain > 0 {
                scratchGain = scratchActive ? min(1, scratchGain + scratchFadeStep) : max(0, scratchGain - scratchFadeStep)
                if scratchActive {
                    let w = scratchOmega
                    scratchVelocity += w * w * (scratchTarget - scratchPosition) - 2 * w * scratchVelocity
                    scratchPosition = min(scratchLimits.1 + 1, max(scratchLimits.0, scratchPosition + scratchVelocity))
                } else {
                    scratchVelocity *= 0.999
                }
                // 4-point Hermite, reading forwards from the grab.
                let base = Int(scratchPosition.rounded(.down))
                let frac = Float(scratchPosition - Double(base))
                let (am, bm) = scratchSample(base - 1), (a0, b0) = scratchSample(base)
                let (a1, b1) = scratchSample(base + 1), (a2, b2) = scratchSample(base + 2)
                var hl = Self.hermite(am, a0, a1, a2, frac), hr = Self.hermite(bm, b0, b1, b2, frac)

                let speed = min(4, abs(scratchVelocity))
                scratchCounter -= 1
                if scratchCounter <= 0 {
                    scratchCounter = 32
                    // Slow, the sound sinks and darkens (a tape head even more than a stylus);
                    // fast, the cut-off falls so the sped-up music doesn't alias.
                    let cutoff = scratchTape
                        ? (speed < 1 ? 120 + 11_880 * pow(speed, 1.5) : 12_000 / speed)
                        : (speed < 1 ? 300 + 15_700 * speed : 16_000 / speed)
                    scratchToneCoefficient = Float(1 - exp(-2 * Double.pi * min(cutoff, 0.45 * fs) / fs))
                }
                // Output follows the speed: a still record is silent, each change of direction
                // cuts through zero, a fast flick is louder than normal play.
                let levelTarget = Float(min(1.4, scratchTape ? pow(speed, 1.2) : speed))
                scratchLevel += (levelTarget - scratchLevel) * scratchLevelStep
                let c = scratchToneCoefficient
                scratchTone.0 += (hl - scratchTone.0) * c; scratchTone.1 += (scratchTone.0 - scratchTone.1) * c
                scratchTone.2 += (hr - scratchTone.2) * c; scratchTone.3 += (scratchTone.2 - scratchTone.3) * c
                hl = scratchTone.1 * scratchLevel; hr = scratchTone.3 * scratchLevel
                let moving = Float(min(1.5, speed))
                if scratchTape {
                    // Tape rubbing past the head: hiss that comes and goes with the speed.
                    let rub = scratchRub.process(noise.gaussian()) * 0.006 * moving
                    hl += rub; hr += rub
                    // Driven into the tape's saturation.
                    hl = tanhf(1.4 * hl) / 1.4; hr = tanhf(1.4 * hr) / 1.4
                } else {
                    // The needle dragging in the groove: grit and crackle that grow with speed,
                    // and a tick each time the hand reverses a fast stroke.
                    let grit = scratchGrit.process(noise.gaussian()) * 0.02 * moving
                    if noise.unit() < Float(speed * 90 / fs) {
                        scratchCrackle = max(scratchCrackle, (0.01 + 0.05 * noise.unit()) * moving)
                    }
                    let direction = scratchVelocity > 0.02 ? 1.0 : scratchVelocity < -0.02 ? -1.0 : scratchDirection
                    if direction != scratchDirection {
                        if scratchPeak > 0.6 { scratchCrackle = max(scratchCrackle, Float(0.03 * min(2, scratchPeak))) }
                        scratchDirection = direction; scratchPeak = 0
                    }
                    scratchPeak = max(scratchPeak, speed)
                    let crackle = scratchCrackle * noise.bipolar()
                    scratchCrackle *= scratchCrackleDecay
                    hl += grit + crackle; hr += grit * 0.9 + crackle * 0.8
                    // The mixer's channel pushed a little hard, as DJs do.
                    hl = tanhf(1.8 * hl) / 1.8; hr = tanhf(1.8 * hr) / 1.8
                }
                // A held record sits on one sample; block the DC so letting go never thumps.
                let yl = hl - scratchDC.0 + 0.9995 * scratchDC.2, yr = hr - scratchDC.1 + 0.9995 * scratchDC.3
                scratchDC = (hl, hr, yl, yr)
                l += (yl - l) * scratchGain; r += (yr - r) * scratchGain
            }

            // Noise beds (faded with playback) and one-shots and the transport (never faded).
            let envelope = noiseEnvelope
            var nl: Float = 0, nr: Float = 0
            var ml: Float = 0, mr: Float = 0
            if envelope > 0 {
                if surface > 0.0001 || dust > 0.0001 || p.runout {
                    rotationPhase += rotationStep
                    if rotationPhase >= 1 {
                        rotationPhase -= 1
                        // Locked in the run-out groove: the stylus jumps back with a thump each turn.
                        if p.runout {
                            thumpAmplitude = 0.05
                            thumpDecay = Float(exp(-1 / (0.035 * fs)))
                            thumpPhase = 0
                            trigger(amplitude: 0.05, decayMs: 3, pan: 0)
                        }
                        // The same scratch, once every turn.
                        if dust > 0.0001 {
                            scratch = Click()
                            scratch.amplitude = 0.06 * dust.squareRoot() * envelope
                            scratch.decay = Float(exp(-1 / (0.0012 * fs)))
                            scratch.left = 1; scratch.right = 0.7
                            scratchNoise = NoiseSource(seed: scratchSeed)
                        }
                    }
                }
                if surface > 0.0001 {
                    let a = surface * surface.squareRoot()
                    // Rumble is mostly mono; drag swells a little with the record's eccentricity.
                    let rum = rumble.process(noise.gaussian()) * Self.rumbleGain * a * p.rumbleScale
                    let swell = 1 + 0.25 * Float(sin(2 * Double.pi * rotationPhase))
                    let dl = dragLowPass.0.process(dragHighPass.0.process(noise.gaussian()))
                    let dr = dragLowPass.1.process(dragHighPass.1.process(noise.gaussian()))
                    nl += rum + dl * Self.dragGain * a * swell * surfaceBoost
                    nr += rum + dr * Self.dragGain * a * swell * surfaceBoost
                }
                if p.crackle > 0, vinyl > 0.0001 {
                    // Fine crackle: a constant fizz of tiny ticks, denser as it rises.
                    var cl: Float = 0, cr: Float = 0
                    if noise.unit() < crackleChance {
                        let u = noise.unit()
                        let tick = (0.002 + 0.012 * u * u) * noise.bipolar()
                        let pan = noise.unit()
                        cl = tick * (1 - 0.6 * pan); cr = tick * (0.4 + 0.6 * pan)
                    }
                    let amount = p.crackle.squareRoot() * vinyl * surfaceBoost
                    nl += crackleBand.0.process(cl) * 4 * amount
                    nr += crackleBand.1.process(cr) * 4 * amount
                }
                if p.transportNoise > 0, color > 0.0001 {
                    // The capstan motor's whine, wavering a little, and the mechanism's rumble.
                    motorWobble = min(0.02, max(-0.02, motorWobble * 0.9995 + Double(noise.bipolar()) * 0.0002))
                    motorPhase += motorStep * (1 + motorWobble)
                    if motorPhase > 2 * Double.pi { motorPhase -= 2 * Double.pi }
                    let whine = Float(sin(motorPhase) + 0.4 * sin(2 * motorPhase)) * 0.0012
                    let amount = p.transportNoise * color
                    nl += (whine + mechanismBand.0.process(noise.gaussian()) * 0.004) * amount
                    nr += (whine * 0.8 + mechanismBand.1.process(noise.gaussian()) * 0.004) * amount
                }
                if p.squeal > 0 {
                    // The pinch roller or pressure pad chirping now and then.
                    if chirpLevel < 0.0001, noise.unit() < chirpChance {
                        chirpLevel = 1
                        chirpPitch = 2_200 + 1_400 * Double(noise.unit())
                        chirpDecay = Float(exp(-1 / ((0.08 + 0.25 * Double(noise.unit())) * fs)))
                    }
                    if chirpLevel > 0.0001 {
                        chirpPhase += 2 * Double.pi * chirpPitch * (1 + 0.01 * sin(chirpPhase * 0.0013)) / fs
                        if chirpPhase > 2 * Double.pi { chirpPhase -= 2 * Double.pi }
                        let shape = chirpLevel * (1 - chirpLevel) * 4
                        let c = Float(sin(chirpPhase)) * 0.006 * min(1, p.squeal) * shape
                        nl += c; nr += c * 0.7
                        chirpLevel *= chirpDecay
                    }
                }
                if p.cdDrive > 0, p.cdColor > 0 {
                    // The spindle's whine wavers with the disc's speed; the servo hisses.
                    spindlePhase += spindleStep * (1 + 0.01 * sin(rotationPhase * 2 * Double.pi))
                    if spindlePhase > 2 * Double.pi { spindlePhase -= 2 * Double.pi }
                    rotationPhase += 3.5 / fs
                    if rotationPhase >= 1 { rotationPhase -= 1 }
                    let whine = Float(sin(spindlePhase)) * 0.0007
                    let servo = servoBand.process(noise.gaussian()) * 0.0012
                    nl += (whine + servo) * p.cdDrive; nr += (whine * 0.9 + servo) * p.cdDrive
                }
                if p.hum > 0 {
                    // A ground loop: the mains note and its first harmonics, quietly.
                    humPhase += humStep
                    if humPhase > 2 * Double.pi { humPhase -= 2 * Double.pi }
                    let h = Float(sin(humPhase) + 0.5 * sin(2 * humPhase) + 0.25 * sin(3 * humPhase)) * 0.006 * p.hum * p.hum
                    nl += h; nr += h
                }
                if dust > 0.0001, noise.unit() < clickChance {
                    // Mostly faint ticks, occasionally a loud pop.
                    let u = noise.unit()
                    let amplitude = (0.006 + 0.45 * u * u * u * u) * (0.35 + 0.65 * dust) * envelope
                    trigger(amplitude: amplitude, decayMs: 0.5 + 2.5 * noise.unit(), pan: noise.bipolar())
                }
                if hiss > 0.0001 {
                    var a = hiss * hiss.squareRoot() * Self.hissGain * p.tapeType.hissLevel
                    if p.noiseReduction != .off {
                        // Quiet passages get the full reduction; loud ones let hiss back
                        // through under the music, so it breathes.
                        let floor = p.noiseReduction.hissFloor
                        a *= floor + (1 - floor) * min(1, musicLevel * 2.5) * 0.7
                    }
                    nl += hissPresence.0.process(hissHighPass.0.process(noise.gaussian())) * a
                    nr += hissPresence.1.process(hissHighPass.1.process(noise.gaussian())) * a
                }
            }
            for c in clicks.indices where clicks[c].amplitude > 0.00001 {
                let s = render(&clicks[c], noise: &noise)
                ml += s * clicks[c].left; mr += s * clicks[c].right
            }
            if scratch.amplitude > 0.00001 {
                let s = render(&scratch, noise: &scratchNoise)
                ml += s * scratch.left; mr += s * scratch.right
            }
            if spinRemaining > 0 {
                // Spin-up: the motor's whine rising as the disc comes up to speed.
                let t = 1 - Double(spinRemaining) / Double(spinLength)
                spinPhase += 2 * Double.pi * (120 + 1_100 * t * t) / fs
                if spinPhase > 2 * Double.pi { spinPhase -= 2 * Double.pi }
                let s = Float(sin(spinPhase) + 0.3 * sin(2 * spinPhase)) * 0.006 * Float(sin(Double.pi * t))
                ml += s; mr += s
                // Two focus ticks as the laser finds the disc.
                if spinRemaining == spinLength / 2 || spinRemaining == spinLength / 2 - Int(0.06 * fs) {
                    trigger(amplitude: 0.012, decayMs: 0.5, pan: 0.2)
                }
                spinRemaining -= 1
            }
            if seekRemaining > 0 {
                // The sled moving and the servo buzzing as the laser seeks.
                let t = Float(seekRemaining) / Float(seekLength)
                let buzz = seekBand.process(noise.gaussian()) * 0.012 * t * (1 - t) * 4
                ml += buzz; mr += buzz * 0.85
                seekRemaining -= 1
            }
            if thumpAmplitude > 0.00001 {
                thumpPhase += Float(2 * Double.pi * 48 / fs)
                let t = thumpAmplitude * sinf(thumpPhase)
                thumpAmplitude *= thumpDecay
                ml += t; mr += t
            }
            // Fast wind: never the same twice. The motor whines and hunts, the tape rushes
            // past the guides with a sound that wanders in colour and swells with each
            // lopsided reel, the pack ticks against the shell now and then, and sometimes a
            // guide squeals for a moment. It all rises and falls as the reels spin up and down.
            windLevel += (windTarget - windLevel) * (windTarget > windLevel ? windRise : windFall)
            if windLevel > 0.0005 {
                let level = Double(windLevel)
                windCounter += 1
                if windCounter >= 64 {
                    windCounter = 0
                    // Slow random walks: motor speed hunting, the rush's colour and loudness.
                    windWobble = min(0.03, max(-0.03, windWobble * 0.995 + Double(noise.bipolar()) * 0.0015))
                    windColour = min(1.45, max(0.65, windColour + Double(noise.bipolar()) * 0.02))
                    windSwell = min(1.3, max(0.7, windSwell + noise.bipolar() * 0.015))
                    let centre = (450 + 2_600 * level) * windColour * windCharacter.colour
                    windBand.set(.bandPass, frequency: centre, q: 1.1 + 0.6 * Double(noise.unit()), sampleRate: fs)
                    windAir.set(.highPass, frequency: 5_000 + 3_000 * windColour, q: 0.7, sampleRate: fs)
                    // Now and then a guide squeals briefly.
                    if windSqueal <= 0.0001, noise.unit() < Float(windCharacter.squeal * level * 64 / fs) {
                        windSqueal = 1
                        windSquealPitch = 2_400 + 2_200 * Double(noise.unit())
                        windSquealDecay = Float(exp(-1 / ((0.12 + 0.5 * Double(noise.unit())) * fs / 64)))
                        windSquealLevel = 0.003 + 0.009 * noise.unit()
                    } else {
                        windSqueal *= windSquealDecay
                    }
                }
                let motorHz = (windCharacter.motor + 110 * level) * (1 + windWobble)
                windMotorPhase += 2 * Double.pi * motorHz / fs
                // The two reels turn at different speeds, so their wobbles beat.
                windReelPhase += 2 * Double.pi * (1.2 + 6.5 * level) * windCharacter.reelRatio / fs
                windReelPhase2 += 2 * Double.pi * (1.6 + 8.5 * level) / fs
                if windMotorPhase > 2 * Double.pi { windMotorPhase -= 2 * Double.pi }
                if windReelPhase > 2 * Double.pi { windReelPhase -= 2 * Double.pi }
                if windReelPhase2 > 2 * Double.pi { windReelPhase2 -= 2 * Double.pi }
                let motor = Float(sin(windMotorPhase) + 0.35 * sin(2 * windMotorPhase) + 0.12 * sin(3 * windMotorPhase))
                    * 0.016 * windLevel
                let lopsided = 1 + windCharacter.imbalance * Float(sin(windReelPhase)) + 0.6 * windCharacter.imbalance * Float(sin(windReelPhase2))
                let rush = windBand.process(noise.gaussian()) * 0.12 * windLevel * lopsided * windSwell
                let air = windAir.process(noise.gaussian()) * 0.02 * windLevel * windSwell
                var squeal: Float = 0
                if windSqueal > 0.0001 {
                    windSquealPhase += 2 * Double.pi * windSquealPitch * (1 + 0.004 * sin(windReelPhase * 3)) / fs
                    if windSquealPhase > 2 * Double.pi { windSquealPhase -= 2 * Double.pi }
                    // A quick swell, then fading out.
                    let shape = windSqueal * (1 - windSqueal) * 4
                    squeal = Float(sin(windSquealPhase)) * windSquealLevel * shape * windLevel
                }
                // The tape pack ticking against the shell: irregular, a few times a second.
                if noise.unit() < Float((3 + 12 * level) / fs) * windCharacter.ticks {
                    trigger(amplitude: (0.006 + 0.035 * noise.unit()) * windLevel, decayMs: 0.3 + 0.8 * noise.unit(), pan: noise.bipolar())
                }
                ml += motor + rush * 0.85 + air + squeal
                mr += motor + rush + air * 0.9 + squeal * 0.8
            }
            if flipRemaining > 0 {
                // Out over 20 ms, back in over the last 60 ms.
                let done = flipLength - flipRemaining
                let fadeIn = Int(0.06 * fs)
                let g: Float = done < Int(0.02 * fs) ? 1 - Float(done) / Float(0.02 * fs)
                    : flipRemaining < fadeIn ? 1 - Float(flipRemaining) / Float(fadeIn) : 0
                l *= g; r *= g
                flipRemaining -= 1
            }
            left[i] = l + nl * envelope + ml
            right[i] = r + nr * envelope + mr
        }
    }

    @inline(__always) private static func hermite(_ xm1: Float, _ x0: Float, _ x1: Float, _ x2: Float, _ frac: Float) -> Float {
        let c1 = 0.5 * (x1 - xm1)
        let c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2
        let c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
        return ((c3 * frac + c2) * frac + c1) * frac + x0
    }

    /// 4-point Hermite read `offset` samples behind the write position.
    @inline(__always) private static func hermite(_ buffer: UnsafeMutablePointer<Float>, _ write: Int, _ offset: Double, _ mask: Int) -> Float {
        let whole = Int(offset)
        let frac = Float(offset - Double(whole))
        let i0 = (write - whole) & mask
        let xm1 = buffer[(i0 + 1) & mask], x0 = buffer[i0], x1 = buffer[(i0 - 1) & mask], x2 = buffer[(i0 - 2) & mask]
        let c1 = 0.5 * (x1 - xm1)
        let c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2
        let c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
        return ((c3 * frac + c2) * frac + c1) * frac + x0
    }
}

// MARK: - Audio unit

/// Hands parameters to the render thread without blocking it.
final class AnalogFXKernel: @unchecked Sendable {
    let dsp = AnalogDSP()
    private let pending = OSAllocatedUnfairLock<AnalogFXParameters?>(initialState: nil)
    private let scratch = OSAllocatedUnfairLock(initialState: ScratchControl())
    private let future = OSAllocatedUnfairLock<ScratchFuture?>(initialState: nil)
    fileprivate var inputList: UnsafeMutablePointer<AudioBufferList>?
    fileprivate var inputBuffer: AVAudioPCMBuffer?
    fileprivate var capacity: AVAudioFrameCount = 0

    func update(_ parameters: AnalogFXParameters) {
        pending.withLock { $0 = parameters }
    }

    func updateScratch(_ control: ScratchControl) {
        scratch.withLock { $0 = control }
    }

    func setScratchFuture(_ audio: ScratchFuture?) {
        future.withLock { $0 = audio }
    }

    /// Render thread: picks up new parameters if the lock is free right now.
    @inline(__always) fileprivate func takePending() {
        if let next = pending.withLockIfAvailable({ value -> AnalogFXParameters? in
            defer { value = nil }
            return value
        }) ?? nil {
            dsp.apply(next)
        }
        if let audio = future.withLockIfAvailable({ $0 }), audio !== dsp.scratchFuture { dsp.scratchFuture = audio }
        if let control = scratch.withLockIfAvailable({ $0 }) { dsp.setScratch(control) }
    }
}

/// The analog chain as an in-process effect audio unit, inserted between the
/// player's mixer and the engine's main mixer.
final class AnalogFXAudioUnit: AUAudioUnit {
    static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: 0x616E_6C67,          // 'anlg'
        componentManufacturer: 0x4376_466C,     // 'CvFl'
        componentFlags: 0, componentFlagsMask: 0)

    static let registration: Void = {
        AUAudioUnit.registerSubclass(AnalogFXAudioUnit.self, as: componentDescription,
                                     name: "Cover Flow: Analog Emulation", version: 1)
    }()

    let kernel = AnalogFXKernel()
    private var inputBus: AUAudioUnitBus!
    private var outputBus: AUAudioUnitBus!
    private var inputArray: AUAudioUnitBusArray!
    private var outputArray: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        inputBus = try AUAudioUnitBus(format: format)
        outputBus = try AUAudioUnitBus(format: format)
        inputArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        outputArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        maximumFramesToRender = 4096
    }

    override var inputBusses: AUAudioUnitBusArray { inputArray }
    override var outputBusses: AUAudioUnitBusArray { outputArray }
    override var canProcessInPlace: Bool { true }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let format = inputBus.format
        guard format.channelCount == 2, outputBus.format.channelCount == 2, !format.isInterleaved,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maximumFramesToRender) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        kernel.inputBuffer = buffer
        kernel.inputList = buffer.mutableAudioBufferList
        kernel.capacity = maximumFramesToRender
        kernel.dsp.configure(sampleRate: format.sampleRate)
    }

    override func deallocateRenderResources() {
        kernel.inputList = nil
        kernel.inputBuffer = nil
        super.deallocateRenderResources()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let kernel = self.kernel
        return { _, timestamp, frameCount, _, outputData, _, pullInputBlock in
            guard let pull = pullInputBlock, let inputList = kernel.inputList else { return kAudioUnitErr_NoConnection }
            guard frameCount <= kernel.capacity else { return kAudioUnitErr_TooManyFramesToProcess }
            let input = UnsafeMutableAudioBufferListPointer(inputList)
            for i in 0..<input.count { input[i].mDataByteSize = frameCount * UInt32(MemoryLayout<Float>.size) }
            var flags = AudioUnitRenderActionFlags()
            let status = pull(&flags, timestamp, frameCount, 0, inputList)
            guard status == noErr else { return status }
            let output = UnsafeMutableAudioBufferListPointer(outputData)
            let bytes = Int(frameCount) * MemoryLayout<Float>.size
            for i in 0..<min(output.count, input.count) {
                if output[i].mData == nil { output[i].mData = input[i].mData }
                else if output[i].mData != input[i].mData, let to = output[i].mData, let from = input[i].mData { memcpy(to, from, bytes) }
                output[i].mDataByteSize = UInt32(bytes)
            }
            kernel.takePending()
            guard output.count >= 2,
                  let l = output[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = output[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            kernel.dsp.process(left: l, right: r, frames: Int(frameCount))
            return noErr
        }
    }

    /// An engine node running this unit.
    static func makeNode() -> (node: AVAudioUnitEffect, kernel: AnalogFXKernel)? {
        _ = registration
        let node = AVAudioUnitEffect(audioComponentDescription: componentDescription)
        guard let unit = node.auAudioUnit as? AnalogFXAudioUnit else { return nil }
        return (node, unit.kernel)
    }
}
