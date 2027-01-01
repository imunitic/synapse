# Task runner for this repo. The recipes mirror .github/workflows/tests.yml
# deliberately: "green locally" and "green in CI" cannot mean different things.
# If you change the gate, change it in both places.
#
#   just              list the recipes
#   just build        the three programs, into synapse_cli/bin/
#   just test         the AUnit suite
#   just test-one "Synapse.Core.Arith"  AUnit tests by the start of their full name
#   just acceptance   the subprocess suite and text checks, against the built programs
#   just acceptance-one "<name>"        acceptance tests, narrowed the same way
#   just check        the full gate -- before PUSHING, not before every commit
#   just fix          regenerate whatever `check` verifies
#   just desktop      the desktop app in dev mode; code changes apply while it runs
#   just desktop-launcher  a macOS Dock app that runs `just desktop` detached
#
# WHAT TO RUN WHEN:
#
#   changed Ada code            just build && just test
#   one test or one package     just test-one "Synapse.Core.Arith"
#                               (just test-one --list for the names)
#   changed a proved unit       just prove
#   changed a command's output  just acceptance
#   changed docs/ or README     node ci/check-doc-links.cjs -- prose has no test to fail,
#                               but its links and anchors can break
#   changed packages/**/*.md    just acceptance -- a "shipped instruction names
#                               a real command" check covers them
#   changed synapse_desktop/    just desktop-check
#   changed synapse_desktop/src-tauri/  just desktop-host-check
#   changed a screen shown in docs/user/  just docs-screenshots
#   about to push               just check
#
# Needs Alire (`alr`) on PATH; it fetches GNAT, gprbuild, AUnit and GNATprove
# itself on first use. `build` needs Node; `npm-check` needs Python 3.11 or later. `just --list` shows the comment line immediately above
# a recipe.

# Every build passes `-m` to gprbuild, which then recompiles a unit only when
# its source checksum changed and not when its timestamp did. A fresh checkout
# gives every file a new timestamp, so without it a cached `obj/` would be
# recompiled whole.

set shell := ["bash", "-uc"]

_default:
    @just --list --unsorted


ucd_version := "18.0.0"

# Download the pinned Unicode Character Database files the tables generator and the conformance tests read.
ucd:
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p ucd
    for f in UnicodeData.txt CompositionExclusions.txt CaseFolding.txt NormalizationTest.txt; do
        [ -s "ucd/$f" ] || curl -fsSL -o "ucd/$f" \
            "https://www.unicode.org/Public/{{ ucd_version }}/ucd/$f"
    done
    echo "ucd {{ ucd_version }} ok"

# Regenerate the Unicode tables from the downloaded UCD files.
gen-unicode: ucd
    cd tools && alr -n build --validation -- -m && alr -n run --skip-build --args="../ucd ../synapse/src/core/text {{ ucd_version }}"

# Fail if the committed Unicode tables differ from what the generator produces.
gen-check: ucd
    mkdir -p ucd/check
    cd tools && alr -n build --validation && alr -n run --skip-build --args="../ucd ../ucd/check {{ ucd_version }}"
    cmp synapse/src/core/text/synapse-core-unicode_tables.ads ucd/check/synapse-core-unicode_tables.ads
    cmp synapse/src/core/text/synapse-core-unicode_tables.adb ucd/check/synapse-core-unicode_tables.adb

tree_sitter_commit := "42f33fe2f8ddef5617a8536723c5d2b8a19a615e"

# Refresh the vendored libtree-sitter runtime from the pinned upstream commit.
vendor-tree-sitter:
    #!/usr/bin/env bash
    set -euo pipefail
    dest="synapse/vendor/tree-sitter"
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    curl -fsSL -o "$work/ts.tar.gz" \
        "https://github.com/tree-sitter/tree-sitter/archive/{{ tree_sitter_commit }}.tar.gz"
    tar -xzf "$work/ts.tar.gz" -C "$work"
    src="$work/tree-sitter-{{ tree_sitter_commit }}"
    rm -rf "$dest/lib"
    mkdir -p "$dest/lib"
    cp -R "$src/lib/src" "$src/lib/include" "$dest/lib/"
    cp "$src/LICENSE" "$dest/LICENSE"
    printf '%s\n' "{{ tree_sitter_commit }}" > "$dest/VERSION"
    echo "tree-sitter {{ tree_sitter_commit }} vendored"

json_suite_commit := "1ef36fa01286573e846ac449e8683f8833c5b26a"

