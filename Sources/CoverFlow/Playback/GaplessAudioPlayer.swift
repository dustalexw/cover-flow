import AVFoundation
import os

struct AudioSource: Equatable, Sendable {
    var index: Int
    let trackID: UUID
    let url: URL
    var stemFiles: [AudioStem: URL]? = nil
}

/// One continuous PCM stream, with eight seconds of bounded lookahead. Completion
/// callbacks update the UI; they never initiate the next track's audio.
@MainActor
final class GaplessAudioPlayer {
    let visualizerAudio = VisualizerAudioBuffer()
    /// Feeds the visualizer every output cycle (~10 ms) instead of the mixer tap's
    /// 100 ms batches; the tap stays installed as the fallback.
    private lazy var outputTap = OutputRenderTap(audio: visualizerAudio)
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let outputMixer = AVAudioMixerNode()
    /// Vinyl / cassette emulation between the player's mixer and the output.
    private let analogFX = AnalogFXAudioUnit.makeNode()
    /// The turntable's speed: after the emulation, so a record played fast or braking
    /// carries its surface noise and clicks with it, as a real one does.
    private let varispeed = AVAudioUnitVarispeed()
    private var stemNodes: [AudioStem: AVAudioPlayerNode] = [:]
    private var pump: Task<Void, Never>?
    private var decodingCancellation: PlaybackCancellation?
    private var generation = UUID()
    private var segments: [Segment] = []
    private var scheduledFrames: AVAudioFramePosition = 0
    private var pausedFrames: AVAudioFramePosition = 0
    private var finishedScheduling = false
    private var pendingFailure: (AudioSource, Error)?
    private var wantsPlayback = false
    private var reportedSegment: UUID?
    private var lastReportedTime: Double?
    private var ended = false
    private var decodingSource: AudioSource?
    private var configurationObserver: NSObjectProtocol?
    /// Engine and player-node calls that can wait on the output device (start, play,
    /// pause, stop, scheduling) run here, in order, and never on the main thread. An
    /// output that won't start (a monitor's DisplayPort audio just after wake, say)
    /// holds each of these calls for about ten seconds before failing.
    private let audioQueue = DispatchQueue(label: "CoverFlow.audio-engine", qos: .userInitiated)
    /// Main-thread intent: a start has been issued for this generation and not paused since.
    private var nodeStarted = false
    /// The generation whose nodes the audio queue has actually started (nil once paused
    /// or stopped). The clock is read from the node only when it matches.
    private let liveGeneration = OSAllocatedUnfairLock<UUID?>(initialState: nil)

    private struct Segment {
        let id = UUID()
        var source: AudioSource
        let startFrame: AVAudioFramePosition
        var endFrame: AVAudioFramePosition
        let offset: Double
        let duration: Double
    }

    var nextSource: ((AudioSource) -> AudioSource?)?
    var onTrackChanged: ((AudioSource, Double, Bool) -> Void)?
    var onStateChanged: (() -> Void)?
    var onTimeChanged: ((Double) -> Void)?
    var onEnd: (() -> Void)?
    var onFailure: ((AudioSource, Error) -> Void)?
    private(set) var source: AudioSource?
    private(set) var currentTime: Double = 0
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    var volume: Float = 0.8 { didSet { updateVolume() } }
    var isMuted = false { didSet { updateVolume() } }

