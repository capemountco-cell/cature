# Architecture

## Repository layout

The repository's root is a web project managed by Lovable. Everything for the iOS app lives under
`ios/` so the two never collide: the web app keeps its own `src/`, root `supabase/` and tooling,
and `ios` is excluded from the web project's formatter. Only the CI workflow sits outside, at
`.github/workflows/ios.yml`, because GitHub requires it there.

```
ios/
  project.yml                 XcodeGen project definition (the .xcodeproj is generated, not committed)
  Packages/CatureCore/        Pure-Swift colour science, film profiles, recipes, rules; unit tests
  CatureApp/
    App/                      Entry point, composition root, deep-link routing
    Processing/               Core Image render context, RAW decode, look renderer, fusion, develop/encode
    Metal/                    Core Image kernels in Metal Shading Language
    Camera/                   AVFoundation capture engine, Metal viewfinder, camera state
    Storage/                  File store and the library ("Darkroom")
    Models/                   SwiftData records, settings
    Services/                 Location, on-device scene analysis, backend client
    DesignSystem/             Colours, type, shared controls
    Gallery/ Editor/ Export/ Recipes/ FilmRolls/ SharedAlbums/ Authentication/ Settings/   Feature UI
    Resources/                Asset catalog, generated Info.plist
  SyncShared/                 TLS-PSK local-network channel shared by the iPhone and Mac apps
  SilverMac/                  Silver for Mac: menu bar app that receives photographs into a folder
  CatureTests/  CatureUITests/
  Scripts/package_ipa.sh      Bundle validation and unsigned IPA packaging
  Scripts/package_mac.sh      Mac app validation and zip
  supabase/                   Cature's migrations, Edge Functions and RLS test
  Documentation/
```

## Modules

**CatureCore** depends only on Foundation. It builds and tests on Linux as well as Apple
platforms, which is how the colour science was developed and verified without a Mac. It contains:
vector/matrix maths; colour spaces, Bradford adaptation, OKLab; the tone curve and user curves;
the film profile model and library; edit parameters and recipes; the resolved look and its
pointwise pipeline; the LUT bake; reference maths for grain and fusion; capture planning;
histogram and scene heuristics; and the rules for film rolls, sharing sessions, invitation links,
sunrise, export naming and undo history.

**The app target** adds everything that needs Apple frameworks: AVFoundation capture, Core Image
and Metal rendering, Vision, SwiftData, SwiftUI, PhotoKit, and the Supabase client.

## Key decisions

**A CPU reference with a GPU lookup table.** The colour pipeline has branches, transcendental
functions and an OKLab round trip. Writing it once in Swift makes it testable and debuggable;
baking it into a 3D LUT applied by the stock `CIColorCube` filter makes it fast and removes any
chance of the shader drifting from the tested maths. The essential render path uses only built-in
Core Image filters. Custom Metal kernels are used for optional effects and are loaded
individually; if one fails to load, that effect is skipped and the picture still renders.
Trade-off: LUT interpolation error (measured in tests; see
[PhotographicPipeline.md](PhotographicPipeline.md)) and a bake of a few tens of milliseconds when
a colour parameter changes.

**Scene-linear BT.2020 working space, half float.** Keeps highlights and wide-gamut colour intact
until the tone curve, and is directly available as a Core Image working space.

**The system RAW decoder, with its rendering switched off.** Demosaicing and lens corrections are
left to `CIRAWFilter`; its tone curve, sharpening, gamut mapping and local tone map are disabled.
A custom demosaic was judged not worth its risk and cost.

**Non-destructive by construction.** Originals are written once and never changed. A photograph is
its original file(s) plus a profile id and JSON edit parameters. Previews and thumbnails are
caches named by a render version and can be deleted and rebuilt.

**Discrete physical cameras.** Each lens is its own capture device. Virtual multi-camera devices
do not offer Bayer RAW.

**SwiftData for records, the file system for pixels.** Four models: photographs, film rolls,
recipes and pending uploads. Files live under Application Support:

```
Cature/Originals/   untouched captures and imports   {photo id}_{n}.dng|heic|…
Cature/Previews/    screen-sized renders             {photo id}_v{render version}.jpg
Cature/Thumbs/      grid thumbnails                  {photo id}_v{render version}.jpg
Caches/CatureExports/   temporary export files
```

Originals are written atomically with file protection; render folders are excluded from backup.
If the database cannot be opened the app falls back to an in-memory store instead of failing to
launch; the originals stay on disk.

