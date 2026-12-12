# Zsh functions (widgets)

# zfghqcd_widget: Fuzzy find ghq repositories and cd into them
zfghqcd_widget() {
  local dir
  # Ensure ghq and fzf are installed and in PATH for this to work
  if command -v ghq &>/dev/null && command -v fzf &>/dev/null; then
    dir=$(ghq list --full-path | fzf)

    if [[ -n "$dir" ]]; then
      cd "$dir"

      # Re-run precmd functions to update prompt (e.g., git status)
      # This ensures the prompt updates correctly after changing directory
      local precmd
      for precmd in $precmd_functions; do
        $precmd
      done

      zle reset-prompt # Reset prompt to reflect new directory
    fi
  else
    echo "Error: 'ghq' or 'fzf' not found. Cannot use zfghqcd_widget." >&2
  fi
}

# zfcd_widget: Fuzzy find zoxide history and cd into them
zfcd_widget() {
  local dir
  # Ensure zoxide and fzf are installed for this to work
  if command -v zoxide &>/dev/null && command -v fzf &>/dev/null; then
    dir=$(zoxide query -l | fzf)

    if [[ -n "$dir" ]]; then
      cd "$dir"

      # Re-run precmd functions to update prompt
      local precmd
      for precmd in $precmd_functions; do
        $precmd
      done

      zle reset-prompt # Reset prompt to reflect new directory
    fi
  else
    echo "Error: 'zoxide' or 'fzf' not found. Cannot use zfcd_widget." >&2
  fi
}

bootwin() {
  win_id=$(efibootmgr | grep -i windows | head -n1 | sed 's/Boot\([0-9A-F]*\).*/\1/')

  if [[ -z "$win_id" ]]; then
    echo "Windows boot entry not found!"
    return 1
  fi

  echo "Booting Windows (Boot$win_id) on next reboot..."
  sudo efibootmgr --bootnext "$win_id" && sudo systemctl reboot
}

function gpg-reload() {
  echo "🔄 Restarting GPG Agent..."
  gpgconf --kill gpg-agent
  gpg-connect-agent reloadagent /bye
  echo "✅ GPG Agent successfully reset!"
}


infi() {
    if [[ -z "$1" ]]; then
        echo "Usage: infi <env>"
        return 1
    fi

    local ENV="$1"
    shift

    infisical secrets --env="$ENV" --plain --silent | \
    grep -v '^$' | \
    while IFS= read -r line; do
        if [[ "$line" == *=* ]]; then
            local key="${line%%=*}"
            local val="${line#*=}"
            eval "export $key=$(printf '%q' "$val")"
        fi
    done

    echo "Environment '$ENV' loaded."
}

git-gc() {
  git diff --cached --quiet && {
    echo "No staged changes"
    return 1
  }

  local tmp rc
  tmp=$(mktemp) || return 1

  agy \
    --model 'Gemini 4 Hydrogen (Low)' \
    --print \
    "$(
      cat ~/.config/zsh/git.md
      printf '\n\nOnly analyze staged changes below:\n\n'
      git diff --cached
    )" > "$tmp"

  if [[ ! -s "$tmp" ]]; then
    rm -f "$tmp"
    echo "Failed to generate commit message"
    return 1
  fi

  echo "---- Commit Message ----"
  cat "$tmp"
  echo "------------------------"

  git commit --edit --file "$tmp"
  rc=$?

  rm -f "$tmp"
  return $rc
}

