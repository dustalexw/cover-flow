import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Planar stereo PCM.
struct StereoClip: Sendable {
    var left: [Float]
    var right: [Float]
    var count: Int { left.count }

    init(left: [Float] = [], right: [Float] = []) {
        precondition(left.count == right.count)
        self.left = left; self.right = right
    }

    init(silence count: Int) {
        left = Array(repeating: 0, count: count); right = left
    }

    mutating func append(_ other: StereoClip) {
        left.append(contentsOf: other.left); right.append(contentsOf: other.right)
    }

    func slice(_ range: Range<Int>) -> StereoClip {
        let bounded = max(0, range.lowerBound)..<min(count, max(range.lowerBound, range.upperBound))
        guard !bounded.isEmpty else { return StereoClip() }
        return StereoClip(left: Array(left[bounded]), right: Array(right[bounded]))
    }

    func mono() -> [Float] {
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count { out[i] = 0.5 * (left[i] + right[i]) }
        return out
    }
}

/// AutoMix: blends the end of one track into the start of the next like a DJ would.
/// When both tracks carry a steady beat at a compatible tempo the incoming track is
/// time-stretched onto the outgoing track's beat grid, the basslines are swapped at
/// the midpoint, and the tempo then glides back to the recording's own. Otherwise the
/// incoming track is brought in over the way the outgoing one actually ends: across
/// its fade, under its last ringing chord, or tight against a cold stop.
///
/// Everything here is pure signal processing on buffers the player already decoded;
/// it never touches the audio engine.
enum AutoMix {
    /// Audio withheld from the end of the outgoing track, and read from the start of
    /// the incoming one, to analyze and blend.
    static let tailSeconds = 30.0
    static let headSeconds = 30.0
    /// Shorter tracks (interludes, skits) keep the plain gapless join.
    static let minimumTrackSeconds = 60.0
    /// The widest tempo change applied to the incoming track.
    static let maximumStretch = 0.08

    struct Anchor: Sendable, Equatable {
        /// Frame in `Transition.audio`.
        var frame: Int
        /// Position in the incoming track, in seconds.
        var time: Double
    }

    struct Transition: Sendable {
        /// Replaces the withheld tail and carries the incoming track up to `headResume`.
        var audio: StereoClip
        /// Frame in `audio` from which the incoming track is the one "now playing".
        var switchFrame: Int
        /// Incoming-track position along `audio`, from `switchFrame` to its end.
        var anchors: [Anchor]
        /// First frame of the head that `audio` does not contain.
        var headResume: Int
        var beatMatched: Bool
        /// Frames of `audio` in which both tracks sound.
        var overlap: Range<Int>
        /// Tempo applied to the incoming track during the overlap: source frames per
        /// output frame. 1 for a crossfade.
        var rate = 1.0
    }

    struct BeatGrid: Sendable, Equatable {
        /// Frames per beat.
        var period: Double
        /// Frame of a beat, in `0..<period`.
        var phase: Double
        /// Frame of a bar start, in `0..<4 * period`.
        var downbeat: Double
        /// How far onsets on the grid stand above chance (in standard errors), in the
        /// weaker half of the clip. Unrelated onsets score about 3 to 5.
        var confidence: Double

        func bpm(sampleRate: Double) -> Double { 60 * sampleRate / period }
    }

    // MARK: Transition

    /// `tail` is the end of the outgoing track; `head` the start of the incoming one.
    /// Returns nil when there is too little audio to blend, and the join stays gapless.
    static func transition(tail: StereoClip, head: StereoClip, sampleRate: Double) -> Transition? {
        let second = Int(sampleRate)
        guard tail.count >= 8 * second, head.count >= 12 * second else { return nil }
        let tailMono = tail.mono(), headMono = head.mono()

        // Where the outgoing track effectively ends, and the incoming one begins.
        let tailLevels = Levels(tailMono, sampleRate: sampleRate)
        let headLevels = Levels(headMono, sampleRate: sampleRate)
        guard let audibleEnd = tailLevels.lastFrame(above: max(tailLevels.reference - 45, -65)),
              let headStart = headLevels.firstFrame(above: max(headLevels.reference - 30, -60)) else { return nil }
        let strongEnd = tailLevels.lastFrame(above: tailLevels.reference - 20) ?? audibleEnd
        let end = min(audibleEnd, strongEnd + second / 4)
        guard end >= 4 * second, headStart < 8 * second else { return nil }

        if let matched = beatMatched(tail: tail, tailMono: tailMono, head: head, headMono: headMono,
                                     end: end, audibleEnd: audibleEnd, headStart: headStart, sampleRate: sampleRate) {
            return matched
        }
        return segue(tail: tail, head: head, tailLevels: tailLevels, headLevels: headLevels,
                     audibleEnd: audibleEnd, headStart: headStart, sampleRate: sampleRate)
    }

