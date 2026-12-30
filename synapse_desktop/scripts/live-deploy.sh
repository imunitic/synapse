#!/usr/bin/env bash
# Deploy, roll back and report on the private Synapse live containers.
#
#   live-deploy.sh status [--json]
#   live-deploy.sh adopt
#   live-deploy.sh deploy <commit>
#   live-deploy.sh rollback [<commit>]
#
# Runs on the VPS as synapse-deploy, against rootless Docker, in /opt/synapse.
# A release is a commit. Its images are tagged synapse-live/{service}:{tag},
# with the first 12 characters of the commit as tag, so an earlier release
# starts again without a build. Each deployment backs up both home volumes
# and verifies the new release; a failed verification rolls back by itself.
# Homes are never restored by this script.
#
# Never prints .env.live, `docker compose config` output or tokens. Never
# removes volumes or prunes the Docker daemon. Touches only the project
# synapse_desktop and the images it tagged itself.
set -euo pipefail
umask 077

PROJECT=synapse_desktop
SERVICES=(gateway backend_a backend_b)
BACKENDS=(backend_a backend_b)
HOMES=(home_a home_b)
COMPOSE_FILE=synapse_desktop/compose.private-staging.yml
DOCKERFILE_HOST=synapse_desktop/Dockerfile.private-host
KEEP_RELEASES=3
KEEP_BACKUPS=5

REPO=${SYNAPSE_LIVE_REPO:-/opt/synapse}
STATE=${SYNAPSE_LIVE_STATE:-$HOME/synapse-releases}
BACKUPS=${SYNAPSE_LIVE_BACKUPS:-$HOME/synapse-backups}
DEPLOY_USER=${SYNAPSE_LIVE_USER:-synapse-deploy}
HEALTH_TIMEOUT=${SYNAPSE_LIVE_HEALTH_TIMEOUT:-120}
# Lines of a failed container's own output kept in the run log and report.
LOG_LINES=${SYNAPSE_LIVE_LOG_LINES:-40}
POLL_SECONDS=${SYNAPSE_LIVE_POLL_SECONDS:-5}
MIN_FREE_KB=${SYNAPSE_LIVE_MIN_FREE_KB:-2097152}

# ---------------------------------------------------------------- output

log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
die() {
  log "error: $*"
  # A run that fails before its first step still says why in its report.
  [[ -z $RUN_ID ]] || STEPS_JSON+=("{\"step\":\"start\",\"result\":\"failed\",\"seconds\":0,\"detail\":$(json_str "$*")}")
  exit 1
}

json_str() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  s=$(printf '%s' "$s" | tr -d '\000-\010\013\014\016-\037')
  printf '"%s"' "$s"
}

json_list() {
  local first=1 item
  printf '['
  for item in "$@"; do
    ((first)) || printf ','
    first=0
    json_str "$item"
  done
  printf ']'
}

# ---------------------------------------------------------------- report

RUN_ACTION=
RUN_STARTED=
RUN_ID=
RELEASE_BEFORE=
RELEASE_AFTER=
OUTCOME=
STEPS_JSON=()
CHECKS_JSON=()
TERMINALS_JSON=()
FAILURES_JSON=()
STEP_NAME=
STEP_START=0

step() {
  STEP_NAME=$1
  STEP_START=$SECONDS
  log "step: $1"
}

step_done() {
  local result=$1 detail=${2:-}
  STEPS_JSON+=("{\"step\":$(json_str "$STEP_NAME"),\"result\":$(json_str "$result"),\"seconds\":$((SECONDS - STEP_START)),\"detail\":$(json_str "$detail")}")
  if [[ $result == ok ]]; then
    log "  ok${detail:+: $detail}"
  else
    log "  $result${detail:+: $detail}"
  fi
}

check() {
  local name=$1 ok=$2 detail=${3:-}
  CHECKS_JSON+=("{\"check\":$(json_str "$name"),\"ok\":$ok,\"detail\":$(json_str "$detail")}")
  if [[ $ok == true ]]; then log "  check ok: $name"; else log "  check FAILED: $name${detail:+ ($detail)}"; fi
}

join_json() {
  local IFS=,
  printf '[%s]' "$*"
}

# The report's contract (fields and outcome words) is in PRIVATE_STAGING.md, "Run reports".
# Bump REPORT_SCHEMA when a field changes meaning or goes away.
REPORT_SCHEMA=2

json_or_null() { if [[ -n $1 ]]; then json_str "$1"; else printf 'null'; fi; }