git-st() {
  local lines
  lines=("${(@f)$(git status --short --no-renames | fzf -m --ansi)}")

  [[ ${#lines[@]} -eq 0 ]] && return 0

  local line index_status file
  for line in "${lines[@]}"; do
    index_status="${line[1]}"
    file="${line[4,-1]}"

    if [[ "$index_status" == " " || "$index_status" == "?" ]]; then
      git add -- "$file"
    else
      git restore --staged -- "$file"
    fi
  done
}

# Copy to host clipboard via OSC 52 (Tmux Supported)
# clip() {
#   local input=$(tr -d '\n\r ' | base64 -w 0)
#   if [ -n "$TMUX" ]; then
#     printf "\033Ptmux;\033\033]52;c;%s\a\033\\" "$input"
#   else
#     printf "\033]52;c;%s\a" "$input"
#   fi
# }
#

# Load .env variables to environment
load-env() {
  local file="${1:-.env}"
  if [ -f "$file" ]; then
    export $(grep -v '^#' "$file" | xargs)
    echo "✅ Environment variables loaded from '$file'"
  else
    echo "❌ Error: File '$file' not found." >&2
    return 1
  fi
}

# -----------------------------------------------------------------------------
# Internal helpers
# -----------------------------------------------------------------------------

_dev_require() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "Error: Required command '$1' was not found." >&2
    return 127
  }
}

# Make sure the container backend is available before invoking devcontainer.
# On macOS this normally means starting the selected Colima context first.
_dev_require_container_runtime() {
  _dev_require docker || return

  if docker info >/dev/null 2>&1; then
    return 0
  fi

  local context
  context="$(docker context show 2>/dev/null)"

  if [[ "$context" == "colima" &&
        "${DEV_UP_AUTO_START_COLIMA:-1}" == "1" ]] &&
     command -v colima >/dev/null 2>&1; then
    echo "Container runtime is not running; starting Colima..." >&2

    if colima start >/dev/null 2>&1 &&
       docker info >/dev/null 2>&1; then
      return 0
    fi
  fi

  echo "Error: Container runtime is unavailable for Docker context '$context'." >&2

  if [[ "$context" == "colima" ]]; then
    echo "Run 'colima start' and retry. Set DEV_UP_AUTO_START_COLIMA=0 to disable automatic startup." >&2
  else
    echo "Start Docker Desktop/OrbStack (or the selected container runtime) and retry." >&2
  fi

  return 1
}

# Find the host workspace root.
#
# Supported markers:
#   .devcontainer.json
#   .devcontainer/
#   .git
_dev_workspace_root() {
  local dir="${1:-$PWD}"

  dir="$(cd "$dir" 2>/dev/null && pwd -P)" || {
    echo "Error: Cannot resolve workspace path '$dir'." >&2
    return 1
  }

  while :; do
    if [[ -f "$dir/.devcontainer.json" ||
          -d "$dir/.devcontainer" ||
          -e "$dir/.git" ]]; then
      printf '%s\n' "$dir"
      return 0
    fi

    [[ "$dir" == "/" ]] && break
    dir="$(dirname "$dir")"
  done

  echo "Error: No workspace root containing .devcontainer, .devcontainer.json, or .git was found." >&2
  return 1
}

# Read a Docker container label.
_dev_label() {
  local container_id="$1"
  local key="$2"
  local value

  value="$(
    docker inspect "$container_id" \
      --format "{{ index .Config.Labels \"$key\" }}" \
      2>/dev/null
  )" || return 1

  case "$value" in
    '<no value>'|'null')
      value=""
      ;;
  esac

  printf '%s\n' "$value"
}

# Read a property from devcontainer.metadata.
#
# devcontainer.metadata can be either:
#   - a JSON object
#   - a JSON array of objects
#
# The last matching value is used because later metadata entries normally
# represent more specific configuration.
_dev_metadata_value() {
  local container_id="$1"
  local key="$2"
  local metadata

  metadata="$(
    _dev_label "$container_id" "devcontainer.metadata"
  )" || return

  [[ -n "$metadata" ]] || return 0

  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$metadata" |
      jq -r --arg key "$key" '
        (if type == "array" then . else [.] end)
        | reverse
        | map(select(type == "object" and .[$key] != null and .[$key] != ""))
        | first
        | .[$key] // empty
      ' 2>/dev/null
    return 0
  fi

  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$metadata" |
      python3 -c '
import json
import sys

key = sys.argv[1]

try:
    metadata = json.load(sys.stdin)
except Exception:
    raise SystemExit(0)

if isinstance(metadata, dict):
    items = [metadata]
elif isinstance(metadata, list):
    items = metadata
else:
    items = []

for item in reversed(items):
    if not isinstance(item, dict):
        continue

    value = item.get(key)

    if value is not None and value != "":
        if isinstance(value, (dict, list)):
            print(json.dumps(value))
        else:
            print(value)
        break
' "$key" 2>/dev/null
  fi
}

# Return all containers associated with the host workspace.
_dev_workspace_container_ids() {
  local ws_dir="$1"
  local state="${2:-all}"

  if [[ "$state" == "running" ]]; then
    docker ps \
      --filter "label=devcontainer.local_folder=$ws_dir" \
      --format '{{.ID}}'
  else
    docker ps -a \
      --filter "label=devcontainer.local_folder=$ws_dir" \
      --format '{{.ID}}'
  fi
}

# Return the primary devcontainer for the workspace.
_dev_primary_container_id() {
  local ws_dir="$1"
  local state="${2:-all}"
  local ids
  local count

  ids="$(
    _dev_workspace_container_ids "$ws_dir" "$state"
  )" || return

  count="$(
    printf '%s\n' "$ids" |
      awk 'NF { count++ } END { print count + 0 }'
  )"

  case "$count" in
    0)
      if [[ "$state" == "running" ]]; then
        echo "Error: No running devcontainer found for workspace '$ws_dir'." >&2
      else
        echo "Error: No devcontainer found for workspace '$ws_dir'." >&2
      fi

      return 1
      ;;

    1)
      printf '%s\n' "$ids"
      return 0
      ;;
  esac

  # Multiple running primary containers are ambiguous.
  if [[ "$state" == "running" ]]; then
    echo "Error: Multiple running devcontainers found for workspace '$ws_dir':" >&2
    printf '%s\n' "$ids" >&2
    echo "Remove stale containers before continuing." >&2
    return 1
  fi

  # Prefer the single running container when stopped containers from old
  # rebuilds remain.
  local running_ids
  local running_count

  running_ids="$(
    _dev_workspace_container_ids "$ws_dir" running
  )" || return

  running_count="$(
    printf '%s\n' "$running_ids" |
      awk 'NF { count++ } END { print count + 0 }'
  )"

  if [[ "$running_count" == "1" ]]; then
    printf '%s\n' "$running_ids"
    return 0
  fi

  # docker ps -a returns newer containers first.
  local newest_id

  newest_id="$(
    printf '%s\n' "$ids" |
      awk 'NF { print; exit }'
  )"

  echo "Warning: Multiple devcontainers found; using newest container '$newest_id'." >&2
  printf '%s\n' "$newest_id"
}