# Download the pinned JSONTestSuite parsing cases the JSON tests read.
json-suite:
    #!/usr/bin/env bash
    set -euo pipefail
    dest="testdata/json"
    if [ -n "$(ls -A "$dest" 2>/dev/null)" ]; then echo "json suite ok"; exit 0; fi
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    curl -fsSL -o "$work/suite.tar.gz" \
        "https://github.com/nst/JSONTestSuite/archive/{{ json_suite_commit }}.tar.gz"
    tar -xzf "$work/suite.tar.gz" -C "$work"
    mkdir -p "$dest"
    cp "$work/JSONTestSuite-{{ json_suite_commit }}/test_parsing/"* "$dest/"
    echo "json suite {{ json_suite_commit }} ok"

# Copy each harness's hooks file or plugin from harness/<name>/assets/ into the npm package, the content root of this checkout.
harness-assets:
    node ci/copy-harness-assets.cjs

# Build the programs with the validation profile (contracts checked at runtime, library included) into synapse_cli/bin/ and synapse_pipeline/bin/.
build: harness-assets
    cd synapse_cli && alr -n build --profiles='*=validation' -- -m
    cd synapse_pipeline && alr -n build --profiles='*=validation' -- -m

# The AUnit suite; exits non-zero on any failed test.
test: ucd json-suite
    cd tests/unit && alr -n exec -- gprbuild -q -p -P fixtures/fixtures.gpr && alr -n build --validation && alr -n run --skip-build

# One AUnit test, one package or a family of packages, by the start of the full name; --list prints the names.
test-one filter: ucd json-suite
    @if [ -z "{{ filter }}" ]; then echo 'test-one needs a filter, such as "Synapse.Core.Arith"; --list prints the names' >&2; exit 2; fi
    cd tests/unit && alr -n exec -- gprbuild -q -p -P fixtures/fixtures.gpr && alr -n build --validation && ./bin/synapse_tests "{{ filter }}"

# Build the release binaries.
release:
    cd synapse_cli && alr -n build --profiles='*=release' -- -m
    cd synapse_pipeline && alr -n build --profiles='*=release' -- -m

# Package the release binaries as npm packages, install them into a scratch prefix and check the installed program end to end.
package: release
    ci/package.sh

# Prove the SPARK units with GNATprove; exits non-zero on any unproved check.
prove:
    cd tests/unit && alr -n exec -- gnatprove -P synapse_proof.gpr --level=2 --report=all --checks-as-errors=on

# The acceptance suite: runs the built programs against scratch repositories and checks the shipped text.
acceptance: build
    cd tests/acceptance && alr -n build --validation -- -m
    ./tests/acceptance/bin/synapse_acceptance

# One acceptance test, one test case or a family of test cases, by the start of the full name; --list prints the names.
acceptance-one filter: build
    @if [ -z "{{ filter }}" ]; then echo 'acceptance-one needs a filter, such as "Acceptance: usage and exit codes"; --list prints the names' >&2; exit 2; fi
    cd tests/acceptance && alr -n build --validation -- -m
    ./tests/acceptance/bin/synapse_acceptance "{{ filter }}"

# Build the Linux release binaries in a container against a glibc 2.28 sysroot.
linux-release:
    ci/linux-release.sh

