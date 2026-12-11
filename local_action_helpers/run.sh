#!/usr/bin/env bash

set -uo pipefail

script_directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
repository_root=$(cd -- "$script_directory/.." && pwd -P)

usage() {
  cat <<'EOF'
Usage:
  bash local_action_helpers/run.sh list
  bash local_action_helpers/run.sh <action-directory> [--input NAME=VALUE ...]

Action directories are relative to the actions-helpers repository root. Inputs
are passed as GitHub-style INPUT_* environment variables; credentials should
be supplied through the environment rather than command-line arguments.
EOF
}

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

is_node_action() {
  local line
  local node_pattern="^[[:space:]]*using:[[:space:]]*['\"]?node[0-9]+['\"]?[[:space:]]*$"

  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ $line =~ $node_pattern ]]; then
      return 0
    fi
  done < "$1"

  return 1
}

find_actions() {
  local manifest action_directory
  local -a actions=()

  while IFS= read -r -d '' manifest; do
    if is_node_action "$manifest"; then
      action_directory=${manifest%/*}
      actions+=("${action_directory#"$repository_root"/}")
    fi
  done < <(
    find "$repository_root" \
      \( -type d \( -name .git -o -name node_modules \) -prune \) -o \
      \( -type f \( -name action.yaml -o -name action.yml \) -print0 \)
  )

  if ((${#actions[@]})); then
    printf '%s\n' "${actions[@]}" | LC_ALL=C sort
  fi
}

parse_inputs() {
  local assignment name value environment_name

  while (($#)); do
    if [[ $1 != --input ]]; then
      fail "Unexpected argument: $1"
    fi
    shift

    (($#)) || fail "Unexpected argument: --input"
    assignment=$1
    shift

    if [[ $assignment != *=* || ${assignment%%=*} == "" ]]; then
      fail "Expected --input NAME=VALUE, received: $assignment"
    fi

    name=${assignment%%=*}
    value=${assignment#*=}
    environment_name=INPUT_$(
      printf '%s' "$name" |
        LC_ALL=C tr '[:lower:]' '[:upper:]' |
        LC_ALL=C tr -c 'A-Z0-9_' '_'
    )
    export "$environment_name=$value"
    export "${environment_name#INPUT_}=$value"
  done
}

load_prefixed_inputs() {
  local entry name value

  while IFS= read -r -d '' entry; do
    name=${entry%%=*}
    [[ $name == INPUT_* ]] || continue
    value=${entry#*=}
    export "${name#INPUT_}=$value"
  done < <(env -0)
}

print_file_contents() {
  local label=$1 path=$2

  if [[ -s $path ]]; then
    printf '\n%s:\n' "$label"
    cat -- "$path"
  fi
}

run_action() {
  local action_path=$1
  shift

  local action_directory manifest_path manifest_line main_entry
  local entrypoint_directory entrypoint temporary_directory output_path
  local summary_path exit_code
  local main_pattern="^[[:space:]]*main:[[:space:]]*['\"]?([^'\"#[:space:]]+)['\"]?[[:space:]]*(#.*)?$"

  if [[ $action_path == /* ]]; then
    action_directory=$(cd -- "$action_path" 2>/dev/null && pwd -P) ||
      fail "Action directory does not exist: $action_path"
  else
    action_directory=$(cd -- "$repository_root/$action_path" 2>/dev/null && pwd -P) ||
      fail "Action directory does not exist: $action_path"
  fi

  if [[ $action_directory != "$repository_root/"* ]]; then
    fail "Action directory must be inside the actions-helpers repository."
  fi
  if [[ -f $action_directory/action.yaml ]]; then
    manifest_path=$action_directory/action.yaml
  elif [[ -f $action_directory/action.yml ]]; then
    manifest_path=$action_directory/action.yml
  else
    fail "No action.yaml or action.yml found in $action_path"
  fi

  if ! is_node_action "$manifest_path"; then
    fail "$action_path is not a Node-based action."
  fi

  while IFS= read -r manifest_line || [[ -n $manifest_line ]]; do
    if [[ $manifest_line =~ $main_pattern ]]; then
      main_entry=${BASH_REMATCH[1]}
      break
    fi
  done < "$manifest_path"

  if [[ -z ${main_entry:-} ]]; then
    fail "No Node action main entrypoint found in $manifest_path"
  fi

  entrypoint_directory=$(cd -- "$action_directory/$(dirname -- "$main_entry")" 2>/dev/null && pwd -P) ||
    fail "Invalid or missing action entrypoint: $main_entry"
  if [[ $entrypoint_directory != "$action_directory" &&
        $entrypoint_directory != "$action_directory/"* ]]; then
    fail "Invalid or missing action entrypoint: $main_entry"
  fi

  entrypoint=$entrypoint_directory/$(basename -- "$main_entry")
  [[ -f $entrypoint ]] || fail "Invalid or missing action entrypoint: $main_entry"
  command -v node >/dev/null 2>&1 || fail "Node.js is required to run this action."

  load_prefixed_inputs
  parse_inputs "$@"

  temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/local-action-helpers.XXXXXX") ||
    fail "Could not create a temporary directory."
  trap 'rm -rf -- "$temporary_directory"' EXIT

  output_path=$temporary_directory/output
  summary_path=$temporary_directory/summary
  : > "$output_path"
  : > "$summary_path"

  if (
    cd -- "$repository_root" || exit 1
    export GITHUB_ACTION_PATH="$action_directory"
    export GITHUB_OUTPUT="$output_path"
    export GITHUB_STEP_SUMMARY="$summary_path"
    export GITHUB_WORKSPACE="$repository_root"
    node "$entrypoint"
  ); then
    exit_code=0
  else
    exit_code=$?
  fi

  print_file_contents "Action outputs" "$output_path"
  print_file_contents "Step summary" "$summary_path"
  exit "$exit_code"
}

main() {
  local command=${1:-}
  if (($#)); then
    shift
  fi

  case $command in
    list)
      find_actions
      ;;
    --help|-h)
      usage
      ;;
    "")
      usage >&2
      exit 2
      ;;
    *)
      run_action "$command" "$@"
      ;;
  esac
}

main "$@"
