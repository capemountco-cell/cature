import Foundation

/// The recorded lines of the voice guide, named by key. A line's key is made from its words, so a
/// hint or a pose step finds its recording without a table.
public enum VoiceLine {
    /// Lower case, every run of other characters one "-", no "-" at either end, at most 60 characters.
    public static func key(_ text: String) -> String {
        var out = ""
        var dash = false
        for ch in text.lowercased().unicodeScalars {
            if ("a"..."z").contains(ch) || ("0"..."9").contains(ch) {
                if dash && !out.isEmpty { out.append("-") }
                out.unicodeScalars.append(ch)
                dash = false
            } else {
                dash = true
            }
        }
        if out.count > 60 {
            out = String(out.prefix(60))
            while out.hasSuffix("-") { out.removeLast() }
        }
        return out
    }

    /// Keys to play, in order, for a hint as the matcher wrote it. A group hint ("On the left: raise
    /// your left arm") is two recordings: who, then what.
    public static func keys(forHint hint: String) -> [String] {
        if let colon = hint.range(of: ": ") {
            let who = String(hint[..<colon.lowerBound])
            var what = String(hint[colon.upperBound...])
            what = what.prefix(1).uppercased() + what.dropFirst()
            return [key(who), key(what)]
        }
        return [key(hint)]
    }

    // Lines that are not hints or steps.
    public static let intro = "intro"
    public static let holdIt = ["hold-1", "hold-2"]
    public static let perfect = ["perfect-1", "perfect-2", "perfect-3", "perfect-4"]
    public static let nearly = ["nearly-1", "nearly-2", "nearly-3"]
    public static let gotIt = ["got-it-1", "got-it-2"]
    public static let stepIn = "step-in"
    public static let everyoneIn = "everyone-in"
}

/// Decides what the voice guide says and when: steps as they come up, the one thing to fix once it
/// has been wrong for a moment, warm encouragement when close, "hold it" at a match and a chime
/// with praise at a near-perfect match. It never talks over itself and doesn't nag.
public struct VoiceDirector: Sendable {
    public enum Cue: Equatable, Sendable {
        case say(String)   // a recording's key
        case chime
    }

    public static let perfectAt = 0.97
    public var matchedAt: Double

    /// A hint must stay the same this long before it is spoken.
    static let settle = 0.9
    /// Quiet time after any line before a hint or encouragement.
    static let gap = 2.0
    /// The same hint is not repeated sooner than this.
    static let repeatAfter = 7.0
    /// Encouragement no more often than this.
    static let encourageEvery = 9.0

    private enum Level { case off, matched, perfect }
    private var level = Level.off
    private var lastSpoke = -Double.infinity
    private var hint: String?
    private var hintSince = 0.0
    private var spokenHints: [String: Double] = [:]
    private var lastEncourage = -Double.infinity
    private var rotation = 0

    public init(matchedAt: Double) { self.matchedAt = matchedAt }

    private mutating func next(_ lines: [String]) -> String {
        defer { rotation += 1 }
        return lines[rotation % lines.count]
    }

    /// A new pose: the introduction, then its first step.
    public mutating func started(firstStep: String?) -> [Cue] {
        level = .off; hint = nil; spokenHints = [:]
        return [.say(VoiceLine.intro)] + (firstStep.map { [.say(VoiceLine.key($0))] } ?? [])
    }

    public mutating func stepShown(_ step: String, now: Double) -> [Cue] {
        lastSpoke = now
        return [.say(VoiceLine.key(step))]
    }

    public mutating func photographTaken(now: Double) -> [Cue] {
        lastSpoke = now
        return [.say(next(VoiceLine.gotIt))]
    }

    /// Called with each reading. `speaking` is true while a line is still playing; `waiting` when
    /// not everyone is in the frame (with `group` saying whether the pose has several people).
    public mutating func update(now: Double, score: Double?, hint newHint: String?, waiting: Bool, group: Bool, speaking: Bool) -> [Cue] {
        // Praise and chime come first and may follow straight after another line.
        if let s = score {
            if s >= Self.perfectAt, level != .perfect {
                level = .perfect; lastSpoke = now
                return [.chime, .say(next(VoiceLine.perfect))]
            }
            if s >= matchedAt, level == .off {
                level = .matched
                if !speaking { lastSpoke = now; return [.say(next(VoiceLine.holdIt))] }
            }
            // Fall back a level only when clearly off, so a wobble at the edge doesn't repeat praise.
            if level == .perfect && s < Self.perfectAt - 0.04 { level = .matched }
            if level != .off && s < matchedAt - 0.06 { level = .off }
        } else {
            level = .off
        }

        let spoken = waiting ? (group ? VoiceLine.everyoneIn : VoiceLine.stepIn) : newHint
        if spoken != hint { hint = spoken; hintSince = now }
        guard !speaking, now - lastSpoke >= Self.gap else { return [] }

        if let h = hint, now - hintSince >= Self.settle, now - (spokenHints[h] ?? -Double.infinity) >= Self.repeatAfter {
            spokenHints[h] = now; lastSpoke = now
            let keys = waiting ? [h] : VoiceLine.keys(forHint: h)
            return keys.map { .say($0) }
        }
        if let s = score, level == .off, s >= matchedAt - 0.15, now - lastEncourage >= Self.encourageEvery {
            lastEncourage = now; lastSpoke = now
            return [.say(next(VoiceLine.nearly))]
        }
        return []
    }
}