# Parse-check every shipped script without executing it.
syntax:
    #!/usr/bin/env bash
    set -euo pipefail
    n=0
    # claude/bin and claude/lib/synapse are gone -- the tooling is one
    # binary. Every shipped hook/setup script is .cjs now (packages/synapse/),
    # not .sh -- nothing left for this recipe to parse-check there, but
    # plugins/*/hooks/*.sh stays in the glob list rather than being deleted:
    # the `[ -f ]` guard below makes an empty match harmless, and the moment
    # a `.sh` script reappears in any plugin's hooks dir, this starts
    # checking it again automatically.
    # docs/*.sh reaches the generators and the site build; docs/*/*.sh the screenshot check in docs/user/.
    for f in ci/*.sh docs/*.sh docs/*/*.sh plugins/*/hooks/*.sh; do
        [ -f "$f" ] || continue
        bash -n "$f"
        n=$((n + 1))
    done
    echo "syntax ok: $n scripts"

# The reference pages on note schemas, copied from docs/cli/ into the npm package for the app, and into the synapse-schema skill.
reference_pages := "synapse-note-schema.md synapse-schema-rules.md"
reference_dirs := "packages/synapse/reference packages/synapse/skills/synapse-schema/references"

# Copy the reference pages from docs/cli/ into each folder that ships them.
sync-reference:
    for d in {{ reference_dirs }}; do mkdir -p "$d"; for f in {{ reference_pages }}; do cp "docs/cli/$f" "$d/$f"; done; done

# Verify the generated cli.md and rendered diagrams match their sources, that the package's copies of the reference pages match docs/cli/, that the desktop docs pages, screenshots and screenshot spec agree, and that the documentation's relative links and anchors resolve.
docs-check:
    ./docs/generate-cli-reference.sh --check
    ./docs/generate-diagrams.sh --check
    for d in {{ reference_dirs }}; do for f in {{ reference_pages }}; do cmp -s "docs/cli/$f" "$d/$f" || { echo "$d/$f differs from docs/cli/$f: run just sync-reference" >&2; exit 1; }; done; done
    ./docs/user/check-screenshots.sh
    node ci/check-doc-links.cjs

# Verify the npm package actually includes every shipped schema document, that every shipped skill passes the Agent Skills reference validator (needs Python 3.11) and the frontmatter check, that no harness is referred to from outside its folder and the registry, and the checks' own tests.
npm-check: harness-assets
    #!/usr/bin/env bash
    set -euo pipefail
    out="$(npm pack --dry-run --json ./packages/synapse)"
    for f in schema/vault-note/v1.synapse schema/vault-design-note/v1.synapse schema/vault-task-note/v1.synapse views/Ready_Without_Task.synapse reports/Status.synapse reports/Vault_Health.synapse harness/claude/hooks.json harness/codex/hooks.json harness/opencode/plugin/synapse.js; do
        grep -qF "$f" <<< "$out" || { echo "npm package is missing $f" >&2; exit 1; }
    done
    # Ahead of the tests: it installs the validator that one of them runs.
    ci/validate-skills.sh packages/*/skills/*/
    node --test ci/*.test.cjs
    node ci/check-skill-frontmatter.cjs packages/*/skills/*/SKILL.md
    node ci/check-harness-boundaries.cjs
    echo "npm-check ok"

# Run the desktop app in dev mode, with this checkout's programs: web changes apply live, a change under src-tauri/ rebuilds and relaunches it.
desktop: build
    cd synapse_desktop && { [ -d node_modules ] || npm ci; } && npm run app:dev

# Make ~/Applications/Synapse Desktop Dev.app (macOS): a Dock launcher that runs `just desktop` in this checkout with no terminal, logging to ~/Library/Logs/synapse-desktop-dev.log.
desktop-launcher:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ "$(uname)" != Darwin ]]; then echo "desktop-launcher is for macOS" >&2; exit 1; fi
    app="$HOME/Applications/Synapse Desktop Dev.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp synapse_desktop/scripts/launcher/Info.plist "$app/Contents/Info.plist"
    cp synapse_desktop/scripts/launcher/launch.sh "$app/Contents/MacOS/launch"
    chmod +x "$app/Contents/MacOS/launch"
    cp synapse_desktop/src-tauri/icons/icon.icns "$app/Contents/Resources/icon.icns"
    pwd > "$app/Contents/Resources/repo"
    echo "Made $app. Drag it to the Dock to keep it there."

# Type-check, build, lint, format-check and test the desktop app; needs Node 24 and npm.
desktop-check: harness-assets
    cd synapse_desktop && npm ci && npm run check

# Format-check, lint and test the Rust host of the desktop app; needs a Rust toolchain.
desktop-host-check: harness-assets
    cd synapse_desktop/src-tauri && cargo fmt --check && cargo clippy --all-targets --features wrap -- -D warnings && cargo test --no-fail-fast --features wrap

# Run the desktop app's end-to-end tests in a browser, on the programs `just build` made, against the host `node` or `rust`.
desktop-e2e host="node":
    cd synapse_desktop && npm ci && npx playwright install chromium && npm run e2e -- --host {{host}}

# Take the docs screenshots into docs/user/img/, on the programs `just build` made.
docs-screenshots:
    cd synapse_desktop && npm ci && npx playwright install chromium && DOCS_SCREENSHOTS_DIR="$PWD/../docs/user/img" npm run e2e -- docs-screenshots.spec.ts

# Show what changed against the pushed branch.
diff:
    @git --no-pager diff --stat @{u}.. 2>/dev/null || git --no-pager diff --stat

# Regenerate all generated artefacts; diagrams need mermaid-cli and its Chromium.
fix:
    ./docs/generate-cli-reference.sh
    ./docs/generate-diagrams.sh
    just sync-reference

# The full gate -- run before pushing (see WHAT TO RUN WHEN at the top).
check: build test prove gen-check acceptance syntax docs-check npm-check desktop-check desktop-host-check
    @echo "all green"
