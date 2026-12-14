# Third-party notices

LabSimulator bundles the third-party materials listed below. Each remains under its own license. License texts are in [`App/Resources/Licenses/`](App/Resources/Licenses/).

| Material | Where used | Author / source | License | License file |
| --- | --- | --- | --- | --- |
| Source Serif 4 (Regular, Italic, SemiBold, SemiBoldItalic), v4.004 | `App/Resources/Fonts/SourceSerif4-Regular.ttf`, `SourceSerif4-Italic.ttf`, `SourceSerif4-SemiBold.ttf`, `SourceSerif4-SemiBoldItalic.ttf` | Adobe, https://github.com/adobe-fonts/source-serif | SIL OFL 1.1, Reserved Font Name "Source" | [`SourceSerif4-OFL.txt`](App/Resources/Licenses/SourceSerif4-OFL.txt) |
| Noto Serif KR (Regular, SemiBold), v2.003 | `App/Resources/Fonts/NotoSerifKR-Regular.ttf`, `NotoSerifKR-SemiBold.ttf` | Google, https://github.com/notofonts | SIL OFL 1.1 | [`NotoSerifKR-OFL.txt`](App/Resources/Licenses/NotoSerifKR-OFL.txt) |
| Lucide icons | `App/Resources/Assets.xcassets/Lucide/` | Lucide Icons and Contributors, https://lucide.dev | ISC; MIT for the icons derived from Feather (listed in the license file) | [`Lucide-LICENSE.txt`](App/Resources/Licenses/Lucide-LICENSE.txt) |
| SwiftDraw | Not linked into the app. Used as a conversion tool: the SVG files in `App/Resources/Assets.xcassets/Lucide/` carry SwiftDraw's attribution comment | Simon Whitty, https://github.com/swhitty/SwiftDraw | zlib | [`SwiftDraw-LICENSE.txt`](App/Resources/Licenses/SwiftDraw-LICENSE.txt) |
| GHS hazard pictograms (GHS02, GHS03, GHS05, GHS06, GHS08, GHS09) | PNG textures inside `LabSpace/Resources/ReagentCabinet.usdz` | Wikimedia Commons (public domain) | Public domain | None required |

## Notes

- **Noto Serif KR** is bundled as a subset (KS X 1001 range, 3,492 glyphs). A subset is a modified version, which the OFL permits. Noto Serif KR declares no Reserved Font Name.
- **Source Serif 4** is bundled unmodified.
- **GHS pictograms** are 1280×1280 PNGs rendered from these Wikimedia Commons files: `GHS-pictogram-flamme.svg` (GHS02), `GHS-pictogram-rondflam.svg` (GHS03), `GHS-pictogram-acid.svg` (GHS05), `GHS-pictogram-skull.svg` (GHS06), `GHS-pictogram-silhouette.svg` (GHS08), `GHS-pictogram-pollu.svg` (GHS09). The embedded files are:

| File inside `ReagentCabinet.usdz` | SHA-256 |
| --- | --- |
| `textures/GHS02.png` | `91b85627a7c70ccb6a227a3d5352d2cc589a9f36a4ba19109facdc15b1b15b26` |
| `textures/GHS03.png` | `b4028a6ef3532bbcda0fda029fbccae69bbbd0c89771ff28a0aef378e95ce819` |
| `textures/GHS05.png` | `aff8acdcc1c700ae65336497cd7b5bdd6822de68607c68ef8e2da3a3239f5b00` |
| `textures/GHS06.png` | `f9c77c3bfa9b0a188235bcb46c4bd6cd457d9ef7df9a461d0ed9cbe62102dcde` |
| `textures/GHS08.png` | `6101db83ff615753c2ecc52384236c6f1cfe83cc4313b256a07b9c753bde0ae0` |
| `textures/GHS09.png` | `afbaba8a972d7669abaafa8053cefefa1d6a4523cbcc8b8c891a0e0418789ddc` |

## Project-made assets

These project-made assets are subject to the project rights notice. All rights are reserved; redistribution and commercial use require separate permission. Viewing and forking assets included in a public GitHub repository are governed by GitHub’s terms; see the [README](README.md#license):

- 3D models: `App/Resources/Models/*.usdz`, `LabSpace/Resources/*.usdz`, and the test fixture `LabSimulatorTests/FlaskReleaseFixture.usdz`.
- Solid-color EXR textures (`color_595959.exr`, `color_262626.exr`) and `FabricWeave.png` embedded in those models.
- Reagent bottle SVGs: `App/Resources/Assets.xcassets/CabinetBottle*.imageset/bottle.svg`.
- Image assets in `App/Resources/Assets.xcassets/`, including equipment thumbnails.
- App icon: `App/Resources/AppIcon.icon` and `App/Resources/Assets.xcassets/AppIcon.appiconset`.
- Catalog JSON text: `App/Resources/experiments.json`, `reagents.json`, `templates.json`.

The GHS pictogram textures embedded in `ReagentCabinet.usdz` are third-party and excluded from the project-made assets, as are the fonts and icons above.
