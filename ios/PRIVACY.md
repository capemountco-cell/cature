# Privacy

This describes how the Cature iOS app is designed to handle data. It reflects the source code;
it is not a legal document.

## Summary

- Cature works without an account and without a network connection.
- Photographs, edits, recipes and film rolls are stored on the device.
- There are no analytics, advertising, tracking or crash-reporting SDKs. The only third-party
  library is the Supabase client, used for the optional account features.
- No generative AI is applied to photographs, and no photograph is sent to any service for analysis.

## What stays on the device

- **Originals** (RAW, HEIC, imports), rendered previews and thumbnails, in the app's private
  storage. Originals are included in the device's normal backup (iCloud or computer) if you have
  backups on; previews and thumbnails are excluded because they can be rebuilt.
- **Edits, recipes, film rolls and settings.**
- **Scene analysis.** Scene and face detection for look suggestions run on the device with
  Apple's Vision framework. Only a scene category and a face count are derived; faces are not
  identified, and nothing is uploaded.
- **Poses.** While a pose guide is on, Apple Vision reads body joints from the live picture on the
  device, a few times a second; nothing is stored or uploaded. "From a photo" reads a photograph
  you pick, keeps only the joint positions as your pose, and never changes or sends the picture.
  The spoken guide plays recordings bundled with the app; it makes no network request.
- **Location.** Off by default. It is requested only if you turn on geotagging or use "share until
  sunrise" (which needs your position once to compute sunrise locally). Coordinates are stored
  with the photograph on the device.

## What leaves the device, and when

Nothing, unless you sign in. With an account:

| Data | When | Where |
|---|---|---|
| Email address | When you sign in (a one-time code is emailed to you) | Supabase Auth |
| Display name, optional avatar | When you set them | Visible to people who share an album with you |
| A rendered JPEG/HEIC of a photograph, a thumbnail, its size, capture time, look name and format; optionally exposure metadata | Only for photographs taken **while a sharing session you started is active**, or ones you explicitly add to an album | A private storage bucket, readable by that album's members |
| Recipes you choose to share by code | When you share them | Readable by anyone signed in who has the code |
| Album titles, membership, session times | When you create or join albums | Visible to members |

Rules the design follows:

- **Photographs are never uploaded automatically outside a sharing session you have switched on.**
  The server also rejects uploads tied to a session that has ended.
- **RAW originals are never uploaded to shared albums.** The shared bucket accepts only JPEG and HEIC.
- **Location is not included in shared photographs**, and exports omit it unless you turn it on
  for that export.
- All buckets are private. Access is controlled by row-level security: only members of an album
  can read its photographs, and in a delayed-reveal album other members' photographs stay hidden
  until the reveal time.
- Invitation links contain a random token. The server stores only its hash.
- The app contains the project's public URL and publishable key and no secret keys.

The current backend is a Supabase project that also hosts other applications by the same owner;
Cature's tables, storage and functions are separate from theirs, but the sign-in identity is shared.

## Your Mac (optional)

If you pair Silver for Mac, photographs go **directly from your iPhone to your own Mac** over
your local network, encrypted with a key only the two devices share (it is in the pairing QR
code and stored in the iPhone's Keychain). They do not pass through any server, and nothing is
sent to a Mac you have not paired. "Free up space" deletes photographs from the iPhone only
after you confirm and only once the Mac has confirmed, by checksum, that it holds every file.

## Permissions

| Permission | Why | If refused |
|---|---|---|
| Camera | Taking photographs | You can still import and develop photographs |
| Photos (add) | Saving exports to your library | Use the share sheet or Files instead |
| Photos (read) | Importing photographs you pick | Importing from Photos is unavailable |
| Local network | Finding and sending to the Mac you paired | Silver for Mac can't receive photographs |
| Location (while using) | Optional geotagging; sunrise time | Photographs are not geotagged; choose another session length |

## Deleting your data

- **On the device:** delete individual photographs, clear caches, or delete everything from
  Settings. Removing the app removes its library.
- **Shared photographs:** you can delete any photograph you uploaded; an album's owner can delete
  the album and everything in it.
- **Account:** "Delete account" in the app removes your Cature profile, albums you own, your
  uploads, recipes and preferences from the server, and signs you out everywhere. On the current
  shared project the underlying sign-in identity is kept by default, because other apps may use
  it; the operator can remove it on request or enable full removal
  (see [Documentation/Backend.md](Documentation/Backend.md)).

## Children, sale of data

Cature has no advertising and does not sell or share data with third parties. It is not directed
at children.
