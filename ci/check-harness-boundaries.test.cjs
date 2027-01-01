"use strict";

// Runs check-harness-boundaries.cjs on small trees and checks what it reports.
//
//   node --test ci/*.test.cjs

const assert = require("node:assert");
const { spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");

const SERVER = "synapse_desktop/server";
const RUST = "synapse_desktop/src-tauri/src";

// Checks a tree with the harnesses alpha and beta, given as
// { "<path>": "<content>" }.
function check(files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "boundaries-"));
  const tree = { "harness/alpha/assets/a": "", "harness/beta/assets/b": "", ...files };
  for (const [name, content] of Object.entries(tree)) {
    const file = path.join(root, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content);
  }
  try {
    return spawnSync("node", [path.join(__dirname, "check-harness-boundaries.cjs"), root], {
      encoding: "utf8",
    });
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

function refused(files, where, name) {
  const result = check(files);
  assert.strictEqual(result.status, 1, result.stdout + result.stderr);
  const expected = `${where}: refers to the ${name} harness from outside its folder and the registry`;
  assert.deepStrictEqual(result.stderr.trim().split("\n"), [expected]);
}

function allowed(files) {
  const result = check(files);
  assert.strictEqual(result.status, 0, result.stderr);
}

test("Ada: a with clause outside the harness is refused", () => {
  refused(
    { "synapse_cli/src/a.adb": "with Ada.Text_IO;\nwith Synapse.Harness.Alpha.Dialects;\n" },
    "synapse_cli/src/a.adb:2",
    "alpha",
  );
});

test("Ada: a qualified name in any case, split over lines, is refused", () => {
  refused(
    { "synapse/src/a.ads": "X : constant := synapse.HARNESS.\n   beta.Value;\n" },
    "synapse/src/a.ads:1",
    "beta",
  );
});

test("Ada: the harness, the registry and the tests are allowed", () => {
  allowed({
    "harness/alpha/core/a.adb": "with Synapse.Harness.Alpha.Dialects;\n",
    "harness/registry/core/r.adb": "with Synapse.Harness.Alpha;\nwith Synapse.Harness.Beta;\n",
    "tests/unit/src/s.adb": "with Synapse.Harness.Beta.Dialects.Tests;\n",
    "synapse/src/c.ads": '--  see Synapse.Harness.Alpha\nS : String := "Synapse.Harness.Beta";\n',
    "synapse/obj/b.adb": "with Synapse.Harness.Alpha;\n",
  });
});

test("TypeScript: an import of a harness from outside is refused", () => {
  refused(
    { [`${SERVER}/calls.ts`]: "import {\n  a,\n} from './harness/alpha/history.ts'\n" },
    `${SERVER}/calls.ts:3`,
    "alpha",
  );
});

test("TypeScript: a dynamic import of a harness from outside is refused", () => {
  refused(
    { "synapse_desktop/scripts/s.ts": "await import('../server/harness/beta/usage.ts')\n" },
    "synapse_desktop/scripts/s.ts:1",
    "beta",
  );
});

test("TypeScript: the harness, the registry and the tests are allowed", () => {
  allowed({
    [`${SERVER}/harness/registry.ts`]: "import { a } from './alpha/history.ts'\n",
    [`${SERVER}/harness/alpha/launch.ts`]: "import { a } from './history.ts'\nimport type { P } from '../parts.ts'\n",
    [`${SERVER}/usage.test.ts`]: "import { a } from './harness/beta/usage.ts'\n",
    [`${SERVER}/other.ts`]: "// import { a } from './harness/alpha/history.ts'\nimport { l } from './harness/registry.ts'\n",
  });
});

test("Rust: a harness path outside the harness is refused", () => {
  refused(
    { [`${RUST}/transcripts.rs`]: "use crate::harness::alpha::history::file;\n" },
    `${RUST}/transcripts.rs:1`,
    "alpha",
  );
});

test("Rust: a harness inside a use group is refused", () => {
  refused(
    { [`${RUST}/host.rs`]: "use crate::harness::{\n    parse_list,\n    beta::{history, usage},\n};\n" },
    `${RUST}/host.rs:3`,
    "beta",
  );
});

test("Rust: the harness, the registry and the tests are allowed", () => {
  allowed({
    [`${RUST}/harness/mod.rs`]: "pub mod alpha;\nuse self::beta::history;\n",
    [`${RUST}/harness/alpha/launch.rs`]: "use crate::harness::alpha::history;\nuse super::super::parts::P;\n",
    [`${RUST}/inject.rs`]: "// harness::alpha\nuse crate::harness::{set_up_session, Synapse};\n",
    "synapse_desktop/src-tauri/tests/t.rs": "use synapse_desktop_lib::harness::beta::usage;\n",
  });
});

test("one harness referring to another is refused in each language", () => {
  refused(
    { "harness/alpha/core/a.adb": "with Synapse.Harness.Beta.Dialects;\n" },
    "harness/alpha/core/a.adb:1",
    "beta",
  );
  refused(
    { [`${SERVER}/harness/alpha/launch.ts`]: "import { b } from '../beta/launch.ts'\n" },
    `${SERVER}/harness/alpha/launch.ts:1`,
    "beta",
  );
  refused(
    { [`${RUST}/harness/alpha/launch.rs`]: "use super::super::beta::launch;\n" },
    `${RUST}/harness/alpha/launch.rs:1`,
    "beta",
  );
});

test("a tree with no harness is not passed", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "boundaries-"));
  const result = spawnSync("node", [path.join(__dirname, "check-harness-boundaries.cjs"), root]);
  fs.rmSync(root, { recursive: true, force: true });
  assert.strictEqual(result.status, 2);
});
