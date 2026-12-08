import XCTest
@testable import CoverFlow

final class AutoMixTests: XCTestCase {
    private let sampleRate = 48_000.0

    /// A synthetic song: a kick on every beat over a bassline, after `lead` seconds of silence.
    private func song(bpm: Double, seconds: Double, lead: Double, bass: Double = 55, drums: Bool = true) -> StereoClip {
        let count = Int(seconds * sampleRate)
        var samples = [Float](repeating: 0, count: count)
        let beat = 60 / bpm * sampleRate
        var index = 0
        while lead * sampleRate + Double(index) * beat < Double(count) {
            let start = Int(lead * sampleRate + Double(index) * beat)
            if drums {
                for i in 0..<Int(0.2 * sampleRate) where start + i < count {
                    let t = Double(i) / sampleRate
                    samples[start + i] += Float(0.6 * exp(-t * 14) * sin(2 * .pi * (50 + 90 * exp(-t * 30)) * t))
                }
            }
            let note = bass * [1, 1, 1.5, 1.335][(index / 4) % 4]
            for i in 0..<Int(beat) where start + i < count {
                let t = Double(i) / sampleRate
                let edge = min(1, t * 200) * min(1, (beat / sampleRate - t) * 200)
                samples[start + i] += Float(0.15 * edge * (sin(2 * .pi * note * t) + 0.4 * sin(2 * .pi * note * 5 * t)))
            }
            index += 1
        }
        return StereoClip(left: samples, right: samples)
    }

    private func ending(_ clip: StereoClip) -> StereoClip {
        clip.slice((clip.count - Int(AutoMix.tailSeconds * sampleRate))..<clip.count)
    }

    private func opening(_ clip: StereoClip) -> StereoClip {
        clip.slice(0..<Int(AutoMix.headSeconds * sampleRate))
    }

    /// Distance from `frame` to the nearest multiple of `period` after `origin`.
    private func offGrid(_ frame: Double, origin: Double, period: Double) -> Double {
        var distance = (frame - origin).truncatingRemainder(dividingBy: period)
        if distance < 0 { distance += period }
        return min(distance, period - distance)
    }

    /// Largest difference between `first[i]` and `second[offset + i]`.
    private func difference(_ first: [Float], _ second: [Float], offset: Int, count: Int) -> Float {
        var worst: Float = 0
        for i in 0..<count { worst = max(worst, abs(first[i] - second[offset + i])) }
        return worst
    }

    func testBeatGridFindsTempoAndBeatPositions() throws {
        for (bpm, lead) in [(92.0, 0.31), (120.0, 0.05), (128.0, 0.77), (174.0, 0.4)] {
            let grid = try XCTUnwrap(AutoMix.beatGrid(opening(song(bpm: bpm, seconds: 31, lead: lead)).mono(), sampleRate: sampleRate))
            // Half or double time is the same pulse.
            let ratio = grid.bpm(sampleRate: sampleRate) / bpm
            let folded = [0.5, 1, 2].min { abs($0 - ratio) < abs($1 - ratio) }!
            XCTAssertEqual(ratio, folded, accuracy: 0.001, "\(bpm) BPM")
            // Onset detection leads each hit by a few milliseconds, the same for every track.
            XCTAssertLessThan(offGrid(grid.phase, origin: lead * sampleRate, period: 60 / bpm * sampleRate), 0.015 * sampleRate, "\(bpm) BPM")
            XCTAssertGreaterThan(grid.confidence, AutoMix.minimumBeatConfidence)
        }
    }

    func testMaterialWithoutASteadyPulseIsNotBeatMatched() throws {
        // Notes at irregular times: nothing to lock to.
        struct Generator: RandomNumberGenerator {
            var state: UInt64 = 0x2545_F491_4F6C_DD1D
            mutating func next() -> UInt64 {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                return state
            }
        }
        var generator = Generator()
        var samples = [Float](repeating: 0, count: Int(30 * sampleRate))
        var time = 0.1
        while time < 29.5 {
            let start = Int(time * sampleRate), pitch = Double.random(in: 200...900, using: &generator)
            for i in 0..<Int(0.3 * sampleRate) where start + i < samples.count {
                let t = Double(i) / sampleRate
                samples[start + i] += Float(0.3 * exp(-t * 8) * sin(2 * .pi * pitch * t))
            }
            time += Double.random(in: 0.08...0.9, using: &generator)
        }
        if let grid = AutoMix.beatGrid(samples, sampleRate: sampleRate) {
            XCTAssertLessThan(grid.confidence, AutoMix.minimumBeatConfidence)
        }
        let loose = StereoClip(left: samples, right: samples)
        let transition = try XCTUnwrap(AutoMix.transition(tail: loose, head: opening(song(bpm: 120, seconds: 31, lead: 0.2)), sampleRate: sampleRate))
        XCTAssertFalse(transition.beatMatched)
    }

