# Device testing checklist

Nothing in the app has been verified on a physical iPhone yet, and the simulator has no camera.
This checklist is what a device pass needs to cover. Note the device model and iOS version with
every result.

## What automated tests cover, and what they cannot

| Covered by unit tests | Only a device can show |
|---|---|
| Colour maths: neutrality, monotonic tone, gamut, OKLab round trips, white balance identity (CatureCore; passing on Linux) | That decoded RAW from a real sensor looks right through that maths |
| LUT accuracy against the CPU reference | Banding or colour errors on a real display |
| Grain determinism and scale invariance (CPU reference) | That the Metal kernel matches it visually |
| Fusion weights, ghost weights and fallback decisions (CPU reference) | Registration and merge quality on real brackets |
| Capture planning and fallbacks for given capability sets | What each real camera actually reports and delivers |
| Recipe encode/decode/validation, invitation link parsing, film-roll and session rules, sunrise, export naming | The flows around them |
| App-target tests (kernels load, GPU vs CPU look, geometry, fusion, encoding) are written for the simulator in CI but have not run yet | Everything camera-related; the simulator has no camera |
| Backend row-level security (SQL test) | Sign-in, uploads, Realtime and Edge Functions with real accounts |

## 1. Install and first launch

- [ ] Installs via Sideloadly; opens after trusting the profile and enabling Developer Mode.
- [ ] Onboarding completes; camera permission prompt shows the usage text; viewfinder appears.
- [ ] Denying camera access shows an explanation and a way to Settings; import and editing still work.
- [ ] Location is not requested until geotagging or "until sunrise" is used.
- [ ] Photo library permission is requested only when saving or importing.

## 2. Viewfinder

- [ ] Image is upright and not mirrored on the back cameras; mirrored on the front camera.
- [ ] Correct aspect, no stretching; smooth frame rate; no growing lag after several minutes.
- [ ] Tap to focus lands where tapped: test the four corners (back and front cameras).
- [ ] Live look changes with the selected profile; switching it off shows the plain feed.
- [ ] Histogram responds to exposure; zebras appear on clipped areas; focus peaking outlines sharp edges.
- [ ] Grid and level display correctly.
- [ ] Exposure advice and scene suggestions appear only as suggestions; the look never changes by itself.

- [ ] Portrait light: frame a face under one lamp. Move the lamp from beside the camera, to 45°
      to the side and high, to 90° to the side. The label under the tips should go from flat to
      loop or Rembrandt to split, with the side matching the lamp. With a white card on the
      shadow side, split should become split with fill. With no face, the label goes away.

## 3. Capture, per lens (0.5×, 1×, each telephoto, front)

For each lens record which formats the format badge offers.

- [ ] **Natural RAW:** a DNG is stored; the photo develops; detail and colour are plausible.
- [ ] **ProRAW** (Pro models): stored and developed; no double tone mapping (not flat, not harsh).
- [ ] **Standard:** HEIC stored; look applied on top.
- [ ] **Cinematic Fusion:** two or three frames stored; highlights recovered against a single RAW of the same scene; shadows cleaner.
- [ ] Devices or lenses without Bayer RAW fall back and say why.
- [ ] Captured orientation is correct in portrait, both landscapes and upside down.
- [ ] Front camera stills are mirrored as expected.
- [ ] Rapid shooting: no crash, no lost frames, "busy" handled.
- [ ] Developed photo matches the viewfinder look closely in colour and contrast (expect differences in highlight handling and texture).

Device classes to try if available: a non-Pro iPhone (no ProRAW), a Pro iPhone, the oldest
supported device on iOS 17.

## 4. Manual controls

- [ ] Exposure compensation across its range.
- [ ] Manual ISO and shutter: readout matches EXIF of the capture; limits respected.
- [ ] AE lock holds; returning to auto works.
- [ ] Manual focus from near to infinity; returning to autofocus works.
- [ ] White balance in kelvin; extreme values do not crash; auto restores.
- [ ] Zoom; lens switching resets manual state.
- [ ] Flash on/auto/off for RAW and Standard; Fusion declines with flash and says so.
- [ ] Self-timer counts down and can be cancelled.

## 5. Fusion edge cases

- [ ] Moving subject: no ghosts, or a clean fallback with a note on the photo.
- [ ] Camera moved between frames: fallback rather than a double image.
- [ ] Low light bracket; bright backlit bracket.
- [ ] Manual-exposure bracket.
- [ ] Warm device: single frame used.

## 6. Looks and effects on real photographs

- [ ] Every profile family on a portrait, a landscape, a night scene and a high-contrast scene: no posterisation, no hue flips in highlights, skin acceptable.
- [ ] Black-and-white profiles are neutral unless toned.
- [ ] Grain looks the same in the preview and in a full-size export (zoom in); identical after relaunch.
- [ ] Halation appears around bright sources only; bloom and diffusion behave.
- [ ] Dust, scratches, light leak, vignette, chromatic aberration, date stamp.

## 7. Editor

- [ ] Every slider responds without stutter; double-tap resets.
- [ ] Undo/redo; compare with original; copy and paste edits; revert to original.
- [ ] Crop, straighten, rotate, flip, keystone: preview matches export.
- [ ] Curves and HSL; grading wheels.
- [ ] Save as recipe; the recipe reproduces the look on another photo.
- [ ] Edits persist after force-quit.

## 8. Film rolls

- [ ] Create rolls of each length; the look is locked while a roll is loaded.
- [ ] Counter advances; the roll finishes at its limit; no further exposures.
- [ ] "Develop when finished": frames hidden until rewound or full.
- [ ] "Develop after delay": frames appear at the right time, including after relaunch and a clock change.
- [ ] Rewinding early; deleting a roll with and without its photos.

