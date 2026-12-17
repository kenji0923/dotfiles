# Typst slide preview on LaserLabLinux0

Neovim checks unmodified `.typ` buffers every 750 ms while a preview is running, including hidden imports in an inactive tmux window. It respects `noautoread` and never overwrites unsaved edits. Saving, unloading or externally reloading a file resyncs the open Typst sources under that preview’s project root.

After a compile error Neovim retries once when editing pauses. A persistent error leaves the last successful rendering in place. Once the document compiles again, the viewer requests one complete rendering from Tinymist after a short pause. External reloads also trigger a full rendering. This works in both preview modes without changing the URL.

If the browser is still showing an old version, run `:TypstPreviewRefresh` from any buffer. It resyncs the running previews in this Neovim session, including unsaved Typst edits, and requests a complete rendering on success. It neither saves the buffers nor starts a new preview.

Open a deck in Neovim and run `:TypstPreview document` for a continuous, vertically scrolling preview. Run `:TypstPreview slide` for one page at a time. Open the URL shown by Neovim through the lab SOCKS proxy. Use `:messages` to see the URL again.

The left sidebar shows the headings from the current compilation. If the first page has no heading, it is listed as **Title page**. Page numbers include the cover and match the updated TypstKSlide footer. Click a heading to jump to its page. In document mode the wheel scrolls smoothly through the pages. In slide mode it advances or rewinds one slide per wheel gesture. The **Contents** button toggles the sidebar. On narrow screens it starts collapsed. `:TypstPreviewStop` closes the preview.

Browser and Neovim tabs use the theme's `short-title` when available. Otherwise `main.typ` uses its parent directory and other Typst files use the filename stem. The title is refreshed when the document is saved. Both TypstKSlide and TypstKSreport expose their `short-title` argument to the preview.

Ctrl-click rendered content to jump to its Typst source. The editor switches to the Neovim tab that started that preview. If the tab has been closed, the click does not jump into another tab.

Click **Previews** beside **Contents** to open another running preview in the same tab. The list shows the deck name, display mode and port, including previews opened in other Neovim sessions on the same host and user account. Open the menu again to refresh the list. You can also enter a port number directly. Links use the hostname already open in your browser, so the same SOCKS route applies.

Tinymist's keyboard shortcuts are off by default so browser extensions such as Vimium can handle the keys. Enable **Tinymist shortcuts** in the **Previews** menu to use the built-in shortcuts for the current page. Reloading the page resets the toggle to off.

For previews already open when installing this change, reload the browser to get the button and manual port entry. Restart a preview with `:TypstPreviewStop` followed by `:TypstPreview slide` or `:TypstPreview document` to enable its listing. Newly started Neovim sessions supply the deck name and display mode.

The dpp hook loads `viewer.lua` on the lab host. Each preview uses Python 3 with `aiohttp` to serve its browser page on the lab interface, starting at port 8000. The viewer proxies Tinymist's rendering WebSocket to loopback. Neovim sends compiler outlines to the viewer on standard input, and closing that pipe stops the viewer.