_dev_container_is_running() {
  local container_id="$1"
  local running

  running="$(
    docker inspect "$container_id" \
      --format '{{.State.Running}}' \
      2>/dev/null
  )" || return 1

  [[ "$running" == "true" ]]
}

# Return remoteUser from devcontainer metadata.
#
# Falls back to the Docker image/container user when remoteUser is absent.
_dev_remote_user() {
  local container_id="$1"
  local user_name

  user_name="$(
    _dev_metadata_value "$container_id" "remoteUser"
  )" || return

  if [[ -z "$user_name" ]]; then
    user_name="$(
      docker inspect "$container_id" \
        --format '{{.Config.User}}' \
        2>/dev/null
    )"
  fi

  case "$user_name" in
    '<no value>'|'null')
      user_name=""
      ;;
  esac

  printf '%s\n' "$user_name"
}

# Check whether a workspace candidate is usable.
#
# When the container is running, verify that the directory exists.
# When stopped, trust Docker metadata because docker exec is unavailable.
_dev_workspace_candidate_is_valid() {
  local container_id="$1"
  local candidate="$2"

  [[ -n "$candidate" ]] || return 1
  [[ "$candidate" == /* ]] || return 1
  [[ "$candidate" != "/" ]] || return 1

  if _dev_container_is_running "$container_id"; then
    docker exec "$container_id" \
      test -d "$candidate" \
      >/dev/null 2>&1
  else
    return 0
  fi
}

# Detect the workspace root inside the container.
#
# Detection order:
#   1. workspaceFolder from devcontainer.metadata
#   2. remoteWorkspaceFolder from devcontainer.metadata
#   3. Map the host workspace through Docker mount metadata
#   4. Common Dev Container workspace locations
#   5. Docker image/container WorkingDir, excluding "/"
#
# This does not assume that the workspace is under /workspace or /workspaces.
_dev_container_workspace_dir() {
  local container_id="$1"
  local ws_dir="$2"

  local workspace_dir
  local project_name
  local candidate

  project_name="$(basename "$ws_dir")"

  # ---------------------------------------------------------------------------
  # 1. workspaceFolder from devcontainer metadata
  # ---------------------------------------------------------------------------

  workspace_dir="$(
    _dev_metadata_value "$container_id" "workspaceFolder"
  )" || return

  if _dev_workspace_candidate_is_valid \
    "$container_id" \
    "$workspace_dir"; then

    printf '%s\n' "$workspace_dir"
    return 0
  fi

  # ---------------------------------------------------------------------------
  # 2. remoteWorkspaceFolder from devcontainer metadata
  # ---------------------------------------------------------------------------

  workspace_dir="$(
    _dev_metadata_value "$container_id" "remoteWorkspaceFolder"
  )" || return

  if _dev_workspace_candidate_is_valid \
    "$container_id" \
    "$workspace_dir"; then

    printf '%s\n' "$workspace_dir"
    return 0
  fi

  # ---------------------------------------------------------------------------
  # 3. Match host workspace against Docker mounts
  # ---------------------------------------------------------------------------

  if command -v python3 >/dev/null 2>&1; then
    workspace_dir="$(
      docker inspect "$container_id" \
        --format '{{json .Mounts}}' \
        2>/dev/null |
        python3 -c '
import json
import os
import posixpath
import re
import sys

host_workspace = os.path.realpath(sys.argv[1])
project_name = os.path.basename(host_workspace.rstrip(os.sep))

try:
    mounts = json.load(sys.stdin)
except Exception:
    raise SystemExit(0)

exact_matches = []
fallbacks = []


def source_variants(source):
    source = os.path.normpath(source)
    variants = {source, os.path.realpath(source)}

    # Docker Desktop commonly reports macOS paths with /host_mnt.
    if source.startswith("/host_mnt/"):
        variants.add(source[len("/host_mnt"):])

    # Another Docker Desktop mount prefix.
    prefix = "/run/desktop/mnt/host"

    if source.startswith(prefix + "/"):
        stripped = source[len(prefix):]
        variants.add(stripped)

        # Some versions insert a drive/share component before /Users.
        users_match = re.search(r"(/Users/.*)$", source)

        if users_match:
            variants.add(users_match.group(1))

    return variants


for mount in mounts:
    source = mount.get("Source") or ""
    destination = mount.get("Destination") or ""
    mount_type = mount.get("Type") or ""

    if not destination or not destination.startswith("/"):
        continue

    destination = posixpath.normpath(destination)
    destination_base = posixpath.basename(destination.rstrip("/"))

    # Strong fallback: destination itself uses the project name.
    if destination_base == project_name:
        fallbacks.append((100, destination))

    # Common workspace roots, used only when no exact source mapping exists.
    if destination in ("/workspace", "/workspaces"):
        fallbacks.append((40, destination))

    if destination in (
        f"/workspace/{project_name}",
        f"/workspaces/{project_name}",
    ):
        fallbacks.append((110, destination))

    if not source:
        continue

    source_base = os.path.basename(source.rstrip("/"))

    # Useful when Docker Desktop rewrites the host source path.
    if source_base == project_name:
        rank = 90 if mount_type == "bind" else 70
        fallbacks.append((rank, destination))

    for source_path in source_variants(source):
        try:
            relative = os.path.relpath(
                host_workspace,
                source_path,
            )
        except ValueError:
            continue

        if relative == os.pardir:
            continue

        if relative.startswith(os.pardir + os.sep):
            continue

        if relative == ".":
            target = destination
        else:
            relative = relative.replace(os.sep, "/")
            target = posixpath.normpath(
                posixpath.join(destination, relative)
            )

        # Prefer the most specific matching source mount.
        exact_matches.append(
            (len(source_path), target)
        )


if exact_matches:
    print(max(exact_matches, key=lambda item: item[0])[1])
elif fallbacks:
    print(max(fallbacks, key=lambda item: item[0])[1])
' "$ws_dir"
    )"
  else
    workspace_dir=""
  fi

  if _dev_workspace_candidate_is_valid \
    "$container_id" \
    "$workspace_dir"; then

    printf '%s\n' "$workspace_dir"
    return 0
  fi

  # ---------------------------------------------------------------------------
  # 4. Try common Dev Container paths
  # ---------------------------------------------------------------------------

  for candidate in \
    "/workspaces/$project_name" \
    "/workspace/$project_name" \
    "/workspace" \
    "/src/$project_name" \
    "/app/$project_name" \
    "/app"
  do
    if _dev_workspace_candidate_is_valid \
      "$container_id" \
      "$candidate"; then

      printf '%s\n' "$candidate"
      return 0
    fi
  done

  # ---------------------------------------------------------------------------
  # 5. Fall back to Docker WorkingDir, excluding "/"
  # ---------------------------------------------------------------------------

  workspace_dir="$(
    docker inspect "$container_id" \
      --format '{{.Config.WorkingDir}}' \
      2>/dev/null
  )"

  case "$workspace_dir" in
    ''|'/'|'<no value>'|'null')
      workspace_dir=""
      ;;
  esac

  if _dev_workspace_candidate_is_valid \
    "$container_id" \
    "$workspace_dir"; then

    printf '%s\n' "$workspace_dir"
    return 0
  fi

  echo "Warning: Could not detect container workspace directory." >&2
  return 0
}

# Map the current host directory into the corresponding directory inside the
# container.
#
# Example:
#
# Host:
#   /Users/onez/Repos/project/apps/api
#
# Container workspace:
#   /opt/source/project
#
# Result:
#   /opt/source/project/apps/api
#
# If the mapped subdirectory does not exist, fall back to the container
# workspace root.
_dev_container_cwd() {
  local container_id="$1"
  local ws_dir="$2"
  local host_dir="${3:-$PWD}"

  local workspace_dir
  local relative
  local candidate

  workspace_dir="$(
    _dev_container_workspace_dir "$container_id" "$ws_dir"
  )" || return

  [[ -n "$workspace_dir" ]] || return 0

  host_dir="$(
    cd "$host_dir" 2>/dev/null &&
      pwd -P
  )" || host_dir="$ws_dir"

  case "$host_dir" in
    "$ws_dir")
      candidate="$workspace_dir"
      ;;

    "$ws_dir"/*)
      relative="${host_dir#"$ws_dir"/}"
      candidate="${workspace_dir%/}/$relative"
      ;;

    *)
      candidate="$workspace_dir"
      ;;
  esac

  if _dev_workspace_candidate_is_valid \
    "$container_id" \
    "$candidate"; then

    printf '%s\n' "$candidate"
  else
    printf '%s\n' "$workspace_dir"
  fi
}

# Return the primary container for a single-container devcontainer,
# or every container belonging to the same Compose project.
_dev_scope_container_ids() {
  local ws_dir="$1"
  local primary_id="$2"
  local state="${3:-all}"
  local compose_project

  compose_project="$(
    _dev_label "$primary_id" "com.docker.compose.project"
  )" || return

  if [[ -n "$compose_project" ]]; then
    if [[ "$state" == "running" ]]; then
      docker ps \
        --filter "label=com.docker.compose.project=$compose_project" \
        --format '{{.ID}}'
    else
      docker ps -a \
        --filter "label=com.docker.compose.project=$compose_project" \
        --format '{{.ID}}'
    fi
  else
    _dev_workspace_container_ids "$ws_dir" "$state"
  fi
}

_dev_for_each_container() {
  local docker_action="$1"
  local ids="$2"
  shift 2

  local container_id
  local rc=0

  while IFS= read -r container_id; do
    [[ -z "$container_id" ]] && continue
    docker "$docker_action" "$@" "$container_id" || rc=$?
  done <<EOF
$ids
EOF

  return "$rc"
}

# -----------------------------------------------------------------------------
# Execute inside devcontainer using native docker exec
# -----------------------------------------------------------------------------

_dev_exec_kill_session() {
  local container_id="$1"
  local user_name="$2"
  local session_file="$3"
  local -a cleanup_args

  cleanup_args=()
  if [[ -n "$user_name" ]]; then
    cleanup_args+=(
      -u "$user_name"
    )
  fi

  docker exec \
    "${cleanup_args[@]}" \
    "$container_id" \
    sh -c '
      session_file="$1"
      root_pid=""
      if [ -r "$session_file" ]; then
        root_pid="$(cat "$session_file" 2>/dev/null)"
        case "$root_pid" in
          ""|*[!0-9]*) root_pid="" ;;
        esac
      fi

      kill_tree() {
        for child in $(pgrep -P "$1" 2>/dev/null); do
          kill_tree "$child"
        done
        kill -TERM "$1" 2>/dev/null || true
      }

      kill_tree_force() {
        for child in $(pgrep -P "$1" 2>/dev/null); do
          kill_tree_force "$child"
        done
        kill -KILL "$1" 2>/dev/null || true
      }

      kill_marked() {
        for process_dir in /proc/[0-9]*; do
          pid="${process_dir##*/}"
          if [ -r "$process_dir/environ" ] &&
             tr "\\0" "\\n" < "$process_dir/environ" 2>/dev/null |
               grep -Fqx "DEV_EXEC_SESSION_FILE=$session_file"; then
            kill -TERM "$pid" 2>/dev/null || true
          fi
        done
      }

      kill_marked_force() {
        for process_dir in /proc/[0-9]*; do
          pid="${process_dir##*/}"
          if [ -r "$process_dir/environ" ] &&
             tr "\\0" "\\n" < "$process_dir/environ" 2>/dev/null |
               grep -Fqx "DEV_EXEC_SESSION_FILE=$session_file"; then
            kill -KILL "$pid" 2>/dev/null || true
          fi
        done
      }

      if [ -n "$root_pid" ]; then
        kill_tree "$root_pid"
      fi
      kill_marked
      sleep 0.2
      if [ -n "$root_pid" ]; then
        kill_tree_force "$root_pid"
      fi
      kill_marked_force
      rm -f -- "$session_file"
    ' \
    dev-exec-cleanup \
    "$session_file" \
    >/dev/null 2>&1 || true
}

