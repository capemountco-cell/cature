import Foundation

/// A photographic recipe: a base film profile plus a complete set of adjustments.
///
/// Recipes are stored and shared as versioned JSON (see Documentation/RecipeFormat.md).
/// `schemaVersion` describes the file layout, `engineVersion` the rendering maths it was
/// authored against and `profileVersion` the revision of the base profile.
public struct Recipe: Codable, Equatable, Identifiable, Sendable {
    public static let currentSchemaVersion = 1
    public static let fileExtension = "caturerecipe"
    public static let maxEncodedBytes = 64 * 1024

    public var schemaVersion: Int
    public var engineVersion: Int
    public var id: UUID
    public var name: String
    public var notes: String
    public var baseProfileID: String
    public var profileVersion: Int
    /// Present when the recipe is built on a custom profile, so it is self-contained when shared.
    public var embeddedProfile: FilmProfile?
    public var edits: EditParameters
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), name: String, notes: String = "", baseProfileID: String, profileVersion: Int = 1,
                embeddedProfile: FilmProfile? = nil, edits: EditParameters = .neutral, createdAt: Date = Date(), updatedAt: Date = Date()) {
        schemaVersion = Recipe.currentSchemaVersion
        engineVersion = RenderEngine.version
        self.id = id; self.name = name; self.notes = notes; self.baseProfileID = baseProfileID; self.profileVersion = profileVersion
        self.embeddedProfile = embeddedProfile; self.createdAt = createdAt; self.updatedAt = updatedAt
        // A recipe describes a look, never a particular photo's framing.
        var e = edits; e.crop = .identity
        self.edits = e
    }
}

public enum RecipeError: Error, Equatable, LocalizedError {
    case tooLarge
    case malformed
    case unsupportedSchema(Int)
    case unsupportedEngine(Int)
    case unknownProfile(String)
    case invalidLink

    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "This recipe file is too large to be a Silver recipe."
        case .malformed: return "This file isn't a valid Silver recipe."
        case .unsupportedSchema(let v): return "This recipe uses format version \(v), which needs a newer version of Silver."
        case .unsupportedEngine(let v): return "This recipe was made for rendering engine \(v), which needs a newer version of Silver."
        case .unknownProfile(let id): return "This recipe is based on a film profile (\(id)) that isn't installed."
        case .invalidLink: return "This recipe link is incomplete or damaged."
        }
    }
}

public enum RecipeCodec {
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public static func encode(_ recipe: Recipe) throws -> Data { try encoder().encode(recipe) }

    /// Decodes and validates untrusted recipe data. Every numeric value is clamped into range;
    /// recipes from a newer schema or engine are rejected with a descriptive error rather than misrendered.
    public static func decode(_ data: Data, knownProfile: (String) -> FilmProfile? = ProfileLibrary.profile(id:)) throws -> Recipe {
        guard data.count <= Recipe.maxEncodedBytes else { throw RecipeError.tooLarge }
        struct Header: Decodable { let schemaVersion: Int; let engineVersion: Int? }
        guard let header = try? decoder().decode(Header.self, from: data) else { throw RecipeError.malformed }
        guard header.schemaVersion >= 1, header.schemaVersion <= Recipe.currentSchemaVersion else {
            throw RecipeError.unsupportedSchema(header.schemaVersion)
        }
        if let ev = header.engineVersion, ev > RenderEngine.supportedVersions.upperBound { throw RecipeError.unsupportedEngine(ev) }
        guard var r = try? decoder().decode(Recipe.self, from: data) else { throw RecipeError.malformed }
        r.name = String(r.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        if r.name.isEmpty { r.name = "Untitled Recipe" }
        r.notes = String(r.notes.prefix(500))
        r.edits = r.edits.sanitized
        r.edits.crop = .identity
        r.embeddedProfile = r.embeddedProfile?.sanitized
        if r.embeddedProfile == nil && knownProfile(r.baseProfileID) == nil { throw RecipeError.unknownProfile(r.baseProfileID) }
        return r
    }

    // MARK: Share links

    public static let linkScheme = "cature"
    public static let linkHost = "recipe"

    /// `cature://recipe?v=1&d=<base64url JSON>` - small enough for a QR code, needs no server.
    public static func shareURL(for recipe: Recipe) throws -> URL {
        let data = try encode(recipe)
        var c = URLComponents()
        c.scheme = linkScheme; c.host = linkHost
        c.queryItems = [URLQueryItem(name: "v", value: "1"), URLQueryItem(name: "d", value: Base64URL.encode(data))]
        guard let url = c.url else { throw RecipeError.invalidLink }
        return url
    }

    public static func recipe(from url: URL, knownProfile: (String) -> FilmProfile? = ProfileLibrary.profile(id:)) throws -> Recipe {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme == linkScheme, c.host == linkHost,
              let d = c.queryItems?.first(where: { $0.name == "d" })?.value, let data = Base64URL.decode(d) else {
            throw RecipeError.invalidLink
        }
        var r = try decode(data, knownProfile: knownProfile)
        r.id = UUID() // an imported recipe is a new local object
        return r
    }
}

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func decode(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b.append("=") }
        return Data(base64Encoded: b)
    }
}

