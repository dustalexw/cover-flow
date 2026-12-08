import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Volume analysis and leveling with the mp3gain, aacgain and rsgain command-line tools.
///
/// rsgain covers the formats the other two can't touch (FLAC, Ogg, Opus, WavPack and
/// more). It leaves the audio alone and writes ReplayGain tags, which `ReplayGain`
/// applies as Cover Flow plays the file.
///
/// mp3gain and aacgain change the volume stored in the audio frames themselves, without decoding and
/// re-encoding, so the result plays at the new level in every player and loses no
/// quality. They record what they changed in the file's tags, which is what Undo
/// reads. Cover Flow runs the installed tools rather than reimplementing them: the
/// songs being rewritten are the user's only copies.
enum VolumeGain {
    enum Action: Sendable, Equatable {
        /// Measure every song, and each album as a whole, without touching a file.
        case analyze
        /// Every song to the same loudness.
        case track
        /// One change per album, keeping the songs' loudness relative to each other.
        case album
        /// Turn the volume up or down by this many steps, without measuring anything.
        case change(steps: Int)
        /// Put back what earlier changes did.
        case undo

        var activity: String {
            switch self {
            case .analyze: return "Analyzing volume"
            case .track, .album: return "Leveling volume"
            case .change: return "Changing volume"
            case .undo: return "Undoing volume changes"
            }
        }
    }

    enum Tool: String, CaseIterable, Sendable {
        case mp3gain, aacgain, rsgain
    }

    enum Format: Sendable {
        /// MP3 and AAC have their volume changed in the file itself.
        case mp3, aac
        /// Formats that get ReplayGain tags instead, applied during playback.
        case tagged

        init?(_ file: URL) {
            switch file.pathExtension.lowercased() {
            case "mp3": self = .mp3
            // AAC in an MPEG-4 container. aacgain turns away Apple Lossless itself.
            case "m4a", "m4b", "m4r", "mp4": self = .aac
            case "flac", "ogg", "oga", "opus", "wv", "ape", "mpc", "wav", "aiff", "aif", "wma": self = .tagged
            default: return nil
            }
        }

        /// The tool whose absence leaves this format alone.
        var needs: Tool {
            switch self {
            case .mp3: return .mp3gain
            case .aac: return .aacgain
            case .tagged: return .rsgain
            }
        }
    }

    static func isRsgain(_ tool: URL) -> Bool { tool.lastPathComponent == Tool.rsgain.rawValue }

    /// The loudness both tools aim for unless told otherwise.
    static let standardTarget = 89.0
    static let targetRange = 80.0...100.0
    static let targetDefaultsKey = "gain.targetDecibels"
    static var target: Double {
        let stored = UserDefaults.standard.object(forKey: targetDefaultsKey) as? Double ?? standardTarget
        return min(targetRange.upperBound, max(targetRange.lowerBound, stored))
    }

    /// The tools' unit of change: a quarter of a doubling, about 1.5 dB.
    static let step = 5 * log10(2.0)
    /// The loudest sample a file holds without clipping, on the tools' scale.
    static let fullScale = 32767.0
    /// The range offered for a change made by hand: 12 steps, about 18 dB, either way.
    static let manualSteps = -12...12

    /// Whole steps nearest to a change in dB, as the tools round it.
    static func steps(for decibels: Double) -> Int { Int((decibels / step).rounded()) }

    /// The most steps a file with this peak can go up without clipping. Negative when it
    /// clips already.
    static func headroom(peak: Double) -> Int {
        peak > 0 ? Int((4 * log2(fullScale / peak)).rounded(.down)) : 255
    }

    /// What -d adds to the standard target to reach `target`; nil at the standard itself.
    static func offset(for target: Double) -> Double? {
        let offset = ((target - standardTarget) * 10).rounded() / 10
        return abs(offset) >= 0.05 ? offset : nil
    }

    /// "+3 dB", "−1.5 dB": steps as the round figures people know them by.
    static func label(steps: Int) -> String {
        guard steps != 0 else { return "0 dB" }
        return (steps > 0 ? "+" : "−") + String(format: "%g dB", abs(Double(steps)) * 1.5)
    }