    /// The join for songs that don't share a pulse, shaped by how the outgoing one ends.
    /// The incoming song enters once the ending has started to die away and the
    /// outgoing one is gone by the time it would have been silent anyway, so a long
    /// fade is shared, a ringing last chord is played under, and a cold stop gets only
    /// a fifth of a second of overlap. Nothing is laid over a song's last loud bars.
    private static func segue(tail: StereoClip, head: StereoClip, tailLevels: Levels, headLevels: Levels,
                              audibleEnd: Int, headStart: Int, sampleRate: Double) -> Transition? {
        let second = Int(sampleRate)
        let shortest = second / 5
        // What trails on more than 30 dB under the song is its tail, not a coda.
        let musicEnd = min(audibleEnd, tailLevels.lastSmoothedFrame(above: tailLevels.reference - 30) ?? audibleEnd)
        let lastLoud = tailLevels.decayStart(before: musicEnd)
        let decay = max(0, audibleEnd - lastLoud)
        var entry = lastLoud + min(2 * second, max(shortest, decay / 5))
        entry = min(entry, tail.count - shortest)
        let length = min(max(audibleEnd, entry + shortest), entry + 8 * second, tail.count) - entry
        guard entry >= second, length >= shortest, headStart + length < head.count else { return nil }

        // A song that opens on a hit keeps its attack; one that eases in is eased in.
        let opening = headLevels.level(at: headStart + second / 10)
        let rise = opening > headLevels.reference - 6 ? max(1, second * 3 / 100) : min(length, second * 12 / 10)
        var audio = tail.slice(0..<entry)
        var mixed = StereoClip(silence: length)
        var ceiling: Float = 1
        for i in 0..<length {
            let x = Double(i) / Double(length)
            let fade = cos(x * .pi / 2)
            let out = Float(fade * fade)
            let into = i < rise ? Float(sin(Double(i) / Double(rise) * .pi / 2)) : 1
            let al = tail.left[entry + i], ar = tail.right[entry + i]
            let bl = head.left[headStart + i], br = head.right[headStart + i]
            ceiling = max(ceiling, abs(al), abs(ar), abs(bl), abs(br))
            mixed.left[i] = out * al + into * bl
            mixed.right[i] = out * ar + into * br
        }
        limit(&mixed, ceiling: ceiling)
        audio.append(mixed)
        let lead = min(length / 2, second)
        return Transition(audio: audio, switchFrame: entry + lead,
                          anchors: [Anchor(frame: entry + lead, time: Double(headStart + lead) / sampleRate),
                                    Anchor(frame: audio.count, time: Double(headStart + length) / sampleRate)],
                          headResume: headStart + length, beatMatched: false, overlap: entry..<(entry + length))
    }