    func testBeatMatchedTransitionPutsIncomingBeatsOnTheOutgoingGrid() throws {
        let outgoingLead = 0.31, incomingLead = 1.9
        for (outgoingBPM, incomingBPM) in [(120.0, 126.0), (128.0, 122.0), (100.0, 100.0)] {
            let outgoing = song(bpm: outgoingBPM, seconds: 70, lead: outgoingLead)
            let incoming = opening(song(bpm: incomingBPM, seconds: 31, lead: incomingLead, bass: 65.4))
            let tailStart = outgoing.count - Int(AutoMix.tailSeconds * sampleRate)
            let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: incoming, sampleRate: sampleRate))
            XCTAssertTrue(transition.beatMatched, "\(outgoingBPM) → \(incomingBPM)")

            // Until the overlap the outgoing track is untouched.
            XCTAssertEqual(difference(transition.audio.left, outgoing.left, offset: tailStart, count: Int(10 * sampleRate)), 0)
            // The stream continues with the incoming track exactly where the blend left it.
            XCTAssertEqual(transition.audio.left[transition.audio.count - 1], incoming.left[transition.headResume - 1])
            XCTAssertEqual(transition.anchors.last?.frame, transition.audio.count)
            XCTAssertEqual(try XCTUnwrap(transition.anchors.last).time, Double(transition.headResume) / sampleRate, accuracy: 1e-9)
            XCTAssertEqual(transition.anchors.first?.frame, transition.switchFrame)

            // While both play, every incoming kick lands on an outgoing kick.
            let outgoingBeat = 60 / outgoingBPM * sampleRate, incomingBeat = 60 / incomingBPM * sampleRate
            var checked = 0
            for (from, to) in zip(transition.anchors, transition.anchors.dropFirst()) where Double(from.frame - transition.switchFrame) < 2 * sampleRate {
                var beat = ((from.time - incomingLead) * sampleRate / incomingBeat).rounded(.up)
                while incomingLead + beat * incomingBeat / sampleRate < to.time {
                    let time = incomingLead + beat * incomingBeat / sampleRate
                    let frame = Double(from.frame) + (time - from.time) / (to.time - from.time) * Double(to.frame - from.frame)
                    XCTAssertLessThan(offGrid(frame + Double(tailStart), origin: outgoingLead * sampleRate, period: outgoingBeat),
                                      0.012 * sampleRate, "\(outgoingBPM) → \(incomingBPM)")
                    checked += 1
                    beat += 1
                }
            }
            XCTAssertGreaterThan(checked, 1)

