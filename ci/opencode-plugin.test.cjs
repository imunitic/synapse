"use strict";

// Runs the OpenCode plugin against a stand-in for `synapse-hook` and a fake
// plugin context, and checks what the hook is given and where its answer goes.
// The events are the sample payloads recorded from OpenCode 2.5.1.
//
//   node --test ci/opencode-plugin.test.cjs

const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { pathToFileURL } = require("node:url");
const { after, beforeEach, test: nodeTest } = require("node:test");

const PLUGIN = path.join(__dirname, "..", "packages", "synapse", "harness", "opencode", "plugin", "synapse.js");
const SAMPLES = path.join(__dirname, "..", "tests", "unit", "fixtures", "brain", "hooks");
const DIRECTORY = path.resolve("/work/project");

// The stand-in is a script with a `#!` line, which Windows does not start.
const test = (name, run) => nodeTest(name, { skip: process.platform === "win32" }, run);

const root = fs.mkdtempSync(path.join(os.tmpdir(), "synapse-opencode-"));
const hook = path.join(root, "synapse-hook");
const log = path.join(root, "calls.jsonl");
const answers = path.join(root, "answers.json");
// Logs its arguments and input, and prints the answer set for that hook.
fs.writeFileSync(
  hook,
  `#!${process.execPath}
const fs = require("node:fs");
const args = process.argv.slice(2);
const payload = JSON.parse(fs.readFileSync(0, "utf8"));
fs.appendFileSync(${JSON.stringify(log)}, JSON.stringify({ args, payload }) + "\\n");
const answer = JSON.parse(fs.readFileSync(${JSON.stringify(answers)}, "utf8"))[args[0]];
if (answer) process.stdout.write(answer.out ?? "");
process.exitCode = answer?.status ?? 0;
`,
  { mode: 0o755 },
);
process.env.SYNAPSE_HOOK_BIN = hook;
after(() => fs.rmSync(root, { recursive: true, force: true }));

const says = (additionalContext) => ({ out: JSON.stringify({ hookSpecificOutput: { additionalContext } }) });
const denies = (permissionDecisionReason) => ({
  out: JSON.stringify({ hookSpecificOutput: { permissionDecision: "deny", permissionDecisionReason } }),
});
const answer = (byHook) => fs.writeFileSync(answers, JSON.stringify(byHook));
const calls = (name) =>
  fs
    .readFileSync(log, "utf8")
    .split("\n")
    .filter(Boolean)
    .map((line) => JSON.parse(line))
    .filter((call) => !name || call.args[0] === name);

let sessionID;
let count = 0;
beforeEach(() => {
  // The plugin keeps what it knows of a session, so each test has its own.
  sessionID = `ses_test_${++count}`;
  fs.writeFileSync(log, "");
  answer({});
});

function sample(event) {
  const text = fs.readFileSync(path.join(SAMPLES, `opencode-${event}.json`), "utf8");
  return JSON.parse(text.replaceAll("ses_1", sessionID));
}

const load = async () => (await import(pathToFileURL(PLUGIN).href)).default;

// The plugin set up as OpenCode 2 does it. `emit` hands it an event and comes
// back when the plugin asks for the next one, so the event is dealt with.
async function start({ session = {}, history = [] } = {}) {
  const hooks = {};
  const waiting = [];
  let asked;
  let ready = new Promise((done) => (asked = done));
  const ctx = {
    location: { directory: DIRECTORY },
    session: {
      hook: async (name, run) => (hooks[name] = run),
      get: async ({ sessionID: id }) => {
        if (session === null) throw new Error("no such session");
        return { id, location: { directory: DIRECTORY }, ...session };
      },
      context: async () => history,
    },
    tool: { hook: async (name, run) => (hooks[name] = run) },
    event: {
      subscribe: () => ({
        [Symbol.asyncIterator]: () => ({
          next: () => {
            asked();
            return new Promise((give) => waiting.push(give));
          },
        }),
      }),
    },
  };
  await (await load()).setup(ctx);
  hooks.emit = async (value) => {
    await ready;
    ready = new Promise((done) => (asked = done));
    waiting.shift()({ value, done: false });
    await ready;
  };
  return hooks;
}

async function prompt(hooks, text = "Reply with the word ok.") {
  const event = sample("prompt");
  event.prompt.text = text;
  await hooks.prompt(event);
  return event.prompt.text;
}

const base = () => ({ session_id: sessionID, cwd: DIRECTORY });

