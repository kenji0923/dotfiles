// Use Tinymist's own page input so editor synchronization and the rendering
// session continue working when a page is selected from the browser.
(() => {
  function install(container) {
    const continuous = container.classList.contains("mode-doc");
    const toolbar = document.getElementById("typst-container-top");
    const viewport = document.getElementById("typst-container-main");
    const input = document.getElementById("typst-page-selector");
    const indicator = toolbar.querySelector(".typst-page-number-indicator");
    const button = document.createElement("button");
    button.id = "typst-toc-toggle";
    button.type = "button";
    button.textContent = "目次";
    button.setAttribute("aria-controls", "typst-toc");
    button.setAttribute("aria-expanded", "false");
    document.getElementById("typst-top-toolbar-navigator").replaceWith(button);

    const menu = document.createElement("nav");
    menu.id = "typst-toc";
    menu.setAttribute("aria-label", "目次");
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
          const entries = byPage.get(page) || [{ title: `${page} ページ`, depth: 0 }];
          for (const entry of entries) {
            const link = document.createElement("a");
            link.href = `#page=${page}`;
            link.dataset.page = String(page);
            link.style.paddingInlineStart = `${0.6 + 0.65 * Math.min(entry.depth, 4)}rem`;
            const title = document.createElement("span");
            title.textContent = entry.title;
            link.append(title);
            if (byPage.has(page)) {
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
      if (menu.hidden || document.hidden) return;
      markCurrentPage();
      if (loading) return;
      loading = true;
      try {
        const headers = etag ? { "If-None-Match": etag } : {};
        const response = await fetch("/outline", { cache: "no-store", headers });
        if (response.ok) {
          const outline = await response.json();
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

    let refreshTimer;
    function setOpen(open) {
      menu.hidden = !open;
      container.classList.toggle("toc-open", open);
      button.setAttribute("aria-expanded", String(open));
      clearInterval(refreshTimer);
      if (open) {
        drawMenu();
        refreshOutline();
        refreshTimer = setInterval(refreshOutline, 1200);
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
