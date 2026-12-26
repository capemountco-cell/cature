import Foundation

// MARK: - Film rolls

public enum RollLength: Int, Codable, Sendable, CaseIterable {
    case twelve = 12, twentyFour = 24, twentySeven = 27, thirtySix = 36, unlimited = 0

    public var title: String { self == .unlimited ? "Unlimited" : "\(rawValue) exposures" }
    public var limit: Int? { self == .unlimited ? nil : rawValue }
}

/// When the pictures on a roll become visible.
public enum DevelopmentPolicy: Codable, Equatable, Sendable {
    case immediate
    /// Hidden until the roll is finished (all frames shot, or the photographer rewinds it).
    case whenRollCompletes
    /// Hidden for a fixed delay after each exposure ("back from the lab").
    case afterDelay(seconds: Double)

    public var title: String {
        switch self {
        case .immediate: return "Develop immediately"
        case .whenRollCompletes: return "Develop when the roll is finished"
        case .afterDelay(let s): return "Develop after \(Int(s / 3600)) h"
        }
    }
}

public struct RollState: Equatable, Sendable {
    public var length: RollLength
    public var exposuresTaken: Int
    public var isFinished: Bool
    public var policy: DevelopmentPolicy

    public init(length: RollLength, exposuresTaken: Int, isFinished: Bool, policy: DevelopmentPolicy) {
        self.length = length; self.exposuresTaken = exposuresTaken; self.isFinished = isFinished; self.policy = policy
    }

    public var remaining: Int? { length.limit.map { max(0, $0 - exposuresTaken) } }
    public var isFull: Bool { remaining == 0 }
    public var canExpose: Bool { !isFinished && !isFull }
    public var isComplete: Bool { isFinished || isFull }

    /// Frame counter text, e.g. "07/36" or "07".
    public var counter: String {
        let n = String(format: "%02d", exposuresTaken)
        return length.limit.map { "\(n)/\($0)" } ?? n
    }

    /// Whether a frame exposed at `capturedAt` may be shown at `now`.
    public func isDeveloped(capturedAt: Date, now: Date = Date()) -> Bool {
        switch policy {
        case .immediate: return true
        case .whenRollCompletes: return isComplete
        case .afterDelay(let s): return now.timeIntervalSince(capturedAt) >= s
        }
    }

    public func developsAt(capturedAt: Date) -> Date? {
        if case .afterDelay(let s) = policy { return capturedAt.addingTimeInterval(s) }
        return nil
    }
}

// MARK: - Sharing sessions

public enum SessionDuration: Codable, Equatable, Sendable, Hashable {
    case oneHour, threeHours, sixHours, untilSunrise, twentyFourHours, until(Date), manual

    public static let presets: [SessionDuration] = [.oneHour, .threeHours, .sixHours, .untilSunrise, .twentyFourHours, .manual]

    public var title: String {
        switch self {
        case .oneHour: return "1 hour"
        case .threeHours: return "3 hours"
        case .sixHours: return "6 hours"
        case .untilSunrise: return "Until sunrise"
        case .twentyFourHours: return "24 hours"
        case .until: return "Until a set time"
        case .manual: return "Until I end it"
        }
    }

    /// Absolute end of the session, or nil for a session that only ends manually.
    /// `sunrise` is the next sunrise at the user's (approximate or chosen) location.
    public func endDate(from start: Date, sunrise: Date?) -> Date? {
        switch self {
        case .oneHour: return start.addingTimeInterval(3600)
        case .threeHours: return start.addingTimeInterval(3 * 3600)
        case .sixHours: return start.addingTimeInterval(6 * 3600)
        case .twentyFourHours: return start.addingTimeInterval(24 * 3600)
        case .untilSunrise: return sunrise ?? start.addingTimeInterval(8 * 3600)
        case .until(let d): return max(d, start.addingTimeInterval(60))
        case .manual: return nil
        }
    }
}

public enum SessionRules {
    public static func isActive(startedAt: Date, endsAt: Date?, endedAt: Date?, now: Date = Date()) -> Bool {
        if let e = endedAt, e <= now { return false }
        if let e = endsAt, e <= now { return false }
        return startedAt <= now
    }

    /// Status line under the album title, e.g. "SHARING UNTIL SUNRISE".
    public static func statusLabel(duration: SessionDuration?, endsAt: Date?, active: Bool, now: Date = Date()) -> String {
        guard active else { return "SHARING ENDED" }
        if case .untilSunrise = duration { return "SHARING UNTIL SUNRISE" }
        guard let end = endsAt else { return "SHARING" }
        let remaining = end.timeIntervalSince(now)
        if remaining < 3600 { return "SHARING · \(max(1, Int(remaining / 60))) MIN LEFT" }
        return "SHARING · \(Int((remaining / 3600).rounded())) H LEFT"
    }

    /// Whether album contents are visible to members yet (delayed development).
    public static func isRevealed(revealAt: Date?, now: Date = Date()) -> Bool { revealAt.map { $0 <= now } ?? true }
}

// MARK: - Invitations

