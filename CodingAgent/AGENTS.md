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

<!-- linux-setup:file-placement begin -->
## Where to put files

- Put the files you create where the user or the project tells you to.
- When no place is given, make a working directory for the task and keep
  everything you create there:
  `~/labbook/<category>/YYYY-MM-DD_<short-description>`. `~` is the home
  directory (`%USERPROFILE%` on Windows), the date is today's, and the
  description is a few lowercase words joined by hyphens, for example
  `~/labbook/analysis/2026-12-12_isomer-decay-fit`. `<category>` is one of:
  - `document`: write-ups, reports, slides and figures for them;
  - `calculation`: simulations and numerical models;
  - `analysis`: processing and fitting of measured data;
  - `measurement`: data taking, including scripts and the data they record.
  When you continue an earlier task, reuse its directory.
- Software that is used again and again, such as control software, a
  library or a tool, is not a task: give it a git repository of its own,
  `~/labbook/software/<package-name>` or, for a group of packages,
  `~/labbook/software/<group>/<package-name>`, with no date. Commit as you
  go. A script used only for one task stays in that task's directory. Ask
  the user before you add a remote (GitHub, say) and whether it is public or
  private, and keep passwords, tokens and keys out of the repository.
  Software whose place is fixed elsewhere (labscript's user libraries,
  repositories that already exist, services installed in `/opt`) stays
  where it is.
- `~/labbook` is backed up, except for the `tmp` subdirectory of a working
  directory or a software repository. Keep what is worth keeping in the
  working directory itself: code, inputs, notes, final results of long
  calculations or measurements, and figures. Put trial runs, intermediate files and outputs that can be
  made again in `tmp/` inside it, for example
  `~/labbook/calculation/2026-12-12_trap-field-map/tmp`. When something in
  `tmp/` turns out to be worth keeping, move it up out of `tmp/`. In a
  software repository, build in `tmp/` too (for example
  `cmake -S src -B tmp/build`) and list `/tmp/` in its `.gitignore`.
- Earlier tasks may be in `~/scratch`, the former name of `~/labbook`. Leave
  them there; it stays backed up. When you continue one of them, copy what
  is worth keeping to a new directory in `~/labbook` and work there, and tell
  the user. Do not delete or move anything in `~/scratch`.
- Do not leave results in temporary directories (your scratchpad, `/tmp`,
  `%TEMP%`), in Downloads, at the top of a drive (`C:\`, `D:\`), or in new
  directories directly under the home directory. Temporary directories can
  be emptied at any time. Use them only for files you can make again, and
  copy anything worth keeping to the working directory.
- Keep temporary directories small. `/tmp` (and with it your scratchpad, if
  it lies under `/tmp`) can be a small file system in memory, shared by all
  users: when it fills up, other people's programs fail too. Put anything
  that may grow beyond about 100 MB elsewhere: builds, downloads, package
  and build caches, browser profiles and the work files of calculations go
  into the `tmp/` of the working directory or into `~/.cache/<name>`. Point tools there
  when they would otherwise use `/tmp` (for example `TMPDIR`, `GOCACHE`,
  `GOTMPDIR`), and check the free space (`df -h`) before a large job.
  Delete what you created in temporary directories when you finish.
- Do not write into raw data directories, such as `D:\labscript\Experiments`,
  other than through the software that records the data.
- When you finish, tell the user the full path of the working directory.
<!-- linux-setup:file-placement end -->
