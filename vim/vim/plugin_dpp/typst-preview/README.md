# Typst previews in Neovim

Neovim checks unmodified `.typ` buffers every 750 ms while a preview is running, including hidden imports in an inactive tmux window. It respects `noautoread` and never overwrites unsaved edits. Saving, unloading or externally reloading a file resyncs the open Typst sources under that preview’s project root.

After a compile error Neovim retries once when editing pauses. A persistent error leaves the last successful rendering in place. Once the document compiles again, the viewer requests one complete rendering from Tinymist after a short pause. External reloads also trigger a full rendering. This works in both preview modes without changing the URL.

If the browser is still showing an old version, run `:TypstPreviewRefresh` from any buffer. It resyncs the running previews in this Neovim session, including unsaved Typst edits, and requests a complete rendering on success. It neither saves the buffers nor starts a new preview.

Open a deck in Neovim and run `:TypstPreview document` for a continuous, vertically scrolling preview. Run `:TypstPreview slide` for one page at a time. Neovim prints the URL without opening a browser. Use `:messages` to see it again.

## Open a preview over SSH

Both the viewer and Tinymist listen only on `127.0.0.1`. The viewer takes the first available port starting at 8000. On the computer with your browser, use the SSH config from the `ssh` submodule. A new `ssh linux2` session forwards ports 8000 through 8007 to the same ports on linux2. Use `ssh -N linux2` for a tunnel without a shell. Keep one connection open for all eight ports.

Open the exact URL from Neovim, for example `http://127.0.0.1:8001`. The viewer checks the HTTP Host and WebSocket Origin. If a local port is already in use, SSH cannot forward that port. A preview assigned a port above 8007 needs an additional forward. For another shell while the tunnel is running, use `ssh -o ClearAllForwardings=yes linux2` to avoid duplicate listeners.

On a client without these forwards, you can forward an individual port manually:

```sh
ssh -N -L 127.0.0.1:8001:127.0.0.1:8001 linux2
```

When the browser and Neovim run on the same machine, open the URL directly.

## Navigation

The left sidebar shows the headings from the current compilation. If the first page has no heading, it is listed as **Title page**. Page numbers include the cover and match the updated TypstKSlide footer. Click a heading to jump to its page. In document mode the wheel scrolls smoothly through the pages. In slide mode it advances or rewinds one slide per wheel gesture. The **Contents** button toggles the sidebar. On narrow screens it starts collapsed. `:TypstPreviewStop` closes the preview.

Browser and Neovim tabs use the theme's `short-title` when available. Otherwise `main.typ` uses its parent directory and other Typst files use the filename stem. The title is refreshed when the document is saved. Both TypstKSlide and TypstKSreport expose their `short-title` argument to the preview.

Ctrl-click rendered content to jump to its Typst source. The editor switches to the Neovim tab that started that preview. If the tab has been closed, the click does not jump into another tab.

Click **Previews** beside **Contents** to open another running preview in the same tab. The list shows the deck name, display mode and port, including previews opened in other Neovim sessions on the same host and user account. Open the menu again to refresh the list. You can also enter a port number directly. Switching previews changes only the port.

Tinymist's keyboard shortcuts are off by default so browser extensions such as Vimium can handle the keys. Enable **Tinymist shortcuts** in the **Previews** menu to use the built-in shortcuts for the current page. Reloading the page resets the toggle to off.

## Setup

After updating dotfiles, restart Neovim. The dotfiles installer checks the Python dependencies. To install just the viewer dependencies, run `setup/common/install-typst-preview.sh` from the dotfiles checkout. It uses an existing Python 3 with `aiohttp` and `yarl` when available, otherwise it creates `~/.local/share/typst-preview/venv`. With no working viewer, Neovim still prints the plain Tinymist URL on its dynamically assigned loopback port.

The dpp hook loads `viewer.lua` on every host. The viewer proxies the rendering WebSocket to Tinymist. Neovim sends compiler outlines to the viewer on standard input, and closing that pipe stops the viewer.
