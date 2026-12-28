#!/bin/bash
# Builds the GitHub Pages docs site with mdBook: one book for each of docs/user,
# docs/cli and docs/developer, in the folder of the same name, and docs/README.md
# as index.html. Each folder's SUMMARY.md lists its chapters. GNATdoc adds the
# API references in developer/api/, from the comments of the sources: GNATdoc for
# Ada, rustdoc for the desktop app's Rust host and TypeDoc for its TypeScript. It
# needs mdbook, gnatdoc, alr, cargo, node and npm on the PATH.
#
#   docs/generate-site.sh <output-dir>
#
# The build ends by checking every relative link and fragment of the HTML. The
# output is not committed.
set -euo pipefail

out="${1:?usage: generate-site.sh <output-dir>}"
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"

for tool in mdbook gnatdoc alr cargo node npm; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 1; }
done

# mdBook empties the folder it builds into, so the site is put together here and
# then copied into the output folder.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
site="$work/site"

# Copies pages into a book's source folder. mdBook makes index.html of a
# README.md and turns a link to any .md into one to .html, so a link to a
# README.md has to name index.md. SUMMARY.md keeps the names of the files. The
# API reference is not in the repository, so the pages link to where the site
# publishes it, which a book turns into a link within itself.
stage_pages() { # stage_pages <source folder> <book folder>
  mkdir -p "$2/src"
  local page
  for page in "$1"/*.md; do
    if [ "$(basename "$page")" = SUMMARY.md ]; then
      cp "$page" "$2/src/"
    else
      sed -E -e 's@\]\(([^():]*/)?README\.md(#[^)]*)?\)@](\1index.md\2)@g' \
        -e 's@\]\(https://imunitic\.github\.io/synapse/developer/api/@](api/@g' "$page" \
        > "$2/src/$(basename "$page")"
    fi
  done
}

# Every book gets the one theme of the site: the page template, told which section
# it is in and where the top of the site is from there, its styles and its script.
build_book() { # build_book <book folder> <destination> [<section>]
  local section="${3:-}" top=""
  local search="Search the documentation"
  if [ -n "$section" ]; then top="../"; search="Search this section"; fi
  mkdir -p "$1/theme"
  cp "$here/logo.svg" "$1/theme/favicon.svg"
  cat "$here/theme/bar.css" "$here/theme/site.css" > "$1/theme/site.css"
  cp "$here/theme/site.js" "$1/theme/"
  sed -e "s|@ROOT@|$top|g" -e "s|@SECTION@|$section|g" -e "s|@SEARCH@|$search|g" \
    -e "s|data-section=\"$section\" href=|aria-current=\"page\" &|" \
    "$here/theme/index.hbs" > "$1/theme/index.hbs"
  mdbook build "$1" --dest-dir "$2"
}

# GNATdoc's own layout, with a list of units of our own, the site's styles and
# the switches of the site added to each page. It reads the configuration files
# Alire generates for each program.
build_ada_api() { # build_ada_api <destination>
  local crate
  for crate in synapse_cli synapse_pipeline; do
    if [ ! -f "$root/$crate/config/${crate}_config.gpr" ]; then
      (cd "$root/$crate" && alr -n build --stop-after=generation)
    fi
  done
  (cd "$root/synapse_cli" &&
    alr -n exec -- gnatdoc --style=leading --backend=html \
      -P "$here/api/ada_docs.gpr" -O "$1")
  cat "$here/theme/bar.css" "$here/theme/site.css" "$here/api/api.css" > "$1/gnatdoc.css"
  cp "$here/api/api.js" "$1/"
  local page
  for page in "$1"/*.html; do
    if [ "$(basename "$page")" != index.html ]; then
      perl -pi -e 's@<body class=content>@$&<meta charset=utf-8><script src=api.js></script>@' "$page"
    fi
  done
}

# rustdoc's and TypeDoc's own layouts, with the site's colours, type and top bar.
decorate_api() { # decorate_api <reference folder>
  cat "$here/theme/bar.css" "$here/api/code.css" > "$1/reference.css"
  cp "$here/api/api.js" "$1/"
  node "$here/api/decorate.cjs" "$site" "$1"
}

# The host and its two programs for terminals, private items too. The desktop
# app's own program is left out, as it needs the Tauri libraries to compile. A
# target folder of its own holds no other documentation.
build_rust_api() { # build_rust_api <destination>
  local host="$root/synapse_desktop/src-tauri"
  local target="$host/target/site-docs"
  rm -rf "$target/doc"
  # From the app's folder, where rust-toolchain.toml fixes the compiler.
  (cd "$host" && cargo doc --no-deps --document-private-items --features open,wrap --target-dir "$target")
  mkdir -p "$1"
  cp -R "$target/doc/." "$1/"
  # rustdoc has no page of all crates, so the host's page is the first.
  printf '<!doctype html>\n<meta charset="utf-8">\n<meta http-equiv="refresh" content="0; url=synapse_desktop_host/index.html">\n<title>Rust API reference</title>\n<a href="synapse_desktop_host/index.html">Rust API reference</a>\n' \
    > "$1/index.html"
  decorate_api "$1"
}

build_typescript_api() { # build_typescript_api <destination>
  local app="$root/synapse_desktop"
  [ -x "$app/node_modules/.bin/typedoc" ] || (cd "$app" && npm ci)
  (cd "$app" && node_modules/.bin/typedoc --out "$1")
  decorate_api "$1"
}

# The top book goes first: building it empties the whole site folder.
mkdir -p "$work/top/src"
cp "$here/book.toml" "$work/top/"
sed -E 's@\]\(([^():]*/)?README\.md(#[^)]*)?\)@](\1index.md\2)@g' "$here/README.md" \
  > "$work/top/src/README.md"
printf '# Summary\n\n[Synapse documentation](README.md)\n' > "$work/top/src/SUMMARY.md"
build_book "$work/top" "$site"

for section in user cli developer; do
  stage_pages "$here/$section" "$work/$section"
  cp "$here/$section/book.toml" "$work/$section/"
  if [ -d "$here/$section/img" ]; then cp -R "$here/$section/img" "$work/$section/src/"; fi
  build_book "$work/$section" "$site/$section" "$section"
done

# The top page searches every section. A book holds the index of its own pages
# only, so the index comes from a book of all the pages, laid out as the site is.
all="$work/all"
mkdir -p "$all/src"
printf '[book]\nlanguage = "en"\n' > "$all/book.toml"
cp "$work/top/src/README.md" "$all/src/"
cp "$work/top/src/SUMMARY.md" "$all/src/"
for section in user cli developer; do
  cp -R "$work/$section/src" "$all/src/$section"
  rm "$all/src/$section/SUMMARY.md"
  grep -o '\[[^]]*\]([^)]*)' "$here/$section/SUMMARY.md" \
    | sed -e "s@](@]($section/@" -e 's@^@- @' >> "$all/src/SUMMARY.md"
done
mdbook build "$all" --dest-dir "$work/all-site"
cp "$work"/all-site/searchindex*.js "$site"/searchindex*.js

# The API references go after the developer book, which empties its folder.
build_ada_api "$site/developer/api/ada"
build_rust_api "$site/developer/api/rust"
build_typescript_api "$site/developer/api/typescript"

mkdir -p "$site/diagrams"
cp "$here/diagrams/"*.png "$site/diagrams/"
cp "$here/logo.svg" "$site/logo.svg"

node "$root/ci/check-site-links.cjs" "$site"

mkdir -p "$out"
cp -R "$site/." "$out/"
echo "site built: $out"
