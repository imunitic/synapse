#!/usr/bin/env bash
# Validates each skill directory named on the command line with skills-ref, the
# reference validator of the Agent Skills specification, at the commit pinned
# here. The first run installs it into .skills-ref/<commit>/, which needs
# Python 3.11 or later and network access.
#
#   ci/validate-skills.sh <skill directory>...
set -euo pipefail

commit=83021e2be457a9b6679148719c1f6074f0ad975e

if [ $# -eq 0 ]; then
    echo "usage: validate-skills.sh <skill directory>..." >&2
    exit 2
fi

venv="$(cd "$(dirname "$0")/.." && pwd)/.skills-ref/$commit"
if [ ! -x "$venv/bin/skills-ref" ]; then
    if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))'; then
        echo "validate-skills: needs python3 3.11 or later on PATH" >&2
        exit 1
    fi
    python3 -m venv "$venv"
    "$venv/bin/pip" install --quiet --disable-pip-version-check \
        "skills-ref @ git+https://github.com/agentskills/agentskills@$commit#subdirectory=skills-ref"
fi

status=0
for dir in "$@"; do
    "$venv/bin/skills-ref" validate "$dir" || status=1
done
exit $status
