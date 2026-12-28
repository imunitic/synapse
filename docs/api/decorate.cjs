#!/usr/bin/env node
// Gives every page of a generated API reference the site's top bar, and links the reference's
// stylesheet and switches, which lie in its own folder. The generator's layout is kept.
//
//   node docs/api/decorate.cjs <site folder> <reference folder>

"use strict";

const fs = require("fs");
const path = require("path");

// The top bar of a page `up` folders below the site's top, as `../` steps.
function topBar(up) {
  return `<header class="topbar">
<a class="brand" href="${up}index.html"><img src="${up}logo.svg" alt="" width="26" height="26">Synapse</a>
<nav aria-label="Sections">
<a href="${up}user/index.html">User guide</a>
<a href="${up}cli/index.html">CLI</a>
<a href="${up}developer/index.html" aria-current="page">Developer</a>
</nav>
<button type="button" id="wide-switch" role="switch" aria-checked="false"><span class="track" aria-hidden="true"><span></span></span>Wide</button>
<button type="button" id="theme-button" class="tool">Dark</button>
</header>`;
}

// One page with the bar first in its body, and the styles last in its head so that they win.
function decorate(html, up, own) {
  const assets = `<link rel="stylesheet" href="${own}reference.css"><script src="${own}api.js"></script>`;
  return html
    .replace("</head>", () => `${assets}</head>`)
    .replace(/<body\b[^>]*>/, (body) => `${body}${topBar(up)}`);
}

function pages(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const name = path.join(dir, entry.name);
    if (entry.isDirectory()) return pages(name);
    return name.endsWith(".html") ? [name] : [];
  });
}

// The way from a page's folder to another folder, ready to put a name after.
function way(page, folder) {
  const relative = path.relative(path.dirname(page), folder).split(path.sep).join("/");
  return relative === "" ? "" : `${relative}/`;
}

const [site, reference] = process.argv.slice(2);
if (!site || !reference) {
  console.error("usage: decorate.cjs <site folder> <reference folder>");
  process.exit(2);
}
for (const page of pages(reference)) {
  const html = fs.readFileSync(page, "utf8");
  // A page that only forwards to another has no body to put a bar in.
  if (!/<body\b/.test(html)) continue;
  fs.writeFileSync(page, decorate(html, way(page, site), way(page, reference)));
}