    /// Where a copy built for Cover Flow goes (build-aacgain.command puts aacgain here).
    static var toolsFolder: URL { AppPaths.root.appendingPathComponent("Tools", isDirectory: true) }
    /// Cover Flow's own copy, Homebrew on Apple silicon and Intel, MacPorts, then the system.
    static var searchFolders: [String] {
        [toolsFolder.path, "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/usr/bin"]
    }
    static let installHint = "In Terminal: brew install rsgain mp3gain (rsgain for FLAC and other tagged formats). For AAC, Homebrew no longer has aacgain: double-click build-aacgain.command in the Cover Flow source folder, or use MacPorts (sudo port install aacgain)"

    static func locate(_ tool: Tool, in folders: [String] = searchFolders) -> URL? {
        folders.map { URL(fileURLWithPath: $0).appendingPathComponent(tool.rawValue) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func installedTools(in folders: [String] = searchFolders) -> [Tool: URL] {
        var found: [Tool: URL] = [:]
        for tool in Tool.allCases { found[tool] = locate(tool, in: folders) }
        return found
    }

    /// aacgain is mp3gain with AAC added, so it can stand in for mp3gain.
    static func tool(for format: Format, among tools: [Tool: URL]) -> URL? {
        switch format {
        case .mp3: return tools[.mp3gain] ?? tools[.aacgain]
        case .aac: return tools[.aacgain]
        case .tagged: return tools[.rsgain]
        }
    }

    // MARK: Planning

    struct Job: Sendable, Equatable {
        var tool: URL
        var files: [URL]
        /// Shown while the job runs.
        var name: String
    }

    struct Plan: Sendable, Equatable {
        var jobs: [Job] = []
        /// Songs in formats no tool handles, or that the action can't be done to.
        var unsupported = 0
        /// Songs whose files are not where the collection last saw them.
        var missing = 0
        /// Songs that could be leveled if this tool were installed.
        var needing: [Tool: Int] = [:]

        var fileCount: Int { jobs.reduce(0) { $0 + $1.files.count } }
    }

    /// Changes to single songs and undo run one file at a time, so one bad file cannot
    /// stop the rest. Analysis and an album change must see all of an album's songs in
    /// a single run: that is what measures the album as a whole. So must tagging with
    /// rsgain, which writes the album's figures beside each song's. A change by a set
    /// amount has no meaning for a tagged format, whose audio is never rewritten.
    static func plan(albums: [(title: String, files: [URL])], action: Action, tools: [Tool: URL],
                     exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> Plan {
        var plan = Plan()
        for album in albums {
            var groups: [(tool: URL, files: [URL])] = []
            for file in album.files {
                guard let format = Format(file) else { plan.unsupported += 1; continue }
                if case .change = action, format == .tagged { plan.unsupported += 1; continue }
                guard exists(file) else { plan.missing += 1; continue }
                guard let tool = tool(for: format, among: tools) else {
                    plan.needing[format.needs, default: 0] += 1
                    continue
                }
                if let index = groups.firstIndex(where: { $0.tool == tool }) { groups[index].files.append(file) }
                else { groups.append((tool, [file])) }
            }
            for group in groups {
                if action == .album || action == .analyze || (action == .track && isRsgain(group.tool)) {
                    plan.jobs.append(Job(tool: group.tool, files: group.files, name: album.title))
                } else {
                    plan.jobs += group.files.map { Job(tool: group.tool, files: [$0], name: $0.deletingPathExtension().lastPathComponent) }
                }
            }
        }
        return plan
    }

    // MARK: Running

    struct Outcome: Sendable, Equatable {
        var changed = 0
        var unchanged = 0
        var failed = 0
        /// What the tool said about a failure.
        var message: String?
        /// Songs given ReplayGain tags, and songs that had them taken away.
        var tagged = 0
        var untagged = 0

        static func + (a: Outcome, b: Outcome) -> Outcome {
            Outcome(changed: a.changed + b.changed, unchanged: a.unchanged + b.unchanged, failed: a.failed + b.failed,
                    message: a.message ?? b.message, tagged: a.tagged + b.tagged, untagged: a.untagged + b.untagged)
        }
    }

    /// One run's result, file by file.
    struct Report: Sendable, Equatable {
        var outcome = Outcome()
        /// What the tool measured, before any change it then made.
        var measured: [URL: VolumeReading] = [:]
        /// Steps the run changed each file by; 0 for a file it found needed none.
        var applied: [URL: Int] = [:]
        /// Files the run changed by an amount its output doesn't give.
        var unclear: Set<URL> = []

        /// The file's reading after this run. `old` is what was known before; nil means
        /// the file now has to be measured again.
        func reading(for file: URL, old: VolumeReading?) -> VolumeReading? {
            if unclear.contains(file) { return nil }
            guard let steps = applied[file] else { return measured[file] ?? old }
            guard var reading = measured[file] ?? old else { return nil }
            if reading.albumGain == nil {
                reading.albumGain = old?.albumGain
                reading.albumPeak = old?.albumPeak
            }
            return reading.shifted(by: steps)
        }

        /// Whether the run moved the file on its own, leaving figures for its album out of date.
        func movedAlone(_ file: URL, action: Action) -> Bool {
            guard action != .album, action != .analyze else { return false }
            return unclear.contains(file) || (applied[file] ?? 0) != 0
        }
    }

    /// -k lowers a change that would clip instead of asking about it, -c answers the
    /// remaining prompt, -p keeps the file's dates, -q and -o leave only the
    /// tab-separated result rows on the output. Leveling measures afresh with -s r:
    /// mp3gain 1.6.2 otherwise trusts figures an earlier run left in the file's tags,
    /// which it stores wrongly for a quiet song (nothing above 10 dB), and levels by
    /// those. The undo information in the tags is kept either way. Analysis uses -s s,
    /// which neither reads nor writes tags: it changes nothing in the file.
    static func arguments(_ action: Action, target: Double, files: [URL]) -> [String] {
        var arguments: [String]
        switch action {
        case .analyze: arguments = ["-s", "s", "-q", "-o"]
        case .track: arguments = ["-s", "r", "-r", "-k", "-c", "-p", "-q", "-o"]
        case .album: arguments = ["-s", "r", "-a", "-k", "-c", "-p", "-q", "-o"]
        case .change(let steps): arguments = ["-g", String(steps), "-p", "-q", "-o"]
        case .undo: arguments = ["-u", "-p", "-q", "-o"]
        }
        if action == .track || action == .album, let offset = offset(for: target) {
            arguments += ["-d", String(format: "%.1f", offset)]
        }
        return arguments + files.map(\.path)
    }

    /// rsgain: -s s only measures, -s i measures and writes ReplayGain tags, -s d removes
    /// them. -a adds the album's figures, -O prints tab-separated rows. Tags are always
    /// written against the standard loudness; the target is applied during playback.
    /// Nil for a change by a set amount, which rsgain has no way to make.
    static func rsgainArguments(_ action: Action, files: [URL]) -> [String]? {
        var arguments: [String]
        switch action {
        case .analyze: arguments = ["custom", "-s", "s", "-a", "-q", "-O"]
        // One song picked on its own keeps the album figures it already has.
        case .track: arguments = ["custom", "-s", "i"] + (files.count > 1 ? ["-a"] : []) + ["-q", "-O"]
        case .album: arguments = ["custom", "-s", "i", "-a", "-q", "-O"]
        case .undo: arguments = ["custom", "-s", "d", "-q", "-O"]
        case .change: return nil
        }
        return arguments + files.map(\.path)
    }

    static func run(_ job: Job, action: Action, target: Double) -> Report {
        let tagging = isRsgain(job.tool)
        let process = Process(), pipe = Pipe()
        process.executableURL = job.tool
        if tagging {
            guard let arguments = rsgainArguments(action, files: job.files) else {
                return Report(outcome: Outcome(failed: job.files.count))
            }
            process.arguments = arguments
        } else {
            process.arguments = arguments(action, target: target, files: job.files)
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch {
            return Report(outcome: Outcome(failed: job.files.count, message: error.localizedDescription))
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self)
        if tagging { return rsgainReport(action, files: job.files, output: output, status: process.terminationStatus) }
        return report(action, files: job.files, target: target, output: output, status: process.terminationStatus)
    }

    // MARK: Reading rsgain's output

    /// rsgain's rows: file, loudness in LUFS, gain in dB against -18 LUFS (the same
    /// reference as the other tools' 89 dB), then the peak as a fraction of full scale.
    /// It names a file by its last path component only, so rows are kept in the order
    /// printed, which is the order the files were given in. Its messages are colored
    /// for a terminal; the escape codes are dropped.
    struct RsgainOutput: Sendable, Equatable {
        var names: [String] = []
        var rows: [Row] = []
        var album: Row?
        var complaint: String?

        /// The row for each file: by position, or else the first unclaimed row with the file's name.
        func rows(for files: [URL]) -> [URL: Row] {
            var matched: [URL: Row] = [:]
            var free = Array(names.indices)
            for (index, file) in files.enumerated() {
                let name = file.lastPathComponent
                let position = (index < names.count && names[index] == name && free.contains(index)) ? index
                    : free.first { names[$0] == name }
                guard let position else { continue }
                matched[file] = rows[position]
                free.removeAll { $0 == position }
            }
            return matched
        }
    }

    static func parseRsgain(_ output: String) -> RsgainOutput {
        var parsed = RsgainOutput()
        for raw in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            var line = "", escaped = false
            for character in raw {
                if character == "\u{1B}" { escaped = true } else if escaped { if character.isLetter { escaped = false } } else { line.append(character) }
            }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            let count = fields.count
            if count >= 7, Double(fields[count - 6].trimmingCharacters(in: .whitespaces)) != nil,
               let decibels = Double(fields[count - 5].trimmingCharacters(in: .whitespaces)),
               let peak = Double(fields[count - 4].trimmingCharacters(in: .whitespaces)) {
                let row = Row(steps: steps(for: decibels), decibels: decibels, peak: peak * (fullScale + 1))
                let file = fields[..<(count - 6)].joined(separator: "\t")
                // The album's row comes last, after a row for every file.
                if file == "Album", !parsed.rows.isEmpty { parsed.album = row } else {
                    parsed.names.append(file)
                    parsed.rows.append(row)
                }
                continue
            }
            var text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("["), let close = text.firstIndex(of: "]") {
                text = text[text.index(after: close)...].trimmingCharacters(in: .whitespaces)
            }
            if count < 3, !text.isEmpty { parsed.complaint = parsed.complaint ?? text }
        }
        return parsed
    }

    /// What an rsgain run did. It never changes a file's audio, so every song it
    /// handled moved by nothing. One file it can't read stops the whole run.
    static func rsgainReport(_ action: Action, files: [URL], output: String, status: Int32, now: Date = Date()) -> Report {
        let parsed = parseRsgain(output)
        var report = Report()
        guard status == 0 else {
            report.outcome = Outcome(failed: files.count, message: parsed.complaint)
            return report
        }
        var handled = 0
        let rows = parsed.rows(for: files)
        for file in files {
            guard let row = rows[file] else { continue }
            handled += 1
            switch action {
            case .analyze, .track, .album:
                var reading = VolumeReading(gain: row.decibels, peak: row.peak, measured: now)
                if let album = parsed.album {
                    reading.albumGain = album.decibels
                    reading.albumPeak = album.peak
                }
                report.measured[file] = reading
                if action != .analyze { report.applied[file] = 0 }
            case .undo:
                report.applied[file] = 0
            case .change:
                break
            }
        }
        switch action {
        case .analyze: report.outcome.changed = handled
        case .track, .album: report.outcome.tagged = handled
        case .undo: report.outcome.untagged = handled
        case .change: handled = 0
        }
        report.outcome.failed = files.count - handled
        if report.outcome.failed > 0 { report.outcome.message = parsed.complaint }
        return report
    }

    // MARK: Reading the tools' output

    /// A result row: the change the tool suggests, in steps and dB, and the file's peak.
    struct Row: Sendable, Equatable {
        var steps: Int
        var decibels: Double
        var peak: Double
    }

    struct Parsed: Sendable, Equatable {
        /// Result rows by file, as the tool printed its name, and in the order printed.
        var rows: [String: Row] = [:]
        var order: [String] = []
        /// The "Album" row of a run that measured its files together.
        var album: Row?
        /// Undo rows: the steps each channel was moved by.
        var undone: [String: (left: Int, right: Int)] = [:]
        /// Steps the tool said it applied to a file; 0 where it said none were needed.
        var applied: [String: Int] = [:]
        /// The first line that is neither a row nor the tools' own narration.
        var complaint: String?

        static func == (a: Parsed, b: Parsed) -> Bool {
            a.rows == b.rows && a.order == b.order && a.album == b.album && a.applied == b.applied
                && a.complaint == b.complaint && a.undone.mapValues { [$0.left, $0.right] } == b.undone.mapValues { [$0.left, $0.right] }
        }
    }

    /// Reads the tab-separated rows (one per file processed, plus "Album" when files were
    /// measured together) and the lines saying what was applied. A file name may itself
    /// contain tabs, so rows are read from their last fields.
    static func parse(_ output: String, undo: Bool) -> Parsed {
        var parsed = Parsed()
        for line in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            let count = fields.count
            func name(dropping last: Int) -> String { fields[..<(count - last)].joined(separator: "\t") }
            func number(_ index: Int) -> String { fields[index].trimmingCharacters(in: .whitespaces) }
            if undo {
                if count >= 3, let left = Int(number(count - 2)), let right = Int(number(count - 1)) {
                    let file = name(dropping: 2)
                    parsed.undone[file] = (left, right)
                    parsed.order.append(file)
                    continue
                }
            } else if count >= 6, let steps = Int(number(count - 5)), let decibels = Double(number(count - 4)),
                      let peak = Double(number(count - 3)) {
                let row = Row(steps: steps, decibels: decibels, peak: peak)
                let file = name(dropping: 5)
                if file == "\"Album\"" { parsed.album = row } else {
                    parsed.rows[file] = row
                    parsed.order.append(file)
                }
                continue
            }
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("Applying mp3 gain change of "), text.hasSuffix("...") {
                let rest = text.dropFirst("Applying mp3 gain change of ".count).dropLast(3)
                if let split = rest.range(of: " to "), let steps = Int(rest[..<split.lowerBound]) {
                    parsed.applied[String(rest[split.upperBound...])] = steps
                }
            } else if text.hasPrefix("No changes to "), text.hasSuffix(" are necessary") {
                parsed.applied[String(text.dropFirst("No changes to ".count).dropLast(" are necessary".count))] = 0
            } else if count < 3, !text.isEmpty, !text.hasPrefix("Applying "), !text.hasPrefix("(Original suggested gain"),
                      !text.hasPrefix("Undoing "), !text.hasPrefix("No undo information") {
                parsed.complaint = parsed.complaint ?? text
            }
        }
        return parsed
    }

    /// Counts what a run did. Anything without a row failed; so did a file run on its
    /// own when the tool reported an error, whatever it printed first.
    static func interpret(_ action: Action, fileCount: Int, output: String, status: Int32 = 0) -> Outcome {
        outcome(action, fileCount: fileCount, parsed: parse(output, undo: action == .undo), status: status)
    }

    private static func outcome(_ action: Action, fileCount: Int, parsed: Parsed, status: Int32) -> Outcome {
        var outcome = Outcome()
        if fileCount == 1, status != 0 {
            outcome.failed = 1
        } else {
            switch action {
            case .analyze:
                outcome.changed = min(fileCount, parsed.order.count)
            case .track, .album:
                for file in parsed.order.prefix(fileCount) {
                    let steps = action == .album ? parsed.album?.steps ?? parsed.rows[file]?.steps : parsed.rows[file]?.steps
                    if (steps ?? 0) != 0 { outcome.changed += 1 } else { outcome.unchanged += 1 }
                }
            case .change(let steps):
                if status == 0, parsed.complaint == nil {
                    if steps != 0 { outcome.changed = fileCount } else { outcome.unchanged = fileCount }
                }
            case .undo:
                for file in parsed.order.prefix(fileCount) {
                    if let moved = parsed.undone[file], moved.left != 0 || moved.right != 0 { outcome.changed += 1 } else { outcome.unchanged += 1 }
                }
            }
            outcome.failed = max(0, fileCount - outcome.changed - outcome.unchanged)
        }
        if outcome.failed > 0 { outcome.message = parsed.complaint }
        return outcome
    }

    /// What a run did to each of its files. The tools print rows against the target they
    /// were given; readings are kept against the standard one, so any target can be
    /// worked out from them later.
    static func report(_ action: Action, files: [URL], target: Double, output: String, status: Int32,
                       now: Date = Date()) -> Report {
        let parsed = parse(output, undo: action == .undo)
        var report = Report(outcome: outcome(action, fileCount: files.count, parsed: parsed, status: status))
        if files.count == 1, status != 0 { return report }
        let shift = action == .analyze ? 0 : offset(for: target) ?? 0
        for file in files {
            switch action {
            case .analyze, .track, .album:
                guard let row = parsed.rows[file.path] else { continue }
                var reading = VolumeReading(gain: row.decibels - shift, peak: row.peak, measured: now)
                if action != .track, let album = parsed.album {
                    reading.albumGain = album.decibels - shift
                    reading.albumPeak = album.peak
                }
                report.measured[file] = reading
                guard action != .analyze else { continue }
                if let steps = parsed.applied[file.path] { report.applied[file] = steps } else { report.unclear.insert(file) }
            case .change(let steps):
                if status == 0, parsed.complaint == nil { report.applied[file] = steps }
            case .undo:
                guard let moved = parsed.undone[file.path] else { continue }
                if moved.left == moved.right { report.applied[file] = moved.left } else { report.unclear.insert(file) }
            }
        }
        return report
    }

    // MARK: Wording

    private static func songs(_ count: Int) -> String { count == 1 ? "1 song" : "\(count) songs" }

    static func summary(_ action: Action, plan: Plan, outcome: Outcome, target: Double) -> String {
        var parts: [String] = []
        let level = String(format: "%g dB", target)
        switch action {
        case .analyze:
            if outcome.changed > 0 { parts.append("Analyzed \(songs(outcome.changed)).") }
        case .change(let steps):
            if outcome.changed > 0 {
                parts.append("Turned \(songs(outcome.changed)) \(steps > 0 ? "up" : "down") by \(String(format: "%g", abs(Double(steps)) * 1.5)) dB.")
            }
        case .undo:
            if outcome.changed > 0 { parts.append("Put back the original volume of \(songs(outcome.changed)).") }
            if outcome.unchanged > 0 {
                parts.append(outcome.changed == 0 ? "No volume changes to undo in \(songs(outcome.unchanged))."
                                                  : "\(songs(outcome.unchanged)) had no changes to undo.")
            }
        case .track, .album:
            if outcome.changed > 0 {
                parts.append("Leveled \(songs(outcome.changed)) to \(level)\(action == .album ? ", album by album" : "").")
            }
            if outcome.unchanged > 0 {
                parts.append(outcome.changed == 0 ? "\(songs(outcome.unchanged)) \(outcome.unchanged == 1 ? "was" : "were") already at \(level)."
                                                  : "\(songs(outcome.unchanged)) \(outcome.unchanged == 1 ? "was" : "were") already there.")
            }
        }
        if outcome.tagged > 0 {
            parts.append("Wrote ReplayGain tags to \(songs(outcome.tagged)); Cover Flow applies them as it plays, and the audio is unchanged.")
        }
        if outcome.untagged > 0 { parts.append("Removed ReplayGain tags from \(songs(outcome.untagged)).") }
        if outcome.failed > 0 {
            parts.append("\(songs(outcome.failed)) couldn’t be \(action == .analyze ? "analyzed" : "changed")\(outcome.message.map { " (\($0))" } ?? "").")
        }
        for tool in Tool.allCases {
            if let count = plan.needing[tool], count > 0 {
                parts.append("\(songs(count)) \(count == 1 ? "needs" : "need") \(tool.rawValue), which isn’t installed. \(installHint)")
            }
        }
        if plan.missing > 0 { parts.append("\(songs(plan.missing)) couldn’t be found on disk.") }
        if plan.unsupported > 0 {
            let one = plan.unsupported == 1
            if case .change = action {
                parts.append("\(songs(plan.unsupported)) \(one ? "isn’t" : "aren’t") MP3 or AAC, the only formats that can be turned up or down, and \(one ? "was" : "were") left alone.")
            } else {
                parts.append("\(songs(plan.unsupported)) \(one ? "is in a format" : "are in formats") these tools can’t handle and \(one ? "was" : "were") left alone.")
            }
        }
        return parts.isEmpty ? (action == .analyze ? "There was nothing to analyze." : "There was nothing to change.") : parts.joined(separator: " ")
    }

    #if canImport(AppKit)
    /// Anything that rewrites the user's audio files asks first. Analysis doesn't, so it
    /// doesn't.
    @MainActor
    static func confirm(_ action: Action, plan: Plan, target: Double) -> Bool {
        if action == .analyze { return true }
        let alert = NSAlert()
        let count = songs(plan.fileCount)
        switch action {
        case .analyze:
            break
        case .change(let steps):
            let amount = String(format: "%g dB", abs(Double(steps)) * 1.5)
            alert.messageText = "Turn \(count) \(steps > 0 ? "up" : "down") by \(amount)?"
            alert.informativeText = "The volume stored in \(plan.fileCount == 1 ? "the file" : "each file") changes by exactly \(amount), in Cover Flow and everywhere else. Nothing is measured first\(steps > 0 ? ", so a loud song can end up clipping" : ""). No audio is re-encoded, and Undo Volume Changes puts the files back."
        case .track:
            alert.messageText = "Level the volume of \(count)?"
            alert.informativeText = "mp3gain and aacgain change the volume stored in each file so every song plays at about \(String(format: "%g", target)) dB, in Cover Flow and everywhere else. No audio is re-encoded, and Undo Volume Changes puts the files back."
        case .album:
            alert.messageText = "Level the volume of \(count), album by album?"
            alert.informativeText = "Each album gets one volume change so it plays at about \(String(format: "%g", target)) dB while its songs keep their loudness relative to each other. No audio is re-encoded, and Undo Volume Changes puts the files back."
        case .undo:
            alert.messageText = "Undo volume changes in \(count)?"
            alert.informativeText = "Files that mp3gain or aacgain changed go back to their original volume."
        }
        let tagging = plan.jobs.filter { isRsgain($0.tool) }.count
        if tagging > 0 {
            if action == .undo {
                alert.informativeText += " ReplayGain tags are removed from FLAC and the other formats that carry them."
            } else {
                alert.informativeText += " FLAC and other formats that can’t be changed this way get ReplayGain tags instead: their audio is left as it is, and Cover Flow applies the tags as it plays."
            }
        }
        if tagging == plan.jobs.count, action == .track || action == .album {
            alert.messageText = "Write ReplayGain tags to \(count)?"
            alert.informativeText = "rsgain measures each song and its album and writes the result into the files’ tags. The audio itself isn’t changed: Cover Flow, and other players that read ReplayGain, turn each song up or down as it plays. Undo Volume Changes removes the tags."
        }
        switch action {
        case .undo: alert.addButton(withTitle: tagging == plan.jobs.count ? "Remove Tags" : "Undo Changes")
        case .change: alert.addButton(withTitle: "Change Volume")
        default: alert.addButton(withTitle: tagging == plan.jobs.count ? "Write Tags" : "Level Volume")
        }
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
    #endif
}

extension VolumeReading {
    /// How loud the song plays, on the scale where the tools' standard target is 89 dB.
    var loudness: Double { VolumeGain.standardTarget - gain }
    var albumLoudness: Double? { albumGain.map { VolumeGain.standardTarget - $0 } }
    /// Whether the file clips as it is.
    var clips: Bool { peak > VolumeGain.fullScale }

    /// Steps that would bring the song to `target`, before any holding back for clipping.
    func trackSteps(target: Double) -> Int { VolumeGain.steps(for: gain + (VolumeGain.offset(for: target) ?? 0)) }
    /// Steps that would bring the song's album to `target`.
    func albumSteps(target: Double) -> Int? {
        albumGain.map { VolumeGain.steps(for: $0 + (VolumeGain.offset(for: target) ?? 0)) }
    }
    /// The change leveling would really make: the tools hold one back to the last step
    /// that doesn't clip.
    func heldTrackSteps(target: Double) -> Int { min(trackSteps(target: target), VolumeGain.headroom(peak: peak)) }
    func heldAlbumSteps(target: Double) -> Int? {
        guard let steps = albumSteps(target: target) else { return nil }
        return min(steps, VolumeGain.headroom(peak: albumPeak ?? peak))
    }

    /// The reading after the file's volume moves by `steps`.
    func shifted(by steps: Int) -> VolumeReading {
        var reading = self
        let factor = pow(2, Double(steps) / 4)
        reading.gain -= Double(steps) * VolumeGain.step
        reading.peak *= factor
        if let albumGain { reading.albumGain = albumGain - Double(steps) * VolumeGain.step }
        if let albumPeak { reading.albumPeak = albumPeak * factor }
        return reading
    }
}
