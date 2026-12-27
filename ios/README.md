# Cature for iOS

Cature is a native iPhone camera and photographic processing app written in Swift and SwiftUI
(iOS 17 and later). It captures RAW where the hardware allows, develops it with its own colour
and tone pipeline and a library of film-style profiles, and keeps every edit non-destructive.

> **Status.** The source is complete enough to build, but the app target has not yet been
> compiled by CI or run on a simulator or device. What has been verified: the CatureCore unit
> tests (63, on Linux) and the backend's row-level-security test. See
> [Documentation/Architecture.md](Documentation/Architecture.md#verification-status).

## What it does

- **Camera.** Natural RAW (single Bayer frame), Cinematic Fusion (Cature's own merge of a RAW
  bracket), ProRAW, and a standard HEIC mode; each photograph records what was really captured.
  Manual exposure, focus and white balance, lens selection, flash, timer; a live viewfinder
  rendered through the look engine, with histogram, zebras, focus peaking, grid and level.
- **Portrait light.** With a face in frame, the viewfinder names the light the way a photographer
  would: flat, butterfly, clamshell, loop, Rembrandt, split or split with fill, with its side,
  lighting ratio, broad or short, rim light and high or low key. It is measured on the phone from
  the face's own brightness, and the automatic portrait look keeps dramatic shadows dark and gives
  flat light some shape. Nothing in the picture is generated or replaced.
- **Poses.** A translucent mannequin in the viewfinder to match, rendered (Women or Men): 62 built-in poses (standing,
  seated, mirror selfies, two people, groups of three to five), each with short steps, a Popular
  set of the poses most used on social feeds and in ads, plus poses
  made from your own photographs. Bodies are read on the phone with Apple Vision; the limb that
  is furthest off turns orange with one plain hint, and "Shoot when matched" takes the photograph
  by itself. Hope, a spoken guide, talks you into the pose and chimes at a 97 % match. Her lines
  were recorded once with ElevenLabs (`Scripts/make_voice.py`) and ship in the app, so she
  answers instantly, offline, with no key on the phone. The mannequin pictures were rendered once
  with an image model from Silver's own pose drawings (`Scripts/pose_renders`) and also ship in
  the app. Nothing alters the photograph.
- **Rendering.** A scene-linear BT.2020 pipeline: white balance, film colour response, density,
  a sensitometric tone curve, OKLab colour controls, gamut compression, halation, bloom,
  diffusion and procedural grain. 52 bundled profiles in four families.
- **Editor.** Look, light, colour, effects and geometry adjustments with undo; originals are
  never altered.
- **Recipes.** Shareable looks as files, links or QR codes, with no server involved.
- **Film rolls.** A locked look, a frame limit and optional delayed development.
- **Shared albums.** Private albums joined by invitation, with time-limited sharing sessions.
  This is the only feature that needs an account or a network.
- **Mac folder.** Silver for Mac, a menu bar app, keeps every original byte for byte and a
  developed 16-bit uncompressed TIFF in a Finder folder, sent directly over your own Wi-Fi with
  TLS; then "Free up space" removes from the iPhone only what the Mac has confirmed by checksum.
- **Export.** HEIC, JPEG, TIFF and original RAW, in Display P3 or sRGB, with location removed
  by default.

## Layout

| Path | Contents |
|---|---|
| `project.yml` | XcodeGen definition; `Cature.xcodeproj` is generated and not committed |
| `Packages/CatureCore/` | Pure-Swift colour science, profiles, recipes and rules, with tests |
| `CatureApp/` | The app: capture, rendering, storage, UI |
| `SilverMac/` | Silver for Mac: the menu bar app that receives photographs into a folder |
| `SyncShared/` | The encrypted local-network channel used by both apps |
| `CatureTests/`, `CatureUITests/` | App unit tests and UI tests |
| `Scripts/package_ipa.sh` | Validates a device build and packages the unsigned IPA |
| `Scripts/package_mac.sh` | Validates the Mac app and zips it |
| `supabase/` | Cature's database migrations, Edge Functions and access-control test |
| `Documentation/` | The documents listed below |
| `../.github/workflows/ios.yml` | CI |

The repository root is a separate web project; nothing outside `ios/` and the workflow file
belongs to the app.

## Building

### In CI

`.github/workflows/ios.yml` runs on pushes to `claude/**` branches, on pull requests that touch
`ios/`, and on manual dispatch. On a macOS runner it:

1. selects the newest Xcode 16 and installs XcodeGen;
2. runs the CatureCore tests (`swift test`);
3. generates the project and resolves packages;
4. runs the app's unit and UI tests on an iOS simulator;
5. builds Release for physical devices (arm64) with code signing disabled;
6. validates the bundle and packages `Silver-<version>-build<run number>-<commit>.ipa` with a
   SHA-256 (the run number is also the app's build number);
7. builds Silver for Mac (Release, Apple silicon and Intel, ad-hoc signed), validates it and zips
   it as `Silver-Mac-<version>-build<run number>-<commit>.zip` with a SHA-256;
8. uploads the IPA and the Mac zip as artifacts of the same names, and **build-logs**.

Installing the artifact: [Documentation/SideloadlyInstall.md](Documentation/SideloadlyInstall.md).

### Locally

Requires macOS with Xcode 16.3 or later (the Supabase package needs Swift tools 6.1) and XcodeGen.

```sh
brew install xcodegen
cd ios
xcodegen generate
open Cature.xcodeproj
```

To run on your own phone from Xcode, select your team under *Signing & Capabilities* for the
`Cature` target. For an unsigned build like CI's:

```sh
xcodebuild build -project Cature.xcodeproj -scheme Cature -configuration Release \
  -sdk iphoneos -destination "generic/platform=iOS" -derivedDataPath build/dd \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
Scripts/package_ipa.sh build/dd/Build/Products/Release-iphoneos/Cature.app "$PWD/build"
```

## Tests

```sh
# Colour science, recipes, rules (macOS or Linux)
swift test --package-path Packages/CatureCore

# App unit and UI tests (macOS, after xcodegen generate)
xcodebuild test -project Cature.xcodeproj -scheme Cature \
  -destination "platform=iOS Simulator,name=<an installed iPhone simulator>" CODE_SIGNING_ALLOWED=NO
```

The simulator has no camera, so capture is verified only on hardware:
[Documentation/DeviceTestingChecklist.md](Documentation/DeviceTestingChecklist.md).

## Configuration

All in `project.yml`, under `settings.base`:

| Setting | Purpose |
|---|---|
| `CATURE_BUNDLE_ID` | Bundle identifier (default `com.cature.camera`). Sideloadly may rewrite it at install. |
| `SUPABASE_URL` | The Supabase project's public URL. |
| `SUPABASE_PUBLISHABLE_KEY` | The project's publishable client key. |
| `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` | Version and build number. |

The publishable key is meant to ship in clients; access is enforced by row-level security on the
server. **Never put a service-role key, or any other secret, in this file or anywhere in the
app.** Server secrets exist only in the Edge Function environment. The packaging script fails
the build if a service-role marker is found in the binary.

To point the app at a different Supabase project, deploy `supabase/` there
([Documentation/Backend.md](Documentation/Backend.md)) and change the two values.

## Documentation

- [Architecture](Documentation/Architecture.md) — modules, decisions, verification status, sources
- [Photographic pipeline](Documentation/PhotographicPipeline.md) — every rendering stage, fusion, limitations
- [Film profiles](Documentation/FilmProfiles.md) — the profile model and all bundled profiles
- [Recipe format](Documentation/RecipeFormat.md) — schema, files, links
- [Backend](Documentation/Backend.md) and [backend contract](Documentation/BackendContract.md)
- [Device testing checklist](Documentation/DeviceTestingChecklist.md)
- [Installing with Sideloadly](Documentation/SideloadlyInstall.md)
- [Silver for Mac](Documentation/MacFolder.md) — the Mac folder, pairing, freeing up space
- [Privacy](PRIVACY.md) · [Licences](LICENSES.md)
