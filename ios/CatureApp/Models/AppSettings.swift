import Foundation
import Combine
import CatureCore

/// User preferences, persisted in UserDefaults. Nothing here leaves the device.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d: UserDefaults

    @Published var captureMode: CaptureMode { didSet { d.set(captureMode.rawValue, forKey: "captureMode") } }
    @Published var selectedProfileID: String { didSet { d.set(selectedProfileID, forKey: "selectedProfileID") } }
    @Published var favoriteProfileIDs: [String] { didSet { d.set(favoriteProfileIDs, forKey: "favoriteProfileIDs") } }
    @Published var profileUsage: [String: Int] { didSet { d.set(profileUsage, forKey: "profileUsage") } }
    @Published var showGrid: Bool { didSet { d.set(showGrid, forKey: "showGrid") } }
    @Published var showLevel: Bool { didSet { d.set(showLevel, forKey: "showLevel") } }
    @Published var showHistogram: Bool { didSet { d.set(showHistogram, forKey: "showHistogram") } }
    @Published var showZebras: Bool { didSet { d.set(showZebras, forKey: "showZebras") } }
    @Published var showFocusPeaking: Bool { didSet { d.set(showFocusPeaking, forKey: "showFocusPeaking") } }
    @Published var liveLookPreview: Bool { didSet { d.set(liveLookPreview, forKey: "liveLookPreview") } }
    @Published var hapticsEnabled: Bool { didSet { d.set(hapticsEnabled, forKey: "hapticsEnabled"); Haptics.enabled = hapticsEnabled } }
    @Published var tagLocation: Bool { didSet { d.set(tagLocation, forKey: "tagLocation") } }
    @Published var saveToPhotosAutomatically: Bool { didSet { d.set(saveToPhotosAutomatically, forKey: "saveToPhotosAutomatically") } }
    @Published var leftHanded: Bool { didSet { d.set(leftHanded, forKey: "leftHanded") } }
    /// The dial with every manual control. Off gives the standard dial: flash, camera, look and brightness.
    @Published var advancedDial: Bool { didSet { d.set(advancedDial, forKey: "advancedDial") } }
    /// Either volume button takes the photograph while the camera is on screen.
    @Published var volumeButtonsCapture: Bool { didSet { d.set(volumeButtonsCapture, forKey: "volumeButtonsCapture") } }
    /// Cature picks the film for the scene in front of the lens. Turned off by choosing a film by hand.
    /// Silver picks the film. On every launch unless switched off in Settings or Looks; picking a
    /// film by hand turns it off only until Silver is next opened.
    @Published var autoLook: Bool
    /// Sets the switch as the user's own lasting choice (the Settings and Looks toggles).
    func setAutoLookByUser(_ on: Bool) {
        autoLook = on
        d.set(!on, forKey: "autoLookSwitchedOff")
    }
    @Published var sceneSuggestions: Bool { didSet { d.set(sceneSuggestions, forKey: "sceneSuggestions") } }
    @Published var dateStamp: DateStampStyle { didSet { d.set(dateStamp.rawValue, forKey: "dateStamp") } }
    @Published var hasOnboarded: Bool { didSet { d.set(hasOnboarded, forKey: "hasOnboarded") } }
    @Published var export: ExportSettings { didSet { if let data = try? JSONEncoder().encode(export) { d.set(data, forKey: "export") } } }
    @Published var exportSequence: Int { didSet { d.set(exportSequence, forKey: "exportSequence") } }
    @Published var displayName: String { didSet { d.set(displayName, forKey: "displayName") } }

    init(defaults: UserDefaults = .standard) {
        d = defaults
        captureMode = CaptureMode(rawValue: d.string(forKey: "captureMode") ?? "") ?? .naturalRAW
        selectedProfileID = d.string(forKey: "selectedProfileID") ?? ProfileLibrary.defaultProfileID
        favoriteProfileIDs = d.stringArray(forKey: "favoriteProfileIDs") ?? []
        profileUsage = (d.dictionary(forKey: "profileUsage") as? [String: Int]) ?? [:]
        showGrid = d.object(forKey: "showGrid") as? Bool ?? false
        showLevel = d.object(forKey: "showLevel") as? Bool ?? false
        showHistogram = d.object(forKey: "showHistogram") as? Bool ?? true
        showZebras = d.object(forKey: "showZebras") as? Bool ?? false
        showFocusPeaking = d.object(forKey: "showFocusPeaking") as? Bool ?? false
        liveLookPreview = d.object(forKey: "liveLookPreview") as? Bool ?? true
        hapticsEnabled = d.object(forKey: "hapticsEnabled") as? Bool ?? true
        tagLocation = d.object(forKey: "tagLocation") as? Bool ?? false
        saveToPhotosAutomatically = d.object(forKey: "saveToPhotosAutomatically") as? Bool ?? false
        leftHanded = d.bool(forKey: "leftHanded")
        advancedDial = d.bool(forKey: "advancedDial")
        volumeButtonsCapture = d.object(forKey: "volumeButtonsCapture") as? Bool ?? true
        // On by default. Only an explicit switch-off is remembered; the old "autoLook" key also stored
        // the off that picking a film by hand causes, so it is no longer read.
        autoLook = !d.bool(forKey: "autoLookSwitchedOff")
        sceneSuggestions = d.object(forKey: "sceneSuggestions") as? Bool ?? true
        dateStamp = DateStampStyle(rawValue: d.string(forKey: "dateStamp") ?? "") ?? .off
        hasOnboarded = d.bool(forKey: "hasOnboarded")
        export = (d.data(forKey: "export").flatMap { try? JSONDecoder().decode(ExportSettings.self, from: $0) }) ?? ExportSettings()
        exportSequence = d.integer(forKey: "exportSequence")
        displayName = d.string(forKey: "displayName") ?? ""
        Haptics.enabled = hapticsEnabled
    }

    func toggleFavorite(profileID: String) {
        if let i = favoriteProfileIDs.firstIndex(of: profileID) { favoriteProfileIDs.remove(at: i) } else { favoriteProfileIDs.append(profileID) }
    }

    func noteUse(of profileID: String) { profileUsage[profileID, default: 0] += 1 }
}
