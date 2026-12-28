"use strict";

// Runs validate-skills.sh on a good and a bad skill directory. Skipped where
// the validator is not installed, so that the tests need no network.
//
//   node --test ci/*.test.cjs

const assert = require("node:assert");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");

const SCRIPT = path.join(__dirname, "validate-skills.sh");
const commit = fs.readFileSync(SCRIPT, "utf8").match(/^commit=([0-9a-f]{40})$/m)[1];
const installed = fs.existsSync(path.join(__dirname, "..", ".skills-ref", commit, "bin", "skills-ref"));
const skip = installed ? false : "skills-ref is not installed; run ci/validate-skills.sh on a skill first";

// Validates one directory per [name, frontmatter] pair, in the order given.
function validate(...skills) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "validate-skills-"));
  const dirs = skills.map(([name, frontmatter]) => {
    const dir = path.join(root, name);
    fs.mkdirSync(dir);
    fs.writeFileSync(path.join(dir, "SKILL.md"), `---\n${frontmatter}\n---\n\nBody\n`);
    return dir;
  });
  try {
    return spawnSync(SCRIPT, dirs, { encoding: "utf8" });
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

test("a skill in the specification's shape passes", { skip }, () => {
  const result = validate(["demo", "name: demo\ndescription: Does a thing."]);
  assert.strictEqual(result.status, 0, result.stderr);
});

test("a field the specification does not define fails", { skip }, () => {
  const result = validate(["demo", "name: demo\ndescription: Does a thing.\nmodel: any"]);
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /Unexpected fields in frontmatter: model/);
});

test("a bad skill fails the run when a good one follows it", { skip }, () => {
  const result = validate(
    ["demo", "name: other\ndescription: Does a thing."],
    ["widget", "name: widget\ndescription: Does a thing."],
  );
  assert.strictEqual(result.status, 1);
  assert.match(result.stderr, /must match skill name 'other'/);
});