dev-exec() {
  _dev_require docker || return

  local ws_dir
  local container_id
  local user_name
  local workdir
  local session_file
  local session_id

  local -a docker_args
  local -a io_args

  ws_dir="$(
    _dev_workspace_root
  )" || return

  container_id="$(
    _dev_primary_container_id "$ws_dir" running
  )" || return

  user_name="$(
    _dev_remote_user "$container_id"
  )" || return

  # Preserve the current host subdirectory when it exists inside the
  # container. Otherwise, enter the container workspace root.
  workdir="$(
    _dev_container_cwd "$container_id" "$ws_dir" "$PWD"
  )" || return

  # Optional explicit override:
  #
  #   DEV_EXEC_WORKDIR=/tmp dev-exec
  #
  if [[ -n "${DEV_EXEC_WORKDIR:-}" ]]; then
    if docker exec "$container_id" \
      test -d "$DEV_EXEC_WORKDIR" \
      >/dev/null 2>&1; then

      workdir="$DEV_EXEC_WORKDIR"
    else
      echo "Error: DEV_EXEC_WORKDIR '$DEV_EXEC_WORKDIR' does not exist in the container." >&2
      return 1
    fi
  fi

  session_id="$$-${RANDOM}-$(date +%s)"
  session_file="/tmp/dev-exec-${session_id}.pid"

  docker_args=()

  docker_args+=(
    -e "DEV_EXEC_SESSION_FILE=$session_file"
  )

  if [[ -n "$user_name" ]]; then
    docker_args+=(
      -u "$user_name"
    )
  fi

  if [[ -n "$workdir" ]]; then
    docker_args+=(
      -w "$workdir"
    )
  fi

  docker_args+=(
    -e "TERM=${TERM:-xterm-256color}"
    -e "COLORTERM=${COLORTERM:-truecolor}"
  )

  # Keep stdin connected in all cases.
  # Add a TTY only when both stdin and stdout are terminals.
  io_args=(-i)

  if [[ -t 0 && -t 1 ]]; then
    io_args+=(-t)
  fi

  if [[ $# -eq 0 ]]; then
    (
      trap '_dev_exec_kill_session "$container_id" "$user_name" "$session_file"' EXIT
      trap '_dev_exec_kill_session "$container_id" "$user_name" "$session_file"; exit 143' HUP INT TERM

      docker exec \
        "${io_args[@]}" \
        "${docker_args[@]}" \
        "$container_id" \
        sh -c '
        resolved_home=""

        if command -v getent >/dev/null 2>&1; then
          resolved_home="$(
            getent passwd "$(id -u)" 2>/dev/null |
              awk -F: "NR == 1 { print \$6 }"
          )"
        fi

        if [ -z "$resolved_home" ] &&
           [ -r /etc/passwd ]; then

          resolved_home="$(
            awk -F: \
              -v uid="$(id -u)" \
              "$3 == uid { print \$6; exit }" \
              /etc/passwd
          )"
        fi

        if [ -n "$resolved_home" ]; then
          export HOME="$resolved_home"
        fi

        export PATH="$HOME/.local/bin:$PATH"

        session_file="${DEV_EXEC_SESSION_FILE:-}"
        printf "%s\n" "$$" > "$session_file"

        for candidate in \
          "$HOME/.local/bin/zsh" \
          /usr/local/bin/zsh \
          /usr/bin/zsh \
          /bin/zsh \
          /usr/local/bin/bash \
          /usr/bin/bash \
          /bin/bash \
          /bin/sh
        do
          if [ -x "$candidate" ]; then
            exec "$candidate" -il
          fi
        done

        exec sh -il
      '
    )
  else
    (
      trap '_dev_exec_kill_session "$container_id" "$user_name" "$session_file"' EXIT
      trap '_dev_exec_kill_session "$container_id" "$user_name" "$session_file"; exit 143' HUP INT TERM

      docker exec \
        "${io_args[@]}" \
        "${docker_args[@]}" \
        "$container_id" \
        sh -c '
        resolved_home=""

        if command -v getent >/dev/null 2>&1; then
          resolved_home="$(
            getent passwd "$(id -u)" 2>/dev/null |
              awk -F: "NR == 1 { print \$6 }"
          )"
        fi

        if [ -z "$resolved_home" ] &&
           [ -r /etc/passwd ]; then

          resolved_home="$(
            awk -F: \
              -v uid="$(id -u)" \
              "$3 == uid { print \$6; exit }" \
              /etc/passwd
          )"
        fi

        if [ -n "$resolved_home" ]; then
          export HOME="$resolved_home"
        fi

        export PATH="$HOME/.local/bin:$PATH"

        session_file="${DEV_EXEC_SESSION_FILE:-}"
        printf "%s\n" "$$" > "$session_file"
        exec "$@"
      ' \
        dev-exec \
        "$@"
    )
  fi
}

