# Third-party licences and trademarks

## Libraries linked into the app

Cature has one direct dependency, pinned in `project.yml`.

| Component | Version | Licence |
|---|---|---|
| supabase-swift (Supabase) | 2.55.8 | MIT |

Swift Package Manager also resolves supabase-swift's own dependencies. According to its
`Package.swift` at that version, the libraries its shipping products depend on are:

| Component | Publisher | Licence |
|---|---|---|
| swift-crypto | Apple | Apache-2.0 |
| swift-http-types | Apple | Apache-2.0 |
| swift-clocks | Point-Free | MIT |
| swift-concurrency-extras | Point-Free | MIT |
| xctest-dynamic-overlay (IssueReporting) | Point-Free | MIT |

The same manifest lists further packages that are used only by supabase-swift's own tests
(swift-custom-dump, swift-snapshot-testing, Mocker, swift-secp256k1, CryptoSwift) or behind an
optional trait that Cature does not enable (opentelemetry-swift-core). They may be downloaded
during package resolution but are not expected to be linked into the app. Packages may bring
transitive dependencies of their own (for example swift-crypto's); the authoritative list for a
given build is the `Package.resolved` that Xcode writes, and the licence texts are in each
package's repository. The licence names above are those published by the respective projects;
confirm them against the resolved versions before distributing the app.

## Build tools (not shipped)

| Tool | Use | Licence |
|---|---|---|
| XcodeGen | Generates the Xcode project from `project.yml` | MIT |
| Xcode, Swift toolchain, iOS SDK | Compiling | Apple's licence terms |
| GitHub Actions `actions/checkout`, `actions/upload-artifact` | CI | MIT |

## Apple frameworks

The app uses system frameworks (AVFoundation, Core Image, Metal, Vision, SwiftUI, SwiftData,
PhotoKit, Core Location) under the iOS SDK's terms. RAW decoding is performed by the system's
`CIRAWFilter`.

## Algorithms

The implementations in `Packages/CatureCore` are original code written from published
descriptions: OKLab (Björn Ottosson, published by its author for free use), the Bradford
chromatic adaptation transform, Krystek's Planckian-locus approximation, the Naka–Rushton
function, Fritsch–Carlson monotone interpolation, the NOAA sunrise equations and the FNV-1a hash.
No third-party source code or lookup tables were copied.

## Film profiles and trademarks

Cature's film profiles are original, hand-authored parameter sets with their own names. Some
carry an "inspiration" note that names a film stock or process. Those names are trademarks of
their respective owners (such as Eastman Kodak, Fujifilm, Ilford and CineStill)
and are used only descriptively, to say which family of look a profile was written
to suggest. The profiles are not measured emulations, contain no proprietary data, and Cature is
not affiliated with, sponsored by or endorsed by any of these companies.

"iPhone", "ProRAW", "HEIF/HEIC" as used by Apple, and "Sideloadly" are names of their respective
owners. Supabase is a trademark of Supabase Inc.