test("a prompt gets the session start once, and what is known about it every time", async () => {
  answer({ "session-start": says("the start"), "prompt-context": says("the hint") });
  const hooks = await start();
  assert.strictEqual(
    await prompt(hooks),
    "Reply with the word ok.\n\n[SYNAPSE-SESSION-START]\nthe start\n\n[SYNAPSE-PROMPT-CONTEXT]\nthe hint",
  );
  assert.strictEqual(await prompt(hooks, "Again"), "Again\n\n[SYNAPSE-PROMPT-CONTEXT]\nthe hint");
  assert.deepStrictEqual(calls(), [
    { args: ["session-start", "--harness", "opencode"], payload: { ...base(), source: "startup" } },
    { args: ["prompt-context", "--harness", "opencode"], payload: { ...base(), prompt: "Reply with the word ok." } },
    { args: ["prompt-context", "--harness", "opencode"], payload: { ...base(), prompt: "Again" } },
  ]);
});

test("a session that has its start in the history does not get it again", async () => {
  answer({ "session-start": says("the start") });
  const hooks = await start({ history: [{ text: "[SYNAPSE-SESSION-START]\nthe start" }] });
  assert.strictEqual(await prompt(hooks), "Reply with the word ok.");
  assert.strictEqual(calls("session-start").length, 0);
});

test("a subagent, and a session that cannot be told, send an agent_id", async () => {
  for (const session of [{ parentID: "ses_0" }, null]) {
    fs.writeFileSync(log, "");
    const hooks = await start({ session });
    await prompt(hooks);
    await hooks["execute.before"](sample("execute.before"));
    await hooks["execute.after"](sample("execute.after"));
    assert.ok(calls().length >= 3);
    for (const call of calls()) assert.strictEqual(call.payload.agent_id, sessionID, call.args[0]);
  }
});

test("a denied command is stopped with its reason, an allowed one is not", async () => {
  const hooks = await start();
  answer({ "before-command": denies("Look first.") });
  await assert.rejects(hooks["execute.before"](sample("execute.before")), { name: "Error", message: "Look first." });
  answer({});
  await hooks["execute.before"](sample("execute.before"));
  assert.deepStrictEqual(calls()[0], {
    args: ["before-command", "--harness", "opencode"],
    payload: { ...base(), tool_input: { command: "echo hello-ok" } },
  });
});

test("only the shell tool is asked about before it runs", async () => {
  answer({ "before-command": denies("Look first.") });
  const hooks = await start();
  await hooks["execute.before"]({ ...sample("execute.before"), tool: "read", input: { path: "a.txt" } });
  assert.strictEqual(calls().length, 0);
});

test("text about a command stands at the end of its result", async () => {
  answer({ "after-command": says("the hint") });
  const hooks = await start();
  const event = sample("execute.after");
  await hooks["execute.after"](event);
  assert.deepStrictEqual(event.result.content, [
    { type: "text", text: "hello-ok\n" },
    { type: "text", text: "[SYNAPSE-AFTER-COMMAND]\nthe hint" },
  ]);
  assert.deepStrictEqual(event.result.output, sample("execute.after").result.output);
  assert.deepStrictEqual(calls(), [
    {
      args: ["after-command", "--harness", "opencode"],
      payload: {
        ...base(),
        hook_event_name: "PostToolUse",
        tool_input: { command: "echo hello-ok" },
        tool_response: { stdout: "hello-ok\n" },
      },
    },
  ]);
});

test("a command that failed is sent as an error and gets the text in its result", async () => {
  answer({ "after-command": says("the hint") });
  const hooks = await start();
  const event = sample("execute.after-failed");
  await hooks["execute.after"](event);
  assert.strictEqual(event.result.content.at(-1).text, "[SYNAPSE-AFTER-COMMAND]\nthe hint");
  const { payload } = calls()[0];
  assert.strictEqual(payload.hook_event_name, "PostToolUseFailure");
  assert.strictEqual(payload.error, "Exit code 1\nls: no-such-file: No such file or directory\n");
  assert.ok(!("tool_response" in payload));
});

test("when the shell tool itself fails the text goes into the error", async () => {
  answer({ "after-command": says("the hint") });
  const hooks = await start();
  const event = { ...sample("execute.after-error"), tool: "shell", input: { command: "sleep 9" } };
  await hooks["execute.after"](event);
  assert.strictEqual(event.error.message, "File not found: missing-file.txt\n\n[SYNAPSE-AFTER-COMMAND]\nthe hint");
  assert.strictEqual(calls()[0].payload.error, "File not found: missing-file.txt");
});

test("staleness goes into the result of an edit, with the file's whole path", async () => {
  answer({ staleness: says("the docstring is old") });
  const hooks = await start();
  const event = { ...sample("execute.after"), tool: "edit", input: { path: "src/a.adb" } };
  await hooks["execute.after"](event);
  assert.strictEqual(event.result.content.at(-1).text, "[SYNAPSE-STALENESS]\nthe docstring is old");
  assert.deepStrictEqual(calls(), [
    {
      args: ["staleness", "--harness", "opencode"],
      payload: { ...base(), tool_input: { file_path: path.join(DIRECTORY, "src", "a.adb") } },
    },
  ]);
  assert.strictEqual(await prompt(hooks), "Reply with the word ok.");
});

