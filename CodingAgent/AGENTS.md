# Agent instructions

## GitHub

- Use the GitHub CLI (`gh`) by default for GitHub operations. If `gh` is not authenticated, prompt the user to sign in with `gh auth login`.

## Coding rules

### C++

- Use C++17.
- Follow the Google C++ Style Guide.
- When appropriate, follow the project structure defined by [cppprojbuilder](https://github.com/kenji0923/cppprojbuilder). Look for a local checkout or installation, starting with `~/.local/` and `~/opt/`. If it cannot be found, ask the user how to proceed.

#### CERN ROOT (with roothelper)

- For projects that use CERN ROOT, use [roothelper](https://github.com/kenji0923/roothelper) for data management and plot formatting. Look for a local checkout or installation. If it cannot be found, ask the user how to proceed.
- Use sentence case for axis titles, for example: `Frequency #minus 1,234,567 (GHz)`.
- Use a default line width of 1.
- Write the micro sign, the degree sign and the plus-minus sign in axis titles, legends and other figure text with roothelper's constants `roothelper::kMicro`, `roothelper::kDegree` and `roothelper::kPlusMinus` (or the macro `RH_MICRO` when joining string literals, for example `"Time (" RH_MICRO "s)"`). Do not use the TLatex codes `#mu`, `#circ` or `#pm` for them: those come from the slanted serif Symbol font, whereas the constants are drawn upright in the current sans-serif font. See the section "Sans-serif text symbols" in roothelper `graphics.h`.
- Preserve the aspect ratio of roothelper figures. Choose the placement width according to the intended use.
  - For documents that may be printed and where physical size matters, set the width explicitly to **86 mm (8.6 cm)** for a standard single-column 700×500 canvas or **172 mm (17.2 cm)** for a two-column 1400×500 canvas created with `CreateTwoColumnCanvas`. This pairing keeps printed text sizes consistent. Do not enlarge a standard canvas to two-column width. In LaTeX, use `\includegraphics[width=86mm]{...}` or `\includegraphics[width=172mm]{...}` and ensure the text area accommodates the chosen width. See roothelper `src/document/API_REFERENCE.md` (two-column canvas) and `src/exec/test_graphics.cpp` (8 pt at 86 mm).
  - For slides and other materials intended exclusively for on-screen display, the physical widths above are optional. Scale figures to fit the layout and keep labels legible.
- Prefer roothelper's automatic formatting over manual adjustments to text sizes, margins, line widths, and marker sizes. Inspect the roothelper codebase and call the appropriate formatting functions.
- For series distinguished by line style, color, or marker, create the legend in the ROOT plotting code with roothelper. Use the plotted objects as entries so the legend samples match the curves in the exported figure. Use `roothelper::PutLegend()` for object titles or `roothelper::PlaceLegend()` for a populated `TLegend`.
- When a vector format other than PDF is required, use roothelper's conversion script to generate SVG.
- Before embedding a PDF in software that does not handle PDF page rotation correctly, use the same script to normalize the rotation while preserving the intended appearance.

## Document rules

- Use HTML for general-purpose documents so they are easy to read.