    private static func beatMatched(tail: StereoClip, tailMono: [Float], head: StereoClip, headMono: [Float],
                                    end: Int, audibleEnd: Int, headStart: Int, sampleRate: Double) -> Transition? {
        // Judge each pulse where the band is playing. A ring-out or fade after the last
        // bar, or an intro before the drums come in, says nothing about whether the
        // song keeps time, and a studio recording stays on its grid through both.
        let second = Int(sampleRate)
        var outgoingGrid: BeatGrid?
        var unjudgedEnding = 0
        for back in [0, 4, 8] {
            let upper = min(end, tailMono.count) - back * second
            guard upper >= 12 * second else { break }
            if let grid = beatGrid(tailMono, in: 0..<upper, sampleRate: sampleRate), grid.confidence >= minimumBeatConfidence {
                outgoingGrid = grid; unjudgedEnding = back * second
                break
            }
        }
        var incomingGrid: BeatGrid?
        for skip in [0, 6, 12] {
            let lower = headStart + skip * second
            guard headMono.count - lower >= 12 * second else { break }
            if let grid = beatGrid(headMono, in: lower..<headMono.count, sampleRate: sampleRate), grid.confidence >= minimumBeatConfidence {
                incomingGrid = grid
                break
            }
        }
        guard let outgoing = outgoingGrid, let incoming = incomingGrid else { return nil }

        // Half- and double-time readings of the same pulse are equally mixable.
        var incomingPeriod = incoming.period
        while incomingPeriod / outgoing.period > 1.5 { incomingPeriod /= 2 }
        while incomingPeriod / outgoing.period < 0.75 { incomingPeriod *= 2 }
        // Input frames of the incoming track consumed per output frame.
        let rate = incomingPeriod / outgoing.period
        guard abs(rate - 1) <= maximumStretch else { return nil }

        // 32, 16 or 8 beats: the longest phrase that fits in twelve seconds.
        var beats = 32
        while beats > 8 && Double(beats) * outgoing.period > 12 * sampleRate { beats /= 2 }
        var length = Int((Double(beats) * outgoing.period).rounded())
        guard length >= Int(3 * sampleRate) else { return nil }
        if unjudgedEnding > 0 {
            // The band has stopped before the song has. Start early enough that half
            // the phrase still has both rhythm sections, and run through the ending.
            let span = Double(unjudgedEnding + length / 2)
            length = max(length, Int(((span / outgoing.period).rounded(.up) * outgoing.period).rounded()))
            guard length <= 16 * second else { return nil }
        }

        // Start on a bar of the outgoing track so the overlap ends with its ending.
        let bar = 4 * outgoing.period
        var start = outgoing.downbeat + ((Double(end - length) - outgoing.downbeat) / bar).rounded() * bar
        while start + Double(length) > Double(audibleEnd) + outgoing.period { start -= bar }
        guard start >= sampleRate else { return nil }
        let barFrame = Int(start.rounded())

        // Bring the incoming track in on its first bar. A doubled period keeps the
        // detected beat phase; a halved one keeps the bar.
        let incomingBar = 4 * incomingPeriod
        let anchor = incomingPeriod >= incoming.period ? incoming.downbeat : incoming.downbeat.truncatingRemainder(dividingBy: incomingBar)
        var entry = anchor + ((Double(headStart) - 0.03 * sampleRate - anchor) / incomingBar).rounded(.up) * incomingBar
        if entry < 0 { entry += incomingBar }
        // Whatever the song plays before that bar (a pickup, a count-in) leads into the
        // overlap rather than being dropped.
        let sourceStart = max(0, min(Int(entry.rounded()), headStart))
        let pickup = Int(((entry - Double(sourceStart)) / rate).rounded())
        guard pickup >= 0, Double(barFrame - pickup) >= sampleRate else { return nil }
        let startFrame = barFrame - pickup
        length += pickup
        let entryFrame = sourceStart

        // After the overlap the tempo returns to the recording's own.
        let glide = abs(rate - 1) < 0.004 ? Int(sampleRate) : Int(6 * sampleRate)
        let hops = (length + glide + Stretcher.hop - 1) / Stretcher.hop
        let needed = entryFrame + Int(Double(hops * Stretcher.hop) * max(rate, 1)) + 2 * Stretcher.size + Stretcher.search
        guard needed < head.count else { return nil }
        let stretched = Stretcher.stretch(head, mono: headMono, from: entryFrame, hops: hops) { frame in
            frame < length ? rate : rate + (1 - rate) * min(1, Double(frame - length) / Double(glide))
        }

        var audio = tail.slice(0..<startFrame)
        audio.append(blend(tail: tail, start: startFrame, incoming: stretched.audio, length: length,
                           swapFrames: Int(outgoing.period), sampleRate: sampleRate))
        audio.append(stretched.audio.slice(length..<stretched.audio.count))

        let switchOffset = length / 2
        var anchors = [Anchor(frame: startFrame + switchOffset,
                              time: stretched.inputPosition(at: switchOffset) / sampleRate)]
        // Twice a second is ample for a clock that is rounded to a quarter second.
        let step = max(1, Int(sampleRate / 2) / Stretcher.hop)
        var hop = switchOffset / Stretcher.hop + 1
        while hop < hops {
            anchors.append(Anchor(frame: startFrame + hop * Stretcher.hop, time: Double(stretched.positions[hop]) / sampleRate))
            hop += step
        }
        anchors.append(Anchor(frame: audio.count, time: Double(stretched.endInput) / sampleRate))
        return Transition(audio: audio, switchFrame: startFrame + switchOffset, anchors: anchors,
                          headResume: stretched.endInput, beatMatched: true,
                          overlap: startFrame..<(startFrame + length), rate: rate)
    }

    static let minimumBeatConfidence = 6.0

