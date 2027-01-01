#!/usr/bin/env node
// Refuses a reference to a concrete harness from outside its folder and the
// registry. A harness is a folder of harness/ other than registry/. A
// reference is the Ada name `Synapse.Harness.<Name>`, a TypeScript import of
// synapse_desktop/server/harness/<name>/, or the Rust path `harness::<name>`.
// Tests outside a harness's folders may name any harness.
//
//   node ci/check-harness-boundaries.cjs [<repository root>]

"use strict";

const fs = require("node:fs");
const path = require("node:path");

const SERVER = "synapse_desktop/server/harness/";
const RUST = "synapse_desktop/src-tauri/src/harness/";
const ROOTS = ["harness", "synapse", "synapse_cli", "synapse_pipeline", "synapse_desktop", "tests", "tools"];
const SKIPPED = new Set(["node_modules", "target", "obj", "alire", "dist"]);

// The harness a file belongs to, by the folder it is in.
function ownerOf(file, names) {
  return names.find(
    (name) =>
      file.startsWith(`harness/${name}/`) ||
      file.startsWith(`${SERVER}${name}/`) ||
      file.startsWith(`${RUST}${name}/`) ||
      file === `${RUST}${name}.rs`,
  );
}

// Whether a file outside every harness folder may name any harness.
function namesAny(file) {
  return (
    file.startsWith("harness/registry/") ||
    file === `${SERVER}registry.ts` ||
    file === `${RUST}mod.rs` ||
    file.startsWith("tests/") ||
    file.startsWith("synapse_desktop/src-tauri/tests/") ||
    file.startsWith("synapse_desktop/e2e/") ||
    /\.test\.tsx?$/.test(file)
  );
}

// The text with what matches blanked, so that offsets and lines stay those of
// the file.
const blanked = (text, pattern) => text.replace(pattern, (found) => found.replace(/[^\n]/g, " "));

function adaReferences(text, names) {
  const code = blanked(text, /--[^\n]*|"(?:""|[^"\n])*"|'[^\n]'/g);
  const pattern = new RegExp(`\\bSynapse\\s*\\.\\s*Harness\\s*\\.\\s*(${names.join("|")})\\b`, "gi");
  return [...code.matchAll(pattern)].map((m) => ({ name: m[1].toLowerCase(), at: m.index }));
}

// The first segment of each item of the `{...}` group that opens at `open`.
function groupHeads(code, open) {
  const heads = [];
  let depth = 0;
  for (let i = open; i < code.length; i++) {
    if (code[i] === "{") depth++;
    else if (code[i] === "}") depth--;
    if (depth === 0) break;
    if (depth === 1 && (code[i] === "{" || code[i] === ",")) {
      const head = code.slice(i + 1).match(/^\s*(\w+)/);
      if (head) heads.push({ name: head[1], at: i + 1 + head[0].length - head[1].length });
    }
  }
  return heads;
}

// Inside src/harness/, `super::<name>` and `self::<name>` reach a harness too.
function rustReferences(text, names, file) {
  const code = blanked(
    text,
    /\/\/[^\n]*|\/\*[\s\S]*?\*\/|\br(#*)"[\s\S]*?"\1|"(?:\\[\s\S]|[^"\\])*"|'(?:\\.|[^\\'\n])'/g,
  );
  const prefix = file.startsWith(RUST) ? "(?:harness|super|self)" : "harness";
  const pattern = new RegExp(`\\b(?:${prefix}\\s*::\\s*)+(?:(\\w+)|\\{)`, "g");
  return [...code.matchAll(pattern)]
    .flatMap((m) => (m[1] ? [{ name: m[1], at: m.index }] : groupHeads(code, m.index + m[0].length - 1)))
    .filter((found) => names.includes(found.name));
}

function typeScriptReferences(text, names, file) {
  const code = blanked(text, /^[ \t]*(?:\/\/|\/?\*)[^\n]*/gm);
  const pattern = /(?:\bfrom|\bimport|\brequire|\bmock)\s*\(?\s*(['"])(\.[^'"\n]*)\1/g;
  return [...code.matchAll(pattern)].flatMap((m) => {
    const target = path.posix.join(path.posix.dirname(file), m[2]);
    const name = names.find((n) => `${target}/`.startsWith(`${SERVER}${n}/`));
    return name ? [{ name, at: m.index }] : [];
  });
}

function referencesOf(file) {
  if (/\.ad[sb]$/.test(file)) return adaReferences;
  if (file.endsWith(".rs")) return rustReferences;
  if (/\.(?:[cm]?[jt]s|[jt]sx)$/.test(file)) return typeScriptReferences;
  return null;
}

function filesUnder(root, dir) {
  const full = path.join(root, dir);
  if (!fs.existsSync(full)) return [];
  return fs.readdirSync(full, { withFileTypes: true }).flatMap((entry) => {
    const name = `${dir}/${entry.name}`;
    if (!entry.isDirectory()) return [name];
    return SKIPPED.has(entry.name) || entry.name.startsWith(".") ? [] : filesUnder(root, name);
  });
}

const root = path.resolve(process.argv[2] ?? path.join(__dirname, ".."));
const harnessDir = path.join(root, "harness");
const names = fs.existsSync(harnessDir)
  ? fs
      .readdirSync(harnessDir, { withFileTypes: true })
      .filter((entry) => entry.isDirectory() && entry.name !== "registry")
      .map((entry) => entry.name)
  : [];
if (names.length === 0) {
  console.error(`no harness found under ${root}`);
  process.exit(2);
}

let bad = 0;
const files = ROOTS.flatMap((dir) => filesUnder(root, dir)).sort();
for (const file of files) {
  const references = referencesOf(file);
  if (!references) continue;
  const owner = ownerOf(file, names);
  if (!owner && namesAny(file)) continue;
  const text = fs.readFileSync(path.join(root, file), "utf8");
  for (const { name, at } of references(text, names, file)) {
    if (name === owner) continue;
    const line = text.slice(0, at).split("\n").length;
    console.error(`${file}:${line}: refers to the ${name} harness from outside its folder and the registry`);
    bad++;
  }
}
if (bad === 0) console.log(`harness boundaries ok: ${names.join(", ")}`);
process.exit(bad === 0 ? 0 : 1);
