# Third-party notices

## FFmpeg 9.1 (Windows x64 essentials static build)

FFmpeg is a managed plugin for video metadata, video/audio decoding, frame
previews, and H.264 scrub proxies. Bundled includes the complete upstream runtime
as an offline plugin seed; Clean and Portable download it on demand. After seed
activation or installation, Rust and Qt invoke the plugin's separate `ffmpeg.exe` and
`ffprobe.exe`; the Windows audio sink uses WinMM. This pinned upstream build
statically links its codec libraries and does not require system PATH changes.

- Binary provider: https://www.gyan.dev/ffmpeg/builds/
- Pinned release: https://github.com/GyanD/codexffmpeg/releases/tag/9.1
- FFmpeg source revision: https://github.com/FFmpeg/FFmpeg/tree/74e4393595
- License: GNU General Public License version 3 or later
- Copyright: FFmpeg developers and the authors of its included libraries

The bundled seed and downloaded upstream archive retain the complete GPL `LICENSE` and build
`README.txt` (including configuration, component versions, and source information)
inside the managed plugin runtime. `resources/vendor/ffmpeg-runtime.json` records
the fixed archive URL, upstream SHA-256 and component hashes. The build includes libx264 and its GPL
dependencies. Distributors must preserve the notices and provide corresponding
source for this exact build and its included libraries under their licenses;
the MIT license for FastCmd does not replace those licenses.

## libvterm 0.3.3

泡泡工具箱 embeds libvterm as the terminal emulation state machine used by
the native Qt Quick developer console.

- Source: https://www.leonerd.org.uk/code/libvterm/
- Vendored revision: 0.3.3
- License: MIT License
- Copyright: Paul Evans and libvterm contributors

The complete license is distributed in `native/third_party/libvterm/LICENSE`.

## Requests

泡泡工具箱 uses the Requests HTTP library for the Jira and Feishu preset,
together with its runtime dependencies urllib3, certifi, charset-normalizer,
and idna.

- Source: https://github.com/psf/requests
- License: Apache License 2.0
- Copyright: Kenneth Reitz and Requests contributors

These packages are installed as Python dependencies and retain their upstream
license metadata.

## Material Symbols Rounded

泡泡工具箱 includes the Material Symbols Rounded variable font from Google's
`material-design-icons` project.

- Source: https://github.com/google/material-design-icons
- License: Apache License 2.0
- Copyright: Google LLC

The font is used only as the application's icon library.

## scrcpy 4.0

泡泡工具箱 packages the official scrcpy 4.0 distribution for Windows x64. The package
includes the matching Android Debug Bridge executable and runtime files.

- Source: https://github.com/Genymobile/scrcpy
- Release: https://github.com/Genymobile/scrcpy/releases/tag/v4.0
- License: Apache License 2.0
- Copyright: Genymobile and scrcpy contributors

The full scrcpy license is distributed beside the selected official archive
and copied into the runtime directory on first launch. FFmpeg, SDL, libusb,
and Android platform-tools components retain their respective upstream
licenses and notices. Package names and SHA-256 values are recorded in the
platform-specific `scrcpy-manifest*.json` files.

## CPython 3.13.14

泡泡工具箱 provisions a private CPython 3.13.14 runtime for user-authored
Python scripts using the official Windows x64 NuGet runtime.

- Source: https://www.python.org/
- Release: https://www.python.org/downloads/release/python-31314/
- License: Python Software Foundation License Version 2
- Copyright: Python Software Foundation

The complete CPython license is distributed as `PYTHON-LICENSE.txt` beside the
runtime package. Package sources and SHA-256 values are recorded in
`python-runtime*.json`.

## PowerShell 7.6.6

The Windows full edition includes the official PowerShell 7.6.6 x64 ZIP
runtime. The clean edition can download it on demand. Bundled packages are
verified against the SHA-256 value in `powershell-plugin.json`; application-managed
updates use official release checksums. The runtime retains its upstream
LICENSE.txt and ThirdPartyNotices.txt files.

- Source: https://github.com/PowerShell/PowerShell
- Release: https://github.com/PowerShell/PowerShell/releases/tag/v7.6.6
- License: MIT License
- Copyright: Microsoft Corporation and PowerShell contributors

## liquidglass — Qt Quick port

Source: https://github.com/shayann07/liquidglass/tree/main/ports/qt
Revision: 2e4849fb75ab3299978825985193cf41dba4a061
Copyright 2026 Shayan. Apache License 2.0.
Vendored source, full LICENSE and NOTICE: src/poptools/ui/qml/components/glass/LiquidGlass/.
The QML material, JavaScript material parameters, vertex and fragment shaders are included.
Local QML modifications add pointer illumination controls, theme lift, synchronous lens-size updates
and an optional Qt MultiEffect Gaussian pre-blur for in-app popup backdrops.
The optical material is available for explicit in-app textures. External desktop blur is owned by
Windows DWM Desktop Acrylic. PopToolProject's sampler-free nativeglass overlay draws only control
tints, contours and pointer highlights; it does not capture or refract desktop pixels.
Qt QSB shader packs are compiled from these sources for GLSL, HLSL and Metal.