    /// The overlap of a beat-matched mix. Above the crossover the two tracks cross
    /// gradually; below it the basslines swap around the midpoint so that only one
    /// kick and bass is ever in charge.
    private static func blend(tail: StereoClip, start: Int, incoming: StereoClip, length: Int,
                              swapFrames: Int, sampleRate: Double) -> StereoClip {
        // Settle the outgoing track's filters before the overlap begins.
        let preroll = min(start, Int(sampleRate / 4))
        var lowOutL = LowPass(sampleRate: sampleRate), lowOutR = LowPass(sampleRate: sampleRate)
        var lowInL = LowPass(sampleRate: sampleRate), lowInR = LowPass(sampleRate: sampleRate)
        for i in (start - preroll)..<start {
            _ = lowOutL.process(tail.left[i]); _ = lowOutR.process(tail.right[i])
        }
        var mixed = StereoClip(silence: length)
        var ceiling: Float = 1
        let swap = max(0.02, min(0.2, Double(swapFrames) / Double(length)))
        for i in 0..<length {
            let x = Double(i) / Double(length)
            let highIn = Float(sin(.pi / 2 * min(1, x / 0.75)))
            let highOut = Float(cos(.pi / 2 * max(0, (x - 0.25) / 0.75)))
            let lowIn = Float(smoothstep((x - 0.5 + swap) / (2 * swap)))
            let lowOut = 1 - lowIn
            let source = start + i
            let al = source < tail.count ? tail.left[source] : 0, ar = source < tail.count ? tail.right[source] : 0
            let bl = incoming.left[i], br = incoming.right[i]
            ceiling = max(ceiling, abs(al), abs(ar), abs(bl), abs(br))
            let alLow = lowOutL.process(al), arLow = lowOutR.process(ar)
            let blLow = lowInL.process(bl), brLow = lowInR.process(br)
            mixed.left[i] = lowOut * alLow + highOut * (al - alLow) + lowIn * blLow + highIn * (bl - blLow)
            mixed.right[i] = lowOut * arLow + highOut * (ar - arLow) + lowIn * brLow + highIn * (br - brLow)
        }
        limit(&mixed, ceiling: ceiling)
        return mixed
    }