# -----------------------------------------------------------------------------
# Create or start devcontainer
# -----------------------------------------------------------------------------

dev-up() {
  _dev_require_container_runtime || return
  _dev_require devcontainer || return

  local ws_dir
  local codex_state
  local agy_state
  local dotfiles
  local container_id
  local user_name
  local remote_user
  local devcfg
  local workdir
  local setup_stamp
  local setup_mode
  local setup_revision

  local -a mount_args
  local -a docker_args

  ws_dir="$(
    _dev_workspace_root
  )" || return

  codex_state="$HOME/.local/share/devcontainer-codex"
  agy_state="$HOME/.local/share/devcontainer-agy"
  dotfiles="${DOTFILES_DIR:-$HOME/Repos/github.com/gbb19/dotfiles}"

  if [[ ! -d "$dotfiles" ]]; then
    if [[ -d "$HOME/.local/share/dotfiles" ]]; then
      dotfiles="$HOME/.local/share/dotfiles"
    elif [[ -d "$HOME/dotfiles" ]]; then
      dotfiles="$HOME/dotfiles"
    elif command -v git >/dev/null 2>&1; then
      echo "📦 Dotfiles not found locally. Cloning from github.com/gbb19/dotfiles..."
      mkdir -p "$(dirname "$dotfiles")"
      git clone git@github.com:gbb19/dotfiles.git "$dotfiles" 2>/dev/null || \
      git clone https://github.com/gbb19/dotfiles.git "$dotfiles" || true
    fi
  fi

  mkdir -p "$codex_state" || return
  mkdir -p "$agy_state" || return

  codex_state="$(
    cd "$codex_state" &&
      pwd -P
  )" || return

  agy_state="$(
    cd "$agy_state" &&
      pwd -P
  )" || return

  mount_args=(
    --mount "type=bind,source=$codex_state,target=/codex-home"
    --mount "type=bind,source=$agy_state,target=/agy-home"
  )

  remote_user="vscode"
  devcfg=""

  if [[ -f "$ws_dir/.devcontainer/devcontainer.json" ]]; then
    devcfg="$ws_dir/.devcontainer/devcontainer.json"
  elif [[ -f "$ws_dir/.devcontainer.json" ]]; then
    devcfg="$ws_dir/.devcontainer.json"
  fi

  if [[ -n "$devcfg" ]] && command -v jq >/dev/null 2>&1; then
    local parsed_user
    parsed_user="$(jq -r '.remoteUser // .containerUser // empty' "$devcfg" 2>/dev/null)"
    if [[ -n "$parsed_user" && "$parsed_user" != "null" ]]; then
      remote_user="$parsed_user"
    fi
  fi

  if [[ -d "$HOME/.ssh" ]]; then
    local target_ssh
    if [[ "$remote_user" == "root" ]]; then
      target_ssh="/root/.ssh"
    else
      target_ssh="/home/$remote_user/.ssh"
    fi

    mount_args+=(
      --mount "type=bind,source=$HOME/.ssh,target=$target_ssh"
    )
  fi

  if [[ -d "$dotfiles" ]]; then
    dotfiles="$(
      cd "$dotfiles" &&
        pwd -P
    )" || return

    mount_args+=(
      --mount "type=bind,source=$dotfiles,target=/opt/personal-dotfiles"
    )

    if [[ -d "$dotfiles/.git" &&
          "${DEV_UP_SKIP_DOTFILES_PULL:-0}" != "1" ]]; then

      if command -v git >/dev/null 2>&1; then
        if ! git -C "$dotfiles" pull --ff-only 2>/dev/null; then
          echo "Warning: Could not update dotfiles; continuing with the local copy." >&2
        fi
      else
        echo "Warning: git was not found; skipping dotfiles update." >&2
      fi
    fi
  else
    echo "Warning: Dotfiles directory '$dotfiles' does not exist; skipping its mount." >&2
    dotfiles=""
  fi

  local -a dev_cli_args
  dev_cli_args=()

  if command -v podman >/dev/null 2>&1; then
    dev_cli_args+=(--docker-path podman)
    if command -v podman-compose >/dev/null 2>&1; then
      dev_cli_args+=(--docker-compose-path podman-compose)
    fi
  fi

  devcontainer up \
    --workspace-folder "$ws_dir" \
    "${mount_args[@]}" \
    "${dev_cli_args[@]}" \
    --no-lockfile \
    "$@" || return

  if [[ -z "$dotfiles" ||
        "${DEV_UP_SKIP_SETUP:-0}" == "1" ]]; then
    return 0
  fi

  if [[ ! -f "$dotfiles/setup/setup_devcontainer.sh" ]]; then
    return 0
  fi

  if [[ ! -x "$dotfiles/setup/setup_devcontainer.sh" ]]; then
    chmod +x "$dotfiles/setup/setup_devcontainer.sh" 2>/dev/null || true
  fi

  container_id="$(
    _dev_primary_container_id "$ws_dir" running
  )" || return

  if command -v shasum >/dev/null 2>&1; then
    setup_revision="$(
      shasum -a 256 "$dotfiles/setup/setup_devcontainer.sh" |
        awk '{ print $1 }'
    )" || return
  elif command -v sha256sum >/dev/null 2>&1; then
    setup_revision="$(
      sha256sum "$dotfiles/setup/setup_devcontainer.sh" |
        awk '{ print $1 }'
    )" || return
  else
    setup_revision="$(
      cksum "$dotfiles/setup/setup_devcontainer.sh" |
        awk '{ print $1 "-" $2 }'
    )" || return
  fi

  setup_stamp="$codex_state/install-${container_id}-${setup_revision}.complete"
  setup_mode="--sync-only"

  if [[ ! -f "$setup_stamp" ||
        "${DEV_UP_FORCE_SETUP:-0}" == "1" ]]; then
    setup_mode="--all"
  fi

  user_name="$(
    _dev_remote_user "$container_id"
  )" || return

  workdir="$(
    _dev_container_workspace_dir "$container_id" "$ws_dir"
  )" || return

  docker_args=()

  if [[ -n "$user_name" ]]; then
    docker_args+=(
      -u "$user_name"
    )
  fi

  if [[ -n "$workdir" ]]; then
    docker_args+=(
      -w "$workdir"
    )
  fi

  # Run dotfiles setup through native docker exec as well.
  docker exec \
    "${docker_args[@]}" \
    "$container_id" \
    sh -c '
      resolved_home=""

      if command -v getent >/dev/null 2>&1; then
        resolved_home="$(
          getent passwd "$(id -u)" 2>/dev/null |
            awk -F: "NR == 1 { print \$6 }"
        )"
      fi

      if [ -z "$resolved_home" ] &&
         [ -r /etc/passwd ]; then

        resolved_home="$(
          awk -F: \
            -v uid="$(id -u)" \
            "$3 == uid { print \$6; exit }" \
            /etc/passwd
        )"
      fi

      if [ -n "$resolved_home" ]; then
        export HOME="$resolved_home"
      fi

      export PATH="$HOME/.local/bin:$PATH"

      exec /opt/personal-dotfiles/setup/setup_devcontainer.sh "$@"
    ' \
    dev-setup \
    "$setup_mode" || return

  if [[ "$setup_mode" == "--all" ]]; then
    touch "$setup_stamp" || {
      echo "Warning: Could not record completion of devcontainer installation." >&2
      return 1
    }
  fi
}

