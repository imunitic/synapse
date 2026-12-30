# Read by every login shell, as /etc/profile.d/synapse-wrappers.sh.
#
# A terminal of the app names a folder of wrappers in SYNAPSE_SHIM_DIR: `synapse-wrap` under the
# names `claude`, `codex`, `opencode` and `synapse-pipeline`. The app puts it first on PATH, but a
# login shell sets PATH anew, and the user's ~/.profile puts ~/.local/bin first after that. A
# function comes before anything on PATH, whatever those files do, so each wrapper gets one.
# Only bash: other shells may refuse a name with a hyphen, and the app looks after zsh itself.
if [ -n "${BASH_VERSION:-}" ] && [ -d "${SYNAPSE_SHIM_DIR:-}" ]; then
  for _synapse_name in claude codex opencode synapse-pipeline; do
    [ -x "$SYNAPSE_SHIM_DIR/$_synapse_name" ] || continue
    eval "$_synapse_name() { \"\$SYNAPSE_SHIM_DIR/$_synapse_name\" \"\$@\"; }"
  done
  unset _synapse_name
fi