test("text for a result without content waits for the next prompt", async () => {
  answer({ "after-command": says("the hint") });
  const hooks = await start();
  const event = sample("execute.after");
  delete event.result.content;
  await hooks["execute.after"](event);
  assert.strictEqual(await prompt(hooks), "Reply with the word ok.\n\n[SYNAPSE-AFTER-COMMAND]\nthe hint");
  assert.strictEqual(await prompt(hooks), "Reply with the word ok.");
});

test("the reminder is asked for once per turn and goes with the next prompt", async () => {
  answer({ "stop-nudge": says("worth a note?") });
  const hooks = await start();
  await hooks.emit({ type: "session.idle", data: { sessionID } });
  await hooks.emit(sample("session.execution.succeeded"));
  assert.deepStrictEqual(calls(), [{ args: ["stop-nudge", "--harness", "opencode"], payload: base() }]);
  assert.strictEqual(await prompt(hooks), "Reply with the word ok.\n\n[SYNAPSE-STOP-NUDGE]\nworth a note?");
  assert.strictEqual(await prompt(hooks), "Reply with the word ok.");
});

test("the end of a turn in another directory is left to the plugin there", async () => {
  const hooks = await start({ session: { location: { directory: path.resolve("/work/other") } } });
  await hooks.emit(sample("session.execution.succeeded"));
  assert.strictEqual(calls().length, 0);
});

test("a compacted session gets its start again with the next prompt", async () => {
  answer({ "session-start": says("the start") });
  const hooks = await start();
  await prompt(hooks);
  await hooks.emit(sample("session.compaction.ended"));
  assert.deepStrictEqual(calls("session-start").at(-1).payload, { ...base(), source: "compact" });
  assert.strictEqual(await prompt(hooks), "Reply with the word ok.\n\n[SYNAPSE-SESSION-START]\nthe start");
  assert.strictEqual(await prompt(hooks), "Reply with the word ok.");
  assert.strictEqual(calls("session-start").length, 2);
});

test("a hook that fails or prints no JSON changes nothing", async () => {
  const names = ["session-start", "prompt-context", "before-command", "after-command", "staleness", "stop-nudge"];
  for (const broken of [{ ...denies("no"), status: 1 }, { ...says("no"), status: 1 }, { out: "not JSON" }, { out: "null" }]) {
    answer(Object.fromEntries(names.map((name) => [name, broken])));
    const hooks = await start();
    await hooks["execute.before"](sample("execute.before"));
    for (const name of ["execute.after", "execute.after-failed", "execute.after-error"]) {
      const event = sample(name);
      await hooks["execute.after"](event);
      assert.deepStrictEqual(event, sample(name));
    }
    await hooks.emit(sample("session.execution.succeeded"));
    assert.strictEqual(await prompt(hooks), "Reply with the word ok.");
  }
});

test("OpenCode 1 gets the same through its own hooks", async () => {
  answer({
    "session-start": says("the start"),
    "before-command": denies("Look first."),
    "after-command": says("the hint"),
    staleness: says("the docstring is old"),
    "stop-nudge": says("worth a note?"),
  });
  const plugin = await load();
  const hooks = await plugin.server({
    directory: DIRECTORY,
    client: {
      session: {
        get: async ({ path: { id } }) => ({ data: { id } }),
        messages: async () => ({ data: [] }),
      },
    },
  });

  await assert.rejects(
    hooks["tool.execute.before"]({ tool: "bash", sessionID }, { args: { command: "make" } }),
    { message: "Look first." },
  );

  const failed = { output: "no rule", metadata: { exit: 2 } };
  await hooks["tool.execute.after"]({ tool: "bash", sessionID, args: { command: "make" } }, failed);
  assert.strictEqual(failed.output, "no rule\n\n[SYNAPSE-AFTER-COMMAND]\nthe hint");
  assert.strictEqual(calls("after-command")[0].payload.error, "Exit code 2\nno rule");

  // A result without text: queued for the next prompt.
  await hooks["tool.execute.after"]({ tool: "edit", sessionID, args: { filePath: "/work/project/a.adb" } }, {});
  await hooks.event({ event: { type: "session.idle", properties: { sessionID } } });

  const output = { message: { id: "msg_1" }, parts: [{ type: "text", text: "Hello" }] };
  await hooks["chat.message"]({ sessionID }, output);
  assert.deepStrictEqual(
    output.parts.map((part) => part.text),
    [
      "Hello",
      "[SYNAPSE-SESSION-START]\nthe start",
      "[SYNAPSE-STOP-NUDGE]\nworth a note?",
      "[SYNAPSE-STALENESS]\nthe docstring is old",
    ],
  );
  for (const call of calls()) {
    assert.deepStrictEqual(call.args.slice(1), ["--harness", "opencode"]);
    assert.strictEqual(call.payload.session_id, sessionID);
    assert.strictEqual(call.payload.cwd, DIRECTORY);
  }
});