write_report() {
  [[ -n $RUN_ID ]] || return 0
  local file="$STATE/reports/$RUN_ID.json"
  mkdir -p "$STATE/reports"
  {
    printf '{"schema":%s,"action":%s,"started":%s,"finished":%s,' "$REPORT_SCHEMA" "$(json_str "$RUN_ACTION")" "$(json_str "$RUN_STARTED")" "$(json_str "$(date -u +%Y-%m-%dT%H:%M:%SZ)")"
    printf '"release_before":%s,"release_after":%s,' "$(json_or_null "$RELEASE_BEFORE")" "$(json_or_null "$RELEASE_AFTER")"
    printf '"outcome":%s,' "$(json_str "${OUTCOME:-interrupted}")"
    printf '"steps":%s,' "$(join_json "${STEPS_JSON[@]}")"
    printf '"checks":%s,' "$(join_json "${CHECKS_JSON[@]}")"
    printf '"failures":%s,' "$(join_json "${FAILURES_JSON[@]}")"
    printf '"terminals":%s}\n' "$(join_json "${TERMINALS_JSON[@]}")"
  } >"$file.tmp"
  mv "$file.tmp" "$file"
  printf '%s\n' "$file" >"$STATE/last-report"
  log "outcome: ${OUTCOME:-interrupted}; report: $file"
}

# Started before the guards and the lock, so that a run refused there still writes its own report
# instead of leaving the previous run's report as the last one.
begin_run() {
  RUN_ACTION=$1
  RUN_STARTED=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  RUN_ID=$(date -u +%Y%m%dT%H%M%SZ)-$$
  OUTCOME=failed-unchanged
  trap write_report EXIT
  trap 'on_signal HUP' HUP
  trap 'on_signal INT' INT
  trap 'on_signal TERM' TERM
  trap 'on_signal PIPE' PIPE
}

# What a signal handler needs: the release that was running when the run started, the other
# containers to compare against, and whether the run has stopped or replaced containers.
LIVE_CURRENT=
LIVE_OTHERS=
CHANGING=0

# A run that ends by a signal (a cancelled workflow, a lost SSH session, a kill) while it has
# containers stopped or half replaced starts the release that was running again, so that the
# site is not left down. Bash runs this when the command in progress (a backup, say) has ended.
on_signal() {
  trap '' HUP INT TERM PIPE
  # The session that showed the log may be gone; a failed write must not end the restore.
  mkdir -p "$STATE"
  exec 2>>"$STATE/interrupted.log"
  log "interrupted by SIG$1"
  STEPS_JSON+=("{\"step\":\"interrupted\",\"result\":\"failed\",\"seconds\":0,\"detail\":$(json_str "SIG$1")}")
  if ((CHANGING)) && [[ -n $LIVE_CURRENT ]]; then
    if restore_current "$LIVE_CURRENT" "$LIVE_OTHERS"; then
      OUTCOME=interrupted-restored
    else
      OUTCOME=interrupted
    fi
  else
    # Nothing was stopped; only the checkout may have moved to the new commit.
    if [[ -n $LIVE_CURRENT && $(git_repo rev-parse HEAD 2>/dev/null) != "$LIVE_CURRENT" ]]; then
      checkout "$LIVE_CURRENT" || true
    fi
    OUTCOME=failed-unchanged
  fi
  exit 1
}

# ---------------------------------------------------------------- state

tag_of() { printf '%s' "${1:0:12}"; }
read_state() { [[ -f "$STATE/$1" ]] && head -n1 "$STATE/$1" || true; }
write_state() {
  printf '%s\n' "$2" >"$STATE/$1.tmp"
  mv "$STATE/$1.tmp" "$STATE/$1"
}
remember_release() {
  touch "$STATE/releases"
  grep -vx "$1" "$STATE/releases" >"$STATE/releases.tmp" || true
  printf '%s\n' "$1" >>"$STATE/releases.tmp"
  mv "$STATE/releases.tmp" "$STATE/releases"
}

# ---------------------------------------------------------------- docker

# Compose for one release. The override pins every service to that release's
# tagged images, also for a release whose Compose file has no image: keys.
dc() {
  local tag=$1
  shift
  local override="$STATE/override-$tag.yml"
  if [[ ! -f $override ]]; then
    {
      printf 'services:\n'
      local s
      for s in "${SERVICES[@]}"; do
        printf '  %s:\n    image: synapse-live/%s:%s\n' "$s" "$s" "$tag"
      done
    } >"$override"
  fi
  (cd "$REPO" && SYNAPSE_RELEASE="$tag" docker compose --env-file .env.live \
    -f "$COMPOSE_FILE" -f "$override" -p "$PROJECT" "$@")
}

container_of() { dc "$1" ps -a -q "$2" 2>/dev/null | head -n1 || true; }

images_kept() {
  local tag=$1 s
  for s in "${SERVICES[@]}"; do
    docker image inspect "synapse-live/$s:$tag" >/dev/null 2>&1 || return 1
  done
}