    init() {
        engine.attach(node)
        engine.attach(outputMixer)
        engine.connect(node, to: outputMixer, format: PCMDecoder.outputFormat)
        for stem in AudioStem.allCases {
            let stemNode = AVAudioPlayerNode()
            stemNodes[stem] = stemNode; engine.attach(stemNode)
            engine.connect(stemNode, to: outputMixer, format: PCMDecoder.outputFormat)
        }
        engine.attach(varispeed)
        varispeed.bypass = true
        if let analogFX {
            engine.attach(analogFX.node)
            engine.connect(outputMixer, to: analogFX.node, format: PCMDecoder.outputFormat)
            engine.connect(analogFX.node, to: varispeed, format: PCMDecoder.outputFormat)
        } else {
            engine.connect(outputMixer, to: varispeed, format: PCMDecoder.outputFormat)
        }
        engine.connect(varispeed, to: engine.mainMixerNode, format: PCMDecoder.outputFormat)
        let audio = visualizerAudio
        outputMixer.installTap(onBus: 0, bufferSize: 512, format: PCMDecoder.outputFormat) { buffer, _ in
            guard let channels = buffer.floatChannelData, buffer.format.channelCount >= 2 else { return }
            audio.append(left: channels[0], right: channels[1], frames: Int(buffer.frameLength))
        }
        updateVolume()
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // A new output device may render in a different format; reattach.
                self?.outputTap.uninstall()
                guard let self, let source = self.source else { return }
                self.load(source, autoplay: self.wantsPlayback, at: self.currentTime)
            }
        }
    }

    deinit {
        decodingCancellation?.cancel()
        pump?.cancel()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    /// Volume is applied after the analog emulation, so vinyl noise, clicks, scratching and
    /// tape hiss rise and fall with the music, and the emulation always works on the
    /// music at full level (its saturation and groove distortion don't change with volume).
    private func updateVolume() { engine.mainMixerNode.outputVolume = isMuted ? 0 : volume }

    /// The platter's (or capstan's) speed, 1 normal, and a level that fades the music in
    /// and out as it spins up or brakes. Speed changes pitch and tempo together.
    func setTransport(rate: Float, level: Float = 1) {
        let r = max(0.25, min(4, rate.isFinite ? rate : 1))
        varispeed.rate = r
        varispeed.bypass = abs(r - 1) < 0.0001 && level >= 1
        outputMixer.outputVolume = max(0, min(1, level))
    }

    /// Vinyl surface noise, clicks and tape hiss, wow and flutter (see AnalogFX.swift).
    func setAnalogFX(_ parameters: AnalogFXParameters) {
        analogFX?.kernel.update(parameters)
    }

    /// Hands the record to the user's hand, or back to the player.
    func setScratch(_ control: ScratchControl) {
        analogFX?.kernel.updateScratch(control)
    }

    /// Decoded music ahead of the grab, so the record can be pushed forwards.
    func setScratchFuture(_ audio: ScratchFuture?) {
        analogFX?.kernel.setScratchFuture(audio)
    }

    func setStemMix(_ settings: StemMixSettings) {
        for (stem, node) in stemNodes { node.volume = settings.gain(stem) }
    }

    func load(_ source: AudioSource, autoplay: Bool, at start: Double = 0) {
        reset()
        self.source = source
        currentTime = start
        wantsPlayback = autoplay
        isPlaying = autoplay
        isBuffering = autoplay
        onStateChanged?()
        let token = generation
        let cancellation = PlaybackCancellation()
        decodingCancellation = cancellation
        pump = Task { [weak self] in
            var tail = source
            var offset = start
            var decoder: PCMDecoder?
            var stemDecoders: [AudioStem: PCMDecoder] = [:]
            while !Task.isCancelled {
                // Keep the player alive for one operation, not for the lifetime
                // of this task (which the player itself owns).
                guard let self, self.generation == token else { return }
                self.poll()
                guard self.generation == token else { return }
                let rendered = self.renderedFrames
                if !self.finishedScheduling && self.scheduledFrames - rendered < 8 * AVAudioFramePosition(PCMDecoder.sampleRate) {
                    do {
                        if decoder == nil {
                            self.decodingSource = tail
                            let opened = try await Task.detached { [url = tail.url, offset] in try PCMDecoder(url: url, start: offset, cancellation: cancellation) }.value
                            guard self.generation == token else { return }
                            decoder = opened
                            stemDecoders = [:]
                            for (stem, url) in tail.stemFiles ?? [:] {
                                let stemDecoder = try await Task.detached { [offset] in try PCMDecoder(url: url, start: offset, cancellation: cancellation) }.value
                                guard self.generation == token else { return }
                                guard abs(stemDecoder.duration - opened.duration) < 1 / PCMDecoder.sampleRate else {
                                    throw NSError(domain: "StemMix", code: 1, userInfo: [NSLocalizedDescriptionKey: "The stems have different lengths. Prepare the track again."])
                                }
                                stemDecoders[stem] = stemDecoder
                            }
                            self.segments.append(Segment(source: tail, startFrame: self.scheduledFrames,
                                                         endFrame: self.scheduledFrames, offset: offset, duration: opened.duration))
                        }
                        let chunk = try await decoder!.read()
                        guard self.generation == token else { return }
                        if let chunk {
                            var stemChunks: [(AudioStem, AVAudioPCMBuffer)] = []
                            for (stem, decoder) in stemDecoders {
                                guard let separated = try await decoder.read(), separated.buffer.frameLength == chunk.buffer.frameLength else {
                                    throw NSError(domain: "StemMix", code: 2, userInfo: [NSLocalizedDescriptionKey: "A stem ended early. Prepare the track again."])
                                }
                                stemChunks.append((stem, separated.buffer))
                            }
                            guard self.generation == token else { return }
                            if !stemChunks.isEmpty {
                                // The primary stream remains the silent clock. Separated nodes
                                // share its sample timeline and respond to gain changes immediately.
                                if let channels = chunk.buffer.floatChannelData {
                                    for channel in 0..<Int(chunk.buffer.format.channelCount) {
                                        channels[channel].initialize(repeating: 0, count: Int(chunk.buffer.frameLength))
                                    }
                                }
                                let time = AVAudioTime(sampleTime: self.scheduledFrames, atRate: PCMDecoder.sampleRate)
                                let scheduled = stemChunks.compactMap { pair in self.stemNodes[pair.0].map { ($0, pair.1) } }
                                self.audioQueue.async {
                                    for (node, buffer) in scheduled { node.scheduleBuffer(buffer, at: time, options: [], completionHandler: nil) }
                                }
                            }
                            self.scheduledFrames += AVAudioFramePosition(chunk.buffer.frameLength)
                            self.segments[self.segments.count - 1].endFrame = self.scheduledFrames
                            let endFrame = self.scheduledFrames
                            let node = self.node, buffer = chunk.buffer
                            self.audioQueue.async {
                                node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                                    Task { @MainActor in
                                        guard let self, self.generation == token else { return }
                                        self.poll(completedThrough: endFrame)
                                    }
                                }
                            }
                        }
                        if chunk == nil || chunk!.isLast {
                            if let next = self.nextSource?(tail) {
                                tail = next
                                offset = 0
                                decoder = nil
                            } else {
                                self.finishedScheduling = true
                            }
                        }
                        if self.wantsPlayback && !self.nodeStarted && self.readyToStart {
                            self.startNode()
                            self.isBuffering = false
                            self.onStateChanged?()
                        }
                        continue
                    } catch {
                        guard self.generation == token else { return }
                        self.pendingFailure = (tail, error)
                        self.finishedScheduling = true
                        // Empty failed segments must not mask the preceding track.
                        self.segments.removeAll { $0.startFrame == $0.endFrame }
                        if self.wantsPlayback && self.scheduledFrames > 0 && !self.nodeStarted {
                            self.startNode(); self.isBuffering = false; self.onStateChanged?()
                        }
                        self.poll()
                    }
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    private var renderedFrames: AVAudioFramePosition {
        guard nodeStarted, liveGeneration.withLock({ $0 }) == generation, node.isPlaying else { return pausedFrames }
        guard let time = node.lastRenderTime, let position = node.playerTime(forNodeTime: time) else { return 0 }
        return max(0, position.sampleTime)
    }

    private func poll(completedThrough: AVAudioFramePosition = 0, forceTime: Bool = false) {
        let token = generation
        let frame = max(renderedFrames, wantsPlayback ? completedThrough : 0)
        if let segment = segments.last(where: { $0.startFrame <= frame && $0.endFrame > $0.startFrame }) {
            source = segment.source
            currentTime = min(segment.duration, segment.offset + Double(min(frame, segment.endFrame) - segment.startFrame) / PCMDecoder.sampleRate)
            if reportedSegment != segment.id {
                let transitioned = reportedSegment != nil
                reportedSegment = segment.id
                onTrackChanged?(segment.source, segment.duration, transitioned)
                guard generation == token else { return }
            }
            if forceTime || lastReportedTime == nil || abs(currentTime - lastReportedTime!) >= 0.25 {
                lastReportedTime = currentTime
                onTimeChanged?(currentTime)
                guard generation == token else { return }
            }
            // Retain only the active track and future tracks, even on Repeat One.
            segments.removeAll { $0.endFrame <= segment.startFrame && $0.id != segment.id }
        }
        if finishedScheduling && frame >= scheduledFrames && !ended {
            ended = true
            let failure = pendingFailure
            pause()
            if let failure { onFailure?(failure.0, failure.1) } else { onEnd?() }
        }
    }

    private var readyToStart: Bool {
        scheduledFrames >= 2 * AVAudioFramePosition(PCMDecoder.sampleRate) || (finishedScheduling && scheduledFrames > 0)
    }

    /// Starts the engine (if needed) and the nodes on the audio queue. The main thread
    /// never waits for the output device; a failure comes back as `onFailure`.
    private func startNode() {
        nodeStarted = true
        let token = generation
        let engine = engine, node = node, stems = Array(stemNodes.values), live = liveGeneration
        // Every stem must be armed before the shared start time reaches the
        // render thread. Cold multi-node starts need more headroom on slower Macs.
        let lead = source?.stemFiles?.isEmpty == false ? 0.15 : 0.03
        audioQueue.async { [weak self] in
            var startedEngine = false
            var failure: Error?
            do {
                #if os(iOS)
                try AVAudioSession.sharedInstance().setActive(true)
                #endif
                if !engine.isRunning {
                    try engine.start()
                    startedEngine = true
                }
                // Playing a node on a stopped engine raises an Objective-C exception
                // (which once took the app down), so check again right before.
                guard engine.isRunning else { throw outputNotRunningError(nil) }
                let time = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: lead))
                node.play(at: time)
                for node in stems { node.play(at: time) }
                live.withLock { $0 = token }
            } catch {
                failure = error
            }
            let started = startedEngine, result = failure
            Task { @MainActor in
                self?.startFinished(token: token, startedEngine: started, failure: result)
            }
        }
    }

    private func startFinished(token: UUID, startedEngine: Bool, failure: Error?) {
        if startedEngine { outputTap.install(on: engine) }
        guard let failure, token == generation, nodeStarted else { return }
        nodeStarted = false
        guard wantsPlayback else { return }
        pause()
        if let source { onFailure?(source, outputNotRunningError(failure)) }
    }

    func play() {
        wantsPlayback = true
        isPlaying = true
        if nodeStarted { isBuffering = false }
        else if readyToStart { startNode(); isBuffering = false }
        else { isBuffering = true }
        onStateChanged?()
    }

    func pause() {
        let token = generation
        pausedFrames = renderedFrames
        nodeStarted = false
        pauseNodes()
        visualizerAudio.clear()
        wantsPlayback = false
        isPlaying = false
        isBuffering = false
        // Commit the frozen render position before returning. The UI/pump may
        // have been delayed while the audio thread continued playing.
        poll(forceTime: true)
        guard generation == token else { return }
        onStateChanged?()
    }

    private func pauseNodes() {
        let nodes = [node] + Array(stemNodes.values), live = liveGeneration
        audioQueue.async {
            live.withLock { $0 = nil }
            for node in nodes { node.pause() }
        }
    }

    func seek(to seconds: Double) {
        guard let source else { return }
        load(source, autoplay: wantsPlayback, at: seconds)
    }

    func synchronize() { poll(forceTime: true) }

    /// Queue edits must invalidate every prepared successor, including a decode
    /// currently in flight. An unchanged prepared sequence keeps playing.
    func refreshUpcoming(current: AudioSource) {
        guard source?.trackID == current.trackID else { return }
        if source == current, let active = segments.firstIndex(where: { $0.id == reportedSegment }) {
            var previous = current
            var matches = true
            for segment in segments.dropFirst(active + 1) {
                if segment.source != nextSource?(previous) { matches = false; break }
                previous = segment.source
            }
            if let decodingSource, decodingSource != previous && decodingSource != nextSource?(previous) { matches = false }
            if finishedScheduling && nextSource?(previous) != nil { matches = false }
            if matches { return }
        }
        load(current, autoplay: wantsPlayback, at: currentTime)
    }

    func stop() {
        reset()
        source = nil
        currentTime = 0
        wantsPlayback = false
        isPlaying = false
        isBuffering = false
        onStateChanged?()
    }

    private func reset() {
        visualizerAudio.clear()
        generation = UUID()
        decodingCancellation?.cancel()
        pump?.cancel()
        pump = nil
        nodeStarted = false
        let nodes = [node] + Array(stemNodes.values), live = liveGeneration
        audioQueue.async {
            live.withLock { $0 = nil }
            for node in nodes { node.stop() }
        }
        segments.removeAll()
        scheduledFrames = 0
        pausedFrames = 0
        finishedScheduling = false
        pendingFailure = nil
        reportedSegment = nil
        lastReportedTime = nil
        decodingSource = nil
        ended = false
    }
}

/// Core Audio's 'stop' (kAudioHardwareNotRunningError): the output device would not run.
let audioDeviceNotRunningCode = 0x7374_6F70

/// Explains an output device that won't start in words, rather than Core Audio's
/// "error 1937010544". Other errors pass through unchanged.
func outputNotRunningError(_ underlying: Error?) -> Error {
    if let underlying, (underlying as NSError).code != audioDeviceNotRunningCode { return underlying }
    var info: [String: Any] = [NSLocalizedDescriptionKey:
        "The sound output didn’t start. If a display or other device just woke up, choose another output in Sound settings, or try again in a moment."]
    if let underlying { info[NSUnderlyingErrorKey] = underlying }
    return NSError(domain: "CoverFlow.Playback", code: audioDeviceNotRunningCode, userInfo: info)
}
