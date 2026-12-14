#!/usr/bin/env bash
#ddev-generated
# Shared functions for the mysqlsh-export and mysqlsh-import host commands.

MYSQLSH_NOT_INSTALLED="MySQL Shell is not installed in the db container. Run 'ddev restart' to build it; this add-on needs MySQL 8.4 or newer."
MYSQLSH_CLEANUP_PATHS=()

mysqlsh_die() {
  echo "$*" >&2
  exit 1
}

mysqlsh_ensure_running() {
  if [ "${DDEV_PROJECT_STATUS:-}" != "running" ]; then
    echo "Project ${DDEV_PROJECT} is not running, starting it" >&2
    ddev start -y >&2 || exit $?
  fi
}

mysqlsh_require_shell() {
  ddev exec -s db command -v mysqlsh >/dev/null 2>&1 || mysqlsh_die "${MYSQLSH_NOT_INSTALLED}"
}

mysqlsh_validate_db_name() {
  [[ "$1" =~ ^[A-Za-z0-9_]+$ ]] || mysqlsh_die "Invalid database name '$1': use only letters, digits and underscores."
}

mysqlsh_validate_import_target() {
  mysqlsh_validate_db_name "$1"
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    mysql|sys|information_schema|performance_schema) mysqlsh_die "'$1' is a system schema; import into another database." ;;
  esac
}

mysqlsh_find_dump_root() {
  local dir="$1" candidate
  local roots=()
  [ -f "${dir}/@.json" ] && roots+=("${dir}")
  for candidate in "${dir}"/*/; do
    [ -f "${candidate}@.json" ] && roots+=("${candidate%/}")
  done
  [ "${#roots[@]}" -eq 1 ] || return 1
  printf '%s\n' "${roots[0]}"
}

mysqlsh_validate_threads() {
  [[ "$1" =~ ^[1-9][0-9]*$ ]] || mysqlsh_die "Invalid thread count '$1': use a positive whole number."
}

mysqlsh_parse_size() {
  local value="$1" number unit bytes
  [[ "${value}" =~ ^([1-9][0-9]*)([KkMmGg]?)$ ]] || mysqlsh_die "Invalid buffer size '${value}': use a number with an optional K, M or G suffix, e.g. 256M."
  number="${BASH_REMATCH[1]}"
  unit="${BASH_REMATCH[2]}"
  case "${unit}" in
    K|k) bytes=$((number * 1024)) ;;
    M|m) bytes=$((number * 1024 * 1024)) ;;
    G|g) bytes=$((number * 1024 * 1024 * 1024)) ;;
    *) bytes="${number}" ;;
  esac
  if [ "${bytes}" -lt 65536 ] || [ "${bytes}" -gt 4294967295 ]; then
    mysqlsh_die "Invalid buffer size '${value}': it must be between 64K and 4G minus one byte."
  fi
  printf '%s\n' "${bytes}"
}

mysqlsh_abspath() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    [A-Za-z]:[\\/]*)
      if command -v cygpath >/dev/null 2>&1; then
        cygpath -u "$1"
      else
        printf '%s\n' "$1"
      fi
      ;;
    *) printf '%s\n' "${PWD}/$1" ;;
  esac
}

mysqlsh_interrupted() {
  trap '' INT TERM HUP
  if [ -n "${MYSQLSH_TMP_CONTAINER:-}" ]; then
    ddev exec -s db --raw -- pkill -f "${MYSQLSH_TMP_CONTAINER}" >/dev/null 2>&1 || true
  fi
  exit "$1"
}

mysqlsh_cleanup() {
  local path
  for path in "${MYSQLSH_CLEANUP_PATHS[@]}"; do
    rm -rf "${path}"
  done
}

mysqlsh_cleanup_add() {
  MYSQLSH_CLEANUP_PATHS+=("$1")
}

mysqlsh_make_tmp() {
  local base="${DDEV_APPROOT}/.ddev/.importdb-mysqlsh"
  mkdir -p "${base}"
  printf '*\n' > "${base}/.gitignore"
  MYSQLSH_TMP_HOST="$(mktemp -d "${base}/run.XXXXXX")"
  MYSQLSH_TMP_CONTAINER="/mnt/ddev_config/.importdb-mysqlsh/$(basename "${MYSQLSH_TMP_HOST}")"
  mysqlsh_cleanup_add "${MYSQLSH_TMP_HOST}"
  trap mysqlsh_cleanup EXIT
  trap 'mysqlsh_interrupted 130' INT
  trap 'mysqlsh_interrupted 143' TERM
  trap 'mysqlsh_interrupted 129' HUP
}