            // The clock never runs backwards, and ends at the recording's own speed.
            for (from, to) in zip(transition.anchors, transition.anchors.dropFirst()) {
                XCTAssertGreaterThan(to.frame, from.frame)
                XCTAssertGreaterThan(to.time, from.time)
            }
            // Two full-level tracks never sum past full scale, and nothing clicks.
            let peak = transition.audio.left.reduce(Float(0)) { max($0, abs($1)) }
            XCTAssertLessThanOrEqual(peak, 1.0001)
            var step: Float = 0, sourceStep: Float = 0
            for i in 1..<transition.audio.count { step = max(step, abs(transition.audio.left[i] - transition.audio.left[i - 1])) }
            for i in 1..<outgoing.count { sourceStep = max(sourceStep, abs(outgoing.left[i] - outgoing.left[i - 1])) }
            XCTAssertLessThan(step, sourceStep * 2.5)
        }
    }

    func testARingOutAfterTheLastBarStillBeatMatches() throws {
        // The band stops nine seconds before the file does; a held chord dies away.
        var outgoing = song(bpm: 124, seconds: 70, lead: 0.2)
        let stop = outgoing.count - Int(9 * sampleRate)
        for i in stop..<outgoing.count {
            let t = Double(i - stop) / sampleRate
            let ring = Float(0.3 * exp(-t * 0.9) * sin(2 * .pi * 220 * t))
            outgoing.left[i] = ring; outgoing.right[i] = ring
        }
        let incoming = opening(song(bpm: 120, seconds: 31, lead: 0.5, bass: 65.4))
        let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: incoming, sampleRate: sampleRate))
        XCTAssertTrue(transition.beatMatched)
        // The blend sits on the last bars the band played, not on the ring-out.
        let tailStart = outgoing.count - Int(AutoMix.tailSeconds * sampleRate)
        XCTAssertLessThan(transition.overlap.lowerBound + tailStart, stop)
        XCTAssertEqual(transition.rate, 124.0 / 120.0, accuracy: 0.002)
    }

    /// Loudest sample of `clip` in `range`.
    private func peak(_ clip: StereoClip, _ range: Range<Int>) -> Float {
        var worst: Float = 0
        for i in range { worst = max(worst, abs(clip.left[i])) }
        return worst
    }

    func testAColdStopGetsATightJoin() throws {
        // 100 against 128 BPM: nothing to beat-match. The outgoing song plays at full level to its last frame.
        let outgoing = song(bpm: 100, seconds: 70, lead: 0.2)
        let incoming = opening(song(bpm: 128, seconds: 31, lead: 0.6))
        let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: incoming, sampleRate: sampleRate))
        XCTAssertFalse(transition.beatMatched)
        // Nothing is laid over the ending: the two songs only touch.
        XCTAssertLessThan(Double(transition.overlap.count) / sampleRate, 0.3)
        XCTAssertGreaterThan(Double(transition.overlap.lowerBound) / sampleRate, AutoMix.tailSeconds - 0.5)
        let tailStart = outgoing.count - Int(AutoMix.tailSeconds * sampleRate)
        XCTAssertEqual(difference(transition.audio.left, outgoing.left, offset: tailStart, count: transition.overlap.lowerBound), 0)
        // The incoming song starts from its first sound, not from its leading silence.
        XCTAssertEqual(Double(transition.headResume - transition.overlap.count) / sampleRate, 0.6, accuracy: 0.06)
        XCTAssertEqual(transition.audio.left[transition.audio.count - 1], incoming.left[transition.headResume - 1], accuracy: 1e-4)
        XCTAssertEqual(transition.anchors.last?.frame, transition.audio.count)
    }

    func testAFadeOutIsSharedWithTheIncomingSong() throws {
        var outgoing = song(bpm: 100, seconds: 70, lead: 0.2)
        // A fourteen-second studio fade, 4 dB a second.
        let fade = outgoing.count - Int(14 * sampleRate)
        for i in fade..<outgoing.count {
            let gain = Float(pow(10, -4 * Double(i - fade) / sampleRate / 20))
            outgoing.left[i] *= gain; outgoing.right[i] *= gain
        }
        let incoming = opening(song(bpm: 128, seconds: 31, lead: 0.3))
        let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: incoming, sampleRate: sampleRate))
        XCTAssertFalse(transition.beatMatched)
        let tailStart = outgoing.count - Int(AutoMix.tailSeconds * sampleRate)
        let entry = Double(transition.overlap.lowerBound + tailStart - fade) / sampleRate
        // The incoming song arrives once the fade is well under way, never over the full-level music...
        XCTAssertGreaterThan(entry, 1.5)
        XCTAssertLessThan(entry, 7)
        // ...and the two share several seconds of it.
        XCTAssertGreaterThan(Double(transition.overlap.count) / sampleRate, 3)
        XCTAssertLessThanOrEqual(Double(transition.overlap.count) / sampleRate, 8.01)
        XCTAssertEqual(difference(transition.audio.left, outgoing.left, offset: tailStart, count: transition.overlap.lowerBound), 0)
    }

    func testALastChordRingsUnderTheIncomingSong() throws {
        var outgoing = song(bpm: 100, seconds: 70, lead: 0.2)
        // The band stops six seconds from the end on a chord that dies away.
        let stop = outgoing.count - Int(6 * sampleRate)
        for i in stop..<outgoing.count {
            let t = Double(i - stop) / sampleRate
            let ring = Float(0.5 * exp(-t * 1.1) * sin(2 * .pi * 220 * t))
            outgoing.left[i] = ring; outgoing.right[i] = ring
        }
        // The incoming song opens on a hit, which must keep its attack.
        let incoming = opening(song(bpm: 128, seconds: 31, lead: 0.3))
        let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: incoming, sampleRate: sampleRate))
        XCTAssertFalse(transition.beatMatched)
        let tailStart = outgoing.count - Int(AutoMix.tailSeconds * sampleRate)
        let entry = Double(transition.overlap.lowerBound + tailStart - stop) / sampleRate
        XCTAssertGreaterThan(entry, 0.2)
        XCTAssertLessThan(entry, 4)
        let attack = transition.overlap.lowerBound + Int(0.04 * sampleRate)
        XCTAssertGreaterThan(peak(transition.audio, attack..<(attack + Int(0.1 * sampleRate))), 0.3)
    }

    func testANearSilentTailIsPlayedUnderTheIncomingSong() throws {
        // The song stops twelve seconds before the file does, leaving faint room noise 46 dB down.
        var outgoing = song(bpm: 100, seconds: 70, lead: 0.2)
        let stop = outgoing.count - Int(12 * sampleRate)
        for i in stop..<outgoing.count { outgoing.left[i] *= 0.005; outgoing.right[i] *= 0.005 }
        let incoming = opening(song(bpm: 128, seconds: 31, lead: 0.3))
        let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: incoming, sampleRate: sampleRate))
        let tailStart = outgoing.count - Int(AutoMix.tailSeconds * sampleRate)
        let entry = Double(transition.overlap.lowerBound + tailStart - stop) / sampleRate
        // No twelve seconds of dead air: the next song starts within a few seconds of the stop.
        XCTAssertGreaterThan(entry, 0)
        XCTAssertLessThan(entry, 3.5)
    }

    func testAPickupBeforeTheFirstBarIsKept() throws {
        let outgoing = song(bpm: 124, seconds: 70, lead: 0.2)
        let incoming = opening(song(bpm: 120, seconds: 31, lead: 0.5, bass: 65.4))
        let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: incoming, sampleRate: sampleRate))
        XCTAssertTrue(transition.beatMatched)
        // The incoming song is heard from its first sound, wherever its first bar falls.
        let first = try XCTUnwrap(transition.anchors.first)
        let begins = first.time - Double(first.frame - transition.overlap.lowerBound) / sampleRate * transition.rate
        XCTAssertEqual(begins, 0.5, accuracy: 0.08)
    }

    func testAQuietCodaIsNotTreatedAsAnEnding() throws {
        // Loud for most of the tail, then eighteen seconds at a quarter of the level, then a cold stop.
        var outgoing = song(bpm: 100, seconds: 70, lead: 0.2)
        let coda = outgoing.count - Int(18 * sampleRate)
        for i in coda..<outgoing.count { outgoing.left[i] *= 0.25; outgoing.right[i] *= 0.25 }
        let incoming = opening(song(bpm: 128, seconds: 31, lead: 0.3))
        let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: incoming, sampleRate: sampleRate))
        // The coda plays out: the join is at the very end, not where the song got quiet.
        XCTAssertGreaterThan(Double(transition.overlap.lowerBound) / sampleRate, AutoMix.tailSeconds - 1.5)
    }

    func testAnIntroBeforeTheDrumsStillBeatMatches() throws {
        let outgoing = song(bpm: 124, seconds: 70, lead: 0.2)
        // Sixteen seconds of a held drone before the band comes in: no pulse to find there.
        var incoming = song(bpm: 120, seconds: 31, lead: 0.5, bass: 65.4)
        let bandIn = Int((0.5 + 32 * 0.5) * sampleRate)
        for i in 0..<bandIn {
            let drone = Float(0.12 * sin(2 * .pi * 110 * Double(i) / sampleRate))
            incoming.left[i] = drone; incoming.right[i] = drone
        }
        let whole = try XCTUnwrap(AutoMix.beatGrid(opening(incoming).mono(), sampleRate: sampleRate))
        XCTAssertLessThan(whole.confidence, AutoMix.minimumBeatConfidence)
        let transition = try XCTUnwrap(AutoMix.transition(tail: ending(outgoing), head: opening(incoming), sampleRate: sampleRate))
        XCTAssertTrue(transition.beatMatched)
        XCTAssertEqual(transition.rate, 124.0 / 120.0, accuracy: 0.002)
    }

    func testTooLittleAudioKeepsTheGaplessJoin() {
        let short = song(bpm: 120, seconds: 5, lead: 0)
        XCTAssertNil(AutoMix.transition(tail: short, head: opening(song(bpm: 120, seconds: 31, lead: 0)), sampleRate: sampleRate))
        XCTAssertNil(AutoMix.transition(tail: ending(song(bpm: 120, seconds: 40, lead: 0)), head: short, sampleRate: sampleRate))
        let silence = StereoClip(silence: Int(30 * sampleRate))
        XCTAssertNil(AutoMix.transition(tail: silence, head: silence, sampleRate: sampleRate))
    }

    func testStretchingChangesTempoWithoutLosingItsPlace() {
        let clip = song(bpm: 120, seconds: 12, lead: 0)
        for rate in [0.94, 1.0, 1.07] {
            let hops = 200
            let result = AutoMix.Stretcher.stretch(clip, mono: clip.mono(), from: 4_800, hops: hops) { _ in rate }
            XCTAssertEqual(result.audio.count, hops * AutoMix.Stretcher.hop)
            let ideal = 4_800 + rate * Double(result.audio.count)
            XCTAssertEqual(Double(result.endInput), ideal, accuracy: Double(2 * AutoMix.Stretcher.search + AutoMix.Stretcher.hop))
            for (hop, position) in result.positions.enumerated() {
                XCTAssertEqual(Double(position), 4_800 + rate * Double(hop * AutoMix.Stretcher.hop), accuracy: Double(2 * AutoMix.Stretcher.search + 2))
            }
            if rate == 1 { XCTAssertLessThan(difference(result.audio.left, clip.left, offset: 4_800, count: result.audio.count), 1e-6) }
        }
    }
}