# Prints "terminals=N programs=a,b" for a backend: the Node host's direct
# children are terminal sessions; programs are the command names of all their
# descendants. Command names only: arguments may hold prompts or secrets.
terminals_in() {
  local tag=$1 service=$2
  dc "$tag" exec -T "$service" sh -c 'ps -eo pid=,ppid=,comm=,args=' 2>/dev/null | awk '
    { pid=$1; parent[pid]=$2; name[pid]=$3; order[NR]=pid
      if ($3 == "node" && $0 ~ /server\/index\.ts/) host=pid }
    END {
      if (host == "") { print "terminals=? programs="; exit }
      n=0; progs=""
      for (i=1; i<=NR; i++) {
        p=order[i]; q=parent[p]; depth=1
        while (q != "" && q != host && q != 0 && q != 1) { q=parent[q]; depth++ }
        if (q != host) continue
        if (depth == 1) n++
        if (!(name[p] in seen)) { seen[name[p]]=1; progs=progs (progs=="" ? "" : ",") name[p] }
      }
      print "terminals=" n " programs=" progs
    }' || printf 'terminals=? programs=\n'
}

record_terminals() {
  local tag=$1 s line count programs
  TERMINALS_JSON=()
  for s in "${BACKENDS[@]}"; do
    line=$(terminals_in "$tag" "$s")
    count=${line#terminals=}
    count=${count%% *}
    programs=${line#* programs=}
    IFS=, read -r -a progs <<<"$programs"
    TERMINALS_JSON+=("{\"service\":$(json_str "$s"),\"terminals\":$(json_str "$count"),\"programs\":$(json_list "${progs[@]}")}")
    log "  $s: $count terminal(s)${programs:+, programs: $programs}"
  done
}

# Other containers of this daemon, such as ReadBack and Caddy.
other_containers() {
  docker ps -a --format '{{.ID}} {{.Names}} {{.State}} {{.Label "com.docker.compose.project"}}' |
    awk -v p="$PROJECT" '$4 != p { print $1, $2, $3 }' | sort
}

# ---------------------------------------------------------------- expectations

# Releases up to Synapse 0.56.0 named the version in the npm line; a rollback still reads those.
expected_synapse_version() {
  sed -n -e 's/^ARG SYNAPSE_VERSION=\([0-9][0-9.]*\).*/\1/p' \
    -e 's/.*@imunitic\/synapse@\([0-9][0-9.]*\).*/\1/p' "$REPO/$DOCKERFILE_HOST" | head -n1
}

# Reads mem_limit, pids_limit and init of one service from the Compose file.
compose_setting() {
  local service=$1 key=$2
  awk -v svc="  $service:" -v key="    $key:" '
    /^services:/ { in_services=1; next }
    in_services && /^[^ #]/ { in_services=0 }
    in_services && /^  [^ #]/ { current=$0 }
    in_services && current == svc && index($0, key) == 1 {
      v=substr($0, length(key) + 1); gsub(/[ \047"]/, "", v); print v; exit }
  ' "$REPO/$COMPOSE_FILE"
}

to_bytes() {
  local v=${1,,}
  case $v in
  '') printf '0' ;;
  *g) printf '%s' $((${v%g} * 1024 * 1024 * 1024)) ;;
  *m) printf '%s' $((${v%m} * 1024 * 1024)) ;;
  *k) printf '%s' $((${v%k} * 1024)) ;;
  *) printf '%s' "$v" ;;
  esac
}

publish_address() {
  local v
  v=$(sed -n 's/^SYNAPSE_GATEWAY_PUBLISH_ADDRESS=//p' "$REPO/.env.live" | tail -n1 | tr -d '"'"'"' ')
  printf '%s' "${v:-127.0.0.1}"
}

# The gateway serves plain HTTP on 5180: it may be published on loopback or on a private address
# (a Docker bridge the HTTPS proxy uses), never on a public one.
private_publish_address() {
  local a=$1 o1 o2 o3 o4
  [[ $a =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
  o1=$((10#${BASH_REMATCH[1]})) o2=$((10#${BASH_REMATCH[2]}))
  o3=$((10#${BASH_REMATCH[3]})) o4=$((10#${BASH_REMATCH[4]}))
  ((o1 <= 255 && o2 <= 255 && o3 <= 255 && o4 <= 255)) || return 1
  ((o1 == 127 || o1 == 10)) && return 0
  ((o1 == 172 && o2 >= 16 && o2 <= 31)) && return 0
  ((o1 == 192 && o2 == 168)) && return 0
  return 1
}

# ---------------------------------------------------------------- verification

# Why a service failed, recorded before a rollback replaces its container:
# Docker's exit code, out-of-memory kill and error, the last healthcheck
# output and the last lines the container wrote.
record_failure() {
  local s=$1 id=$2 code oom err probe output
  read -r code oom < <(docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}}' "$id" 2>/dev/null || echo '? ?')
  err=$(docker inspect -f '{{.State.Error}}' "$id" 2>/dev/null || true)
  probe=$(docker inspect -f '{{if .State.Health}}{{range .State.Health.Log}}{{.Output}}{{end}}{{end}}' "$id" 2>/dev/null | tail -c 300 || true)
  output=$(docker logs --tail "$LOG_LINES" "$id" 2>&1 | tail -n "$LOG_LINES" || true)
  log "  $s: exit code ${code:-?}, out of memory ${oom:-?}${err:+, error: $err}"
  [[ -z $probe ]] || log "  $s: last healthcheck: $probe"
  [[ -z $output ]] || printf '%s\n' "$output" | sed "s/^/    $s| /" >&2
  FAILURES_JSON+=("{\"service\":$(json_str "$s"),\"exit_code\":$(json_str "${code:-?}"),\"oom_killed\":$(json_str "${oom:-?}"),\"error\":$(json_str "$err"),\"healthcheck\":$(json_str "$probe"),\"output\":$(json_str "$output")}")
}

# Verifies the running release. Expectations come from the checkout, which
# is the release being verified.
verify_release() {
  local tag=$1 others_before=$2
  local deadline=$((SECONDS + HEALTH_TIMEOUT)) s id state health restarts ready
  CHECKS_JSON=()
  step "verify $tag"
  while :; do
    ready=1
    for s in "${SERVICES[@]}"; do
      id=$(container_of "$tag" "$s")
      [[ -n $id ]] || {
        ready=0
        continue
      }
      read -r state health restarts < <(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} {{.RestartCount}}' "$id")
      [[ $state == running && ($health == healthy || $health == none) ]] || ready=0
    done
    ((ready)) && break
    ((SECONDS < deadline)) || break
    sleep "$POLL_SECONDS"
  done

  local failed=0
  for s in "${SERVICES[@]}"; do
    id=$(container_of "$tag" "$s")
    if [[ -z $id ]]; then
      check "$s running and healthy" false "no container"
      failed=1
      continue
    fi
    read -r state health restarts < <(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} {{.RestartCount}}' "$id")
    if [[ $state == running && ($health == healthy || $health == none) && $restarts == 0 ]]; then
      check "$s running and healthy" true "$health"
    else
      check "$s running and healthy" false "state=$state health=$health restarts=$restarts"
      failed=1
      record_failure "$s" "$id"
    fi
    # Compare image IDs: adopted containers run the tagged image under its old name.
    local image want_image
    image=$(docker inspect -f '{{.Image}}' "$id")
    want_image=$(docker image inspect -f '{{.Id}}' "synapse-live/$s:$tag" 2>/dev/null || true)
    if [[ -n $want_image && $image == "$want_image" ]]; then
      check "$s runs release $tag" true
    else
      check "$s runs release $tag" false "image differs"
      failed=1
    fi
    local mem pids init want_mem want_pids want_init
    read -r mem pids init < <(docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.PidsLimit}} {{if .HostConfig.Init}}{{.HostConfig.Init}}{{else}}false{{end}}' "$id")
    want_mem=$(to_bytes "$(compose_setting "$s" mem_limit)")
    want_pids=$(compose_setting "$s" pids_limit)
    want_pids=${want_pids:-0}
    want_init=$(compose_setting "$s" init)
    want_init=${want_init:-false}
    if [[ $mem == "$want_mem" && $pids == "$want_pids" && $init == "$want_init" ]]; then
      check "$s limits" true "memory=$mem pids=$pids init=$init"
    else
      check "$s limits" false "memory=$mem/$want_mem pids=$pids/$want_pids init=$init/$want_init"
      failed=1
    fi
  done

  local want_version i
  want_version=$(expected_synapse_version)
  for i in "${!BACKENDS[@]}"; do
    s=${BACKENDS[$i]}
    local version mounts
    version=$(dc "$tag" exec -T "$s" synapse --version 2>/dev/null | head -n1 || true)
    if [[ -n $want_version && $version == *"$want_version"* ]]; then
      check "$s Synapse $want_version" true
    else
      check "$s Synapse $want_version" false "${version:-no answer}"
      failed=1
    fi
    id=$(container_of "$tag" "$s")
    mounts=$(docker inspect -f '{{range .Mounts}}{{.Name}}:{{.Destination}} {{end}}' "$id" 2>/dev/null || true)
    if [[ " $mounts " == *" ${PROJECT}_${HOMES[$i]}:/home/node "* ]]; then
      check "$s home volume ${PROJECT}_${HOMES[$i]}" true
    else
      check "$s home volume ${PROJECT}_${HOMES[$i]}" false "$mounts"
      failed=1
    fi
    # Releases from before user-local harnesses have no synapse-harnesses.
    if dc "$tag" exec -T "$s" sh -c 'command -v synapse-harnesses' >/dev/null 2>&1; then
      if dc "$tag" exec -T "$s" synapse-harnesses status --json >/dev/null 2>&1; then
        check "$s harnesses present" true
      else
        check "$s harnesses present" false "synapse-harnesses status reports a missing harness"
        failed=1
      fi
    fi
  done

  # Releases from before the health endpoint have no /healthz.
  if grep -q '/healthz' "$REPO/$COMPOSE_FILE"; then
    local answer
    answer=$(curl -fsS --max-time 5 "http://$(publish_address):5180/healthz" 2>/dev/null || true)
    if [[ $answer == '{"status":"ok"}' ]]; then
      check "gateway /healthz on host" true
    else
      check "gateway /healthz on host" false "${answer:-no answer}"
      failed=1
    fi
  fi

  local others_after
  others_after=$(other_containers)
  if [[ $others_after == "$others_before" ]]; then
    check "other containers unchanged" true
  else
    check "other containers unchanged" false "$(diff <(printf '%s\n' "$others_before") <(printf '%s\n' "$others_after") | grep '^[<>]' | tr '\n' ';')"
    failed=1
  fi

  if ((failed)); then
    step_done failed "see checks"
    return 1
  fi
  step_done ok
}

# ---------------------------------------------------------------- guards

guard() {
  [[ $(id -un) == "$DEPLOY_USER" ]] || die "run as $DEPLOY_USER"
  [[ -d "$REPO/.git" ]] || die "$REPO is not the deployment checkout"
  [[ -f "$REPO/.env.live" ]] || die "$REPO/.env.live is missing"
  private_publish_address "$(publish_address)" ||
    die "SYNAPSE_GATEWAY_PUBLISH_ADDRESS must be a loopback or private IPv4 address"
  docker info --format '{{json .SecurityOptions}}' 2>/dev/null | grep -q 'name=rootless' ||
    die "Docker is not the rootless daemon; check DOCKER_HOST"
  mkdir -p "$STATE" "$BACKUPS"
  chmod 700 "$STATE" "$BACKUPS"
}

take_lock() {
  exec 9>"$STATE/lock"
  flock -n 9 || die "another live-deploy run is in progress"
}

git_repo() { git -C "$REPO" "$@"; }

# Fetches a full commit or a ref and prints the full commit.
# SYNAPSE_LIVE_GIT_AUTH, when set, is the base64 of `x-access-token:<token>`. It reaches git
# through its environment, which only this user can read, never on a command line, which every
# local account can read through ps or /proc.
fetch_commit() {
  local wanted=$1
  if [[ -n ${SYNAPSE_LIVE_GIT_AUTH:-} ]]; then
    GIT_TERMINAL_PROMPT=0 GIT_CONFIG_COUNT=3 \
      GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0= \
      GIT_CONFIG_KEY_1=http.https://github.com/.extraheader GIT_CONFIG_VALUE_1= \
      GIT_CONFIG_KEY_2=http.https://github.com/.extraheader \
      GIT_CONFIG_VALUE_2="AUTHORIZATION: basic $SYNAPSE_LIVE_GIT_AUTH" \
      git -C "$REPO" fetch --quiet --no-tags origin "$wanted" >&2 || return 1
  else
    GIT_TERMINAL_PROMPT=0 git -C "$REPO" fetch --quiet --no-tags origin "$wanted" >&2 || return 1
  fi
  if [[ $wanted =~ ^[0-9a-f]{40}$ ]]; then
    git_repo rev-parse --verify "$wanted^{commit}"
  else
    git_repo rev-parse --verify 'FETCH_HEAD^{commit}'
  fi
}

# The images copy the checkout with its file modes, and their non-root user
# must read it: a checkout under the run's umask 077 left every changed file
# readable by synapse-deploy alone, and each container failed with EACCES.
# Source files get a normal umask, and tracked files and directories an
# earlier run wrote owner-only are repaired. Untracked files such as
# .env.live and symlinks are left as they are.
#
# Callers test its status in `if` or `||`, where bash does not apply set -e inside the function,
# so every failure returns explicitly.
checkout() {
  (umask 022 && git_repo checkout --quiet --detach "$1") >&2 || return 1
  [[ $(git_repo rev-parse HEAD) == "$(git_repo rev-parse --verify "$1^{commit}")" ]] || return 1
  # git checkout can exit 0 although it could not replace a file (a folder it cannot write):
  # the tree must match the commit.
  [[ -z $(git_repo status --porcelain --untracked-files=no) ]] || return 1
  local entry mode path files=() dirs=()
  while IFS= read -r -d '' entry; do
    mode=${entry%% *}
    path=${entry#*$'\t'}
    [[ $mode == 120000 || $mode == 160000 ]] || files+=("$path")
  done < <(git_repo ls-files -s -z)
  while IFS= read -r -d '' path; do dirs+=("$path"); done < <(git_repo ls-tree -r -d -z --name-only HEAD)
  ((${#files[@]} == 0)) || (cd "$REPO" && printf '%s\0' "${files[@]}" | xargs -0 chmod go+rX --) || return 1
  ((${#dirs[@]} == 0)) || (cd "$REPO" && printf '%s\0' "${dirs[@]}" | xargs -0 chmod go+rx --) || return 1
}


# ---------------------------------------------------------------- actions

cmd_status() {
  local json=0
  [[ ${1:-} == --json ]] && json=1
  [[ -d $STATE ]] || mkdir -p "$STATE"
  local current previous tag s id state health restarts
  current=$(read_state current)
  previous=$(read_state previous)
  local services_json=() releases_json=() backups_json=() last=""
  for s in "${SERVICES[@]}"; do
    id=""
    [[ -n $current ]] && id=$(container_of "$(tag_of "$current")" "$s")
    if [[ -n $id ]]; then
      read -r state health restarts < <(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} {{.RestartCount}}' "$id")
    else
      state=missing health=none restarts=0
    fi
    services_json+=("{\"service\":$(json_str "$s"),\"state\":$(json_str "$state"),\"health\":$(json_str "$health"),\"restarts\":$restarts}")
    ((json)) || printf '%-10s %s %s restarts=%s\n' "$s" "$state" "$health" "$restarts"
  done
  if [[ -f "$STATE/releases" ]]; then
    while read -r r; do
      [[ -n $r ]] || continue
      local kept=false
      images_kept "$(tag_of "$r")" && kept=true
      releases_json+=("{\"commit\":$(json_str "$r"),\"images_kept\":$kept}")
      ((json)) || printf 'release   %s images_kept=%s\n' "$r" "$kept"
    done <"$STATE/releases"
  fi
  local b
  for b in $(ls -1 "$BACKUPS" 2>/dev/null | sort); do
    [[ -d "$BACKUPS/$b" ]] || continue
    local kb
    kb=$(du -sk "$BACKUPS/$b" | cut -f1)
    backups_json+=("{\"name\":$(json_str "$b"),\"kilobytes\":$kb}")
    ((json)) || printf 'backup    %s %s KB\n' "$b" "$kb"
  done
  [[ -f "$STATE/last-report" ]] && last=$(head -n1 "$STATE/last-report")
  if [[ -n $current ]]; then
    TERMINALS_JSON=()
    if ((json)); then
      record_terminals "$(tag_of "$current")" 2>/dev/null
    else
      record_terminals "$(tag_of "$current")"
    fi
  fi
  if ((json)); then
    local last_json=null
    [[ -n $last && -f $last ]] && last_json=$(cat "$last")
    printf '{"current":%s,"previous":%s,"services":%s,"releases":%s,"backups":%s,"terminals":%s,"last_run":%s}\n' \
      "$(json_str "$current")" "$(json_str "$previous")" "$(join_json "${services_json[@]}")" \
      "$(join_json "${releases_json[@]}")" "$(join_json "${backups_json[@]}")" \
      "$(join_json "${TERMINALS_JSON[@]}")" "$last_json"
  else
    printf 'current   %s\nprevious  %s\nlast run  %s\n' "${current:-none}" "${previous:-none}" "${last:-none}"
  fi
}

cmd_adopt() {
  [[ -z $(read_state current) ]] || {
    OUTCOME=failed-unchanged
    die "a current release is already recorded"
  }
  local sha tag s id
  sha=$(git_repo rev-parse HEAD)
  tag=$(tag_of "$sha")
  RELEASE_BEFORE=$sha
  step "adopt running containers as $tag"
  for s in "${SERVICES[@]}"; do
    id=$(cd "$REPO" && docker compose --env-file .env.live -f "$COMPOSE_FILE" -p "$PROJECT" ps -q "$s" | head -n1)
    [[ -n $id ]] || {
      step_done failed "$s is not running"
      OUTCOME=failed-unchanged
      exit 1
    }
    docker tag "$(docker inspect -f '{{.Image}}' "$id")" "synapse-live/$s:$tag"
  done
  write_state current "$sha"
  remember_release "$sha"
  step_done ok
  RELEASE_AFTER=$sha
  OUTCOME=adopted
}

prune() {
  step "prune"
  local keep=() r tag s removed=0
  mapfile -t keep < <(tail -n "$KEEP_RELEASES" "$STATE/releases")
  for r in $(read_state current) $(read_state previous); do
    printf '%s\n' "${keep[@]}" | grep -qx "$r" || keep+=("$r")
  done
  while read -r r; do
    [[ -n $r ]] || continue
    printf '%s\n' "${keep[@]}" | grep -qx "$r" && continue
    tag=$(tag_of "$r")
    for s in "${SERVICES[@]}"; do
      docker image rm "synapse-live/$s:$tag" >/dev/null 2>&1 || true
    done
    rm -f "$STATE/override-$tag.yml"
    removed=$((removed + 1))
  done <"$STATE/releases"
  printf '%s\n' "${keep[@]}" >"$STATE/releases.keep"
  grep -xF -f "$STATE/releases.keep" "$STATE/releases" >"$STATE/releases.tmp" || true
  mv "$STATE/releases.tmp" "$STATE/releases"
  rm -f "$STATE/releases.keep"
  local old=()
  mapfile -t old < <(ls -1 "$BACKUPS" | grep -E '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{12}$' | sort | head -n "-$KEEP_BACKUPS")
  for b in "${old[@]}"; do
    [[ -n $b ]] && rm -rf -- "${BACKUPS:?}/$b"
  done
  step_done ok "releases removed: $removed, backups removed: ${#old[@]}"
}

# Starts a kept release from its images and verifies it.
start_release() {
  local sha=$1 others=$2 tag
  tag=$(tag_of "$sha")
  checkout "$sha" || return 1
  step "start $tag"
  if ! dc "$tag" up -d --no-build --pull never --force-recreate >&2; then
    step_done failed "compose up failed"
    return 1
  fi
  step_done ok
  verify_release "$tag" "$others"
}

# Brings the recorded current release back after a failed change.
restore_current() {
  local current=$1 others=$2
  log "restoring $current"
  if start_release "$current" "$others"; then
    RELEASE_AFTER=$current
    return 0
  fi
  RELEASE_AFTER=
  return 1
}

cmd_deploy() {
  local wanted=${1:-}
  [[ -n $wanted ]] || die "usage: live-deploy.sh deploy <commit>"
  local current cur_tag
  current=$(read_state current)
  RELEASE_BEFORE=$current
  LIVE_CURRENT=$current

  step "check starting point"
  [[ -n $current ]] || {
    step_done failed "no current release recorded; run adopt first"
    exit 1
  }
  cur_tag=$(tag_of "$current")
  [[ -z $(git_repo status --porcelain) ]] || {
    step_done failed "checkout has local changes"
    exit 1
  }
  [[ $(git_repo rev-parse HEAD) == "$current" ]] || {
    step_done failed "checkout is not the current release"
    exit 1
  }
  local h
  for h in "${HOMES[@]}"; do
    docker volume inspect "${PROJECT}_$h" >/dev/null 2>&1 || {
      step_done failed "volume ${PROJECT}_$h is missing"
      exit 1
    }
  done
  images_kept "$cur_tag" || {
    step_done failed "images of the current release are not tagged"
    exit 1
  }
  local need_kb last_backup free_kb
  last_backup=$(ls -1 "$BACKUPS" | grep -E '^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{12}$' | sort | tail -n1 || true)
  if [[ -n $last_backup ]]; then
    need_kb=$(($(du -sk "$BACKUPS/$last_backup" | cut -f1) * 2))
  else
    need_kb=$MIN_FREE_KB
  fi
  free_kb=$(df -Pk "$BACKUPS" | awk 'NR == 2 { print $4 }')
  ((free_kb >= need_kb)) || {
    step_done failed "free disk ${free_kb} KB, needs ${need_kb} KB"
    exit 1
  }
  local others
  others=$(other_containers)
  step_done ok "current $cur_tag"
  LIVE_OTHERS=$others

  step "fetch and build"
  local sha tag
  if ! sha=$(fetch_commit "$wanted"); then
    step_done failed "fetch failed"
    exit 1
  fi
  tag=$(tag_of "$sha")
  if [[ $sha == "$current" ]]; then
    step_done failed "$tag is already the current release"
    exit 1
  fi
  checkout "$sha" || {
    step_done failed "checkout failed"
    checkout "$current" || log "the checkout is not the current release; fix it before the next run"
    exit 1
  }
  local want_version version
  want_version=$(expected_synapse_version)
  if ! dc "$tag" build >&2; then
    checkout "$current"
    step_done failed "build failed"
    exit 1
  fi
  for s in "${BACKENDS[@]}"; do
    version=$(docker run --rm --network none --entrypoint synapse "synapse-live/$s:$tag" --version 2>/dev/null | head -n1 || true)
    if [[ -z $want_version || $version != *"$want_version"* ]]; then
      checkout "$current"
      step_done failed "$s image reports '${version:-nothing}', expected $want_version"
      exit 1
    fi
  done
  step_done ok "built $tag with Synapse $want_version"

  step "stop and record terminals"
  record_terminals "$cur_tag"
  # From here until the outcome is known, a signal starts the current release again.
  CHANGING=1
  if ! dc "$cur_tag" stop >&2; then
    step_done failed "compose stop failed"
    checkout "$current"
    dc "$cur_tag" start >&2 || true
    exit 1
  fi
  step_done ok

  step "back up homes"
  local dir
  dir="$BACKUPS/$(date -u +%Y%m%dT%H%M%SZ)-$tag"
  mkdir -m 700 "$dir"
  local backup_failed=""
  for h in "${HOMES[@]}"; do
    if ! docker run --rm --network none --user 0 --entrypoint tar \
      -v "${PROJECT}_$h:/from:ro" -v "$dir:/to" "synapse-live/backend_a:$cur_tag" \
      -C /from -czf "/to/$h.tgz" . >&2; then
      backup_failed=$h
      break
    fi
    chmod 600 "$dir/$h.tgz" 2>/dev/null || true
    gzip -t "$dir/$h.tgz" 2>/dev/null || {
      backup_failed=$h
      break
    }
  done
  if [[ -n $backup_failed ]]; then
    step_done failed "backup of $backup_failed failed"
    rm -rf -- "$dir"
    checkout "$current"
    step "start $cur_tag again"
    dc "$cur_tag" start >&2 && step_done ok || step_done failed
    if verify_release "$cur_tag" "$others"; then
      OUTCOME=deploy-failed-restored
      RELEASE_AFTER=$current
    else
      OUTCOME=restore-failed
      RELEASE_AFTER=
    fi
    CHANGING=0
    exit 1
  fi
  step_done ok "$(basename "$dir")"

  if start_release "$sha" "$others"; then
    write_state previous "$current"
    write_state current "$sha"
    remember_release "$sha"
    RELEASE_AFTER=$sha
    OUTCOME=deployed
    CHANGING=0
    prune
    return 0
  fi

  log "verification failed; rolling back to $cur_tag"
  local failed_checks=("${CHECKS_JSON[@]}")
  remember_release "$sha"
  if restore_current "$current" "$others"; then
    OUTCOME=deploy-failed-restored
  else
    OUTCOME=restore-failed
  fi
  CHANGING=0
  CHECKS_JSON=("${failed_checks[@]}" "${CHECKS_JSON[@]}")
  exit 1
}

cmd_rollback() {
  local current target
  current=$(read_state current)
  RELEASE_BEFORE=$current
  LIVE_CURRENT=$current
  step "check rollback target"
  [[ -n $current ]] || {
    step_done failed "no current release recorded"
    exit 1
  }
  if [[ -n ${1:-} ]]; then
    target=$(grep -m1 "^$1" "$STATE/releases" 2>/dev/null || true)
  else
    target=$(read_state previous)
  fi
  [[ -n $target ]] || {
    step_done failed "no such kept release"
    exit 1
  }
  [[ $target != "$current" ]] || {
    step_done failed "$(tag_of "$target") is already the current release"
    exit 1
  }
  images_kept "$(tag_of "$target")" || {
    step_done failed "images of $(tag_of "$target") are no longer kept"
    exit 1
  }
  [[ -z $(git_repo status --porcelain) ]] || {
    step_done failed "checkout has local changes"
    exit 1
  }
  git_repo cat-file -e "$target^{commit}" 2>/dev/null || fetch_commit "$target" >/dev/null || {
    step_done failed "commit $target is not available"
    exit 1
  }
  local others
  others=$(other_containers)
  step_done ok "$(tag_of "$current") -> $(tag_of "$target")"
  LIVE_OTHERS=$others

  step "record terminals"
  record_terminals "$(tag_of "$current")"
  step_done ok
  CHANGING=1

  if start_release "$target" "$others"; then
    write_state previous "$current"
    write_state current "$target"
    remember_release "$target"
    RELEASE_AFTER=$target
    OUTCOME=rolled-back
    CHANGING=0
    return 0
  fi
  local failed_checks=("${CHECKS_JSON[@]}")
  if restore_current "$current" "$others"; then
    OUTCOME=rollback-failed-restored
  else
    OUTCOME=restore-failed
  fi
  CHANGING=0
  CHECKS_JSON=("${failed_checks[@]}" "${CHECKS_JSON[@]}")
  exit 1
}

main() {
  local action=${1:-}
  shift || true
  case $action in
  status)
    guard
    cmd_status "$@"
    ;;
  adopt | deploy | rollback)
    begin_run "$action"
    guard
    take_lock
    "cmd_$action" "$@"
    ;;
  *)
    sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
  esac
}

main "$@"
