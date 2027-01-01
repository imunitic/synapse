"use strict";

// Runs synapse-setup.cjs against a stand-in for the platform package's binary,
// and checks what the binary is given: the arguments, and the folder of this
// package as the content to install. What `configure` does with them is tested
// in the Ada suite and by ci/package.sh against the real binary.
//
//   node --test ci/*.test.cjs

const assert = require("node:assert");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");

const { copyHarnessAssets } = require("./copy-harness-assets.cjs");

const REPO = path.join(__dirname, "..");
const PKG = path.join(REPO, "packages", "synapse");
const SETUP = path.join(PKG, "bin", "synapse-setup.cjs");

// A platform package, found through NODE_PATH, whose binary prints what it was run with.
function standIn(exitCode) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "synapse-setup-"));
  const pkg = path.join(root, "node_modules", "@imunitic", `synapse-${process.platform}-${process.arch}`);
  fs.mkdirSync(path.join(pkg, "bin"), { recursive: true });
  fs.writeFileSync(path.join(pkg, "package.json"), JSON.stringify({ name: "stand-in", version: "0.0.0" }));
  const bin = path.join(pkg, "bin", "synapse");
  fs.writeFileSync(bin, `#!/bin/sh\necho "args: $*"\necho "root: $SYNAPSE_CONTENT_ROOT"\nexit ${exitCode}\n`, { mode: 0o755 });
  return { root, nodePath: path.join(root, "node_modules") };
}

function setup(args, nodePath) {
  return spawnSync("node", [SETUP, ...args], {
    encoding: "utf8",
    env: { ...process.env, NODE_PATH: nodePath, SYNAPSE_CONTENT_ROOT: "/not/this" },
  });
}

test("configure runs the binary with the arguments and this package's folder", { skip: process.platform === "win32" }, () => {
  const { root, nodePath } = standIn(0);
  try {
    const result = setup(["configure", "opencode"], nodePath);
    assert.strictEqual(result.status, 0, result.stderr);
    assert.ok(result.stdout.includes("args: configure opencode"), result.stdout);
    assert.ok(result.stdout.includes(`root: ${PKG}`), result.stdout);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("the exit code of the binary is the exit code of the setup", { skip: process.platform === "win32" }, () => {
  const { root, nodePath } = standIn(3);
  try {
    assert.strictEqual(setup(["configure", "claude"], nodePath).status, 3);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test("anything but configure is a usage error and runs nothing", () => {
  const result = setup(["install", "claude"], "/nowhere");
  assert.strictEqual(result.status, 2);
  assert.ok(result.stderr.includes("usage: synapse-setup configure <harness>"), result.stderr);
});

test("a platform without the binary says so", () => {
  const result = setup(["configure", "claude"], "/nowhere");
  assert.strictEqual(result.status, 1);
  assert.ok(result.stderr.includes("isn't installed for this platform"), result.stderr);
});

// Every file under `dir`, by its path from there, with its text.
function tree(dir) {
  const files = {};
  for (const entry of fs.readdirSync(dir, { recursive: true, withFileTypes: true })) {
    if (!entry.isFile()) continue;
    const file = path.join(entry.parentPath, entry.name);
    files[path.relative(dir, file).split(path.sep).join("/")] = fs.readFileSync(file, "utf8");
  }
  return files;
}

test("the package ships what the binary installs", () => {
  copyHarnessAssets(REPO);
  for (const file of ["skills", "harness/claude/hooks.json", "harness/codex/hooks.json", "harness/opencode/plugin/synapse.js", "synapse.conf.template"]) {
    assert.ok(fs.existsSync(path.join(PKG, file)), `${file} is shipped`);
  }
});

test("the package's harness files are the assets of each harness and nothing else", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "synapse-assets-"));
  try {
    const put = (file, text) => {
      fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
      fs.writeFileSync(path.join(root, file), text);
    };
    put("harness/gadget/assets/plugin/hook.js", "plugin");
    put("harness/gadget/tests/payload.json", "fixture");
    put("harness/registry/registry.ads", "code");
    put("packages/synapse/harness/widget/hooks.json", "stale");
    copyHarnessAssets(root);
    assert.deepStrictEqual(tree(path.join(root, "packages", "synapse", "harness")), {
      "gadget/plugin/hook.js": "plugin",
    });
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }

  copyHarnessAssets(REPO);
  const assets = {};
  for (const name of ["claude", "codex", "opencode"]) {
    for (const [file, text] of Object.entries(tree(path.join(REPO, "harness", name, "assets")))) {
      assets[`${name}/${file}`] = text;
    }
  }
  assert.deepStrictEqual(tree(path.join(PKG, "harness")), assets);
});
