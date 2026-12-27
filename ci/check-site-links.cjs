#!/usr/bin/env node
// Checks the links of a built site: every relative `href` and `src` of every
// HTML page has to name a file of the site, and a `#fragment` of a page has to
// be an `id` (or `name`) of it, as written or percent-decoded. A range of lines,
// `#3-9`, needs both its lines: rustdoc's source pages mark the lines between by
// script. Web addresses are skipped. A page with a
// `<base href="/...">` resolves its links from the top of the site, which is
// where that address serves it.
//
//   node ci/check-site-links.cjs <site folder>

"use strict";

const fs = require("fs");
const path = require("path");

const TAG =
  /<[a-zA-Z][^\s/>]*(?:\s+|\/|[^\s"'=<>/]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)*>/g;
const ATTRIBUTE = /\s([^\s"'=<>/]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))/g;

function unescape(value) {
  return value
    .replace(/&#x([0-9a-f]+);/gi, (_, code) => String.fromCodePoint(parseInt(code, 16)))
    .replace(/&#(\d+);/g, (_, code) => String.fromCodePoint(Number(code)))
    .replace(/&quot;/g, '"')
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&");
}

function decode(part) {
  try {
    return decodeURIComponent(part);
  } catch {
    return part;
  }
}

// The anchors, links and base address of one page.
function read(file) {
  const html = fs
    .readFileSync(file, "utf8")
    .replace(/<!--[\s\S]*?-->/g, "")
    .replace(/(<(script|style)\b[^>]*>)[\s\S]*?<\/\2>/gi, "$1");
  const page = { anchors: new Set(), links: [], base: null };
  for (const [tag] of html.matchAll(TAG)) {
    const element = tag
      .slice(1)
      .split(/[\s/>]/)[0]
      .toLowerCase();
    for (const found of tag.matchAll(ATTRIBUTE)) {
      const name = found[1].toLowerCase();
      const value = unescape(found[2] ?? found[3] ?? found[4]);
      if (name === "id" || (name === "name" && element === "a")) page.anchors.add(value);
      else if (element === "base" && name === "href") page.base = value;
      else if (name === "href" || name === "src") page.links.push(value);
    }
  }
  return page;
}

// Every file under a folder, by its path from there with `/` between names.
function filesUnder(dir, prefix = "") {
  return fs.readdirSync(path.join(dir, prefix), { withFileTypes: true }).flatMap((entry) => {
    const name = prefix + entry.name;
    return entry.isDirectory() ? filesUnder(dir, `${name}/`) : [name];
  });
}

const site = process.argv[2];
if (!site || !fs.existsSync(site)) {
  console.error("usage: check-site-links.cjs <site folder>");
  process.exit(2);
}
const files = new Set(filesUnder(site));
const pages = new Map(
  [...files]
    .filter((name) => name.endsWith(".html"))
    .map((name) => [name, read(path.join(site, name))]),
);
if (pages.size === 0) {
  console.error(`no HTML pages in ${site}`);
  process.exit(2);
}

function hasAnchor(anchors, fragment) {
  if (anchors.has(fragment) || anchors.has(decode(fragment))) return true;
  const range = /^(\d+)-(\d+)$/.exec(fragment);
  return range !== null && anchors.has(range[1]) && anchors.has(range[2]);
}

function problem(from, page, link) {
  if (/^([a-z][a-z0-9+.-]*:|\/\/)/i.test(link)) return null;
  const hash = link.indexOf("#");
  const address = decode((hash < 0 ? link : link.slice(0, hash)).split("?")[0]);
  const fragment = hash < 0 ? "" : link.slice(hash + 1);
  if (address.startsWith("/")) return `${link}: not a relative link`;
  let target = from;
  if (address !== "") {
    const dir = page.base?.startsWith("/") ? "." : path.posix.dirname(from);
    target = path.posix.join(dir, address);
    if (target.startsWith("..")) return `${link}: leads out of the site`;
    if (!files.has(target)) {
      target = path.posix.join(target, "index.html");
      if (!files.has(target)) return `${link}: no such file`;
    }
  }
  if (fragment && pages.has(target) && !hasAnchor(pages.get(target).anchors, fragment)) {
    return `${link}: no such anchor`;
  }
  return null;
}

let bad = 0;
for (const [name, page] of [...pages].sort(([a], [b]) => a.localeCompare(b))) {
  for (const link of new Set(page.links)) {
    const found = problem(name, page, link);
    if (!found) continue;
    console.error(`${name}: ${found}`);
    bad++;
  }
}
if (bad === 0) console.log(`site links ok: ${pages.size} pages`);
process.exit(bad === 0 ? 0 : 1);
