# Reasoning Paths

*The shape of thinking.*

An interactive 3D visualization of deductive and inductive reasoning trajectories, packaged both as a standalone web page and as a native macOS app. The visualization renders reasoning as parametric walks through space using Three.js; the accompanying papers develop the mathematical and theoretical model behind it.

## Contents

| Path | Description |
|------|-------------|
| `RP_Walk_parametric_v9.html` | The full interactive visualization (self-contained Three.js scene, v9). Open directly in a browser. |
| `ReasoningPathsMac/` | Native macOS app that wraps the visualization in a WebKit window with a bundled local web server, so it runs fully offline. |
| `Philosophical_Mathematical_Representation.pdf` | Theoretical paper on the philosophical/mathematical representation. |
| `Quantum_Theoretic_Model.pdf` | Paper on the quantum-theoretic model. |
| `recurrence_Bn_paper.pdf` | Paper on the recurrence / Bₙ formulation. |

## Running the visualization

**In a browser (quickest):** open `RP_Walk_parametric_v9.html` directly. It loads Three.js from a CDN, so an internet connection is required this way.

**As a macOS app (works offline):** build the app bundle from the `ReasoningPathsMac/` sources.

```bash
cd ReasoningPathsMac
./build.sh
```

The build script:

- downloads and vendors Three.js r0.160.0 locally (so the app runs without a network connection),
- rewrites the HTML's import map to point at the bundled copy,
- compiles the Swift sources (`ReasoningPathsApp.swift`, `LocalWebServer.swift`) into `Reasoning Paths.app`,
- ad-hoc code-signs the bundle, and
- packages a distributable `ReasoningPaths.dmg`.

Outputs land in `ReasoningPathsMac/build/`. To install, open the DMG and drag **Reasoning Paths** into Applications.

## Requirements

- macOS 13.0 or later (see `Info.plist`).
- Xcode command line tools (`swiftc`) for building the app.
- Node.js / `npm` (the build script uses `npm pack` to fetch Three.js).

## How the macOS app works

`ReasoningPathsApp.swift` launches an AppKit window hosting a `WKWebView`. `LocalWebServer.swift` serves the visualization and its vendored assets over localhost, so the WebKit view loads everything locally with no external requests. This keeps the app fully self-contained and offline-capable.

## License

_No license specified yet. Add one here if you intend to share or distribute this project._
