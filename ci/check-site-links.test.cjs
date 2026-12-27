"use strict";

// Runs check-site-links.cjs on small sites and checks what it reports.
//
//   node --test ci/*.test.cjs

const assert = require("node:assert");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");

// Checks a site given as { "<path>": "<content>" }.
function check(files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "site-links-"));
  for (const [name, content] of Object.entries(files)) {
    const file = path.join(root, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content);
  }
  try {
    return spawnSync("node", [path.join(__dirname, "check-site-links.cjs"), root], {
      encoding: "utf8",
    });
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

test("links between pages, to anchors, folders and web addresses pass", () => {
  const result = check({
    "index.html": [
      '<a href="user/">user</a> <a href="user/page.html?x=1#a-heading">page</a>',
      '<a href="https://example.com/gone">web</a> <a href="#top">top</a><h1 id="top">Top</h1>',
      '<!-- <a href="gone.html"> --><script>document.write(\'<a href="gone.html">\')</script>',
      '<pre>&lt;a href="gone.html"&gt;</pre>',
    ].join("\n"),
    "user/index.html": '<a href="../index.html#top">up</a><img src="img/a%20b.png" alt="x > y">',
    "user/page.html": '<h2 id="a-heading">A heading</h2><script src="../index.html"></script>',
    "user/img/a b.png": "",
    "404.html": '<base href="/widget/"><a href="user/page.html">page</a>',
  });
  assert.strictEqual(result.status, 0, result.stderr);
});

test("a link to a page that is not there fails", () => {
  const result = check({ "user/index.html": '<a href="README.html">gone</a>' });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /user\/index\.html: README\.html: no such file/);
});

test("a missing anchor, a missing image and a file name in the wrong case fail", () => {
  const result = check({
    "index.html": '<a href="page.html#gone">a</a><img src="gone.png"><a href="Page.html">c</a>',
    "page.html": "<h1>Page</h1>",
  });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /page\.html#gone: no such anchor/);
  assert.match(result.stderr, /gone\.png: no such file/);
  assert.match(result.stderr, /Page\.html: no such file/);
});

test("an absolute link and one out of the site fail", () => {
  const result = check({ "index.html": '<a href="/page.html">a</a><a href="../page.html">b</a>' });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /\/page\.html: not a relative link/);
  assert.match(result.stderr, /\.\.\/page\.html: leads out of the site/);
});

test("an id that is percent-encoded and a range of lines that are there pass", () => {
  const result = check({
    "index.html": [
      '<a href="#impl-From%3CT%3E">a</a><h3 id="impl-From%3CT%3E">From</h3>',
      "<a href=source.html#1-2>b</a>",
    ].join("\n"),
    "source.html": "<a href=#1 id=1>1</a><a href=#2 id=2>2</a>",
  });
  assert.strictEqual(result.status, 0, result.stderr);
});

test("a range of lines that ends past the last line fails", () => {
  const result = check({
    "index.html": '<a href="source.html#1-3">a</a>',
    "source.html": "<a id=1>1</a><a id=2>2</a>",
  });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /source\.html#1-3: no such anchor/);
});

test("a decorated API page links its styles, its switches and the site from where it lies", () => {
  const site = fs.mkdtempSync(path.join(os.tmpdir(), "site-api-"));
  const reference = path.join(site, "developer/api/rust");
  const put = (name, content) => {
    const file = path.join(site, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content);
  };
  for (const page of ["index", "user/index", "cli/index", "developer/index"]) {
    put(`${page}.html`, "");
  }
  put("logo.svg", "");
  put("developer/api/rust/reference.css", "");
  put("developer/api/rust/api.js", "");
  put("developer/api/rust/item/page.html", '<head></head><body class="x"><p>text</p></body>');
  put("developer/api/rust/forward.html", "<meta charset=utf-8>");
  try {
    const run = (script, ...args) =>
      spawnSync("node", [path.join(__dirname, script), ...args], { encoding: "utf8" });
    const decorated = run("../docs/api/decorate.cjs", site, reference);
    assert.strictEqual(decorated.status, 0, decorated.stderr);
    const page = fs.readFileSync(path.join(reference, "item/page.html"), "utf8");
    assert.match(page, /<body class="x"><header class="topbar">/);
    assert.match(
      page,
      /href="\.\.\/reference\.css"><script src="\.\.\/api\.js"><\/script><\/head>/,
    );
    assert.strictEqual(
      fs.readFileSync(path.join(reference, "forward.html"), "utf8"),
      "<meta charset=utf-8>",
    );
    const checked = run("check-site-links.cjs", site);
    assert.strictEqual(checked.status, 0, checked.stderr);
  } finally {
    fs.rmSync(site, { recursive: true, force: true });
  }
});
