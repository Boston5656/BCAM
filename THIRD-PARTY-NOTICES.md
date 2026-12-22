# Third-party parts

Everything else in this repository is covered by [LICENSE](LICENSE) (all rights reserved).
The parts below come from others and stay under their own licences.

| Part | Where | Licence |
|---|---|---|
| **Doto** font (dot-matrix Latin) | Downloaded by the build from Google Fonts into the iPhone app and Safelight; not stored in this repository | SIL Open Font License 1.1 (its OFL.txt is shipped next to it) |
| **GNU Unifont** Thai glyphs | Starting shapes for the Thai letters in `safelight-pc/OSMK-Dot.ttf` and the Thai dot data in `safelight-pc/ThaiDots.cs` | Unifont is dual-licensed: GPL-2.0-or-later with the GNU Font Embedding Exception, or SIL Open Font License 1.1. OSMK uses the **SIL OFL 1.1**; the OSMK Dot font and the Thai dot data are released under it — see `safelight-pc/OSMK-Dot-OFL.txt`. Copyright (c) 1998–2024 Roman Czyborra, Paul Hardy, Qianqian Fang, Andrew Miller, Johnnie Weaver, David Corbett, et al. |
| **Magick.NET** (with ImageMagick and its delegate libraries) | NuGet package used by Safelight for Windows to read HEIC / RAW / JPEG | Apache License 2.0 (Magick.NET); ImageMagick License (ImageMagick); each delegate library under its own licence, as listed in the Magick.NET package |
| **.NET runtime** | Bundled into Safelight for Windows by `dotnet publish --self-contained` | MIT License, Copyright (c) .NET Foundation and Contributors |
| Apple frameworks (SwiftUI, AVFoundation, Photos, VisionKit, Metal…) and Windows APIs | Used through the operating system, not shipped | Apple / Microsoft platform terms |

Nothing else was copied from another app or project: the code, the 5×7 Latin dots,
the dot icons, the LUT colour looks, the sounds and the skin textures were made for OSMK.

## Natural Earth (map data in HINATA)

The country and province shapes used by HINATA come from Natural Earth (naturalearthdata.com), 1:10m admin-1 states and provinces. Natural Earth is in the public domain; no permission is needed. The app ships only a coarse grid made from it at build time (about 6 km cells), never streets or addresses.