## 9. Recipes

- [ ] Bundled recipes apply.
- [ ] Share as link and QR; scan on a second device; import confirmation shown.
- [ ] Export and open a `.caturerecipe` file from Files and from AirDrop.
- [ ] A damaged or oversized file is rejected with a clear message.

## 10. Import and export

- [ ] Import HEIC, JPEG, and a RAW from another camera.
- [ ] Export HEIC, JPEG, TIFF; Display P3 and sRGB tags correct on a computer.
- [ ] Sizes: full and each long-edge preset.
- [ ] RAW + rendered, and original RAW export.
- [ ] Metadata: with location off (default) the exported file has no GPS; with metadata off, no EXIF beyond the essentials.
- [ ] Save to Photos; share sheet to Messages/AirDrop/Files.
- [ ] A 12 MP full-size export completes without memory termination on the oldest device.

## 11. Shared albums (two devices, two accounts)

- [ ] Sign in by email code on both (note the mailer limit in [Backend.md](Backend.md)).
- [ ] A creates an album and an invitation; B joins by QR and by link.
- [ ] An expired, revoked or used-up invitation is refused without revealing why.
- [ ] A starts a session of each duration; photos taken during it upload; photos taken before or after do not.
- [ ] "Until sunrise" computes a sensible end time; without location permission it is refused or asks.
- [ ] B sees A's photos arrive live; delayed-reveal albums hide others' photos until the reveal time.
- [ ] Only rendered JPEG/HEIC is uploaded, never RAW; uploaded files carry no GPS.
- [ ] Owner removes B: B loses access and cannot rejoin. B leaves: same.
- [ ] Uploader and owner can delete a photo; others cannot.
- [ ] Archive and delete album; delete account removes Cature data.
- [ ] Offline during a session: uploads queue and complete when back online, unless the session has ended.

## 12. Resilience

- [ ] Airplane mode: camera, library, editor, export all work.
- [ ] Nearly full storage: capture refuses with a message; nothing is half-written.
- [ ] Incoming call, Control Centre, another camera app: viewfinder recovers.
- [ ] Background during capture and during development: the photo is not lost.
- [ ] Force-quit during a bracket: the library opens and the photo is either complete or absent.
- [ ] Long session in sun: thermal message; no crash.
- [ ] Clear render cache in Settings: previews rebuild.
- [ ] Battery and heat over a 15-minute shooting session.

## 13. Accessibility and layout

- [ ] VoiceOver reads every camera control; sliders are adjustable.
- [ ] Largest Dynamic Type does not break the camera screen.
- [ ] Smallest and largest supported screen sizes; Dynamic Island and home-button devices.

## 13b. Picking many photographs

- [ ] Touch and hold a photograph, then drag across a row without lifting: each one is picked,
      with a tick of haptics per photograph.
- [ ] Keep dragging down: every photograph between is picked; dragging back up unpicks the ones
      you leave, and photographs picked before the drag stay picked.
- [ ] Hold the finger near the bottom edge: the library scrolls and keeps picking; same at the top.
- [ ] While picking, a sideways swipe from an unpicked photograph picks; from a picked one, unpicks.
- [ ] While picking, a vertical swipe still scrolls; a drag down never closes the library.
- [ ] A plain tap still picks or unpicks one photograph; a quick scroll never picks anything.

## 13c. Poses and Hope

- More › Poses opens the picker over the running camera; filters, search and hearts work; Yours
  lists favourites and poses made from photos.
- With a pose chosen, the figure sits where a person would stand in the picture, on every lens
  and the front camera (front: the figure is mirrored and moves the way you do).
- Stand in the frame: the ring rises as you match; the limb that is off turns orange and the hint
  names the right side ("Raise your left arm" means your own left).
- Two and three people: the hint says who ("On the left: …").
- Hope speaks the intro and step 1, then hints once each has held for about a second; she never
  talks over herself and doesn't repeat a hint within seven seconds. Music ducks under her.
- At 97 % the chime plays with praise; wobbling just under it doesn't chime again.
- Shoot when matched takes one photograph after a steady match, then waits three seconds.
- The speaker button silences Hope at once; the choice is remembered.
- From a photo: a full-body picture gives a pose with dots on every joint; a picture with no
  person says so; Save opens the camera with the new pose.

## 14. Silver for Mac

- [ ] First open of the unzipped app needs right-click → Open; afterwards it opens normally and
      shows only in the menu bar.
- [ ] Pair iPhone… shows a QR code; the iPhone Camera app opens Silver and says it is paired.
- [ ] Both devices ask for Local Network permission once; refusing on either shows "not found".
- [ ] A new photograph appears in `~/Pictures/Silver/<year>/<date>/` within about 30 seconds,
      with its originals and a `_developed.tif`.
- [ ] `shasum -a 256` of an arrived DNG matches the same file exported from the iPhone as
      original RAW; the TIFF opens in Preview at full resolution, 16 bits, compression none.
- [ ] Changing a photograph's look replaces its TIFF on the next send; originals are untouched.
- [ ] Deleting a file on the Mac: it is sent again on the next send.
- [ ] Free up: the confirmation names the count and size; with the Mac asleep, nothing is
      removed and the iPhone says the Mac couldn't be reached.
- [ ] Free up with the Mac awake: those photographs leave the iPhone and remain in the folder.
- [ ] Two hundred RAW photographs in one go: the iPhone keeps sending while Silver is open; the
      Mac menu shows the most recent arrivals.
- [ ] Make a New Code… on the Mac: the iPhone can no longer send until paired again.

## 15. Signing

- [ ] After 7 days with a free Apple ID the app stops opening; re-signing restores it with the library intact.