/// The 6-digit PIN that goes with an invitation's QR code. It is never part of the link.
public enum InvitePIN {
    public static let length = 6

    /// Keeps only digits, at most six, so pasted or dictated input ("482 915") still works.
    public static func clean(_ s: String) -> String {
        String(s.filter { $0.isASCII && $0.isNumber }.prefix(length))
    }

    public static func isValid(_ s: String) -> Bool {
        s.count == length && s.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// "482915" → "482 915", easier to read aloud.
    public static func display(_ s: String) -> String {
        guard isValid(s) else { return s }
        return String(s.prefix(3)) + " " + String(s.suffix(3))
    }
}

public enum InviteLink {
    public static let scheme = "cature"
    public static let host = "join"
    /// 32 random bytes, base64url: 43 characters.
    public static let tokenLength = 43

    public static func url(token: String) -> URL? {
        guard isValid(token: token) else { return nil }
        var c = URLComponents(); c.scheme = scheme; c.host = host
        c.queryItems = [URLQueryItem(name: "t", value: token)]
        return c.url
    }

    public static func token(from url: URL) -> String? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme == scheme, c.host == host,
              let t = c.queryItems?.first(where: { $0.name == "t" })?.value, isValid(token: t) else { return nil }
        return t
    }

    /// Accepts a pasted link or a bare token.
    public static func token(fromUserInput s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = URL(string: t), let tok = token(from: u) { return tok }
        return isValid(token: t) ? t : nil
    }

    public static func isValid(token: String) -> Bool {
        token.count == tokenLength && token.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122) || $0 == "-" || $0 == "_"
        }
    }
}

// MARK: - Sunrise

/// Sunrise from the NOAA solar position equations (accurate to about a minute at
/// ordinary latitudes), used for "share until sunrise" without any network call.
public enum SunCalculator {
    /// Next sunrise strictly after `date`, or nil during polar day/night.
    public static func nextSunrise(after date: Date, latitude: Double, longitude: Double) -> Date? {
        for dayOffset in 0...2 {
            let day = date.addingTimeInterval(Double(dayOffset) * 86400)
            if let s = sunrise(onUTCDayOf: day, latitude: latitude, longitude: longitude), s > date { return s }
        }
        return nil
    }