# -----------------------------------------------------------------------------
# Stop existing container(s)
# -----------------------------------------------------------------------------

dev-stop() {
  _dev_require docker || return

  local ws_dir
  local primary_id
  local ids

  ws_dir="$(
    _dev_workspace_root
  )" || return

  primary_id="$(
    _dev_primary_container_id "$ws_dir" all
  )" || return

  ids="$(
    _dev_scope_container_ids \
      "$ws_dir" \
      "$primary_id" \
      running
  )" || return

  if [[ -z "$ids" ]]; then
    echo "Devcontainer is already stopped."
    return 0
  fi

  _dev_for_each_container stop "$ids" "$@"
}

# -----------------------------------------------------------------------------
# Start existing container or recreate when required
# -----------------------------------------------------------------------------

dev-start() {
  # devcontainer up handles both:
  #   - single-container configurations
  #   - Docker Compose configurations
  #
  # It also runs the required Dev Container lifecycle handling.
  dev-up "$@"
}

# -----------------------------------------------------------------------------
# Remove devcontainer
#
# dev-down       Remove containers and project-owned networks
# dev-down -v    Also remove project-owned volumes
# -----------------------------------------------------------------------------

dev-down() {
  _dev_require docker || return

  local remove_volumes=0
  local arg

  for arg in "$@"; do
    case "$arg" in
      -v|--volumes)
        remove_volumes=1
        ;;

      --remove-orphans)
        # All detected project containers are already included.
        ;;

      *)
        echo "Error: dev-down supports only -v/--volumes and --remove-orphans." >&2
        return 2
        ;;
    esac
  done

  local ws_dir
  local primary_id
  local compose_project
  local ids
  local resource_id

  local -a rm_args

  ws_dir="$(
    _dev_workspace_root
  )" || return

  primary_id="$(
    _dev_primary_container_id "$ws_dir" all
  )" || return

  compose_project="$(
    _dev_label "$primary_id" "com.docker.compose.project"
  )" || return

  ids="$(
    _dev_scope_container_ids \
      "$ws_dir" \
      "$primary_id" \
      all
  )" || return

  rm_args=(-f)

  if [[ "$remove_volumes" == "1" ]]; then
    rm_args+=(-v)
  fi

  _dev_for_each_container \
    rm \
    "$ids" \
    "${rm_args[@]}" || return

  # Single-container devcontainers have no Compose project resources.
  if [[ -z "$compose_project" ]]; then
    return 0
  fi

  # Remove Compose-owned networks.
  while IFS= read -r resource_id; do
    [[ -z "$resource_id" ]] && continue

    docker network rm "$resource_id" \
      >/dev/null || return
  done <<EOF
