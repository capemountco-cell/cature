import Foundation
import SwiftData
import CatureCore

/// One photograph in the library. Originals are never modified; the look is stored as parameters.
@Model
final class PhotoRecord {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var capturedAt: Date
    /// File names in the originals folder, "|" separated (several for a fusion bracket).
    var originalNames: String
    /// Exposure biases for bracket frames, "|" separated.
    var bracketBiasList: String
    var captureFormatRaw: String
    var captureModeRaw: String
    var profileID: String
    var profileName: String
    /// JSON `EditParameters`.
    var editsData: Data
    /// JSON `FilmProfile` when the look uses a custom or imported profile.
    var embeddedProfileData: Data?
    /// The look the photo was captured with, for "revert to original".
    var originalEditsData: Data?
    var originalProfileID: String?
    /// Bumped on every committed edit; names the cached renders.
    var renderVersion: Int
    var width: Int
    var height: Int
    var byteSize: Int64
    var isFavorite: Bool
    var rollID: UUID?
    /// Film roll development: hidden until this date, or until the roll is finished.
    var developsAt: Date?
    var awaitingRoll: Bool
    var iso: Double?
    var shutterSeconds: Double?
    var aperture: Double?
    var focalLength: Double?
    var lensName: String?
    var whiteBalanceKelvin: Double?
    var latitude: Double?
    var longitude: Double?
    var sceneKindRaw: String?
    var sharpnessScore: Double?
    /// Perceptual hash (bit pattern of a UInt64) for near-duplicate grouping.
    var differenceHash: Int64?
    var fusionNote: String?
    var sharedAlbumIDs: String

    init(id: UUID = UUID(), capturedAt: Date = Date(), originalNames: [String], bracketBiases: [Double] = [], format: CaptureFormat,
         mode: CaptureMode = .naturalRAW, profile: FilmProfile, edits: EditParameters, width: Int = 0, height: Int = 0, byteSize: Int64 = 0) {
        self.id = id
        self.createdAt = Date()
        self.capturedAt = capturedAt
        self.originalNames = originalNames.joined(separator: "|")
        self.bracketBiasList = bracketBiases.map { String($0) }.joined(separator: "|")
        self.captureFormatRaw = format.rawValue
        self.captureModeRaw = mode.rawValue
        self.profileID = profile.id
        self.profileName = profile.name
        let encodedEdits = (try? JSONEncoder().encode(edits)) ?? Data()
        self.editsData = encodedEdits
        self.embeddedProfileData = ProfileLibrary.profile(id: profile.id) == nil ? try? JSONEncoder().encode(profile) : nil
        self.originalEditsData = encodedEdits
        self.originalProfileID = profile.id
        self.renderVersion = 1
        self.width = width
        self.height = height
        self.byteSize = byteSize
        self.isFavorite = false
        self.awaitingRoll = false
        self.sharedAlbumIDs = ""
    }
}

extension PhotoRecord {
    var originals: [String] { originalNames.split(separator: "|").map(String.init) }
    var bracketBiases: [Double] { bracketBiasList.split(separator: "|").compactMap { Double($0) } }
    var captureFormat: CaptureFormat { CaptureFormat(rawValue: captureFormatRaw) ?? .imported }
    var captureMode: CaptureMode { CaptureMode(rawValue: captureModeRaw) ?? .standard }
    var sceneKind: SceneKind? { sceneKindRaw.flatMap(SceneKind.init(rawValue:)) }

    var edits: EditParameters {
        get { (try? JSONDecoder().decode(EditParameters.self, from: editsData))?.sanitized ?? EditParameters() }
        set { editsData = (try? JSONEncoder().encode(newValue.sanitized)) ?? editsData }
    }

    /// The film profile for this photo: an embedded custom profile, a bundled one, or the default.
    var profile: FilmProfile {
        if let data = embeddedProfileData, let p = try? JSONDecoder().decode(FilmProfile.self, from: data) { return p.sanitized }
        return ProfileLibrary.profile(id: profileID) ?? ProfileLibrary.defaultProfile
    }

    func setProfile(_ p: FilmProfile) {
        profileID = p.id
        profileName = p.name
        embeddedProfileData = ProfileLibrary.profile(id: p.id) == nil ? try? JSONEncoder().encode(p) : nil
    }

    /// Whether the photograph may be shown yet (film-roll development).
    func isDeveloped(now: Date = Date()) -> Bool {
        if awaitingRoll { return false }
        if let d = developsAt { return d <= now }
        return true
    }