    private static func smoothstep(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    /// Holds the sum of two full-level tracks under `ceiling` with a smooth gain
    /// envelope. Both ends of an overlap are a single track, so the gain there is 1.
    private static func limit(_ clip: inout StereoClip, ceiling: Float) {
        let block = 256
        let blocks = clip.count / block
        guard blocks > 8 else { return }
        var gain = [Float](repeating: 1, count: blocks)
        var limited = false
        for b in 2..<(blocks - 2) {
            var peak: Float = 0
            for i in (b * block)..<((b + 1) * block) { peak = max(peak, abs(clip.left[i]), abs(clip.right[i])) }
            if peak > ceiling { gain[b] = ceiling / peak; limited = true }
        }
        guard limited else { return }
        // Reach each reduction early and leave it late.
        var spread = gain
        for b in 0..<blocks {
            for n in max(0, b - 3)...min(blocks - 1, b + 3) { spread[b] = min(spread[b], gain[n]) }
        }
        for _ in 0..<2 {
            var smooth = spread
            for b in 1..<(blocks - 1) { smooth[b] = min(spread[b], (spread[b - 1] + spread[b] + spread[b + 1]) / 3) }
            spread = smooth
        }
        for i in 0..<(blocks * block) {
            let position = (Float(i) + 0.5) / Float(block) - 0.5
            let b = min(blocks - 2, max(0, Int(position.rounded(.down))))
            let t = min(1, max(0, position - Float(b)))
            let g = spread[b] + (spread[b + 1] - spread[b]) * t
            clip.left[i] *= g; clip.right[i] *= g
        }
    }

    // MARK: Levels

    /// Loudness in 50 ms blocks, in dBFS.
    struct Levels {
        let block: Int
        let decibels: [Float]
        /// Loudness over the second around each block.
        let smoothed: [Float]
        /// The level the clip plays at when it is playing: its 80th percentile.
        let reference: Float

        init(_ mono: [Float], sampleRate: Double) {
            block = max(1, Int(sampleRate / 20))
            var values: [Float] = []
            values.reserveCapacity(mono.count / block)
            var index = 0
            while index + block <= mono.count {
                var sum: Float = 0
                for i in index..<(index + block) { sum += mono[i] * mono[i] }
                values.append(10 * log10(max(sum / Float(block), 1e-12)))
                index += block
            }
            decibels = values
            var powers = [Float](repeating: 0, count: values.count + 1)
            for i in 0..<values.count { powers[i + 1] = powers[i] + pow(10, values[i] / 10) }
            smoothed = values.indices.map { i in
                let lower = max(0, i - 10), upper = min(values.count, i + 11)
                return 10 * log10(max((powers[upper] - powers[lower]) / Float(upper - lower), 1e-12))
            }
            let sorted = values.sorted()
            reference = sorted.isEmpty ? -120 : sorted[min(sorted.count - 1, sorted.count * 4 / 5)]
        }

        /// End of the last block whose second-long loudness is above `threshold`.
        func lastSmoothedFrame(above threshold: Float) -> Int? {
            smoothed.lastIndex { $0 > threshold }.map { ($0 + 1) * block }
        }

        /// End of the last block louder than `threshold`.
        func lastFrame(above threshold: Float) -> Int? {
            decibels.lastIndex { $0 > threshold }.map { ($0 + 1) * block }
        }

        func level(at frame: Int) -> Float {
            decibels.isEmpty ? -120 : decibels[min(decibels.count - 1, max(0, frame / block))]
        }

        /// Where the ending begins to die away: the last moment within 8 dB of the
        /// level the song held before its final fall. A fade-out gives a point early
        /// in the fade, a last chord a point just after it is struck, and a song that
        /// simply stops gives its last frame. A quiet coda that holds its level is
        /// music, not an ending, however much louder the song was before it.
        func decayStart(before end: Int) -> Int {
            let span = 60, limit = 400
            let last = min(smoothed.count - 1, end / block - 1)
            guard last > span else { return end }
            // Walk back until three seconds pass without the level falling.
            var index = last - span
            while index > 0, last - index < limit, smoothed[index] - smoothed[index + span] >= 2 { index -= 1 }
            let held = smoothed[index...(index + span)].max() ?? reference
            var loud = index
            for i in index...last where smoothed[i] >= held - 8 { loud = i }
            return min(end, (loud + 1) * block)
        }

        /// Start of the first block louder than `threshold`.
        func firstFrame(above threshold: Float) -> Int? {
            decibels.firstIndex { $0 > threshold }.map { $0 * block }
        }
    }

    // MARK: Beat tracking

    /// The pulse within `range` of `mono`, with beat positions in frames of `mono`.
    static func beatGrid(_ mono: [Float], in range: Range<Int>, sampleRate: Double) -> BeatGrid? {
        guard range.lowerBound > 0 || range.upperBound < mono.count else { return beatGrid(mono, sampleRate: sampleRate) }
        guard var grid = beatGrid(Array(mono[range]), sampleRate: sampleRate) else { return nil }
        grid.phase = (grid.phase + Double(range.lowerBound)).truncatingRemainder(dividingBy: grid.period)
        grid.downbeat = (grid.downbeat + Double(range.lowerBound)).truncatingRemainder(dividingBy: 4 * grid.period)
        return grid
    }

    /// Finds a steady pulse in `mono`, or nil when the clip is too short or silent.
    static func beatGrid(_ mono: [Float], sampleRate: Double) -> BeatGrid? {
        // Onsets are tracked on a ~12 kHz copy in 5 ms steps.
        let decimation = max(1, Int((sampleRate / 12_000).rounded()))
        let rate = sampleRate / Double(decimation)
        let hop = max(1, Int((rate / 200).rounded()))
        let size = 512
        let reduced = mono.count / decimation
        guard reduced >= size + hop * 800 else { return nil }
        var signal = [Float](repeating: 0, count: reduced)
        let scale = 1 / Float(decimation)
        for i in 0..<reduced {
            var sum: Float = 0
            for j in 0..<decimation { sum += mono[i * decimation + j] }
            signal[i] = sum * scale
        }

        let frames = (reduced - size) / hop + 1
        let fft = FFT(size: size)
        let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        let bins = size / 2
        let lowBins = max(2, Int(200 / (rate / Double(size))))
        var previous = [Float](repeating: 0, count: bins)
        var real = [Float](repeating: 0, count: size), imaginary = real
        var flux = [Float](repeating: 0, count: frames), lowFlux = flux
        for frame in 0..<frames {
            let offset = frame * hop
            for i in 0..<size { real[i] = signal[offset + i] * window[i]; imaginary[i] = 0 }
            fft.transform(&real, &imaginary)
            var total: Float = 0, low: Float = 0
            for bin in 1..<bins {
                let magnitude = (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]).squareRoot()
                let compressed = log(1 + 400 * magnitude / Float(size))
                let rise = compressed - previous[bin]
                previous[bin] = compressed
                if rise > 0 { total += rise; if bin <= lowBins { low += rise } }
            }
            if frame > 0 { flux[frame] = total; lowFlux[frame] = low }
        }

        // Onset strength relative to its surroundings.
        let envelopeRate = rate / Double(hop)
        var envelope = subtractingLocalMean(flux, radius: Int(0.4 * envelopeRate))
        let mean = envelope.reduce(0, +) / Float(envelope.count)
        guard mean > 1e-6 else { return nil }
        // Tolerate a few milliseconds of jitter around each beat.
        for _ in 0..<2 {
            var smooth = envelope
            for i in 1..<(envelope.count - 1) { smooth[i] = 0.25 * envelope[i - 1] + 0.5 * envelope[i] + 0.25 * envelope[i + 1] }
            envelope = smooth
        }

        // Tempo from the autocorrelation at one to four beats, gently preferring ~120 BPM.
        let longest = Int(4 * envelopeRate * 60 / 60) + 2
        var correlation = [Float](repeating: 0, count: longest + 1)
        envelope.withUnsafeBufferPointer { e in
            for lag in 1...longest {
                var sum: Float = 0
                let n = e.count - lag
                for i in 0..<n { sum += e[i] * e[i + lag] }
                correlation[lag] = sum / Float(n)
            }
        }
        func correlationAt(_ lag: Double) -> Float {
            let lower = Int(lag)
            guard lower >= 1, lower + 1 <= longest else { return 0 }
            let t = Float(lag - Double(lower))
            return correlation[lower] * (1 - t) + correlation[lower + 1] * t
        }
        var best = (score: -Float.infinity, period: 0.0)
        var bpm = 60.0
        while bpm <= 200 {
            let period = envelopeRate * 60 / bpm
            var score: Float = 0
            for multiple in 1...4 { score += correlationAt(period * Double(multiple)) }
            let octaves = log2(bpm / 120)
            score *= Float(exp(-0.5 * octaves * octaves))
            if score > best.score { best = (score, period) }
            bpm += 0.25
        }
        guard best.period > 0 else { return nil }
        let smoothedMean = envelope.reduce(0, +) / Float(envelope.count)

        // Refine period and phase together against the whole clip.
        func strength(at position: Double) -> Float {
            let lower = Int(position)
            guard lower >= 0, lower + 1 < envelope.count else { return 0 }
            let t = Float(position - Double(lower))
            return envelope[lower] * (1 - t) + envelope[lower + 1] * t
        }
        func comb(period: Double, phase: Double, from: Double = 0, to: Double = .infinity) -> (sum: Float, count: Int) {
            var sum: Float = 0, count = 0
            var position = phase
            let limit = min(to, Double(envelope.count - 1))
            while position < limit {
                if position >= from { sum += strength(at: position); count += 1 }
                position += period
            }
            return (sum, count)
        }
        var refined = (score: -Float.infinity, period: best.period, phase: 0.0)
        for step in -30...30 {
            let period = best.period * (1 + Double(step) * 0.0004)
            var phase = 0.0
            while phase < period {
                let result = comb(period: period, phase: phase)
                let score = result.count > 0 ? result.sum / Float(result.count) : 0
                if score > refined.score { refined = (score, period, phase) }
                phase += 0.5
            }
        }
        // A finer pass around the winner.
        let coarse = refined
        for step in -10...10 {
            let period = coarse.period * (1 + Double(step) * 0.00004)
            for offset in -8...8 {
                let phase = coarse.phase + Double(offset) * 0.125
                guard phase >= 0 else { continue }
                let result = comb(period: period, phase: phase)
                let score = result.count > 0 ? result.sum / Float(result.count) : 0
                if score > refined.score { refined = (score, period, phase) }
            }
        }

        // The grid must hold in both halves of the clip: a steady tempo throughout.
        let middle = Double(envelope.count) / 2
        let first = comb(period: refined.period, phase: refined.phase, to: middle)
        let second = comb(period: refined.period, phase: refined.phase, from: middle)
        guard first.count > 2, second.count > 2 else { return nil }
        // How far the onsets on the grid stand above chance, in standard errors.
        var variance: Float = 0
        for value in envelope { variance += (value - smoothedMean) * (value - smoothedMean) }
        let deviation = max(1e-9, (variance / Float(envelope.count)).squareRoot())
        func score(_ half: (sum: Float, count: Int)) -> Double {
            Double((half.sum / Float(half.count) - smoothedMean) / (deviation / Float(half.count).squareRoot()))
        }
        let confidence = min(score(first), score(second))

        // The bar starts on whichever beat of four carries the most low-end attack.
        let lowEnvelope = subtractingLocalMean(lowFlux, radius: Int(0.4 * envelopeRate))
        var bars = [Float](repeating: 0, count: 4)
        var beat = 0
        var position = refined.phase
        while position < Double(lowEnvelope.count - 2) {
            let index = Int(position.rounded())
            bars[beat % 4] += max(lowEnvelope[max(0, index - 1)], lowEnvelope[index], lowEnvelope[index + 1])
            beat += 1
            position += refined.period
        }
        let downbeat = bars.indices.max { bars[$0] < bars[$1] } ?? 0

        // Envelope index → frame at the centre of its analysis window.
        let framesPerStep = Double(hop * decimation)
        let centre = Double(size / 2 * decimation)
        let period = refined.period * framesPerStep
        var phase = (refined.phase * framesPerStep + centre).truncatingRemainder(dividingBy: period)
        if phase < 0 { phase += period }
        let firstBeat = refined.phase * framesPerStep + centre
        var bar = (firstBeat + Double(downbeat) * period).truncatingRemainder(dividingBy: 4 * period)
        if bar < 0 { bar += 4 * period }
        return BeatGrid(period: period, phase: phase, downbeat: bar, confidence: confidence)
    }

