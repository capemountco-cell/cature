import Foundation
import Supabase
import CatureCore

// Rows and payloads exchanged with the Cature backend (see Documentation/BackendContract.md).

struct AlbumRow: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var ownerID: UUID
    var title: String
    var coverPath: String?
    var revealAt: Date?
    var archivedAt: Date?
    var createdAt: Date?
    var updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, title
        case ownerID = "owner_id"
        case coverPath = "cover_path"
        case revealAt = "reveal_at"
        case archivedAt = "archived_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    /// Changes whenever the album row changes, so a replaced cover (same path) is fetched again.
    var coverVersion: String { String(Int((updatedAt ?? createdAt ?? .distantPast).timeIntervalSince1970)) }

    var isArchived: Bool { archivedAt != nil }
    var isRevealed: Bool { SessionRules.isRevealed(revealAt: revealAt) }
}

struct MemberRow: Codable, Identifiable, Equatable {
    var albumID: UUID
    var userID: UUID
    var role: String
    var joinedAt: Date?
    var leftAt: Date?
    var removedAt: Date?

    enum CodingKeys: String, CodingKey {
        case role
        case albumID = "album_id"
        case userID = "user_id"
        case joinedAt = "joined_at"
        case leftAt = "left_at"
        case removedAt = "removed_at"
    }

    var id: String { albumID.uuidString + userID.uuidString }
    var isActive: Bool { leftAt == nil && removedAt == nil }
    var isOwner: Bool { role == "owner" }
}

struct ProfileRow: Codable, Identifiable, Equatable {
    var id: UUID
    var displayName: String
    var avatarPath: String?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case avatarPath = "avatar_path"
    }
}

struct SessionRow: Codable, Identifiable, Equatable {
    var id: UUID
    var albumID: UUID
    var startedBy: UUID
    var durationKind: String
    var startedAt: Date
    var endsAt: Date?
    var endedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case albumID = "album_id"
        case startedBy = "started_by"
        case durationKind = "duration_kind"
        case startedAt = "started_at"
        case endsAt = "ends_at"
        case endedAt = "ended_at"
    }

    var isActive: Bool { SessionRules.isActive(startedAt: startedAt.addingTimeInterval(-120), endsAt: endsAt, endedAt: endedAt) }

    var duration: SessionDuration? {
        switch durationKind {
        case "one_hour": return .oneHour
        case "three_hours": return .threeHours
        case "six_hours": return .sixHours
        case "twenty_four_hours": return .twentyFourHours
        case "until_sunrise": return .untilSunrise
        case "until_date": return endsAt.map { .until($0) }
        case "manual": return .manual
        default: return nil
        }
    }
}

struct SharedPhotoRow: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var albumID: UUID
    var sessionID: UUID?
    var uploaderID: UUID
    var storagePath: String
    var thumbPath: String?
    var width: Int?
    var height: Int?
    var byteSize: Int64?
    var capturedAt: Date?
    var profileName: String?
    var captureFormat: String?
    var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, width, height
        case albumID = "album_id"
        case sessionID = "session_id"
        case uploaderID = "uploader_id"
        case storagePath = "storage_path"
        case thumbPath = "thumb_path"
        case byteSize = "byte_size"
        case capturedAt = "captured_at"
        case profileName = "profile_name"
        case captureFormat = "capture_format"
        case createdAt = "created_at"
    }

    var aspect: CGFloat {
        guard let w = width, let h = height, w > 0, h > 0 else { return 1 }
        return CGFloat(w) / CGFloat(h)
    }
}

struct InvitationInfo: Decodable, Identifiable, Equatable {
    var id: UUID
    var expiresAt: Date
    var maxUses: Int
    var useCount: Int
    var revokedAt: Date?
    var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case expiresAt = "expires_at"
        case maxUses = "max_uses"
        case useCount = "use_count"
        case revokedAt = "revoked_at"
        case createdAt = "created_at"
    }

    var isLive: Bool { revokedAt == nil && expiresAt > Date() && useCount < maxUses }
}

/// A freshly created invitation. The token exists only here; the server keeps a hash.
struct CreatedInvitation: Decodable, Equatable, Identifiable {
    var token: String
    var inviteID: UUID
    var expiresAt: Date
    var maxUses: Int
    var url: String
    /// Shown beside the QR code and never put in the link. Nil only from servers older than PINs.
    var pin: String?