    var isLandscape: Bool { width >= height }
    var megapixels: Double { Double(width * height) / 1_000_000 }
}

/// A digital film roll: a fixed look, a frame limit and a development rule.
@Model
final class FilmRollRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var profileID: String
    /// Optional JSON `Recipe` whose look is locked for the whole roll.
    var recipeData: Data?
    var lengthRaw: Int
    var exposuresTaken: Int
    /// "immediate", "roll" or "delay".
    var policyKind: String
    var delaySeconds: Double
    var createdAt: Date
    var finishedAt: Date?
    var isActive: Bool

    init(name: String, profileID: String, recipeData: Data? = nil, length: RollLength, policy: DevelopmentPolicy) {
        self.id = UUID()
        self.name = name
        self.profileID = profileID
        self.recipeData = recipeData
        self.lengthRaw = length.rawValue
        self.exposuresTaken = 0
        switch policy {
        case .immediate: policyKind = "immediate"; delaySeconds = 0
        case .whenRollCompletes: policyKind = "roll"; delaySeconds = 0
        case .afterDelay(let s): policyKind = "delay"; delaySeconds = s
        }
        self.createdAt = Date()
        self.isActive = false
    }
}

extension FilmRollRecord {
    var length: RollLength { RollLength(rawValue: lengthRaw) ?? .thirtySix }
    var policy: DevelopmentPolicy {
        switch policyKind {
        case "roll": return .whenRollCompletes
        case "delay": return .afterDelay(seconds: delaySeconds)
        default: return .immediate
        }
    }
    var state: RollState { RollState(length: length, exposuresTaken: exposuresTaken, isFinished: finishedAt != nil, policy: policy) }
    var recipe: Recipe? { recipeData.flatMap { try? RecipeCodec.decode($0) } }
    var profile: FilmProfile { recipe?.embeddedProfile ?? ProfileLibrary.profile(id: profileID) ?? ProfileLibrary.defaultProfile }
    var edits: EditParameters { recipe?.edits ?? EditParameters() }
}

/// A saved recipe (the user's own, imported, or a copy of a bundled one).
@Model
final class RecipeRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    /// JSON `Recipe` (validated by `RecipeCodec`).
    var data: Data
    var createdAt: Date
    var updatedAt: Date
    var isFavorite: Bool
    var useCount: Int
    /// "created", "imported" or "bundled".
    var origin: String
    var remoteID: UUID?

    init(recipe: Recipe, origin: String = "created") {
        self.id = recipe.id
        self.name = recipe.name
        self.data = (try? RecipeCodec.encode(recipe)) ?? Data()
        self.createdAt = recipe.createdAt
        self.updatedAt = recipe.updatedAt
        self.isFavorite = false
        self.useCount = 0
        self.origin = origin
    }
}

extension RecipeRecord {
    var recipe: Recipe? { try? RecipeCodec.decode(data) }
    func update(_ recipe: Recipe) {
        name = recipe.name
        data = (try? RecipeCodec.encode(recipe)) ?? data
        updatedAt = Date()
    }
}

/// A photograph waiting to be uploaded to a shared album. Survives relaunches.
@Model
final class UploadJobRecord {
    @Attribute(.unique) var id: UUID
    var photoID: UUID
    var albumID: UUID
    var sessionID: UUID?
    /// "pending", "uploading", "done" or "failed".
    var status: String
    var attempts: Int
    var lastError: String?
    var createdAt: Date
    var remotePhotoID: UUID

    init(photoID: UUID, albumID: UUID, sessionID: UUID?) {
        self.id = UUID()
        self.photoID = photoID
        self.albumID = albumID
        self.sessionID = sessionID
        self.status = "pending"
        self.attempts = 0
        self.createdAt = Date()
        self.remotePhotoID = UUID()
    }
}

enum CatureSchema {
    static let models: [any PersistentModel.Type] = [PhotoRecord.self, FilmRollRecord.self, RecipeRecord.self, UploadJobRecord.self]

    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        let schema = Schema(models)
        let config = ModelConfiguration("Cature", schema: schema, isStoredInMemoryOnly: inMemory)
        do { return try ModelContainer(for: schema, configurations: [config]) } catch {
            // A damaged store must never brick the camera: fall back to memory and keep the originals on disk.
            let memory = ModelConfiguration("CatureRecovery", schema: schema, isStoredInMemoryOnly: true)
            return try! ModelContainer(for: schema, configurations: [memory])
        }
    }
}
