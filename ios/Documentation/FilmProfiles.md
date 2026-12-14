# Film profiles

A film profile is data, not code. `FilmProfile` (in `Packages/CatureCore/Sources/CatureCore/Film/`)
is a versioned, `Codable` description of one look; the engine interprets it. Profiles are clamped
into their legal ranges (`sanitized`) whenever they are loaded, imported or embedded in a recipe.

**The bundled looks are original interpretations.** They were written by hand to suggest families
of photographic rendering. They are not measured emulations of any film stock, and Cature is not
affiliated with or endorsed by any film manufacturer. Where a profile has an "inspiration" note it
is a descriptive reference only.

## The profile model

| Field | Range | Meaning |
|---|---|---|
| `id`, `name`, `family`, `summary`, `inspiration`, `version` | — | Identity and description. |
| `tone.contrast` | 0.5–3 | Log-log slope at mid-grey. |
| `tone.shoulder` | 0.4–4 | Shoulder exponent; lower is a longer, softer highlight roll-off. |
| `tone.toe` | 0–2 | Extra slope gained towards black. |
| `tone.midGrey` | 0.05–0.5 | Display-linear value that scene 18% grey maps to. |
| `tone.blackLift` | 0–0.2 | Black level (base density, fade). |
| `tone.whiteLevel` | 0.6–1 | Ceiling that highlights approach. |
| `channelContrast` | 0.7–1.4 each | Per-channel contrast multipliers; mismatches give colour crossover. |
| `printBalance` | 0.5–2 each | Scene-linear channel gains, normalised to keep luminance. |
| `perChannelMix` | 0–1 | 0 = hue-preserving tone mapping, 1 = fully per-channel. |
| `exposureBias` | −2…2 stops | Built-in exposure offset. |
| `crosstalk` | six values, −0.4…0.4 | Neutral-preserving inter-layer mixing (rg, rb, gr, gb, br, bg). |
| `saturation` | 0–2 | Chroma scale in OKLab. |
| `density` | −0.5…1 | Subtractive saturation: saturated colours get denser. |
| `highlightDesaturation` | 0–1 | Chroma roll-off as tones approach white. |
| `bands` | 8 × (hue ±60°, saturation ±1, luminance ±1) | Response of the red, orange, yellow, green, aqua, blue, purple and magenta bands. |
| `shadowTint`, `highlightTint` | OKLab a/b, ±0.1 | Split toning. |
| `warmth`, `tintBias` | ±120 mired, ±60 | White-balance bias relative to neutral. |
| `monochrome` | optional | Channel weights and an optional print tone (OKLab a/b, ±0.08). |
| `grain` | amplitude 0–0.25, size 0.5–8 px, roughness, chroma, shadowBias 0–1 | See the grain model in [PhotographicPipeline.md](PhotographicPipeline.md). Size is in pixels of a 4032 px frame. |
| `halation` | intensity 0–2, radius 0.001–0.08 of long edge, threshold 0.1–8 scene-linear, falloff 0.1–6 stops, red/orange 0–2 | Light scattered back into the red-sensitive layer. |
| `bloom`, `diffusion` | 0–1 | Neutral highlight glow; veil of scattered light. |
| `vignette` | −1…1 | Darkening (positive) or lightening of the corners. |
| `sharpness` | 0–1 | Output sharpening. |

A profile is blended against `FilmProfile.neutral` by the edit parameter `intensity`, so 50%
intensity is a true half-strength look rather than an opacity blend of two pictures.

## Families

`ProfileFamily` has five cases: Colour Negative, Cinema, Black & White, Cature, and Custom (used
for profiles that arrive embedded in a recipe; none are bundled). The default profile is
`cature.original`.

## Bundled profiles

Generated from `ProfileLibrary.swift` by running the package.

### Colour Negative (9)

| ID | Name | Summary | Inspiration |
|---|---|---|---|
| `neg.portrait160` | Portrait 160 | Very fine grain, low contrast and delicate, accurate skin. | Kodak Portra 160 |
| `neg.portrait400` | Portrait 400 | Warm, forgiving skin tones, pastel greens and a long, soft shoulder. | Kodak Portra 400 |
| `neg.portrait800` | Portrait 800 | Low-light portrait stock: richer contrast, warmer shadows, visible grain. | Kodak Portra 800 |
| `neg.amber200` | Amber 200 | Consumer warmth: golden highlights, saturated reds and yellows. | Kodak Gold 200 |
| `neg.max400` | Max 400 | Everyday punch with bold primaries and slightly cool shadows. | Kodak Ultramax 400 |
| `neg.vivid100` | Vivid 100 | Ultra-fine grain with the most saturated, contrasty colour of the negatives. | Kodak Ektar 100 |
| `neg.emerald400` | Emerald 400 | Cool, green-leaning negative with magenta-tinged skin and crisp contrast. | Fujifilm Superia 400 |
| `neg.everyday200` | Everyday 200 | Old-fashioned budget colour: warm, a little soft, gently faded. | Kodak ColorPlus 200 |
| `neg.pastel400` | Pastel 400 | Airy pastels with mint greens, cyan skies and bright, open shadows. | Fujifilm Pro 400H |

### Cinema (10)

