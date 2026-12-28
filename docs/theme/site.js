// The behaviour of every page of the documentation site: the Wide and theme switches, the
// breadcrumb, "On this page" and the code blocks.

// The search script asks this before it takes a key.
function mdbook_something_else_has_focus(event) {
  const target = event.composedPath()[0] || event.target;
  return /^(?:input|select|textarea)$/i.test(target.nodeName);
}
window.mdbook_something_else_has_focus = mdbook_something_else_has_focus;
(function () {
  const root = document.documentElement;
  const main = document.querySelector("main");

  // The choices are kept for every page of the site; without storage they last for this page.
  function stored(key) {
    try {
      return localStorage.getItem(key);
    } catch {
      return null;
    }
  }

  function store(key, value) {
    try {
      localStorage.setItem(key, value);
    } catch {
      // Storage is off.
    }
  }

  const wideSwitch = document.getElementById("wide-switch");
  const themeButton = document.getElementById("theme-button");

  function showWide(wide) {
    root.toggleAttribute("data-wide", wide);
    wideSwitch.setAttribute("aria-checked", String(wide));
  }

  function showTheme(theme) {
    root.setAttribute("data-theme", theme);
    themeButton.textContent = theme === "dark" ? "Light" : "Dark";
  }

  wideSwitch.addEventListener("click", () => {
    const wide = !root.hasAttribute("data-wide");
    store("synapse-docs-wide", wide ? "1" : "0");
    showWide(wide);
  });
  themeButton.addEventListener("click", () => {
    const theme = root.getAttribute("data-theme") === "dark" ? "light" : "dark";
    store("synapse-docs-theme", theme);
    showTheme(theme);
  });
  showWide(root.hasAttribute("data-wide"));
  showTheme(root.getAttribute("data-theme"));

  // A page brought back by Back or Forward still shows the choices it was left with.
  window.addEventListener("pageshow", (event) => {
    if (!event.persisted) return;
    const theme = stored("synapse-docs-theme");
    if (theme) showTheme(theme);
    showWide(stored("synapse-docs-wide") === "1");
  });

  // The section and the chapter group of the page, above its title.
  function breadcrumb() {
    const section = document.querySelector(".topbar nav a[aria-current]");
    const title = main.querySelector("h1");
    if (!section || !title) return;
    const parts = [section.textContent];
    let item = document
      .querySelector(".chapters a.active")
      ?.closest("ol.chapter > li");
    for (; item; item = item.previousElementSibling) {
      if (item.classList.contains("part-title")) {
        parts.push(item.textContent);
        break;
      }
    }
    const crumb = document.createElement("div");
    crumb.className = "crumb";
    crumb.textContent = parts.join(" / ");
    title.before(crumb);
  }

  function onThisPage() {
    const nav = document.querySelector(".on-page");
    const entries = [...main.querySelectorAll("h2[id], h3[id]")].map(
      (heading) => {
        const link = document.createElement("a");
        link.href = `#${heading.id}`;
        link.textContent = heading.textContent;
        link.className = heading.tagName.toLowerCase();
        nav.append(link);
        return { heading, link };
      },
    );
    if (entries.length === 0) return;
    nav.hidden = false;

    // The last heading that has reached the top. The last headings of a page cannot reach it,
    // so at the bottom the one in the address counts, or else the last one.
    function mark() {
      let current = 0;
      entries.forEach(({ heading }, index) => {
        if (heading.getBoundingClientRect().top <= 90) current = index;
      });
      const bottom =
        window.innerHeight + window.scrollY >= root.scrollHeight - 2;
      if (bottom && window.scrollY > 0) {
        const named = entries.findIndex(
          ({ link }) => link.hash === window.location.hash,
        );
        current = named >= current ? named : entries.length - 1;
      }
      entries.forEach(({ link }, index) => {
        if (index === current) link.setAttribute("aria-current", "location");
        else link.removeAttribute("aria-current");
      });
    }

    window.addEventListener("scroll", mark, { passive: true });
    window.addEventListener("resize", mark);
    window.addEventListener("hashchange", mark);
    window.addEventListener("load", mark);
    mark();
  }

  function codeBlocks() {
    window.hljs.configure({ languages: [] });
    for (const code of main.querySelectorAll("pre > code")) {
      window.hljs.highlightBlock(code);
      const button = document.createElement("button");
      button.type = "button";
      button.className = "copy";
      button.textContent = "Copy";
      button.addEventListener("click", () => {
        navigator.clipboard.writeText(code.textContent.replace(/\n$/, "")).then(
          () => (button.textContent = "Copied"),
          () => (button.textContent = "Not copied"),
        );
        setTimeout(() => (button.textContent = "Copy"), 1500);
      });
      code.parentElement.append(button);
    }
  }

  breadcrumb();
  onThisPage();
  codeBlocks();
})();
