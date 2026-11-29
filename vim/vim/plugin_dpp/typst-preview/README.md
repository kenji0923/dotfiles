# Typst slide preview on LaserLabLinux0

Open a deck in Neovim and run `:TypstPreview document` for a continuous, vertically scrolling preview. Run `:TypstPreview slide` for one page at a time. Open the URL shown by Neovim through the lab SOCKS proxy. Use `:messages` to see the URL again.

The left sidebar shows the headings from the current compilation. Click a heading to jump to its page. In document mode the wheel scrolls smoothly through the pages. In slide mode it advances or rewinds one slide per wheel gesture. The 目次 button toggles the sidebar. On narrow screens it starts collapsed. `:TypstPreviewStop` closes the preview.

The dpp hook loads `viewer.lua` on the lab host. Each preview uses Python 3 with `aiohttp` to serve its browser page on the lab interface, starting at port 8000. The viewer proxies Tinymist's rendering WebSocket to loopback. Neovim sends compiler outlines to the viewer on standard input, and closing that pipe stops the viewer.