    public static func sunrise(onUTCDayOf date: Date, latitude: Double, longitude: Double) -> Date? {
        let rad = Double.pi / 180
        let dayStart = floor(date.timeIntervalSince1970 / 86400) * 86400
        // Julian century of local solar noon.
        let jd = (dayStart + 43200 - longitude / 360 * 86400) / 86400 + 2440587.5
        let t = (jd - 2451545.0) / 36525
        let l0 = (280.46646 + t * (36000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let m = 357.52911 + t * (35999.05029 - 0.0001537 * t)
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let c = sin(m * rad) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin(2 * m * rad) * (0.019993 - 0.000101 * t) + sin(3 * m * rad) * 0.000289
        let omega = 125.04 - 1934.136 * t
        let lambda = l0 + c - 0.00569 - 0.00478 * sin(omega * rad)
        let eps0 = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let eps = eps0 + 0.00256 * cos(omega * rad)
        let decl = asin(sin(eps * rad) * sin(lambda * rad))
        let y = tan(eps * rad / 2) * tan(eps * rad / 2)
        let eqTime = 4 / rad * (y * sin(2 * l0 * rad) - 2 * e * sin(m * rad) + 4 * e * y * sin(m * rad) * cos(2 * l0 * rad)
                                - 0.5 * y * y * sin(4 * l0 * rad) - 1.25 * e * e * sin(2 * m * rad))
        let cosH = (cos(90.833 * rad) - sin(latitude * rad) * sin(decl)) / (cos(latitude * rad) * cos(decl))
        guard cosH >= -1, cosH <= 1 else { return nil }
        let hourAngle = acos(cosH) / rad
        let minutesUTC = 720 - 4 * (longitude + hourAngle) - eqTime
        return Date(timeIntervalSince1970: dayStart + minutesUTC * 60)
    }
}

// MARK: - Export

public enum ExportFormat: String, Codable, Sendable, CaseIterable {
    case heic, jpeg, tiff, originalRAW, rawPlusRendered

    public var title: String {
        switch self {
        case .heic: return "HEIC"
        case .jpeg: return "JPEG"
        case .tiff: return "TIFF"
        case .originalRAW: return "Original RAW (DNG)"
        case .rawPlusRendered: return "RAW + HEIC"
        }
    }
    public var fileExtension: String {
        switch self {
        case .heic, .rawPlusRendered: return "heic"
        case .jpeg: return "jpg"
        case .tiff: return "tiff"
        case .originalRAW: return "dng"
        }
    }
    public var includesRendered: Bool { self != .originalRAW }
    public var includesOriginal: Bool { self == .originalRAW || self == .rawPlusRendered }
}

public enum ExportColorSpace: String, Codable, Sendable, CaseIterable {
    case displayP3, sRGB
    public var title: String { self == .sRGB ? "sRGB" : "Display P3" }
}

public enum ExportSize: Codable, Equatable, Sendable, Hashable {
    case full
    case longEdge(Int)

    public static let presets: [ExportSize] = [.full, .longEdge(4096), .longEdge(3000), .longEdge(2048), .longEdge(1080)]
    public var title: String {
        switch self {
        case .full: return "Full resolution"
        case .longEdge(let p): return "\(p) px"
        }
    }

    public func scale(forLongEdge source: Double) -> Double {
        switch self {
        case .full: return 1
        case .longEdge(let p): return source <= 0 ? 1 : min(1, Double(p) / source)
        }
    }
}

public struct ExportSettings: Codable, Equatable, Sendable {
    /// What Save writes. RAW + HEIC by default: Photos keeps the pair as one photograph, and a
    /// photograph with no RAW simply saves as HEIC, so nothing captured is ever lost.
    public var format: ExportFormat = .rawPlusRendered
    /// What Send hands to other apps: HEIC by default, one full-size file each that opens anywhere.
    public var sendFormat: ExportFormat = .heic
    public var colorSpace: ExportColorSpace = .displayP3
    public var size: ExportSize = .full
    /// Lossy quality 0.5...1 (ignored for TIFF and RAW).
    public var quality: Double = 0.92
    /// 16-bit TIFF / 10-bit HEIC when true.
    public var deepColor: Bool = false
    public var includeMetadata: Bool = true
    public var includeLocation: Bool = false
    public var namePattern: String = "CATURE_{date}_{seq}"

    /// Formats Send can produce: files other apps can open, or the pair when asked for.
    public static let sendFormats: [ExportFormat] = [.heic, .jpeg, .rawPlusRendered]

    public init() {}

    /// The same settings with Send's format in place of Save's.
    public var forSending: ExportSettings { var s = self; s.format = sendFormat; return s }

    private enum CodingKeys: String, CodingKey {
        case format, sendFormat, colorSpace, size, quality, deepColor, includeMetadata, includeLocation, namePattern
    }

    /// Missing fields keep their defaults. Settings saved before Send had its own format move to the
    /// new defaults once: RAW + HEIC at full resolution to save, HEIC to send.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ExportSettings()
        if let send = try c.decodeIfPresent(ExportFormat.self, forKey: .sendFormat) {
            sendFormat = send
            format = try c.decodeIfPresent(ExportFormat.self, forKey: .format) ?? d.format
            size = try c.decodeIfPresent(ExportSize.self, forKey: .size) ?? d.size
        } else {
            sendFormat = d.sendFormat; format = d.format; size = .full
        }
        colorSpace = try c.decodeIfPresent(ExportColorSpace.self, forKey: .colorSpace) ?? d.colorSpace
        quality = try c.decodeIfPresent(Double.self, forKey: .quality) ?? d.quality
        deepColor = try c.decodeIfPresent(Bool.self, forKey: .deepColor) ?? d.deepColor
        includeMetadata = try c.decodeIfPresent(Bool.self, forKey: .includeMetadata) ?? d.includeMetadata
        includeLocation = try c.decodeIfPresent(Bool.self, forKey: .includeLocation) ?? d.includeLocation
        namePattern = try c.decodeIfPresent(String.self, forKey: .namePattern) ?? d.namePattern
    }

    public func fileName(sequence: Int, date: Date, profileName: String, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "yyyyMMdd"
        let slug = profileName.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        var name = namePattern
            .replacingOccurrences(of: "{date}", with: f.string(from: date))
            .replacingOccurrences(of: "{seq}", with: String(format: "%04d", sequence))
            .replacingOccurrences(of: "{profile}", with: String(slug))
        name = String(name.map { "/\\:?%*|\"<>".contains($0) ? "_" : $0 })
        return name.isEmpty ? "CATURE_\(String(format: "%04d", sequence))" : name
    }
}

// MARK: - Edit history

/// Linear undo/redo history for non-destructive edits.
public struct EditHistory<State: Equatable>: Sendable where State: Sendable {
    public private(set) var states: [State]
    public private(set) var index: Int
    public let limit: Int

    public init(initial: State, limit: Int = 100) { states = [initial]; index = 0; self.limit = max(2, limit) }

    public var current: State { states[index] }
    public var canUndo: Bool { index > 0 }
    public var canRedo: Bool { index < states.count - 1 }

    /// Records a new state, discarding any redo branch. Identical consecutive states are ignored.
    public mutating func push(_ state: State) {
        guard state != current else { return }
        states.removeSubrange((index + 1)...)
        states.append(state)
        if states.count > limit { states.removeFirst(states.count - limit) }
        index = states.count - 1
    }

    @discardableResult public mutating func undo() -> State { if canUndo { index -= 1 }; return current }
    @discardableResult public mutating func redo() -> State { if canRedo { index += 1 }; return current }
}

// MARK: - Storage formatting

public enum ByteFormat {
    public static func string(_ bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(max(0, bytes)), i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        return i == 0 ? "\(Int(v)) B" : String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, units[i])
    }
}