    private static func subtractingLocalMean(_ values: [Float], radius: Int) -> [Float] {
        var prefix = [Float](repeating: 0, count: values.count + 1)
        for i in 0..<values.count { prefix[i + 1] = prefix[i] + values[i] }
        var out = values
        for i in 0..<values.count {
            let lower = max(0, i - radius), upper = min(values.count, i + radius + 1)
            out[i] = max(0, values[i] - (prefix[upper] - prefix[lower]) / Float(upper - lower))
        }
        return out
    }

    // MARK: Time stretching

    /// Waveform-similarity overlap-add: changes tempo without changing pitch, and
    /// keeps every output frame within a few milliseconds of its ideal source position
    /// so that stretched beats stay on the grid.
    enum Stretcher {
        static let size = 2048
        static let hop = size / 2
        static let search = 360

        struct Result {
            var audio: StereoClip
            /// Source frame at the start of each output hop.
            var positions: [Int]
            /// Source frame that continues seamlessly after the last output frame.
            var endInput: Int

            func inputPosition(at outputFrame: Int) -> Double {
                let index = min(positions.count - 1, outputFrame / Stretcher.hop)
                let next = index + 1 < positions.count ? positions[index + 1] : endInput
                let t = Double(outputFrame - index * Stretcher.hop) / Double(Stretcher.hop)
                return Double(positions[index]) + Double(next - positions[index]) * t
            }
        }

