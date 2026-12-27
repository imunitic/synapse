// The switches of the API reference pages: the theme and Wide choices of the documentation
// site, applied to a generated page and to the frame it may be shown in.
(function () {
  const root = document.documentElement;
  let theme = null;
  let wide = null;

  function show() {
    const system = window.matchMedia("(prefers-color-scheme: dark)").matches;
    const shown = theme || (system ? "dark" : "light");
    root.setAttribute("data-theme", shown);
    root.toggleAttribute("data-wide", wide === "1");
    const themeButton = document.getElementById("theme-button");
    const wideSwitch = document.getElementById("wide-switch");
    if (themeButton)
      themeButton.textContent = shown === "dark" ? "Light" : "Dark";
    wideSwitch?.setAttribute("aria-checked", String(wide === "1"));
    // rustdoc and TypeDoc apply a theme of their own from the storage, so they get this one.
    store("rustdoc-theme", shown);
    store("rustdoc-use-system-theme", "false");
    store("tsd-theme", shown);
  }

  // Without storage the choices last for this page.
  function read() {
    try {
      theme = localStorage.getItem("synapse-docs-theme");
      wide = localStorage.getItem("synapse-docs-wide");
    } catch {
      // Storage is off.
    }
    show();
  }

  function store(key, value) {
    try {
      localStorage.setItem(key, value);
    } catch {
      // Storage is off.
    }
  }

  read();
  // Another page of the site, or the one around this frame, has changed a choice.
  window.addEventListener("storage", read);
  window.addEventListener("pageshow", read);

  document.addEventListener("DOMContentLoaded", () => {
    show();
    document.getElementById("theme-button")?.addEventListener("click", () => {
      theme = root.getAttribute("data-theme") === "dark" ? "light" : "dark";
      store("synapse-docs-theme", theme);
      show();
    });
    document.getElementById("wide-switch")?.addEventListener("click", () => {
      wide = wide === "1" ? "0" : "1";
      store("synapse-docs-wide", wide);
      show();
    });
    // The list of units opens on its first.
    const frame = document.querySelector("iframe");
    const first = document.querySelector(".side-navigation a");
    if (frame && first) frame.src = first.getAttribute("href");
  });
})();
