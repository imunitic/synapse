#!/usr/bin/env node
// Writes harness/<name>/assets/ to packages/synapse/harness/<name>/, the layout
// the package ships and `synapse configure` reads. The target is replaced, so a
// file gone from the assets is gone from it too.
//
//   node ci/copy-harness-assets.cjs

"use strict";

const fs = require("node:fs");
const path = require("node:path");

function copyHarnessAssets(repo) {
  const source = path.join(repo, "harness");
  const target = path.join(repo, "packages", "synapse", "harness");
  fs.rmSync(target, { recursive: true, force: true });
  for (const name of fs.readdirSync(source)) {
    const assets = path.join(source, name, "assets");
    if (fs.existsSync(assets)) fs.cpSync(assets, path.join(target, name), { recursive: true });
  }
}

module.exports = { copyHarnessAssets };

if (require.main === module) copyHarnessAssets(path.resolve(__dirname, ".."));