    enum CodingKeys: String, CodingKey {
        case token, url, pin
        case inviteID = "invite_id"
        case expiresAt = "expires_at"
        case maxUses = "max_uses"
    }

    var id: UUID { inviteID }
}

/// Short recipe links: `cature://recipe?c=<32 hex characters>`. The code is looked up on the server;
/// the longer `?d=` form (the whole recipe inside the link) still works offline and without an account.
enum RecipeShareLink {
    static func isValid(code: String) -> Bool {
        (16...43).contains(code.count) && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    static func url(code: String) -> URL? {
        guard isValid(code: code) else { return nil }
        var c = URLComponents()
        c.scheme = RecipeCodec.linkScheme
        c.host = RecipeCodec.linkHost
        c.queryItems = [URLQueryItem(name: "c", value: code)]
        return c.url
    }

    static func code(from url: URL) -> String? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme?.lowercased() == RecipeCodec.linkScheme,
              c.host?.lowercased() == RecipeCodec.linkHost,
              let code = c.queryItems?.first(where: { $0.name == "c" })?.value, isValid(code: code) else { return nil }
        return code
    }
}

/// The album and timed session whose captures are being shared right now.
struct ActiveSharing: Equatable, Codable {
    var albumID: UUID
    var albumTitle: String
    var sessionID: UUID
    var endsAt: Date?

    var isValid: Bool { endsAt.map { $0 > Date() } ?? true }
}

enum BackendError: LocalizedError, Equatable {
    case notConfigured
    case notSignedIn
    case offline
    case invalidInvitation
    case wrongPIN(attemptsLeft: Int?)
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Sharing isn't set up in this build of Silver."
        case .notSignedIn: return "Sign in to use shared albums."
        case .offline: return "You're offline. Try again when you're connected."
        case .invalidInvitation: return "That invitation isn't valid any more. Ask for a new one."
        case .wrongPIN(let left):
            guard let left else { return "That PIN isn't right. It's the 6 digits shown under the QR code." }
            return left == 1 ? "That PIN isn't right. One try left before this invitation is cancelled."
                             : "That PIN isn't right. \(left) tries left."
        case .message(let m): return m
        }
    }
}

enum BackendCoding {
    /// Postgres and JavaScript timestamps, with or without fractional seconds.
    static func date(from string: String) -> Date? {
        var s = string.replacingOccurrences(of: " ", with: "T")
        if let dot = s.firstIndex(of: ".") {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isNumber { end = s.index(after: end) }
            s.removeSubrange(dot..<end)
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        // "+00" style offsets
        if let sign = s.lastIndex(where: { $0 == "+" || $0 == "-" }), s.distance(from: sign, to: s.endIndex) == 3 {
            return f.date(from: s + ":00")
        }
        return nil
    }

    static func string(from date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = BackendCoding.date(from: s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unrecognised date: \(s)")
            }
            return date
        }
        return d
    }()

    /// Decodes a row that PostgREST may return either as an object or as a one-element array.
    static func one<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        if let v = try? decoder.decode(T.self, from: data) { return v }
        let list = try decoder.decode([T].self, from: data)
        guard let first = list.first else { throw BackendError.message("The server returned nothing.") }
        return first
    }

    static func many<T: Decodable>(_ type: T.Type, from data: Data) throws -> [T] {
        try decoder.decode([T].self, from: data)
    }

    /// Lower-case UUID text, matching how Postgres prints `uuid::text` (storage paths are compared as text).
    static func id(_ uuid: UUID) -> String { uuid.uuidString.lowercased() }
}

/// RPC arguments that must send an explicit JSON null (PostgREST matches functions by argument names).
struct NullableStringArgs: Encodable {
    var values: [String: String?]

    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        for (k, v) in values {
            if let v { try c.encode(v, forKey: Key(k)) } else { try c.encodeNil(forKey: Key(k)) }
        }
    }
}

extension SessionDuration {
    /// The server's `duration_kind` for this choice.
    var serverKind: String {
        switch self {
        case .oneHour: return "one_hour"
        case .threeHours: return "three_hours"
        case .sixHours: return "six_hours"
        case .twentyFourHours: return "twenty_four_hours"
        case .untilSunrise: return "until_sunrise"
        case .until: return "until_date"
        case .manual: return "manual"
        }
    }
}