/// Recipes bundled with the app.
public enum RecipeLibrary {
    private static func r(_ uuid: String, _ name: String, _ profile: String, _ notes: String, _ configure: (inout EditParameters) -> Void) -> Recipe {
        var e = EditParameters()
        configure(&e)
        let epoch = Date(timeIntervalSince1970: 1_780_000_000)
        return Recipe(id: UUID(uuidString: uuid)!, name: name, notes: notes, baseProfileID: profile, edits: e, createdAt: epoch, updatedAt: epoch)
    }

    public static let bundled: [Recipe] = [
        r("0C0A7E01-0000-4000-8000-000000000001", "House Portrait", "neg.portrait400", "Portrait 400 exposed a touch bright with protected skin.") {
            $0.exposure = 0.3; $0.highlightRollOff = 0.3; $0.skinProtection = 0.6; $0.grainAmount = 0.8
        },
        r("0C0A7E01-0000-4000-8000-000000000002", "Last Light", "cature.goldenhour", "For the ten minutes before sunset.") {
            $0.shadows = 0.25; $0.halationIntensity = 0.45; $0.undertone = .golden; $0.undertoneAmount = 0.4
        },
        r("0C0A7E01-0000-4000-8000-000000000003", "Tokyo Nights", "cine.night800t", "Neon, rain and red halos.") {
            $0.contrast = 0.15; $0.shadowDensity = 0.3; $0.grainAmount = 1.2; $0.vignette = 0.25
        },
        r("0C0A7E01-0000-4000-8000-000000000004", "Contact Sheet", "bw.press400", "Pushed one stop, printed hard.") {
            $0.contrast = 0.25; $0.grainAmount = 1.3; $0.blackPoint = 0.2
        },
        r("0C0A7E01-0000-4000-8000-000000000005", "Sunday Paper", "cature.sunday", "Quiet window light.") {
            $0.exposure = 0.25; $0.diffusion = 0.3; $0.fade = 0.15
        },
        r("0C0A7E01-0000-4000-8000-000000000006", "Road Movie", "cine.250d", "Wide, dusty and a little warm.") {
            $0.temperature = 12; $0.midtoneContrast = 0.2; $0.gradeShadows = GradeWheel(hue: 200, amount: 0.25); $0.gradeHighlights = GradeWheel(hue: 70, amount: 0.2)
        },
        r("0C0A7E01-0000-4000-8000-000000000007", "Compact '98", "cature.disposable", "Flash on, date stamp on.") {
            $0.dateStamp = .classic; $0.vignette = 0.5; $0.lightLeak = 0.2
        },
        r("0C0A7E01-0000-4000-8000-000000000008", "Mist", "cature.dreamscape", "Heavy diffusion for backlight.") {
            $0.bloom = 0.6; $0.highlights = -0.3; $0.softFocus = 0.2
        },
    ]
}