$(docker network ls \
  -q \
  --filter "label=com.docker.compose.project=$compose_project")
EOF

  # Remove Compose-owned volumes only when -v/--volumes is supplied.
  if [[ "$remove_volumes" == "1" ]]; then
    while IFS= read -r resource_id; do
      [[ -z "$resource_id" ]] && continue

      docker volume rm "$resource_id" \
        >/dev/null || return
    done <<EOF
$(docker volume ls \
  -q \
  --filter "label=com.docker.compose.project=$compose_project")
EOF
  fi
}

# -----------------------------------------------------------------------------
# Print the detected container workspace path
# -----------------------------------------------------------------------------

dev-workdir() {
  _dev_require docker || return

  local ws_dir
  local container_id

  ws_dir="$(
    _dev_workspace_root
  )" || return

  container_id="$(
    _dev_primary_container_id "$ws_dir" all
  )" || return

  _dev_container_workspace_dir \
    "$container_id" \
    "$ws_dir"
}

# -----------------------------------------------------------------------------
# Show detected workspace and container mode
# -----------------------------------------------------------------------------

dev-status() {
  _dev_require docker || return

  local ws_dir
  local primary_id
  local compose_project
  local container_workspace
  local container_cwd
  local container_state
  local remote_user

  ws_dir="$(
    _dev_workspace_root
  )" || return

  primary_id="$(
    _dev_primary_container_id "$ws_dir" all
  )" || return

  container_workspace="$(
    _dev_container_workspace_dir \
      "$primary_id" \
      "$ws_dir"
  )" || return

  container_cwd="$(
    _dev_container_cwd \
      "$primary_id" \
      "$ws_dir" \
      "$PWD"
  )" || return

  compose_project="$(
    _dev_label \
      "$primary_id" \
      "com.docker.compose.project"
  )" || return

  remote_user="$(
    _dev_remote_user "$primary_id"
  )" || return

  container_state="$(
    docker inspect "$primary_id" \
      --format '{{.State.Status}}' \
      2>/dev/null
  )"

  printf 'Host workspace:      %s\n' "$ws_dir"
  printf 'Container workspace: %s\n' "${container_workspace:-unknown}"
  printf 'Container directory: %s\n' "${container_cwd:-unknown}"
  printf 'Remote user:         %s\n' "${remote_user:-default}"
  printf 'Container state:     %s\n' "${container_state:-unknown}"

  if [[ -n "$compose_project" ]]; then
    printf 'Mode:                Docker Compose (%s)\n' "$compose_project"

    docker ps -a \
      --filter "label=com.docker.compose.project=$compose_project" \
      --format 'table {{.ID}}\t{{.Status}}\t{{.Names}}\t{{.Image}}'
  else
    printf 'Mode:                Single container\n'

    docker ps -a \
      --filter "label=devcontainer.local_folder=$ws_dir" \
      --format 'table {{.ID}}\t{{.Status}}\t{{.Names}}\t{{.Image}}'
  fi
}
