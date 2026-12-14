# Silver for Mac

Silver for Mac does one job: it keeps a folder of your photographs on your Mac so you can take
them off your iPhone without losing anything.

## What arrives

For every photograph, in `~/Pictures/Silver/<year>/<date>/` (you can choose another folder):

- **Every original, byte for byte.** The DNG, HEIC or JPEG exactly as Silver stored it. Nothing
  is re-encoded, resized or stripped. Each file is checked with SHA-256 on the Mac before it is
  accepted.
- **A developed TIFF** (`…_developed.tif`): the photograph with its look, at full resolution,
  16-bit, Display P3, with no compression. Turn this off in Settings → Mac folder if you only want
  the originals. If you change the look later, the TIFF is replaced on the next send.

File names follow the capture time: `SILVER_20261214_093012_1a2b3c4d.dng`.

## How it travels

Directly from the iPhone to the Mac over your own Wi-Fi, encrypted with TLS using a key that
only the two devices hold (the pairing QR code). It never goes through a server or the cloud,
and it costs nothing. Both devices need to be on the same network; the Mac needs to be awake with
Silver running in the menu bar.

The iPhone sends a few seconds after each photograph, when Silver opens, and for a short while
after you leave the app. Settings → Mac folder → **Send now** sends straight away.

## Free up space on the iPhone

Settings → Mac folder shows how many photographs are safely on the Mac and how much room they
take on the iPhone. **Free up** removes them from the iPhone, after asking you. Before removing
anything it connects to the Mac again and removes only photographs whose every file the Mac
confirms it still has, with the right size and checksum. If the Mac can't be reached, nothing is
removed.

Removing from the iPhone never touches the Mac folder. Deleting files on the Mac does not delete
anything on the iPhone; a missing file is simply sent again if the photograph is still on the
iPhone.

## Install

1. Download `Silver-Mac-<version>-build<n>-<commit>.zip` from the CI run (it sits next to the
   IPA) and double-click it to unzip `Silver.app`.
2. Move `Silver.app` to Applications.
3. The app is not notarised by Apple, so the first time **right-click (or Control-click) it →
   Open → Open**. If macOS still refuses: System Settings → Privacy & Security → **Open Anyway**.
4. A small Silver icon appears in the menu bar. It does not appear in the Dock.
5. Choose **Pair iPhone…**, then point the iPhone's Camera app at the QR code and tap the
   Silver link. (Or Settings → Mac folder on the iPhone explains the same steps.)
6. Allow **Local Network** when either device asks; without it the two can't find each other.

To start Silver for Mac at login: System Settings → General → Login Items → add Silver.

**Make a New Code…** in the pairing window forgets every paired iPhone; pair again afterwards.

## Requirements

macOS 14 Sonoma or later, Apple silicon or Intel. iPhone with Silver build 137 or later.
