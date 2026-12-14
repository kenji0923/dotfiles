// Use Tinymist's own page input so editor synchronization and the rendering
// session continue working when a page is selected from the browser.
(() => {
  function installPreviewSwitcher(tocButton) {
    const button = document.createElement("button");
    button.id = "typst-preview-toggle";
    button.type = "button";
    button.textContent = "Previews";
    const panel = document.createElement("section");
    panel.id = "typst-preview-switcher";
    panel.setAttribute("popover", "auto");
    panel.setAttribute("aria-label", "Previews on this host");
    panel.innerHTML = `
      <div role="status"></div>
      <nav aria-label="Running previews"></nav>
      <label class="typst-preview-shortcuts" hidden>
        <input type="checkbox"> Tinymist shortcuts
      </label>
      <form>
        <label for="typst-preview-port">Port</label>
        <input id="typst-preview-port" type="text" inputmode="numeric"
               pattern="[0-9]{1,5}" maxlength="5" required>
        <button type="submit">Open</button>
      </form>`;
    button.setAttribute("popovertarget", panel.id);
    button.setAttribute("aria-controls", panel.id);
    button.setAttribute("aria-expanded", "false");
    tocButton.after(button, panel);

    const list = panel.querySelector("nav");
    const status = panel.querySelector("[role=status]");
    const field = panel.querySelector("#typst-preview-port");
    const shortcutOption = panel.querySelector(".typst-preview-shortcuts");
    if (document.querySelector('meta[name="typst-shortcut-control"]')) {
      const checkbox = shortcutOption.querySelector("input");
      shortcutOption.hidden = false;
      checkbox.addEventListener("change", () => {
        document.documentElement.dataset.typstShortcuts = checkbox.checked ? "on" : "off";
      });
    }
    function urlForPort(port) {
      if (!Number.isInteger(port) || port < 1 || port > 65535) return null;
      const url = new URL("/", location.origin);
      url.port = String(port);
      return url;
    }

    field.addEventListener("input", () => field.setCustomValidity(""));
    panel.querySelector("form").addEventListener("submit", event => {
      event.preventDefault();
      const url = urlForPort(Number(field.value));
      if (!url) {
        field.setCustomValidity("Enter a port from 1 to 65535.");
        field.reportValidity();
        return;
      }
      location.assign(url.href);
    });

    async function loadPreviews(signal) {
      status.textContent = "Loading previews…";
      list.replaceChildren();
      try {
        const response = await fetch("/previews", { cache: "no-store", signal });
        if (!response.ok) throw new Error();
        const { previews } = await response.json();
        if (!Array.isArray(previews)) throw new Error();
        if (signal.aborted) return;
        let hasOther = false;
        for (const preview of previews) {
          const url = urlForPort(preview?.port);
          if (!url) continue;
          const current = url.origin === location.origin;
          const row = document.createElement(current ? "span" : "a");
          if (current) row.setAttribute("aria-current", "page");
          else {
            row.href = url.href;
            hasOther = true;
          }
          const name = document.createElement("span");
          name.textContent = preview.title || "Preview";
          const detail = document.createElement("small");
          detail.textContent = [preview.mode, ":" + preview.port, current && "Current"]
            .filter(Boolean).join(" · ");
          row.append(name, detail);
          list.append(row);
        }
        status.textContent = hasOther ? "" : "No other previews are running.";
      } catch {
        if (!signal.aborted) status.textContent = "Could not load previews. Enter a port to open one.";
      }
    }

    let pending;
    panel.addEventListener("toggle", event => {
      pending?.abort();
      const open = event.newState === "open";
      button.setAttribute("aria-expanded", String(open));
      if (open) {
        pending = new AbortController();
        loadPreviews(pending.signal);
      }
    });
    // Keep Tinymist's window shortcuts out of the links, form and native
    // disclosure controls. The popover handles Escape and outside clicks.
    panel.addEventListener("keydown", event => event.stopPropagation());
    button.addEventListener("keydown", event => {
      if ([" ", "Enter", "Escape"].includes(event.key)) event.stopPropagation();
    });
  }

  function install(container) {
    const continuous = container.classList.contains("mode-doc");
    const toolbar = document.getElementById("typst-container-top");
    const viewport = document.getElementById("typst-container-main");
    const input = document.getElementById("typst-page-selector");
    const indicator = toolbar.querySelector(".typst-page-number-indicator");
    const button = document.createElement("button");
    button.id = "typst-toc-toggle";
    button.type = "button";
    button.textContent = "Contents";
    button.setAttribute("aria-controls", "typst-toc");
    button.setAttribute("aria-expanded", "false");
    document.getElementById("typst-top-toolbar-navigator").replaceWith(button);
    installPreviewSwitcher(button);

    const menu = document.createElement("nav");
    menu.id = "typst-toc";
    menu.setAttribute("aria-label", "Contents");
    const narrow = window.matchMedia("(max-width: 42rem)");
    container.classList.add("with-slide-toc");
    viewport.tabIndex = -1;
    menu.hidden = true;
    container.insertBefore(menu, viewport);
    // Tinymist normally rescales on window resize; opening the sidebar resizes
    // only the main grid column. Ask the same renderer to refit that viewport.
    new ResizeObserver(() => container.documents?.[0]?.addViewportChange()).observe(viewport);

    function documentPages() {
      return viewport.querySelectorAll("svg.typst-doc > g.typst-page[data-page-number]");
    }

    function pageCount() {
      return continuous ? documentPages().length : Number(indicator.textContent) || 0;
    }

    function currentPage() {
      if (continuous) {
        // A page group's origin includes whitespace above the printed content.
        const pages = documentPages();
        const reference = viewport.getBoundingClientRect().top + viewport.clientHeight / 2;
        for (let i = pages.length - 1; i > 0; i--) {
          const matrix = pages[i].getScreenCTM();
          if (matrix && matrix.f <= reference) return i + 1;
        }
        return 1;
      }
      // A hyperlink inside the slide can move the renderer without setting the input.
      return container.documents?.[0]?.getPartialPageNumber() || Number(input.value) || 1;
    }

    function goTo(page) {
      if (!Number.isInteger(page) || page < 1 || page > pageCount()) return;
      if (continuous) {
        const matrix = documentPages()[page - 1].getScreenCTM();
        if (matrix) viewport.scrollBy(0, matrix.f - viewport.getBoundingClientRect().top);
        return;
      }
      input.value = String(page);
      input.dispatchEvent(new Event("input", { bubbles: true }));
    }

    let headings = [];
    let etag = "";
    let loading = false;
    let menuVersion;

    function markCurrentPage() {
      menu.querySelector("[aria-current]")?.removeAttribute("aria-current");
      menu.querySelector(`[data-page="${currentPage()}"]`)?.setAttribute("aria-current", "page");
    }

    function drawMenu() {
      if (menu.hidden) return;
      const count = pageCount();
      const version = JSON.stringify([count, headings]);
      if (menuVersion !== version) {
        const rows = document.createDocumentFragment();
        const byPage = new Map();
        function collect(items, depth) {
          for (const item of items) {
            const page = item.position?.page_no ?? item.position?.page;
            if (Number.isInteger(page) && page >= 1 && page <= count && item.title) {
              if (!byPage.has(page)) byPage.set(page, []);
              byPage.get(page).push({ title: item.title, depth });
            }
            if (Array.isArray(item.children)) collect(item.children, depth + 1);
          }
        }
        collect(headings, 0);
        for (let page = 1; page <= count; page++) {
          const fallback = page === 1 ? "Title page" : `Page ${page}`;
          const entries = byPage.get(page) || [{ title: fallback, depth: 0 }];
          for (const entry of entries) {
            const link = document.createElement("a");
            link.href = `#page=${page}`;
            link.dataset.page = String(page);
            link.style.paddingInlineStart = `${0.6 + 0.65 * Math.min(entry.depth, 4)}rem`;
            const title = document.createElement("span");
            title.textContent = entry.title;
            link.append(title);
            if (page === 1 || byPage.has(page)) {
              const number = document.createElement("small");
              number.textContent = String(page);
              link.append(number);
            }
            rows.append(link);
          }
        }
        const previous = menu.contains(document.activeElement) && document.activeElement.dataset.page;
        menu.replaceChildren(rows);
        if (previous) menu.querySelector(`[data-page="${previous}"]`)?.focus({ preventScroll: true });
        menuVersion = version;
      }
      markCurrentPage();
    }

    async function refreshOutline() {
      if (document.hidden) return;
      if (!menu.hidden) markCurrentPage();
      if (loading) return;
      loading = true;
      try {
        const headers = etag ? { "If-None-Match": etag } : {};
        const response = await fetch("/outline", { cache: "no-store", headers });
        if (response.ok) {
          const outline = await response.json();
          if (typeof outline.title === "string" && outline.title) document.title = outline.title;
          if (Array.isArray(outline.items)) {
            headings = outline.items;
            etag = response.headers.get("ETag") || "";
            drawMenu();
          }
        }
      } catch {
        // During preview recompiles or reconnects the numbered links still work.
      } finally {
        loading = false;
      }
    }

    function setOpen(open) {
      menu.hidden = !open;
      container.classList.toggle("toc-open", open);
      button.setAttribute("aria-expanded", String(open));
      if (open) {
        drawMenu();
        refreshOutline();
      }
    }
    button.addEventListener("click", () => setOpen(menu.hidden));
    narrow.addEventListener("change", () => setOpen(!narrow.matches));
    for (const control of [button, menu]) {
      control.addEventListener("keydown", event => {
        if (event.key === "Escape" && !menu.hidden) {
          event.stopPropagation();
          event.preventDefault();
          setOpen(false);
          button.focus();
        } else if (control === menu || event.key === " " || event.key === "Enter") {
          // Native link/button activation and scrolling in the focused sidebar
          // take priority over Tinymist's window-wide slide shortcuts.
          event.stopPropagation();
        }
      });
    }
    menu.addEventListener("click", event => {
      const link = event.target.closest("a[data-page]");
      if (!link || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      const page = Number(link.dataset.page);
      if (location.hash !== link.hash) {
        if (!location.hash) history.replaceState({ ...history.state, typstPage: currentPage() }, "");
        history.pushState(null, "", link.hash);
      }
      goTo(page);
      markCurrentPage();
      if (narrow.matches) setOpen(false);
      if (narrow.matches || event.detail !== 0) viewport.focus({ preventScroll: true });
    });
    document.addEventListener("pointerdown", event => {
      if (narrow.matches && !menu.hidden &&
          !menu.contains(event.target) && !button.contains(event.target)) setOpen(false);
    });

    function pageFromHash() {
      const match = /^#page=([1-9]\d*)$/.exec(location.hash);
      return match ? Number(match[1]) : 0;
    }
    let pendingPage = pageFromHash();
    function applyHash() {
      if (pageCount() && pendingPage) {
        goTo(pendingPage);
        pendingPage = 0;
      }
    }
    window.addEventListener("hashchange", () => {
      pendingPage = pageFromHash() || history.state?.typstPage || 1;
      applyHash();
    });
    new MutationObserver(() => {
      applyHash();
      drawMenu();
    }).observe(indicator, { childList: true, characterData: true, subtree: true });
    if (continuous) {
      // Document mode updates its SVG dimensions after rendering and recompiles.
      new ResizeObserver(() => { applyHash(); drawMenu(); }).observe(document.getElementById("typst-app"));
      let scheduled = false;
      viewport.addEventListener("scroll", () => {
        if (scheduled || menu.hidden) return;
        scheduled = true;
        requestAnimationFrame(() => { scheduled = false; markCurrentPage(); });
      }, { passive: true });
    }
    applyHash();
    setOpen(!narrow.matches);
    document.addEventListener("visibilitychange", refreshOutline);
    setInterval(refreshOutline, 1200);
    if (continuous) return; // Leave ordinary wheel and touch scrolling to the browser.

    let lastMotion = -Infinity;
    let direction = 0;
    let accumulated = 0;
    let turned = false;
    viewport.addEventListener("wheel", event => {
      if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey ||
          Math.abs(event.deltaY) <= Math.abs(event.deltaX) ||
          event.target.closest?.("input, select, textarea, [contenteditable=true]")) return;
      if (!pageCount()) return;
      event.preventDefault();
      const sign = Math.sign(event.deltaY);
      if (performance.now() - lastMotion > 160 || sign !== direction) {
        accumulated = 0;
        turned = false;
      }
      direction = sign;
      lastMotion = performance.now();
      const unit = event.deltaMode === WheelEvent.DOM_DELTA_LINE ? 32 :
        event.deltaMode === WheelEvent.DOM_DELTA_PAGE ? viewport.clientHeight : 1;
      accumulated += Math.abs(event.deltaY) * unit;
      if (!turned && accumulated >= 28) {
        turned = true;
        goTo(currentPage() + sign);
      }
    }, { passive: false });
  }

  function start() {
    const container = document.getElementById("typst-container");
    if (!container) return;
    function ready() {
      if (!container.matches(".mode-slide, .mode-doc")) return;
      observer.disconnect();
      install(container);
    }
    const observer = new MutationObserver(ready);
    observer.observe(container, { attributes: true, attributeFilter: ["class"] });
    ready();
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start, { once: true });
  else start();
})();
