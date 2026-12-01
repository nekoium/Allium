# Application icon

Selected direction: **Umbel** in **Allium Plum & Lilac**. Six lancet florets radiate around a central core with crisp negative-space channels (`≥ 14` units on a `256×256` canvas), so every petal stays distinct at `16 px` and in single-colour monochrome. No background tile, outlines, gradients, or shadows are used.

## Source and geometry

[tools/New-Icon.ps1](../tools/New-Icon.ps1) is the source of truth. It uses Windows `System.Drawing` with no external tools or font dependencies, renders a `1024×1024` supersampled master (`4×` of the `256`-unit canvas), and emits the matching vector master.

Each floret uses a symmetric two-cubic lancet path rotated in `60°` steps around `(128, 128)`, leaving a `13`-unit radial ring gap around the `r = 22` core:

```text
M 0,-35
C 37,-63 35,-96 0,-115
C -35,-96 -37,-63 0,-35
Z
```

## Colour palette

| Role | Name | HEX | RGB | CMYK (approx.) |
|---|---|---|---|---|
| Primary petals (`0°, 120°, 240°`) | Plum | `#543675` | `84, 54, 117` | `28, 54, 0, 54` |
| Alternating petals (`60°, 180°, 300°`) | Lilac | `#8D6AB3` | `141, 106, 179` | `21, 41, 0, 30` |
| Core (`r = 22`) | Aubergine | `#311B4A` | `49, 27, 74` | `34, 64, 0, 71` |

## Generated assets

- `assets/allium.svg` — standalone transparent vector master (`256×256`, transform-baked paths).
- `assets/allium.png` — `256×256` transparent PNG frame.
- `assets/allium.ico` — multi-resolution Windows icon containing transparent PNG frames at `16, 20, 24, 32, 40, 48, 64, 96, 128, 256` px.
- `assets/allium-lockup.svg` — horizontal symbol + custom outlined `Allium` wordmark (`754×256`).
- `assets/allium-black.svg` / `assets/allium-white.svg` — single-colour variants for dark/light/print uses.

Regenerate `allium.svg`, `allium.png`, and `allium.ico` on Windows with:

```powershell
powershell -ExecutionPolicy Bypass -File tools/New-Icon.ps1
```
