"use strict";

// Runs check-doc-links.cjs on small trees and checks what it reports.
//
//   node --test ci/*.test.cjs

const assert = require("node:assert");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");

// Checks a tree given as { "<path>": "<content>" }.
function check(files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "doc-links-"));
  for (const [name, content] of Object.entries(files)) {
    const file = path.join(root, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content);
  }
  try {
    return spawnSync("node", [path.join(__dirname, "check-doc-links.cjs"), root], {
      encoding: "utf8",
    });
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

test("good relative links, images and anchors pass", () => {
  const result = check({
    "README.md": [
      "[page](docs/a/page.md#the-widget_name-flag-a--b) and ![logo](docs/logo.svg)",
      '<img src="docs/logo.svg" alt="logo"> [folder](docs/a/) [here](#top)',
      "[reference]: docs/a/page.md",
      "# Top",
    ].join("\n"),
    "docs/a/page.md": "## The `widget_name` flag: a & b\n",
    "docs/logo.svg": "<svg/>",
  });
  assert.strictEqual(result.status, 0, result.stderr);
});

test("a missing file is reported with its file and line", () => {
  const result = check({ "docs/page.md": "Title\n\nSee [gone](gone.md).\n" });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /docs[/\\]page\.md:3: gone\.md: no such file/);
});

test("a missing image is reported", () => {
  const result = check({ "synapse_desktop/README.md": "![shot](img/shot.png)\n" });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /img\/shot\.png: no such file/);
});

test("a file name in the wrong case is missing", () => {
  const result = check({ "docs/a.md": "[b](B.md)\n", "docs/b.md": "" });
  assert.strictEqual(result.status, 1);
});

test("a missing anchor is reported, in the same file and in another", () => {
  const result = check({
    "docs/a.md": "# One\n\n[x](#two)\n[y](b.md#one)\n",
    "docs/b.md": "# Other\n",
  });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /a\.md:3: #two: no such heading/);
  assert.match(result.stderr, /a\.md:4: b\.md#one: no such heading/);
});

test("a repeated heading takes a numbered anchor", () => {
  assert.strictEqual(check({ "docs/a.md": "# Set\n## Set\n[x](#set-1)\n" }).status, 0);
  assert.strictEqual(check({ "docs/a.md": "# Set\n[x](#set-1)\n" }).status, 1);
});

test("a heading inside a code fence gives no anchor", () => {
  const result = check({ "docs/a.md": "```\n# Hidden\n```\n\n[x](#hidden)\n" });
  assert.strictEqual(result.status, 1);
});

test("links in code, in comments and to the web are skipped", () => {
  const result = check({
    "docs/a.md": [
      "```sh",
      "[in a fence](gone.md)",
      "```",
      "  ~~~~",
      "[in a longer fence](gone.md)",
      "~~~",
      "  ~~~~",
      "An `[inline](gone.md)` span.",
      "<!-- [commented](gone.md)",
      "[still](gone.md) -->",
      "[web](https://example.com/gone.md) <mailto:a@example.com> [m](mailto:a@example.com)",
    ].join("\n"),
  });
  assert.strictEqual(result.status, 0, result.stderr);
});

test("a link after a code fence or a comment is still checked", () => {
  const result = check({ "docs/a.md": "```\n```\n`<!--`\n[x](gone.md)\n" });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /a\.md:4:/);
});

test("a page of a section that its SUMMARY.md does not list is reported", () => {
  const listed = {
    "docs/user/SUMMARY.md": "[Index](README.md)\n\n- [A](a.md)\n  - [B](deep/b.md#b)\n",
    "docs/user/README.md": "",
    "docs/user/a.md": "",
    "docs/user/deep/b.md": "# B\n",
  };
  assert.strictEqual(check(listed).status, 0);
  const result = check({
    ...listed,
    "docs/user/c.md": "",
    "docs/user/d.md": "<!-- [D](d.md) -->\n",
    "docs/cli/e.md": "",
  });
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /docs[/\\]user[/\\]c\.md: not listed in docs\/user\/SUMMARY\.md/);
  assert.match(result.stderr, /d\.md: not listed/);
  assert.match(result.stderr, /e\.md: not listed in docs\/cli\/SUMMARY\.md/);
  assert.doesNotMatch(result.stderr, /[ab]\.md: not listed/);
});

test("a shipped page with a relative link out of its folder fails", () => {
  const page = "[other](other.md) [web](https://example.com/) [out](../developer/page.md)\n";
  const result = check({
    "README.md": "# Top\n",
    "packages/widget/reference/page.md": page,
    "packages/widget/skills/gadget/references/page.md": page,
  });
  assert.strictEqual(result.status, 1, result.stdout + result.stderr);
  assert.deepStrictEqual(result.stderr.trim().split("\n"), [
    "packages/widget/reference/page.md:1: ../developer/page.md: leaves the shipped folder",
    "packages/widget/skills/gadget/references/page.md:1: ../developer/page.md: leaves the shipped folder",
  ]);
});
