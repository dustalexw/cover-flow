import XCTest
@testable import CoverFlow

final class AnalogEmulationTests: XCTestCase {
    private func album(year: Int? = nil, genre: String? = nil) -> Album {
        Album(id: UUID(), groupKey: "record", title: "Record", artist: "Artist", year: year, genre: genre,
              trackIDs: [], artworkFile: nil, artworkPixelWidth: nil, artworkPixelHeight: nil, artworkVersion: 0,
              tintHex: nil, dateAdded: Date(), lastPlayed: nil, isDemo: false, missingMetadata: false, userEdited: false)
    }

    private func defaults() -> UserDefaults {
        let name = "AnalogEmulationTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    // MARK: Media choice

    func testAutoPicksFromGenreTagThenDecade() {
        XCTAssertEqual(PhysicalMedia.automatic(year: 2015, genre: "Jazz; Vinyl Rip"), .vinyl)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1970, genre: "Hip-Hop/Mixtape"), .cassette)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1972, genre: "Rock (CD)"), .cd)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1968, genre: "Soul"), .vinyl)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1985, genre: nil), .cassette)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1979, genre: nil), .vinyl)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1990, genre: nil), .cd)
        XCTAssertEqual(PhysicalMedia.automatic(year: nil, genre: "Electronic"), .cd)
        // A word merely containing "lp" or "cd" is not a format tag.
        XCTAssertEqual(PhysicalMedia.automatic(year: 2001, genre: "Alpine Folk"), .cd)
    }

    func testSettingsDefaultsAndPerAlbumOverrides() {
        let d = defaults()
        var settings = AnalogSettings.load(d)
        XCTAssertEqual(settings.media, .cd)
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.surfaceNoise, 0.25)
        XCTAssertEqual(settings.dust, 0.15)
        XCTAssertEqual(settings.hiss, 0.20)
        XCTAssertEqual(settings.wowFlutter, 0.10)
        XCTAssertEqual(settings.fadeSeconds, 0.5)
        XCTAssertEqual(settings.speed.rotationSeconds, 1.8, accuracy: 1e-9)

        let old = album(year: 1975)
        XCTAssertEqual(settings.media(for: old), .cd)
        d.set(PhysicalMedia.auto.rawValue, forKey: AnalogSettings.Key.media)
        XCTAssertEqual(AnalogSettings.load(d).media(for: old), .vinyl)

        AnalogSettings.setOverride(.cassette, for: old.id, defaults: d)
        settings = AnalogSettings.load(d)
        XCTAssertEqual(settings.media(for: old), .cassette)
        XCTAssertEqual(settings.media(for: album(year: 1975)), .vinyl, "other albums keep following the toolbar")
        AnalogSettings.setOverride(nil, for: old.id, defaults: d)
        XCTAssertEqual(AnalogSettings.load(d).media(for: old), .vinyl)
        XCTAssertEqual(AnalogSettings.decodeAlbumMedia("not json"), [:])
    }

    func testParametersFollowMediaMasterToggleAndPlayback() {
        var settings = AnalogSettings()
        settings.intensity = 1
        XCTAssertTrue(AnalogFXParameters.make(settings: settings, media: .cd, playing: true).isActive, "CD player effects")
        settings.cdEnabled = false
        XCTAssertFalse(AnalogFXParameters.make(settings: settings, media: .cd, playing: true).isActive)
        settings.cdEnabled = true

        let vinyl = AnalogFXParameters.make(settings: settings, media: .vinyl, playing: true)
        XCTAssertEqual(vinyl.surfaceNoise, 0.25, accuracy: 1e-6)
        XCTAssertEqual(vinyl.dust, 0.15, accuracy: 1e-6)
        XCTAssertEqual(vinyl.hiss, 0)
        XCTAssertEqual(vinyl.tapeColor, 0)

        let tape = AnalogFXParameters.make(settings: settings, media: .cassette, playing: false)
        XCTAssertEqual(tape.hiss, 0.2, accuracy: 1e-6)
        XCTAssertEqual(tape.tapeColor, 1)
        XCTAssertFalse(tape.noiseOn, "auto-mute silences noise while paused")
        settings.autoMute = false
        XCTAssertTrue(AnalogFXParameters.make(settings: settings, media: .cassette, playing: false).noiseOn)

        settings.enabled = false
        XCTAssertFalse(AnalogFXParameters.make(settings: settings, media: .vinyl, playing: true).isActive)
    }

    // MARK: DSP

    private func run(_ dsp: AnalogDSP, seconds: Double, input: (Int) -> Float = { _ in 0 }) -> (left: [Float], right: [Float]) {
        let frames = Int(seconds * dsp.sampleRate)
        var left = (0..<frames).map(input), right = left
        var start = 0
        while start < frames {
            let n = min(512, frames - start)
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    dsp.process(left: l.baseAddress! + start, right: r.baseAddress! + start, frames: n)
                }
            }
            start += n
        }
        return (left, right)
    }

    private func rmsDB(_ samples: ArraySlice<Float>) -> Double {
        let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, samples.count))
        return 10 * log10(max(power, 1e-20))
    }

    func testCompactDiscIsAPlainShortDelay() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(noiseOn: true))
        let out = run(dsp, seconds: 0.05) { $0 == 100 ? 1 : 0 }
        let delay = Int(0.004 * dsp.sampleRate)
        XCTAssertEqual(out.left[100 + delay], 1, accuracy: 1e-5)
        XCTAssertEqual(out.right[100 + delay], 1, accuracy: 1e-5)
        let rest = out.left.enumerated().filter { $0.offset != 100 + delay }.map { abs($0.element) }.max() ?? 0
        XCTAssertLessThan(rest, 1e-5, "no noise, no colouring")
    }

    func testVinylNoiseLevelsAndClicks() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(surfaceNoise: 1, noiseOn: true))
        let full = run(dsp, seconds: 3)
        let floor = rmsDB(full.left[48_000...])
        XCTAssertGreaterThan(floor, -46)
        XCTAssertLessThan(floor, -32)

        let quiet = AnalogDSP()
        quiet.apply(AnalogFXParameters(surfaceNoise: Float(AnalogSettings.Default.surfaceNoise), noiseOn: true))
        XCTAssertLessThan(rmsDB(run(quiet, seconds: 3).left[48_000...]), -50, "the default is subtle")

        let dusty = AnalogDSP()
        dusty.apply(AnalogFXParameters(dust: 1, noiseOn: true))
        let crackle = run(dusty, seconds: 4).left[24_000...]
        let peak = crackle.map { abs($0) }.max() ?? 0
        XCTAssertGreaterThan(Double(peak), 0.003, "clicks and pops are audible")
        XCTAssertGreaterThan(20 * log10(Double(peak)) - rmsDB(crackle), 15, "impulsive, not a steady noise")
    }

    func testTapeHissFollowsTapeType() {
        func hiss(_ type: TapeType, amount: Float = 1) -> Double {
            let dsp = AnalogDSP()
            dsp.apply(AnalogFXParameters(hiss: amount, tapeType: type, tapeColor: 1, noiseOn: true))
            return rmsDB(run(dsp, seconds: 2).left[24_000...])
        }
        let normal = hiss(.typeI), chrome = hiss(.typeII), metal = hiss(.typeIV)
        XCTAssertGreaterThan(normal, -46)
        XCTAssertLessThan(normal, -34)
        XCTAssertLessThan(chrome, normal - 3)
        XCTAssertLessThan(metal, chrome)
        XCTAssertLessThan(hiss(.typeI, amount: Float(AnalogSettings.Default.hiss)), -55, "the default is subtle")
    }

    func testNoiseFadesOutWhenPausedAndFollowsVolume() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(surfaceNoise: 1, noiseOn: true, fadeSeconds: 0.5))
        _ = run(dsp, seconds: 1)
        XCTAssertEqual(dsp.noiseEnvelope, 1)
        dsp.apply(AnalogFXParameters(surfaceNoise: 1, noiseOn: false, fadeSeconds: 0.5))
        let fading = run(dsp, seconds: 0.25)
        XCTAssertGreaterThan(dsp.noiseEnvelope, 0.4)
        XCTAssertGreaterThan(fading.left.map { abs($0) }.max() ?? 0, 0)
        let after = run(dsp, seconds: 0.5)
        XCTAssertEqual(dsp.noiseEnvelope, 0)
        XCTAssertEqual(after.left[13_000...].map { abs($0) }.max() ?? 1, 0, "silent once faded")

    }

    /// Frequency of a 1 kHz tone, period by period, from its rising zero crossings.
    private func pitchDeviation(wowFlutter: Float) -> (max: Double, mean: Double) {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(wowFlutter: wowFlutter, noiseOn: false))
        let fs = dsp.sampleRate
        let out = run(dsp, seconds: 6) { Float(sin(2 * Double.pi * 1000 * Double($0) / fs)) * 0.25 }.left
        var crossings: [Double] = []
        for i in Int(fs)..<(out.count - 1) where out[i] <= 0 && out[i + 1] > 0 {
            crossings.append(Double(i) + Double(-out[i] / (out[i + 1] - out[i])))
        }
        // Average over 10 periods (10 ms), well under the fastest flutter.
        var deviations: [Double] = []
        var i = 0
        while i + 10 < crossings.count {
            let f = 10 * fs / (crossings[i + 10] - crossings[i])
            deviations.append(abs(f / 1000 - 1))
            i += 10
        }
        return (deviations.max() ?? 0, deviations.reduce(0, +) / Double(max(1, deviations.count)))
    }

    func testWowAndFlutterModulatePitchWithinTheirRanges() {
        let still = pitchDeviation(wowFlutter: 0)
        XCTAssertLessThan(still.max, 0.0001)
        let worn = pitchDeviation(wowFlutter: 1)
        XCTAssertGreaterThan(worn.max, 0.0008, "audible drift at full wear")
        XCTAssertLessThan(worn.max, 0.004, "wow 0.15 % + flutter 0.08 % at most, plus measurement slack")
        XCTAssertEqual(AnalogDSP.wowDepth(1), 0.0015, accuracy: 1e-9)
        XCTAssertEqual(AnalogDSP.flutterDepth(1), 0.0008, accuracy: 1e-9)
        XCTAssertEqual(AnalogDSP.wowDepth(0), 0)
    }

    func testTapeSaturationOnlyRoundsPeaks() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(tapeType: .typeI, tapeColor: 1, noiseOn: false))
        let fs = dsp.sampleRate
        let loud = run(dsp, seconds: 1) { Float(sin(2 * Double.pi * 200 * Double($0) / fs)) }.left
        let peak = loud[24_000...].map { abs($0) }.max() ?? 0
        XCTAssertLessThan(peak, 0.9)
        XCTAssertGreaterThan(peak, 0.7)
        let soft = AnalogDSP()
        soft.apply(AnalogFXParameters(tapeType: .typeI, tapeColor: 1, noiseOn: false))
        let quiet = run(soft, seconds: 1) { Float(sin(2 * Double.pi * 200 * Double($0) / fs)) * 0.1 }.left
        XCTAssertEqual(Double(quiet[24_000...].map { abs($0) }.max() ?? 0), 0.1, accuracy: 0.003)
    }

    func testVinylAndTapeSoundDifferent() {
        // Vinyl: bass in mono (a 50 Hz side signal mostly gone), the mid nearly untouched.
        let fs = 48_000.0
        let record = AnalogDSP()
        record.apply(AnalogFXParameters(vinylColor: 1))
        let side = run(record, seconds: 1) { Float(sin(2 * Double.pi * 50 * Double($0) / fs)) * 0.3 }
        let sideOut = zip(side.left, side.right).map { ($0 - $1) * 0.5 }
        let plain = AnalogDSP()
        plain.apply(AnalogFXParameters())
        let reference = run(plain, seconds: 1) { Float(sin(2 * Double.pi * 50 * Double($0) / fs)) * 0.3 }.left
        XCTAssertLessThan(rmsDB(sideOut[24_000...]), rmsDB(reference[24_000...]) - 10, "bass is cut to mono")
        let mono = AnalogDSP()
        mono.apply(AnalogFXParameters(vinylColor: 1))
        let mid = run(mono, seconds: 1) { Float(sin(2 * Double.pi * 1_000 * Double($0) / fs)) * 0.3 }.left
        XCTAssertEqual(rmsDB(mid[24_000...]), rmsDB(reference[24_000...]), accuracy: 2.5)

        // Tape: ferric tape loses the top end that metal keeps.
        func top(_ type: TapeType) -> Double {
            let dsp = AnalogDSP()
            dsp.apply(AnalogFXParameters(tapeType: type, tapeColor: 1))
            return rmsDB(run(dsp, seconds: 0.5) { Float(sin(2 * Double.pi * 14_000 * Double($0) / fs)) * 0.05 }.left[12_000...])
        }
        XCTAssertLessThan(top(.typeI), top(.typeIV) - 2)
        // And the two never colour a CD.
        XCTAssertEqual(AnalogFXParameters.make(settings: AnalogSettings(), media: .cd, playing: true).vinylColor, 0)
        XCTAssertEqual(AnalogFXParameters.make(settings: AnalogSettings(), media: .vinyl, playing: true).vinylColor, 1)
        XCTAssertEqual(AnalogFXParameters.make(settings: AnalogSettings(), media: .cassette, playing: true).vinylColor, 0)
    }

    // MARK: Cassette reels

    func testReelsTradeTapeAndTurnAtTapeSpeed() {
        let start = TapeReels.radii(progress: 0), end = TapeReels.radii(progress: 1), mid = TapeReels.radii(progress: 0.5)
        XCTAssertEqual(start.feed, TapeReels.fullRadius, accuracy: 1e-9)
        XCTAssertEqual(start.takeUp, TapeReels.hubRadius, accuracy: 1e-9)
        XCTAssertEqual(end.feed, TapeReels.hubRadius, accuracy: 1e-9)
        XCTAssertEqual(mid.feed, mid.takeUp, accuracy: 1e-9)
        // Tape is conserved: total pack area stays the same.
        XCTAssertEqual(mid.feed * mid.feed + mid.takeUp * mid.takeUp, start.feed * start.feed + start.takeUp * start.takeUp, accuracy: 1e-6)

        let total = 1_800.0
        let early = TapeReels.angles(seconds: 1, total: total)
        // The empty take-up hub turns at tape speed over hub radius; the full feed reel slower.
        XCTAssertEqual(early.takeUp, TapeReels.tapeSpeed / TapeReels.hubRadius * 180 / .pi, accuracy: 1)
        XCTAssertLessThan(early.feed, early.takeUp)
        let late0 = TapeReels.angles(seconds: total - 1, total: total), late1 = TapeReels.angles(seconds: total, total: total)
        XCTAssertGreaterThan(late1.feed - late0.feed, late1.takeUp - late0.takeUp, "by the end the feed reel spins fastest")
        XCTAssertEqual(TapeReels.angles(seconds: 10, total: 0).feed, 0)
    }

    // MARK: Scratching and the tape transport

    func testScratchingPlaysThePastAtTheHandsSpeed() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters())
        let fs = dsp.sampleRate
        let tone = run(dsp, seconds: 2) { Float(sin(2 * Double.pi * 440 * Double($0) / fs)) * 0.5 }
        XCTAssertGreaterThan(rmsDB(tone.left[48_000...]), -12)

        // Grab and hold: the music stops (no stuck DC either).
        dsp.setScratch(ScratchControl(active: true, offsetSeconds: 0))
        let held = run(dsp, seconds: 0.5)
        XCTAssertLessThan(rmsDB(held.left[12_000...]), -45)

        // Pull it back half a second over half a second: the tone plays backwards at speed 1.
        var moving: [Float] = []
        for step in 1...50 {
            dsp.setScratch(ScratchControl(active: true, offsetSeconds: -0.5 * Double(step) / 50))
            moving += run(dsp, seconds: 0.01).left
        }
        XCTAssertGreaterThan(rmsDB(moving[4_800...]), -15, "the record sounds while it moves")
        XCTAssertLessThan(dsp.scratchPosition, -0.45 * fs)
        XCTAssertGreaterThan(dsp.scratchPosition, -0.51 * fs)

        // Without music decoded ahead it can't be pushed past the grab.
        dsp.setScratch(ScratchControl(active: true, offsetSeconds: 1))
        _ = run(dsp, seconds: 0.5)
        XCTAssertLessThanOrEqual(dsp.scratchPosition, 0.01)

        // It can't go further back than the music it has heard.
        dsp.setScratch(ScratchControl(active: true, offsetSeconds: -600))
        _ = run(dsp, seconds: 1)
        XCTAssertGreaterThanOrEqual(dsp.scratchPosition, -2 * fs)

        // Letting go hands the output back to the player.
        dsp.setScratch(ScratchControl(active: false, offsetSeconds: 0))
        let live = run(dsp, seconds: 0.5) { Float(sin(2 * Double.pi * 440 * Double($0) / fs)) * 0.5 }
        XCTAssertFalse(dsp.scratchActive)
        XCTAssertGreaterThan(rmsDB(live.left[4_800...]), -12)
    }

    func testScratchingPushesForwardIntoTheMusicAhead() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters())
        let fs = dsp.sampleRate
        _ = run(dsp, seconds: 1) { Float(sin(2 * Double.pi * 440 * Double($0) / fs)) * 0.5 }
        // What comes next in the track, decoded when the record is grabbed.
        let ahead = (0..<Int(2 * fs)).map { Float(sin(2 * Double.pi * 660 * Double($0) / fs)) * 0.5 }
        dsp.setScratch(ScratchControl(active: true, offsetSeconds: 0))
        dsp.scratchFuture = ScratchFuture(left: ahead, right: ahead)
        _ = run(dsp, seconds: 0.2)

        // Push it forwards half a second over half a second: the music ahead plays at speed 1.
        var moving: [Float] = []
        for step in 1...50 {
            dsp.setScratch(ScratchControl(active: true, offsetSeconds: 0.5 * Double(step) / 50))
            moving += run(dsp, seconds: 0.01).left
        }
        XCTAssertGreaterThan(rmsDB(moving[4_800...]), -15, "the record sounds while pushed forwards")
        XCTAssertGreaterThan(dsp.scratchPosition, 0.45 * fs)
        XCTAssertLessThan(dsp.scratchPosition, 0.51 * fs)

        // And back again past the grab, into what had already played.
        for step in 1...50 {
            dsp.setScratch(ScratchControl(active: true, offsetSeconds: 0.5 - 0.8 * Double(step) / 50))
            _ = run(dsp, seconds: 0.01)
        }
        XCTAssertLessThan(dsp.scratchPosition, -0.25 * fs)

        // Never further ahead than what was decoded.
        dsp.setScratch(ScratchControl(active: true, offsetSeconds: 60))
        _ = run(dsp, seconds: 1)
        XCTAssertLessThanOrEqual(dsp.scratchPosition, 2 * fs)
        dsp.setScratch(ScratchControl(active: false, offsetSeconds: 0))
        XCTAssertFalse(dsp.scratchActive)
    }

    /// Moves a grabbed record (or tape) back at `speed` for 0.4 s over `hertz` and returns the sound.
    private func scratchStroke(speed: Double, hertz: Double, tape: Bool) -> [Float] {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters())
        let fs = dsp.sampleRate
        _ = run(dsp, seconds: 1) { Float(sin(2 * Double.pi * hertz * Double($0) / fs)) * 0.5 }
        dsp.setScratch(ScratchControl(active: true, offsetSeconds: 0, tape: tape))
        var out: [Float] = []
        for step in 1...40 {
            dsp.setScratch(ScratchControl(active: true, offsetSeconds: -speed * 0.01 * Double(step), tape: tape))
            out += run(dsp, seconds: 0.01).left
        }
        return Array(out[4_800...])
    }

    func testScratchSoundsLikeAHandOnTheRecord() {
        // A slow drag is quieter and darker than a stroke at full speed.
        let slow = rmsDB(scratchStroke(speed: 0.25, hertz: 440, tape: false)[...])
        let fast = rmsDB(scratchStroke(speed: 1, hertz: 440, tape: false)[...])
        XCTAssertGreaterThan(fast - slow, 8, "the pickup's output follows the speed")
        // A tape head scrubbed slowly is more muffled than a stylus.
        let vinyl = rmsDB(scratchStroke(speed: 0.25, hertz: 6_000, tape: false)[...])
        let tape = rmsDB(scratchStroke(speed: 0.25, hertz: 6_000, tape: true)[...])
        XCTAssertLessThan(tape, vinyl - 4)

        // Over silence the needle still grates while it moves, and is quiet when held.
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters())
        _ = run(dsp, seconds: 1)
        dsp.setScratch(ScratchControl(active: true, offsetSeconds: 0))
        var grit: [Float] = []
        for step in 1...30 {
            dsp.setScratch(ScratchControl(active: true, offsetSeconds: -0.01 * Double(step)))
            grit += run(dsp, seconds: 0.01).left
        }
        XCTAssertGreaterThan(rmsDB(grit[4_800...]), -60)
        let held = run(dsp, seconds: 0.5).left
        XCTAssertLessThan(rmsDB(held[12_000...]), -70)

        // Grabbed while playing, the record is braked to a stop rather than cut.
        let braked = AnalogDSP()
        braked.apply(AnalogFXParameters())
        _ = run(braked, seconds: 1) { Float(sin(2 * Double.pi * 440 * Double($0) / braked.sampleRate)) * 0.5 }
        braked.setScratch(ScratchControl(active: true, offsetSeconds: 0, fromSpeed: 1))
        XCTAssertEqual(braked.scratchVelocity, 1, accuracy: 1e-9)
        _ = run(braked, seconds: 0.1)
        XCTAssertLessThan(abs(braked.scratchVelocity), 0.01)
    }

    func testWindingSoundsAndClunks() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(tapeColor: 1))
        XCTAssertLessThan(rmsDB(run(dsp, seconds: 0.3).left[...]), -120, "silent before winding")
        dsp.apply(AnalogFXParameters(tapeColor: 1, windSpeed: AnalogFXParameters.windSpeed))
        let winding = run(dsp, seconds: 1.5).left
        let clunk = winding[..<480].map { abs($0) }.max() ?? 0
        XCTAssertGreaterThan(clunk, 0.05, "the button latches with a clunk")
        XCTAssertGreaterThan(rmsDB(winding[48_000...]), -45, "motor and tape rush while winding")
        dsp.apply(AnalogFXParameters(tapeColor: 1))
        _ = run(dsp, seconds: 2)
        XCTAssertLessThan(rmsDB(run(dsp, seconds: 0.5).left[...]), -80, "spun down")

        // Every wind sounds different.
        dsp.apply(AnalogFXParameters(tapeColor: 1, windSpeed: -AnalogFXParameters.windSpeed))
        let again = run(dsp, seconds: 1.5).left
        XCTAssertGreaterThan(rmsDB(again[48_000...]), -45)
        XCTAssertNotEqual(Array(again[24_000..<24_100]), Array(winding[24_000..<24_100]))
        dsp.apply(AnalogFXParameters(tapeColor: 1))

        var settings = AnalogSettings()
        XCTAssertEqual(AnalogFXParameters.make(settings: settings, media: .cassette, playing: false, windSpeed: -16).windSpeed, -16)
        settings.enabled = false
        XCTAssertEqual(AnalogFXParameters.make(settings: settings, media: .cassette, playing: false, windSpeed: 16).windSpeed, 0)
        settings.enabled = true
        XCTAssertTrue(AnalogFXParameters.make(settings: settings, media: .vinyl, playing: false, scratching: true).noiseOn,
                      "surface noise keeps going under the hand")
    }

    // MARK: Edition artwork

    func testMediumFormatsMatchTheirMedia() {
        XCTAssertTrue(PhysicalMedia.vinyl.matches(mediumFormat: "12\" Vinyl"))
        XCTAssertTrue(PhysicalMedia.vinyl.matches(mediumFormat: "7\" Vinyl"))
        XCTAssertTrue(PhysicalMedia.cassette.matches(mediumFormat: "Cassette"))
        XCTAssertTrue(PhysicalMedia.cd.matches(mediumFormat: "Enhanced CD"))
        XCTAssertTrue(PhysicalMedia.cd.matches(mediumFormat: "CD"))
        XCTAssertFalse(PhysicalMedia.cd.matches(mediumFormat: "DVD-Video"))
        XCTAssertFalse(PhysicalMedia.cd.matches(mediumFormat: "12\" Vinyl"))
        XCTAssertFalse(PhysicalMedia.vinyl.matches(mediumFormat: "Digital Media"))
    }

    func testFormatEditionsKeepOnlyThatMediaWithArtMostScansFirst() throws {
        let json = """
        {"releases": [
          {"id": "AAA", "date": "1979-11-30", "country": "GB", "media": [{"format": "12\\" Vinyl"}, {"format": "12\\" Vinyl"}],
           "cover-art-archive": {"count": 2, "artwork": true, "back": true}},
          {"id": "bbb", "date": "1985", "country": "US", "media": [{"format": "Cassette"}],
           "cover-art-archive": {"count": 5, "artwork": true}},
          {"id": "ccc", "date": "1980", "country": "DE", "disambiguation": "red vinyl", "media": [{"format": "12\\" Vinyl"}],
           "cover-art-archive": {"count": 6, "artwork": true}},
          {"id": "ddd", "media": [{"format": "12\\" Vinyl"}], "cover-art-archive": {"count": 0, "artwork": false}},
          {"id": "eee", "media": [{"format": "CD"}], "cover-art-archive": {"count": 3, "artwork": true}}
        ]}
        """
        let vinyl = try MusicLookupClient.parseFormatEditions(Data(json.utf8), format: .vinyl)
        XCTAssertEqual(vinyl.map(\.id), ["ccc", "aaa"])
        XCTAssertEqual(vinyl.first?.label, "1980 · DE · 12\" Vinyl · red vinyl")
        XCTAssertEqual(try MusicLookupClient.parseFormatEditions(Data(json.utf8), format: .cassette).map(\.id), ["bbb"])
        XCTAssertEqual(try MusicLookupClient.parseFormatEditions(Data(json.utf8), format: .cd).map(\.id), ["eee"])
        XCTAssertThrowsError(try MusicLookupClient.parseFormatEditions(Data("nope".utf8), format: .vinyl))
    }

    func testDiscogsReleasesAndPhotos() throws {
        let search = """
        {"results": [
          {"id": 11, "type": "release", "year": "1985", "country": "US", "format": ["Cassette", "Album"], "cover_image": "https://st.discogs.com/images/spacer.gif"},
          {"id": 22, "type": "master", "year": "1984"},
          {"id": 33, "type": "release", "year": "1984", "country": "UK", "format": ["Cassette"], "cover_image": "https://i.discogs.com/a.jpg"}
        ]}
        """
        let releases = try MusicLookupClient.parseDiscogsSearch(Data(search.utf8))
        XCTAssertEqual(releases.map(\.id), [33, 11], "pictured releases first, masters left out")
        XCTAssertEqual(releases.last?.label, "1985 · US · Cassette, Album")
        let url = MusicLookupClient.discogsSearchURL(title: "Geogaddi", artist: "Boards of Canada", format: .cassette)
        XCTAssertTrue(url.absoluteString.contains("format=Cassette"))
        XCTAssertTrue(url.absoluteString.contains("type=release"))

        let release = """
        {"images": [
          {"type": "primary", "uri": "https://i.discogs.com/front.jpg", "uri150": "https://i.discogs.com/front-150.jpg"},
          {"type": "secondary", "uri": "https://i.discogs.com/other.jpg", "uri150": "https://i.discogs.com/other-150.jpg"},
          {"type": "secondary", "uri": "https://evil.example/x.jpg"}
        ]}
        """
        let photos = try MusicLookupClient.parseDiscogsRelease(Data(release.utf8), label: "1984 · UK")
        XCTAssertEqual(photos.filter { $0.kind == .front }.map(\.url.absoluteString), ["https://i.discogs.com/front.jpg"])
        // An unlabelled photo is offered as both, kept apart, and never picked for you.
        XCTAssertEqual(photos.filter { $0.kind == .back }.count, 1)
        XCTAssertEqual(photos.filter { $0.kind == .disc }.count, 1)
        XCTAssertEqual(Set(photos.map(\.url)).count, photos.count)
        XCTAssertTrue(photos.allSatisfy { $0.source == .discogs && $0.url.host == "i.discogs.com" })
        let picks = MusicLookupClient.defaultChoices(photos)
        XCTAssertEqual(picks.front?.source, .discogs)
        XCTAssertNil(picks.back)
        XCTAssertTrue(picks.discs.isEmpty)
    }

    func testEditionArtworkIsKeptApartFromDiscArtAndDecodesOldLibraries() throws {
        var record = album()
        XCTAssertNil(try JSONDecoder().decode(Album.self, from: JSONEncoder().encode(record)).formatImages)
        record.formatImages = [AlbumImage(kind: .front, file: "v-front", disc: nil, pixelWidth: 1, pixelHeight: 1, format: .vinyl),
                               AlbumImage(kind: .disc, file: "v-label", disc: 1, pixelWidth: 1, pixelHeight: 1, format: .vinyl),
                               AlbumImage(kind: .disc, file: "cd-disc", disc: 1, pixelWidth: 1, pixelHeight: 1, format: .cd)]
        let restored = try JSONDecoder().decode(Album.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(restored.formatImage(.vinyl, .front)?.file, "v-front")
        XCTAssertEqual(restored.formatImage(.vinyl, .disc)?.file, "v-label")
        XCTAssertNil(restored.formatImage(.cassette, .front))
        XCTAssertNil(restored.backImage)
        // A CD edition's disc stands in for missing disc art; vinyl labels never do.
        XCTAssertEqual(restored.discImages.map(\.file), ["cd-disc"])
        var own = restored
        own.extraImages = [AlbumImage(kind: .disc, file: "own", disc: 1, pixelWidth: 1, pixelHeight: 1)]
        XCTAssertEqual(own.discImages.map(\.file), ["own"])
    }

    // MARK: Audio unit

    func testAudioUnitInstantiatesInProcess() {
        let made = AnalogFXAudioUnit.makeNode()
        XCTAssertNotNil(made)
        made?.kernel.update(AnalogFXParameters(hiss: 0.5, tapeColor: 1, noiseOn: true))
    }

    func testStatusShowsVinylAndCassetteOnlyWhenPlayingOne() {
        let settings = AnalogSettings()
        func status(_ media: PhysicalMedia, _ settings: AnalogSettings = AnalogSettings(), playing: Bool = true,
                    hasTrack: Bool = true, audible: Bool = true) -> AnalogFXStatus? {
            let p = AnalogFXParameters.make(settings: settings, media: media, playing: playing)
            return AnalogFXStatus.make(media: media, settings: settings, parameters: p, hasTrack: hasTrack, audible: audible)
        }
        var noCD = AnalogSettings()
        noCD.cdEnabled = false
        XCTAssertNil(status(.cd, noCD))
        XCTAssertEqual(status(.cd)?.media, .cd)
        XCTAssertNil(status(.vinyl, hasTrack: false))
        XCTAssertEqual(status(.vinyl), AnalogFXStatus(media: .vinyl, enabled: true, sounding: true))
        XCTAssertEqual(status(.cassette, playing: false), AnalogFXStatus(media: .cassette, enabled: true, sounding: false),
                       "auto-mute: paused tape is quiet")
        XCTAssertEqual(status(.vinyl, audible: false), AnalogFXStatus(media: .vinyl, enabled: true, sounding: false),
                       "muted or volume at zero")
        var off = settings
        off.enabled = false
        XCTAssertEqual(status(.cassette, off), AnalogFXStatus(media: .cassette, enabled: false, sounding: false),
                       "still shown, so the effects can be turned back on")
    }

    // MARK: Finer control

    func testDefaultSettingsKeepTheStandardSound() {
        var standard = AnalogSettings()
        standard.intensity = 1
        let vinyl = AnalogFXParameters.make(settings: standard, media: .vinyl, playing: true)
        XCTAssertEqual(vinyl.rumbleScale, 1, accuracy: 1e-6)
        XCTAssertEqual(vinyl.warpScale, 1, accuracy: 1e-6)
        XCTAssertEqual(vinyl.grooveWear, 1, accuracy: 1e-6)
        XCTAssertEqual(vinyl.trebleWear, 0)
        XCTAssertEqual(vinyl.stereoWidth, 0.94, accuracy: 1e-6)
        XCTAssertEqual(vinyl.crackle, 0)
        XCTAssertFalse(vinyl.shellac)
        let tape = AnalogFXParameters.make(settings: standard, media: .cassette, playing: true)
        XCTAssertEqual(tape.flutterScale, 1, accuracy: 1e-6)
        XCTAssertEqual(tape.saturationScale, 1, accuracy: 1e-6)
        XCTAssertEqual(tape.azimuthScale, 1, accuracy: 1e-6)
        XCTAssertEqual(tape.dropouts, 0.1, accuracy: 1e-6)
        XCTAssertEqual(tape.noiseReduction, .off)
        XCTAssertEqual(tape.hum, 0)

        var s = AnalogSettings()
        s.speed = .rpm78
        XCTAssertTrue(AnalogFXParameters.make(settings: s, media: .vinyl, playing: true).shellac)
        XCTAssertFalse(AnalogFXParameters.make(settings: s, media: .cassette, playing: true).shellac)
    }

    func testNewSettingsLoadAndPresetsMatch() {
        let d = defaults()
        XCTAssertEqual(VinylCondition.matching(AnalogSettings.load(d)), .good)
        XCTAssertEqual(CassetteCondition.matching(AnalogSettings.load(d)), .played)
        VinylCondition.thrift.apply(to: d)
        CassetteCondition.dashboard.apply(to: d)
        d.set(NoiseReduction.dolbyC.rawValue, forKey: AnalogSettings.Key.noiseReduction)
        d.set(Cartridge.ceramic.rawValue, forKey: AnalogSettings.Key.cartridge)
        d.set(HumFrequency.hz50.rawValue, forKey: AnalogSettings.Key.humFrequency)
        let loaded = AnalogSettings.load(d)
        XCTAssertEqual(VinylCondition.matching(loaded), .thrift)
        XCTAssertEqual(CassetteCondition.matching(loaded), .dashboard)
        XCTAssertEqual(loaded.noiseReduction, .dolbyC)
        XCTAssertEqual(loaded.cartridge, .ceramic)
        XCTAssertEqual(loaded.humFrequency, .hz50)
        d.set(0.33, forKey: AnalogSettings.Key.warp)
        XCTAssertNil(VinylCondition.matching(AnalogSettings.load(d)), "a slider moved: Custom")
    }

    func testNoiseReductionLowersHiss() {
        func hiss(_ nr: NoiseReduction) -> Double {
            let dsp = AnalogDSP()
            dsp.apply(AnalogFXParameters(hiss: 1, tapeColor: 1, noiseOn: true, noiseReduction: nr))
            return rmsDB(run(dsp, seconds: 2).left[24_000...])
        }
        let off = hiss(.off), b = hiss(.dolbyB), c = hiss(.dolbyC)
        XCTAssertLessThan(b, off - 7)
        XCTAssertLessThan(c, b - 7)
    }

    func testHumSitsOnTheMainsFrequency() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(noiseOn: true, hum: 1, humFrequency: 50))
        let out = Array(run(dsp, seconds: 2).left[48_000...])
        XCTAssertGreaterThan(rmsDB(out[...]), -60)
        // Correlate with 50 Hz and 60 Hz: the hum is at 50.
        func energy(_ hz: Double) -> Double {
            var re = 0.0, im = 0.0
            for (i, x) in out.enumerated() {
                let phase = 2 * Double.pi * hz * Double(i) / dsp.sampleRate
                re += Double(x) * cos(phase); im += Double(x) * sin(phase)
            }
            return re * re + im * im
        }
        XCTAssertGreaterThan(energy(50), energy(60) * 100)
    }

    func testCrackleAddsAFineSteadyNoise() {
        let quiet = AnalogDSP()
        quiet.apply(AnalogFXParameters(vinylColor: 1, noiseOn: true))
        let crackly = AnalogDSP()
        crackly.apply(AnalogFXParameters(vinylColor: 1, noiseOn: true, crackle: 1))
        XCTAssertGreaterThan(rmsDB(run(crackly, seconds: 2).left[24_000...]),
                             rmsDB(run(quiet, seconds: 2).left[24_000...]) + 20)
    }

    func testPrintThroughEchoesASecondLater() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(tapeColor: 1, noiseOn: false, printThrough: 1))
        let fs = dsp.sampleRate
        // A 0.2 s burst, then silence: its echo arrives about 1.2 s later.
        let out = run(dsp, seconds: 2) { i in i < Int(0.2 * fs) ? Float(sin(2 * Double.pi * 300 * Double(i) / fs)) * 0.5 : 0 }.left
        let echo = rmsDB(out[Int(1.25 * fs)..<Int(1.35 * fs)])
        let gap = rmsDB(out[Int(0.6 * fs)..<Int(1.0 * fs)])
        XCTAssertGreaterThan(echo, -50)
        XCTAssertGreaterThan(echo, gap + 20)
    }

    // MARK: Turntable, intensity and immersion

    func testIntensityAndSlidersGoPastTheOldMaximum() {
        var s = AnalogSettings()
        s.intensity = 1
        s.surfaceNoise = 2
        XCTAssertEqual(AnalogFXParameters.make(settings: s, media: .vinyl, playing: true).surfaceNoise, 2, accuracy: 1e-6)
        s.intensity = 3
        XCTAssertEqual(AnalogFXParameters.make(settings: s, media: .vinyl, playing: true).surfaceNoise, 6, accuracy: 1e-6)
        s.intensity = 0
        XCTAssertEqual(AnalogFXParameters.make(settings: s, media: .vinyl, playing: true).surfaceNoise, 0)
        XCTAssertEqual(AnalogSettings().intensity, 1.5, "louder than the calibrated level by default")

        func noise(_ amount: Float) -> Double {
            let dsp = AnalogDSP()
            dsp.apply(AnalogFXParameters(surfaceNoise: amount, noiseOn: true))
            return rmsDB(run(dsp, seconds: 2).left[24_000...])
        }
        XCTAssertGreaterThan(noise(4), noise(1) + 12, "200 % at 200 % intensity is far louder")
    }

    func testTurntableSpeedAgainstTheRecord() {
        var s = AnalogSettings()
        s.speed = .rpm45
        XCTAssertEqual(s.transportRate(media: .vinyl, recordSpeed: .rpm33), 45 / (100.0 / 3), accuracy: 1e-9)
        XCTAssertEqual(s.transportRate(media: .vinyl, recordSpeed: .rpm45), 1, accuracy: 1e-9)
        s.speed = .rpm33
        s.pitch = 0.3
        XCTAssertEqual(s.transportRate(media: .vinyl, recordSpeed: .rpm33), 1.08, accuracy: 1e-9, "held to the ±8 % range")
        s.pitchRange = .extreme
        XCTAssertEqual(s.transportRate(media: .vinyl, recordSpeed: .rpm33), 1.3, accuracy: 1e-9)
        XCTAssertEqual(s.transportRate(media: .cassette, recordSpeed: .rpm78), 1.3, accuracy: 1e-9, "a deck's pitch control")
        XCTAssertEqual(s.transportRate(media: .cd, recordSpeed: .rpm33), 1)
        s.enabled = false
        XCTAssertEqual(s.transportRate(media: .vinyl, recordSpeed: .rpm78), 1)

        var lp = album(genre: "Rock")
        lp.trackIDs = (0..<10).map { _ in UUID() }
        XCTAssertEqual(VinylSpeed.record(for: lp), .rpm33)
        var single = album()
        single.trackIDs = [UUID(), UUID()]
        XCTAssertEqual(VinylSpeed.record(for: single), .rpm45)
        var shellac = album(genre: "Jazz; 78")
        shellac.trackIDs = lp.trackIDs
        XCTAssertEqual(VinylSpeed.record(for: shellac), .rpm78)
        XCTAssertTrue(AnalogFXParameters.make(settings: AnalogSettings(), media: .vinyl, playing: true, recordSpeed: .rpm78).shellac)
    }

    func testRunOutGrooveKeepsTheRecordTurning() {
        let p = AnalogFXParameters.make(settings: AnalogSettings(), media: .vinyl, playing: false, runningOut: true)
        XCTAssertTrue(p.noiseOn && p.runout)
        XCTAssertFalse(AnalogFXParameters.make(settings: AnalogSettings(), media: .cassette, playing: false, runningOut: true).runout)

        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(rotationSeconds: 0.5, vinylColor: 1, noiseOn: true, runout: true))
        let out = run(dsp, seconds: 2.2).left
        // A thump every half second.
        let peaks = stride(from: 0, to: out.count - 4_800, by: 4_800).map { out[$0..<($0 + 4_800)].map { abs($0) }.max() ?? 0 }
        XCTAssertGreaterThanOrEqual(peaks.filter { $0 > 0.02 }.count, 3)
    }

    func testInnerGrooveGrowsTowardTheEndOfTheSide() {
        let early = AnalogFXParameters.make(settings: AnalogSettings(), media: .vinyl, playing: true, sidePosition: 0.3)
        let late = AnalogFXParameters.make(settings: AnalogSettings(), media: .vinyl, playing: true, sidePosition: 1)
        XCTAssertEqual(early.innerGroove, 0)
        XCTAssertGreaterThan(late.innerGroove, 0.3)
    }

    func testAutoReverseClunksAndDropsOut() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(tapeColor: 1, noiseOn: true))
        let fs = dsp.sampleRate
        _ = run(dsp, seconds: 0.5) { Float(sin(2 * Double.pi * 440 * Double($0) / fs)) * 0.3 }
        dsp.apply(AnalogFXParameters(tapeColor: 1, noiseOn: true, sideFlips: 1))
        let out = run(dsp, seconds: 0.5) { Float(sin(2 * Double.pi * 440 * Double($0) / fs)) * 0.3 }.left
        let peak = out[0..<Int(0.01 * fs)].map { abs($0) }.max() ?? 0
        XCTAssertGreaterThan(Double(peak), 0.1, "the clunk")
        XCTAssertLessThan(rmsDB(out[Int(0.15 * fs)..<Int(0.3 * fs)]), -40, "the music drops out while the head turns")
        XCTAssertGreaterThan(rmsDB(out[Int(0.47 * fs)...]), -20, "and comes back")
    }

    // MARK: 8-track

    func testEightTrackFromGenreTag() {
        XCTAssertEqual(PhysicalMedia.automatic(year: 1974, genre: "Rock, 8-Track"), .eightTrack)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1974, genre: "Eight Track"), .eightTrack)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1974, genre: "Soul; 8track"), .eightTrack)
        XCTAssertEqual(PhysicalMedia.automatic(year: 1974, genre: "Rock"), .vinyl, "the decade alone still says vinyl")
        XCTAssertEqual(PhysicalMedia(rawValue: "eightTrack"), .eightTrack)
    }

    func testEightTrackSoundsLikeOne() {
        var s = AnalogSettings()
        s.intensity = 1
        let p = AnalogFXParameters.make(settings: s, media: .eightTrack, playing: true, programChanges: 3)
        XCTAssertEqual(p.tapeColor, 1)
        XCTAssertEqual(p.hiss, 0.35, accuracy: 1e-6)
        XCTAssertGreaterThan(p.hiss, AnalogFXParameters.make(settings: s, media: .cassette, playing: true).hiss)
        XCTAssertEqual(p.crosstalk, 0.3, accuracy: 1e-6)
        XCTAssertGreaterThan(p.tapeAge, 0.3, "duller than a cassette")
        XCTAssertEqual(p.programChanges, 3)
        XCTAssertEqual(p.vinylColor, 0)
        s.programChange = false
        XCTAssertEqual(AnalogFXParameters.make(settings: s, media: .eightTrack, playing: true, programChanges: 3).programChanges, 0)
        XCTAssertEqual(s.transportRate(media: .eightTrack, recordSpeed: .rpm33), 1)
        XCTAssertNotNil(AnalogFXStatus.make(media: .eightTrack, settings: s, parameters: p, hasTrack: true, audible: true))
    }

    func testProgramChangeKaChunk() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(tapeColor: 1, noiseOn: true))
        let fs = dsp.sampleRate
        _ = run(dsp, seconds: 0.5) { Float(sin(2 * Double.pi * 440 * Double($0) / fs)) * 0.3 }
        dsp.apply(AnalogFXParameters(tapeColor: 1, noiseOn: true, programChanges: 1))
        let out = run(dsp, seconds: 1) { Float(sin(2 * Double.pi * 440 * Double($0) / fs)) * 0.3 }.left
        XCTAssertLessThan(rmsDB(out[Int(0.25 * fs)..<Int(0.6 * fs)]), -40, "a gap while the head moves")
        XCTAssertGreaterThan(rmsDB(out[Int(0.85 * fs)...]), -20, "then the next program")
    }

    func testCrosstalkBleedsAnotherProgram() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(tapeColor: 1, noiseOn: false, crosstalk: 1))
        let fs = dsp.sampleRate
        // A burst at the start, then silence: it bleeds back 7.3 s later.
        let out = run(dsp, seconds: 8) { i in i < Int(0.5 * fs) ? Float(sin(2 * Double.pi * 1000 * Double(i) / fs)) * 0.5 : 0 }.left
        let bleed = rmsDB(out[Int(7.4 * fs)..<Int(7.7 * fs)])
        let quiet = rmsDB(out[Int(3 * fs)..<Int(6 * fs)])
        XCTAssertGreaterThan(bleed, -55)
        XCTAssertGreaterThan(bleed, quiet + 20)
    }

    // MARK: Compact Disc

    func testCDParametersAndPresets() {
        var s = AnalogSettings()
        s.intensity = 1
        let clean = AnalogFXParameters.make(settings: s, media: .cd, playing: true)
        XCTAssertEqual(clean.cdColor, 1)
        XCTAssertEqual(clean.cdScratches, 0, "a pristine disc by default")
        XCTAssertEqual(clean.cdDrive, 0.15, accuracy: 1e-6)
        XCTAssertEqual(clean.tapeColor, 0)
        XCTAssertEqual(clean.vinylColor, 0)
        let d = defaults()
        XCTAssertEqual(CDCondition.matching(AnalogSettings.load(d)), .pristine)
        CDCondition.library.apply(to: d)
        XCTAssertEqual(AnalogSettings.load(d).cdScratches, 0.6, accuracy: 1e-9)
        s.cdMechanics = false
        XCTAssertEqual(AnalogFXParameters.make(settings: s, media: .cd, playing: true, cdSpinUps: 2, cdSeeks: 3).cdSeeks, 0)
        s.cdMechanics = true
        XCTAssertEqual(AnalogFXParameters.make(settings: s, media: .cd, playing: true, cdSpinUps: 2, cdSeeks: 3).cdSeeks, 3)
    }

    func testCleanCDIsUntouchedWithoutDriveNoise() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(noiseOn: true, cdColor: 1))
        let fs = dsp.sampleRate
        let input: (Int) -> Float = { Float(sin(2 * Double.pi * 1000 * Double($0) / fs)) * 0.5 }
        let out = run(dsp, seconds: 1, input: input).left
        // The same tone, 4 ms later (the shared delay line).
        let lag = Int(0.004 * fs)
        var error = 0.0
        for i in 10_000..<40_000 { error = max(error, abs(Double(out[i] - input(i - lag)))) }
        XCTAssertLessThan(error, 0.01)
    }

    func testScratchedDiscSkipsAndAntiSkipDropsOut() {
        func play(_ antiSkip: Bool) -> [Float] {
            let dsp = AnalogDSP()
            dsp.apply(AnalogFXParameters(noiseOn: true, cdColor: 1, cdScratches: 6, cdAntiSkip: antiSkip))
            let fs = dsp.sampleRate
            return run(dsp, seconds: 6) { Float(sin(2 * Double.pi * 440 * Double($0) / fs)) * 0.5 }.left
        }
        // A pure tone through a clean player never deviates from its envelope; errors show
        // as samples far from where the sine should be.
        let scratched = play(false)
        let fs = 48_000.0, lag = Int(0.004 * fs)
        var deviations = 0
        for i in 48_000..<scratched.count where abs(Double(scratched[i]) - sin(2 * Double.pi * 440 * Double(i - lag) / fs) * 0.5) > 0.05 {
            deviations += 1
        }
        XCTAssertGreaterThan(deviations, 1_000, "skips and read errors")
        let portable = play(true)
        var streak = 0, longest = 0
        for i in 48_000..<portable.count {
            streak = abs(portable[i]) < 0.001 ? streak + 1 : 0
            longest = max(longest, streak)
        }
        XCTAssertGreaterThan(longest, 300, "anti-skip drops out instead")
    }

    func testCDMechanicsMakeSounds() {
        let dsp = AnalogDSP()
        dsp.apply(AnalogFXParameters(noiseOn: true, cdColor: 1))
        _ = run(dsp, seconds: 0.2)
        dsp.apply(AnalogFXParameters(noiseOn: true, cdColor: 1, cdSpinUps: 1, cdTrayLoads: 1))
        let spin = run(dsp, seconds: 1.2).left
        XCTAssertGreaterThan(rmsDB(spin[0...]), -70)
        dsp.apply(AnalogFXParameters(noiseOn: true, cdColor: 1, cdSpinUps: 1, cdTrayLoads: 1, cdSeeks: 1))
        XCTAssertGreaterThan(rmsDB(run(dsp, seconds: 0.15).left[0...]), -75)
    }
}