| ID | Name | Summary | Inspiration |
|---|---|---|---|
| `cine.50d` | Cine 50D | Daylight motion-picture negative: extremely clean, natural and wide in latitude. | Kodak Vision3 50D |
| `cine.250d` | Cine 250D | The all-round daylight cinema look: balanced colour and gentle grain. | Kodak Vision3 250D |
| `cine.200t` | Cine 200T | Tungsten-balanced negative: clean interiors, cool blue daylight. | Kodak Vision3 200T |
| `cine.500t` | Cine 500T | The night-exterior classic: cool shadows, glowing practicals, organic grain. | Kodak Vision3 500T |
| `cine.street400d` | Street 400D | Daylight cinema stock without its anti-halation layer: warm, with red halos. | CineStill 400D |
| `cine.night800t` | Night 800T | Tungsten night stock with unmistakable red halation around every light. | CineStill 800T |
| `cine.hollywood35` | Hollywood 35 | Blockbuster print look: orange skin against teal shadows, dense blacks. | — |
| `cine.classic` | Classic Cinema | A projected print from the 70s: muted palette, deep shadows, warm whites. | — |
| `cine.tungsten` | Tungsten Cinema | Warm practical-lit interiors with cyan-green fill in the shadows. | — |
| `cine.threestrip` | Three-Strip | Dye-transfer spectacle: saturated primaries, dense colour, velvet blacks. | Three-strip dye-transfer printing |

### Black & White (7)

| ID | Name | Summary | Inspiration |
|---|---|---|---|
| `bw.press400` | Press 400 | The photojournalist's film: strong mid-tone contrast and gritty, honest grain. | Kodak Tri-X 400 |
| `bw.reportage400` | Reportage 400 | Softer, more open greys with generous shadow detail. | Ilford HP5 Plus 400 |
| `bw.fine100` | Fine 100 | Near-grainless, razor-clean tonality with deep, smooth blacks. | Fujifilm Neopan Acros 100 |
| `bw.surveillance3200` | Surveillance 3200 | Pushed, available-darkness film with enormous grain and smoky blacks. | Ilford Delta 3200 |
| `bw.highcontrast` | High Contrast Mono | Red-filter drama: black skies, bright skin, hard edges. | — |
| `bw.softsilver` | Soft Silver | Low-contrast, warm-toned silver print with luminous highlights. | — |
| `bw.documentary` | Classic Documentary | Yellow-filter neutrality with a full, classic tonal scale. | — |

### Cature (26)

| ID | Name | Summary | Inspiration |
|---|---|---|---|
| `cature.original` | Cature Original | The house look: gentle contrast, dense colour, long highlight roll-off. | — |
| `cature.natural` | Natural | Faithful colour and tone with none of the phone-camera sharpening or HDR. | — |
| `cature.summerglow` | Summer Glow | Sun-warmed skin, glowing highlights and soft golden greens. | — |
| `cature.goldenhour` | Golden Hour | Deep amber light with rich shadows for the last hour of sun. | — |
| `cature.midnight` | Midnight | Cool, inky night rendering that keeps neon and street light clean. | — |
| `cature.editorial` | Editorial | Crisp, slightly desaturated magazine colour with clean neutral whites. | — |
| `cature.nostalgia` | Nostalgia | Faded family-album colour: lifted blacks, warm paper whites. | — |
| `cature.softcream` | Soft Cream | Milky highlights and low contrast for soft, flattering portraits. | — |
| `cature.urbanchrome` | Urban Chrome | Slide-film punch for the city: hard contrast, steel blues, strong reds. | — |
| `cature.desert` | Desert | Sun-bleached earth tones with dusty skies and warm rock. | — |
| `cature.disposable` | Disposable Flash | Point-and-shoot plastic-lens energy: hot flash, crushed backgrounds. | — |
| `cature.y2k` | Early 2000s | First-generation digital compact: cool whites, clipped highlights, vivid primaries. | — |
| `cature.ccd` | Classic CCD | The dense, slightly magenta colour of early CCD sensors. | — |
| `cature.faded` | Faded Memories | A print left in the sun: washed blacks, drifting cyan shadows. | — |
| `cature.afterhours` | After Hours | Bars, taxis and neon: red halation, teal shadows, heavy grain. | — |
| `cature.sunday` | Sunday Morning | Airy window light, pale pastels and quiet contrast. | — |
| `cature.california` | California | Postcard sun: saturated skies, warm skin, palm-tree greens. | — |
| `cature.paris` | Paris | Overcast elegance: muted stone, soft blues, a trace of rose. | — |
| `cature.warmcinema` | Warm Cinema | Feature-film warmth with amber highlights and teal-leaning shadows. | — |
| `cature.coolcinema` | Cool Cinema | Steel-blue thriller grade: restrained skin, cold shadows. | — |
| `cature.softportrait` | Soft Portrait | Skin first: smooth tonal transitions, gentle saturation, open shadows. | — |
| `cature.vintageflash` | Vintage Flash | On-camera flash from a 90s compact: warm subject, black background. | — |
| `cature.moodystreet` | Moody Street | Brooding street tones with heavy shadows and muted colour. | — |
| `cature.bluehour` | Blue Hour | Twilight blues held deep while warm practical lights still glow. | — |
| `cature.dreamscape` | Dreamscape | Heavy diffusion, blooming light and pastel colour. | — |
| `cature.analognoir` | Analog Noir | Hard, grainy black and white with deep blacks and silver highlights. | — |

## Adding or changing a profile

Add an entry to `ProfileLibrary.swift`, give it a new `id`, and bump `version` when an existing
profile's rendering changes. The unit tests check that ids are unique, that every bundled profile produces finite, in-gamut
output that is monotonic in exposure, and that sanitising clamps hostile values.