        /// Renders `hops * hop` frames starting at `start`. `rate(frame)` is the number
        /// of source frames consumed per output frame at that output frame.
        static func stretch(_ input: StereoClip, mono: [Float], from start: Int, hops: Int,
                            rate: (Int) -> Double) -> Result {
            var out = StereoClip(silence: hops * hop)
            var positions = [start]
            let fade = (0..<hop).map { Float(0.5 - 0.5 * cos(Double.pi * (Double($0) + 0.5) / Double(hop))) }
            let last = input.count - size - 1
            // The first hop is the source itself.
            for i in 0..<hop where start + i < input.count {
                out.left[i] = input.left[start + i]; out.right[i] = input.right[start + i]
            }
            var ideal = Double(start)
            var previous = start
            var scores = [Float](repeating: 0, count: 2 * search + 1)
            for k in 1..<max(1, hops) {
                ideal += rate(k * hop) * Double(hop)
                let natural = min(last, previous + hop)
                let target = min(last - search, max(search, Int(ideal.rounded())))
                var chosen = natural
                if abs(natural - target) > search {
                    // The continuation has drifted too far from where the tempo needs
                    // it: jump to the most similar waveform near the target.
                    correlate(mono, reference: natural, around: target, into: &scores)
                    var bestScore = -Float.infinity
                    var bestOffset = 0
                    for offset in 0...(2 * search) where scores[offset] > bestScore {
                        bestScore = scores[offset]; bestOffset = offset
                    }
                    chosen = target - search + bestOffset
                }
                positions.append(chosen)
                let base = k * hop
                for i in 0..<hop {
                    let rising = fade[i], falling = 1 - rising
                    out.left[base + i] = falling * input.left[previous + hop + i] + rising * input.left[chosen + i]
                    out.right[base + i] = falling * input.right[previous + hop + i] + rising * input.right[chosen + i]
                }
                previous = chosen
            }
            return Result(audio: out, positions: positions, endInput: previous + hop)
        }