**Offline first.** The camera, library, editor, recipes, film rolls and export need no network
and no account. An account is needed only for shared albums and code-based recipe sharing.

**Recipes travel without a server.** A recipe fits in a `cature://recipe` link or a small file
([RecipeFormat.md](RecipeFormat.md)).

**Supabase for everything remote.** Authentication, Postgres with row-level security, private
storage buckets, Realtime and three Edge Functions. The app contains only the project URL and
publishable key. The current deployment shares an existing Supabase project ("fillsign") with
other apps, so everything Cature owns is namespaced: tables and RPCs `public.cature_*`, a helper
schema `cature_private`, buckets and Edge Functions `cature-*`. No auth settings, email templates
or triggers on shared tables were changed. Trade-offs of sharing: one user table across apps
(account deletion removes Cature data only, by default) and the project's built-in mailer limit.
See [Backend.md](Backend.md) and [BackendContract.md](BackendContract.md).

**Sign-in.** Email one-time code. Sign in with Apple is not enabled, because its entitlement is
not available to apps signed with a free Apple ID.

**Unsigned IPA from CI.** The workflow builds a Release arm64 device build with code signing
disabled, validates the bundle (`Scripts/package_ipa.sh`: platform, single arm64 slice, usage
strings, kernel library, no service-role marker in the binary) and zips `Payload/Cature.app` as
`Silver-<version>-build<run number>-<commit>.ipa` with a SHA-256. The run number is also written
into the app and widget as their build number (`CURRENT_PROJECT_VERSION`). Signing happens at install time
([SideloadlyInstall.md](SideloadlyInstall.md)).

**The Mac folder goes device to device, not through the cloud.** Silver for Mac advertises a
Bonjour service (`_silversync._tcp`); the iPhone finds it and connects with TLS 1.2 using a
pre-shared key (32 random bytes from the pairing QR code, kept in the iPhone's Keychain and in a
0600 file on the Mac), so only paired devices can talk and nothing needs a certificate. The
protocol (`CatureCore/Sync/MacSync.swift`, tested on Linux) is length-prefixed JSON with raw file
bodies: the Mac sends an inventory, the iPhone sends what is missing or changed in 1 MB chunks,
and the Mac writes to a temporary file, checks size and SHA-256, then renames into place and
records it in `.silver/index.json`. Paths are generated by the iPhone and re-checked on the Mac
(no `..`, no hidden or absolute names). "Free up space" trusts only an inventory fetched after the
user asked, so a file deleted from the Mac meanwhile keeps its photograph on the iPhone. A cloud
folder was rejected: it would cost storage, and the rule that photographs leave the phone only in
a sharing session the user switched on would no longer hold so simply. Trade-off: both devices
must be on the same network, and the Mac app is ad-hoc signed, not notarised.

**No third-party SDKs beyond the Supabase client.** No analytics, advertising or crash-reporting
libraries ([../PRIVACY.md](../PRIVACY.md), [../LICENSES.md](../LICENSES.md)).

## Verification status

- CatureCore: 63 unit tests pass on Linux (Swift 6.0 toolchain).
- Backend: the row-level-security test script passed against the live project; the signed-in
  paths of the Edge Functions have not been exercised end to end.
- The app target has not yet been compiled or run: the CI workflow has not completed a run, and
  nothing has been tried on a simulator or a device. Treat every statement about app behaviour as
  a description of the code, not of observed behaviour, until
  [DeviceTestingChecklist.md](DeviceTestingChecklist.md) has been worked through.

## Sources consulted

No measurements of commercial film stocks were used. The engineering draws on:

- Apple developer documentation for AVFoundation photo capture (RAW, ProRAW, bracketed capture,
  manual device controls, rotation coordinator), Core Image (`CIRAWFilter`, `CIColorCube`,
  `CIRenderDestination`, Metal-based kernels and the `-fcikernel` build flags), Vision (image
  registration and classification), SwiftData and PhotoKit.
- Björn Ottosson, "A perceptual color space for image processing" (OKLab).
- The Bradford chromatic adaptation transform.
- M. Krystek's approximation of the Planckian locus for correlated colour temperature.
- The Naka–Rushton equation, used here as the shoulder of the tone curve.
- F. N. Fritsch and R. E. Carlson, monotone piecewise cubic interpolation (user curves).
- The NOAA solar calculator equations (sunrise for "share until sunrise").
- ITU-R BT.2020 and BT.709, the sRGB and Display P3 definitions.
- The supabase-swift client library and Supabase's documentation for row-level security,
  storage policies, Realtime and Edge Functions.
