#!/usr/bin/env node
// Checks the relative links and images of README.md, synapse_desktop/README.md
// and every Markdown file under docs/: the file has to exist, and a
// `#fragment` of a Markdown file has to be one of its headings, by the anchor
// GitHub gives it (or an explicit `id` or `name` in its HTML). Web addresses
// and whatever stands in code or in an HTML comment are skipped. Every page of
// docs/user, docs/cli and docs/developer also has to be listed in the
// SUMMARY.md of its folder. The reference pages a package ships, in its
// reference/ and skills/*/references/, have no relative link out of their
// folder: nothing else is installed beside them.
//
//   node ci/check-doc-links.cjs [<repository root>]

"use strict";

const fs = require("fs");
const path = require("path");

// The text with every line of a fenced block or an HTML comment blanked, so
// that line numbers stay those of the file.
function withoutBlocks(text) {
  let fence = null;
  let comment = false;
  return text.split(/\r?\n/).map((line) => {
    if (fence) {
      const close = line.match(/^[\s>]*(`{3,}|~{3,})\s*$/);
      if (close && close[1][0] === fence[0] && close[1].length >= fence.length) fence = null;
      return "";
    }
    let rest = line;
    if (comment) {
      const end = rest.indexOf("-->");
      if (end < 0) return "";
      comment = false;
      rest = rest.slice(end + 3);
    }
    const open = rest.match(/^[\s>]*(?:(?:[-*+]|\d+\.)\s+)?(`{3,}(?=[^`]*$)|~{3,})/);
    if (open) {
      fence = open[1];
      return "";
    }
    // A code span may show `<!--`; only one outside code opens a comment.
    rest = rest.replace(/(`+)[\s\S]*?\1|<!--[\s\S]*?-->/g, (found, ticks) => (ticks ? found : ""));
    const start = rest.replace(/(`+)[\s\S]*?\1/g, (span) => " ".repeat(span.length)).indexOf("<!--");
    if (start >= 0) {
      comment = true;
      rest = rest.slice(0, start);
    }
    return rest;
  });
}

// The anchor GitHub gives a heading: its text in lower case, without
// punctuation, each space a hyphen.
function slug(heading) {
  return heading
    .replace(/!?\[([^\]]*)\](?:\([^)]*\)|\[[^\]]*\])/g, "$1")
    .replace(/(`+)([\s\S]*?)\1|<[^>]*>/g, (_, ticks, code) => (ticks ? code : ""))
    .replace(/(^|\W)(_+)(?=\S)([\s\S]*?\S)\2(?!\w)/g, "$1$3")
    .trim()
    .toLowerCase()
    .replace(/[^\p{L}\p{M}\p{N}\p{Pc}\- ]/gu, "")
    .replace(/ /g, "-");
}

function anchors(file) {
  const lines = withoutBlocks(fs.readFileSync(file, "utf8"));
  const found = new Set();
  const add = (heading) => {
    const base = slug(heading);
    let name = base;
    for (let n = 1; found.has(name); n++) name = `${base}-${n}`;
    found.add(name);
  };
  lines.forEach((line, i) => {
    const atx = line.match(/^ {0,3}#{1,6}[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$/);
    if (atx) add(atx[1]);
    else if (/^ {0,3}(=+|-+)[ \t]*$/.test(line) && /^ {0,3}[^\s#>|*+-]/.test(lines[i - 1] ?? "")) {
      add(lines[i - 1]);
    }
    for (const id of line.matchAll(/<[^>]*?\s(?:id|name)=["']([^"']+)["']/g)) found.add(id[1]);
  });
  return found;
}

// Every link target of a line: `[text](target)`, `![alt](target)`, a
// `[label]: target` definition and the `href` or `src` of an HTML tag.
function targets(line) {
  const text = line.replace(/(`+)[\s\S]*?\1/g, "``");
  const found = [];
  for (const m of text.matchAll(/\]\(\s*(<[^>]*>|(?:[^()\s]|\([^()\s]*\))+)/g)) found.push(m[1]);
  const definition = text.match(/^ {0,3}\[[^\]^]+\]:\s*(<[^>]*>|\S+)/);
  if (definition) found.push(definition[1]);
  for (const m of text.matchAll(/<[^>]*?\s(?:href|src)=["']([^"']*)["']/g)) found.push(m[1]);
  return found.map((target) => target.replace(/^<|>$/g, ""));
}

function decode(part) {
  try {
    return decodeURIComponent(part);
  } catch {
    return part;
  }
}

// Whether the path exists with exactly this spelling: GitHub and the site tell
// upper from lower case, the file system of the machine may not.
function exists(root, file) {
  let dir = root;
  for (const part of path.relative(root, file).split(path.sep)) {
    if (part === "") continue;
    if (!fs.existsSync(dir) || !fs.statSync(dir).isDirectory()) return false;
    if (!fs.readdirSync(dir).includes(part)) return false;
    dir = path.join(dir, part);
  }
  return true;
}

function problem(root, file, target) {
  if (/^([a-z][a-z0-9+.-]*:|\/\/)/i.test(target)) return null;
  const hash = target.indexOf("#");
  const name = decode((hash < 0 ? target : target.slice(0, hash)).split("?")[0]);
  const fragment = hash < 0 ? "" : decode(target.slice(hash + 1));
  const full = name === "" ? file : path.resolve(path.dirname(file), name);
  if (name.startsWith("/") || path.relative(root, full).startsWith("..")) {
    return `${target}: not a relative link inside the repository`;
  }
  if (!exists(root, full)) return `${target}: no such file`;
  if (fragment && full.endsWith(".md") && !anchors(full).has(fragment)) {
    return `${target}: no such heading`;
  }
  return null;
}

function markdownUnder(dir) {
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) return markdownUnder(full);
    return entry.name.endsWith(".md") ? [full] : [];
  });
}

// The pages of a section that its SUMMARY.md has no link to.
function unlisted(dir) {
  const summary = path.join(dir, "SUMMARY.md");
  const listed = new Set([summary]);
  if (fs.existsSync(summary)) {
    for (const line of withoutBlocks(fs.readFileSync(summary, "utf8"))) {
      for (const target of targets(line)) {
        listed.add(path.resolve(dir, decode(target.split("#")[0])));
      }
    }
  }
  return markdownUnder(dir).filter((file) => !listed.has(file)).sort();
}

const root = path.resolve(process.argv[2] ?? path.join(__dirname, ".."));
const files = ["README.md", path.join("synapse_desktop", "README.md")]
  .map((name) => path.join(root, name))
  .filter((file) => fs.existsSync(file))
  .concat(markdownUnder(path.join(root, "docs")).sort());

let bad = 0;
for (const file of files) {
  withoutBlocks(fs.readFileSync(file, "utf8")).forEach((line, i) => {
    for (const target of targets(line)) {
      const found = problem(root, file, target);
      if (!found) continue;
      console.error(`${path.relative(root, file)}:${i + 1}: ${found}`);
      bad++;
    }
  });
}
for (const section of ["user", "cli", "developer"]) {
  const dir = path.join(root, "docs", section);
  for (const file of unlisted(dir)) {
    console.error(`${path.relative(root, file)}: not listed in docs/${section}/SUMMARY.md`);
    bad++;
  }
}
// The folders of the pages a package ships.
function shipped() {
  const inside = (dir) => (fs.existsSync(dir) ? fs.readdirSync(dir) : []);
  const packages = path.join(root, "packages");
  return inside(packages).flatMap((name) => {
    const skills = path.join(packages, name, "skills");
    return [path.join(packages, name, "reference")].concat(
      inside(skills).map((skill) => path.join(skills, skill, "references")),
    );
  });
}

for (const file of shipped().flatMap(markdownUnder).sort()) {
  withoutBlocks(fs.readFileSync(file, "utf8")).forEach((line, i) => {
    for (const target of targets(line)) {
      if (!target.startsWith("../")) continue;
      console.error(`${path.relative(root, file)}:${i + 1}: ${target}: leaves the shipped folder`);
      bad++;
    }
  });
}
if (files.length === 0) {
  console.error(`no documentation found under ${root}`);
  process.exit(2);
}
if (bad === 0) console.log(`doc links ok: ${files.length} files`);
process.exit(bad === 0 ? 0 : 1);
