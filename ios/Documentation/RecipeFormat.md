# Recipe format

A recipe is a shareable look: a film profile reference (or an embedded custom profile) plus edit
parameters. It never contains pixels, and never a photograph's crop. The model is `Recipe` and
the codec is `RecipeCodec` in `Packages/CatureCore/Sources/CatureCore/Recipe/`.

## Fields

| Field | Type | Notes |
|---|---|---|
| `schemaVersion` | integer | Currently `1`. |
| `engineVersion` | integer | Rendering-maths version the recipe was made with. Currently `1`. |
| `id` | UUID | Replaced with a new one when a recipe is imported from a link. |
| `name` | string | Trimmed, at most 60 characters; empty becomes "Untitled Recipe". |
| `notes` | string | At most 500 characters. |
| `baseProfileID` | string | A bundled profile id, e.g. `neg.portrait400`. |
| `profileVersion` | integer | Version of the base profile when the recipe was saved. |
| `embeddedProfile` | `FilmProfile`, optional | Present when the look uses a profile that is not bundled. |
| `edits` | `EditParameters` | Every adjustment; see below. |
| `createdAt`, `updatedAt` | ISO 8601 | |

JSON is written with sorted keys.

### `edits`

Most sliders are stored in editor units of −1…1 (or 0…1 for amounts) and mapped to engine
quantities in `ResolvedLook`. Exceptions: `exposure` is in stops (−4…4), `temperature` and
`tint` are −100…100, `hue` is degrees (−180…180). `hsl` is eight band adjustments in the order
red, orange, yellow, green, aqua, blue, purple, magenta. Curves are up to 16 control points in
0…1. Effect fields that may be absent (`grainAmount`, `grainSize`, `grainRoughness`,
`grainColor`, `halationIntensity`, `halationRadius`, `halationThreshold`, `bloom`,
`diffusion`, `sharpness`, `vignette`) inherit the profile's value when missing and override it
when present. `grainStyle` is one of `profile`, `fine`, `medium`, `coarse`, `color`, `mono`,
`highISO`; `undertone` is `neutral`, `warm`, `cool`, `golden` or `rose`; `dateStamp` is
`off`, `classic` or `minimal`. `crop` is always reset to the identity in a recipe.

## Validation on import

Recipe data is treated as untrusted.

- More than 64 KiB is rejected.
- `schemaVersion` below 1 or above the current version is rejected, as is an `engineVersion`
  newer than the app supports. Both give a message saying a newer version of Cature is needed.
- Every number is clamped into its legal range; non-finite numbers become defaults. An embedded
  profile is clamped the same way.
- If there is no embedded profile and `baseProfileID` is not installed, the import fails with
  the missing id.

## Forward and backward compatibility

- `edits` decodes tolerantly: unknown keys are ignored and missing keys take their defaults, so
  adding a parameter does not require a schema bump.
- A change that would make an old app misrender a recipe must raise `schemaVersion` (structure)
  or `engineVersion` (maths); older apps then refuse it instead of rendering it wrongly.

## Files

Extension `.caturerecipe`, type identifier `com.cature.recipe` (conforms to `public.json`),
declared in `project.yml`. The file content is exactly the JSON below.

## Links and QR codes

`cature://recipe?v=1&d=<base64url of the JSON, no padding>`

The link carries the whole recipe, so sharing needs no server and no account. A QR code is this
link. The example below encodes to 1,775 bytes of JSON and a 2,389-character link, which is a
dense QR code; recipes with an embedded profile are larger and are better shared as a file.
(The backend also offers code-based recipe sharing; see [BackendContract.md](BackendContract.md).)

## Example

Produced by encoding the bundled recipe "House Portrait" with `RecipeCodec.encode` and
pretty-printing the result:

```json
{
  "baseProfileID" : "neg.portrait400",
  "createdAt" : "2026-05-28T20:26:40Z",
  "edits" : {
    "blackPoint" : 0,
    "blacks" : 0,
    "brightness" : 0,
    "chromaticAberration" : 0,
    "clarity" : 0,
    "colorDensity" : 0,
    "contrast" : 0,
    "crop" : {
      "flipHorizontal" : false,
      "flipVertical" : false,
      "height" : 1,
      "perspectiveH" : 0,
      "perspectiveV" : 0,
      "quarterTurns" : 0,
      "straighten" : 0,
      "width" : 1,
      "x" : 0,
      "y" : 0
    },
    "curveBlue" : {
      "points" : [
        {
          "x" : 0,
          "y" : 0
        },
        {
          "x" : 1,
          "y" : 1
        }
      ]
    },
    "curveGreen" : {
      "points" : [
        {
          "x" : 0,
          "y" : 0
        },
        {
          "x" : 1,
          "y" : 1
        }
      ]
    },
    "curveLuma" : {
      "points" : [
        {
          "x" : 0,
          "y" : 0
        },
        {
          "x" : 1,
          "y" : 1
        }
      ]
    },
    "curveRed" : {
      "points" : [
        {
          "x" : 0,
          "y" : 0
        },
        {
          "x" : 1,
          "y" : 1
        }
      ]
    },
    "dateStamp" : "off",
    "dust" : 0,
    "dynamicRange" : 0,
    "exposure" : 0.3,
    "fade" : 0,
    "gradeBalance" : 0,
    "gradeHighlights" : {
      "amount" : 0,
      "hue" : 0,
      "luminance" : 0
    },
    "gradeMidtones" : {
      "amount" : 0,
      "hue" : 0,
      "luminance" : 0
    },
    "gradeShadows" : {
      "amount" : 0,
      "hue" : 0,
      "luminance" : 0
    },
    "grainAmount" : 0.8,
    "grainStyle" : "profile",
    "highlightRollOff" : 0.3,
    "highlights" : 0,
    "hsl" : [
      {
        "hue" : 0,
        "luminance" : 0,
        "saturation" : 0
      },
      {
        "hue" : 0,
        "luminance" : 0,
        "saturation" : 0
      },
      {
        "hue" : 0,
        "luminance" : 0,
        "saturation" : 0
      },
      {
        "hue" : 0,
        "luminance" : 0,
        "saturation" : 0
      },
      {
        "hue" : 0,
        "luminance" : 0,
        "saturation" : 0
      },
      {
        "hue" : 0,
        "luminance" : 0,
        "saturation" : 0
      },
      {
        "hue" : 0,
        "luminance" : 0,
        "saturation" : 0
      },
      {
        "hue" : 0,
        "luminance" : 0,
        "saturation" : 0
      }
    ],
    "hue" : 0,
    "intensity" : 1,
    "lensSoftness" : 0,
    "lightLeak" : 0,
    "midtoneContrast" : 0,
    "noiseReduction" : 0.35,
    "padX" : 0,
    "padY" : 0,
    "saturation" : 0,
    "scratches" : 0,
    "shadowDensity" : 0,
    "shadows" : 0,
    "skinHue" : 0,
    "skinLuminance" : 0,
    "skinProtection" : 0.6,
    "skinSaturation" : 0,
    "softFocus" : 0,
    "temperature" : 0,
    "texture" : 0,
    "tint" : 0,
    "undertone" : "neutral",
    "undertoneAmount" : 0.5,
    "vibrance" : 0,
    "whites" : 0
  },
  "engineVersion" : 1,
  "id" : "0C0A7E01-0000-4000-8000-000000000001",
  "name" : "House Portrait",
  "notes" : "Portrait 400 exposed a touch bright with protected skin.",
  "profileVersion" : 1,
  "schemaVersion" : 1,
  "updatedAt" : "2026-05-28T20:26:40Z"
}
```
