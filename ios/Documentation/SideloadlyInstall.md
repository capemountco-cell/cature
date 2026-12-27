# Installing Cature with Sideloadly

The CI workflow produces an **unsigned** IPA named `Silver-<version>-build<number>-<commit>.ipa`,
for example `Silver-1.0.0-build57-478c553.ipa`. The build number goes up with every CI run and is
also the app's own build number (Settings shows it as "1.0.0 (57)"), so a file always matches
what's installed. iOS will not run unsigned apps, so the IPA
is signed with your own Apple ID at install time. Sideloadly does this on a Mac or Windows PC.

## What you need

- An iPhone on iOS 17 or later and a USB cable.
- A Mac or Windows PC with Sideloadly installed (on Windows, also Apple's iTunes and iCloud from
  apple.com, not the Microsoft Store versions, as Sideloadly's own instructions state).
- An Apple ID. A free one works, with the limits listed below.

## Steps

1. **Download the build.** On GitHub open the repository's *Actions* tab, choose the latest
   successful *Cature iOS* run, and download the artifact named like the IPA. Unzip it; you get
   `Silver-….ipa` and its `.sha256` file.
2. **Check the file.** The checksum must match the one in the `.sha256` file and in the run summary.
   - macOS: `shasum -a 256 Silver-1.0.0-build57-478c553.ipa`
   - Windows (PowerShell): `Get-FileHash Silver-1.0.0-build57-478c553.ipa -Algorithm SHA256`
3. **Connect the iPhone**, unlock it and tap *Trust* when asked.
4. **Open Sideloadly.** Drag the `.ipa` onto it, select your device, and enter your Apple ID.
5. Press **Start**. Enter your Apple ID password when prompted (and the two-factor code). The
   password is sent to Apple to create a signing certificate. If you prefer, use a separate Apple
   ID for sideloading.
6. **Trust the developer profile** on the phone: *Settings → General → VPN & Device Management →*
   your Apple ID *→ Trust*.
7. **Turn on Developer Mode** (iOS 16 and later): *Settings → Privacy & Security → Developer Mode*,
   switch it on, restart, and confirm. The switch appears only after an app has been sideloaded.
8. Open Cature and allow camera access.

## Limits of free Apple ID signing

- The app stops opening **7 days** after signing. Re-run Sideloadly with the same IPA and Apple ID
  to renew it; installing over the existing app with the same bundle identifier keeps its data.
  Sideloadly can also refresh automatically while its helper is running and the phone is reachable.
- At most **3** sideloaded apps per device, and a limited number of new app identifiers per week.
- Sideloadly changes the bundle identifier (it appends your team id) so that it is unique to your
  account. Keep the same Apple ID and settings between installs, or iOS treats it as a different
  app with an empty library.
- Capabilities that need a paid developer account are unavailable. For Cature that means
  **Sign in with Apple** (not offered; sign-in is by email code) and **push notifications** (not used).
- Links with the `cature://` scheme and `.caturerecipe` files are expected to work, since neither
  needs an entitlement. This has not yet been confirmed on a device.

A paid Apple Developer account extends the signing period to a year.

## Troubleshooting

| Problem | What to try |
|---|---|
| "Unable to verify app" / app won't open | Step 6 (trust the profile), with the phone online. |
| App closes immediately or "Developer Mode required" | Step 7. |
| "Maximum number of apps" | Remove another sideloaded app, or wait for an identifier slot to free up. |
| Sideloadly cannot see the phone | Unlock it, re-plug, tap *Trust*; on Windows check the Apple-site iTunes is installed. |
| Login fails | Check the two-factor code; if Apple asks for one, create an app-specific password at appleid.apple.com and use that. |
| Guru Meditation / install error mentioning an existing app | Delete the old copy if it was signed with a different Apple ID (this deletes its library), then install again. |
| The app stopped opening after a week | Re-sign (see limits above). The library is kept. |
| Checksum does not match | Download the artifact again; do not install a file that fails the check. |

Removing the app deletes its library. Export anything you want to keep first.