        /// Normalized similarity between the `hop` frames at `reference` and each
        /// candidate start in `around ± search`.
        private static func correlate(_ mono: [Float], reference: Int, around target: Int, into scores: inout [Float]) {
            let first = target - search
            let lags = 2 * search + 1
            mono.withUnsafeBufferPointer { m in
                scores.withUnsafeMutableBufferPointer { s in
                    #if canImport(Accelerate)
                    vDSP_conv(m.baseAddress! + first, 1, m.baseAddress! + reference, 1, s.baseAddress!, 1,
                              vDSP_Length(lags), vDSP_Length(hop))
                    #else
                    for lag in 0..<lags {
                        var sum: Float = 0
                        let a = m.baseAddress! + first + lag, b = m.baseAddress! + reference
                        for i in 0..<hop { sum += a[i] * b[i] }
                        s[lag] = sum
                    }
                    #endif
                    var energy: Float = 1e-9
                    for i in 0..<hop { energy += m[first + i] * m[first + i] }
                    for lag in 0..<lags {
                        s[lag] /= energy.squareRoot()
                        let leaving = m[first + lag], entering = m[first + lag + hop]
                        energy = max(1e-9, energy - leaving * leaving + entering * entering)
                    }
                }
            }
        }
    }

    // MARK: Filters

    /// Fourth-order low-pass at the bass crossover. The band above it is the input
    /// minus this output, so the two bands always sum back to the input exactly.
    struct LowPass {
        private var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        private var x1 = [0.0, 0.0], x2 = [0.0, 0.0], y1 = [0.0, 0.0], y2 = [0.0, 0.0]

        init(sampleRate: Double, frequency: Double = 180) {
            let omega = 2 * Double.pi * frequency / sampleRate
            let alpha = sin(omega) / (2 * 0.5.squareRoot())
            let a0 = 1 + alpha
            b0 = (1 - cos(omega)) / 2 / a0
            b1 = (1 - cos(omega)) / a0
            b2 = b0
            a1 = -2 * cos(omega) / a0
            a2 = (1 - alpha) / a0
        }

        mutating func process(_ sample: Float) -> Float {
            var x = Double(sample)
            for stage in 0..<2 {
                let y = b0 * x + b1 * x1[stage] + b2 * x2[stage] - a1 * y1[stage] - a2 * y2[stage]
                x2[stage] = x1[stage]; x1[stage] = x
                y2[stage] = y1[stage]; y1[stage] = y
                x = y
            }
            return Float(x)
        }
    }

    /// Radix-2 complex FFT, in place.
    struct FFT {
        let size: Int
        private let cosines: [Float]
        private let sines: [Float]
        private let reversed: [Int]

        init(size: Int) {
            precondition(size > 1 && size & (size - 1) == 0)
            self.size = size
            cosines = (0..<size / 2).map { Float(cos(2 * Double.pi * Double($0) / Double(size))) }
            sines = (0..<size / 2).map { Float(-sin(2 * Double.pi * Double($0) / Double(size))) }
            let bits = size.trailingZeroBitCount
            reversed = (0..<size).map { index in
                var value = index, result = 0
                for _ in 0..<bits { result = (result << 1) | (value & 1); value >>= 1 }
                return result
            }
        }

        func transform(_ real: inout [Float], _ imaginary: inout [Float]) {
            let n = size
            real.withUnsafeMutableBufferPointer { re in
                imaginary.withUnsafeMutableBufferPointer { im in
                    cosines.withUnsafeBufferPointer { c in
                        sines.withUnsafeBufferPointer { s in
                            reversed.withUnsafeBufferPointer { r in
                                for i in 0..<n where r[i] > i {
                                    let j = r[i]
                                    let tr = re[i]; re[i] = re[j]; re[j] = tr
                                    let ti = im[i]; im[i] = im[j]; im[j] = ti
                                }
                                var length = 2
                                while length <= n {
                                    let half = length / 2, stride = n / length
                                    var start = 0
                                    while start < n {
                                        for k in 0..<half {
                                            let wr = c[k * stride], wi = s[k * stride]
                                            let a = start + k, b = a + half
                                            let xr = re[b] * wr - im[b] * wi
                                            let xi = re[b] * wi + im[b] * wr
                                            re[b] = re[a] - xr; im[b] = im[a] - xi
                                            re[a] += xr; im[a] += xi
                                        }
                                        start += length
                                    }
                                    length <<= 1
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