enum BackendErrorText {
    /// Turns SDK and server errors into a sentence a person can act on.
    static func describe(_ error: Error) -> String {
        if let e = error as? BackendError { return e.errorDescription ?? "Something went wrong." }
        if let e = error as? AuthError {
            let code = e.errorCode.rawValue
            switch code {
            case "over_email_send_rate_limit":
                return "Too many emails were requested. This project can only send a couple of sign-in emails per hour - wait a while, or sign in with a password."
            case "over_request_rate_limit": return "Too many attempts. Wait a minute and try again."
            case "invalid_credentials": return "That email and password don't match."
            case "otp_expired": return "That code is wrong or has expired. Request a new one."
            case "email_not_confirmed": return "Confirm your email first: enter the code we sent you."
            case "user_already_exists", "email_exists": return "An account with that email already exists. Sign in instead."
            case "weak_password": return "Choose a longer password (at least 6 characters)."
            case "signup_disabled": return "New accounts are switched off for this project."
            case "email_address_invalid", "validation_failed": return "Enter a valid email address."
            case "otp_disabled": return "Email codes are switched off for this project. Use a password."
            case "session_not_found", "session_expired": return "Your session ended. Sign in again."
            default: return e.message
            }
        }
        if let e = error as? PostgrestError {
            switch e.code {
            case "28000", "PGRST301", "PGRST302": return "Your session ended. Sign in again."
            case "42501": return friendly(e.message, fallback: "You don't have permission to do that.")
            case "22023": return friendly(e.message, fallback: "That value isn't allowed.")
            case "53400": return "You've reached the limit of albums you can own."
            case "23505": return "That already exists."
            default: return e.message
            }
        }
        if let e = error as? FunctionsError {
            if case .httpError(let status, let data) = e {
                let code = functionErrorCode(data)
                switch code {
                case "unauthorized": return "Your session ended. Sign in again."
                case "forbidden": return "Only the album's owner can do that."
                case "invalid_invitation": return BackendError.invalidInvitation.errorDescription ?? ""
                case "album_archived": return "This album is archived. Unarchive it first."
                case "too_many_active_invitations": return "This album already has 20 live invitations. Revoke one first."
                case "confirmation_required": return "Confirmation was missing."
                default:
                    if status >= 500 { return "The server couldn't finish that. Try again." }
                    return "The request was refused (\(status))."
                }
            }
            return "The server couldn't be reached. Try again."
        }
        if let e = error as? StorageError {
            if isDuplicate(e) { return "That file was already uploaded." }
            return e.message
        }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return BackendError.offline.errorDescription ?? ""
            case .timedOut: return "The connection timed out. Try again."
            default: return "The network request failed. Try again."
            }
        }
        if error is DecodingError { return "The server's answer couldn't be read." }
        return error.localizedDescription
    }

    static func functionErrorCode(_ data: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return object["error"] as? String
    }

    private static func friendly(_ message: String, fallback: String) -> String {
        let m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !m.isEmpty, !m.lowercased().contains("row-level security") else { return fallback }
        return m.prefix(1).uppercased() + m.dropFirst() + (m.hasSuffix(".") ? "" : ".")
    }

    static func isDuplicate(_ e: StorageError) -> Bool {
        let text = (e.message + " " + (e.error ?? "")).lowercased()
        return e.statusCode == "409" || text.contains("already exists") || text.contains("duplicate")
    }

    /// Network trouble worth retrying, as opposed to a refusal.
    static func isTransient(_ error: Error) -> Bool {
        if error is URLError { return true }
        if let e = error as? FunctionsError {
            if case .httpError(let status, _) = e { return status >= 500 }
            return true
        }
        if let e = error as? StorageError, let s = e.statusCode, let n = Int(s) { return n >= 500 || n == 429 }
        if let e = error as? PostgrestError { let c = e.code ?? ""; return c.isEmpty || c.hasPrefix("PGRST0") || c.hasPrefix("57") || c.hasPrefix("08") }
        if error is AuthError { return false }
        return true
    }
}
