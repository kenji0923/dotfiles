# Typst slide preview on LaserLabLinux0

Open a deck in Neovim and run `:TypstPreview slide`. Open the URL shown by Neovim through the lab SOCKS proxy. Use `:messages` to see the URL again.

The left sidebar shows the headings from the current compilation. Click a heading to show its slide or use the vertical wheel over the slide to move forward and back. The 目次 button toggles the sidebar. On narrow screens it starts collapsed. `:TypstPreviewStop` closes the preview.

The dpp hook loads `viewer.lua` on the lab host. Each preview uses Python 3 with `aiohttp` to serve its browser page on the lab interface, starting at port 8000. The viewer proxies Tinymist's rendering WebSocket to loopback. Neovim sends compiler outlines to the viewer on standard input, and closing that pipe stops the viewer.
