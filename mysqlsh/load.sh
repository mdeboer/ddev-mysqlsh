#!/usr/bin/env bash
#ddev-generated
# Runs in the db container: load.sh <database> <threads|auto> <dump_dir> <drop|no-drop> <ddl_buffer_bytes>

set -euo pipefail

if [ "$#" -ne 5 ]; then
  echo "Usage: load.sh <database> <threads|auto> <dump_dir> <drop|no-drop> <ddl_buffer_bytes>" >&2
  exit 1
fi

database="$1"
threads="$2"
dump_dir="$3"
mode="$4"
ddl_buffer="$5"

[[ "${database}" =~ ^[A-Za-z0-9_]+$ ]] || { echo "Invalid database name '${database}'." >&2; exit 1; }
[ "${threads}" = "auto" ] && threads="$(nproc)"
[[ "${threads}" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid thread count '${threads}'." >&2; exit 1; }
case "${mode}" in drop|no-drop) ;; *) echo "Invalid mode '${mode}'." >&2; exit 1 ;; esac
[[ "${ddl_buffer}" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid buffer size '${ddl_buffer}'." >&2; exit 1; }
[[ "${dump_dir}" =~ ^[A-Za-z0-9_./-]+$ ]] || { echo "Invalid dump directory path '${dump_dir}'." >&2; exit 1; }
[ -f "${dump_dir}/@.json" ] || { echo "${dump_dir} is not a MySQL Shell dump (no @.json)." >&2; exit 1; }
[ -f "${dump_dir}/@.done.json" ] || { echo "The dump is incomplete (no @.done.json): it was copied before MySQL Shell finished writing it." >&2; exit 1; }

schema_count="$(mysqlsh --no-defaults --py -e "import json; print(len(json.load(open('${dump_dir}/@.json')).get('schemas', [])))")"
if [ "${schema_count}" != "1" ]; then
  echo "The dump contains ${schema_count} schemas; only single-schema dumps can be imported." >&2
  exit 1
fi

root_sql() {
  mysqlsh --no-defaults --uri=root:root@127.0.0.1:3306 --sql "$@"
}

js_dump_dir="'${dump_dir}'"
load_options="schema: '${database}', threads: ${threads}, deferTableIndexes: 'all', skipBinlog: true, resetProgress: true"

if [ "${mode}" = "drop" ]; then
  ignore_existing=true
else
  ignore_existing=false
fi
root_sql -e "SET GLOBAL local_infile = ON;"
mysqlsh --no-defaults --uri=root:root@127.0.0.1:3306 --js \
  -e "util.loadDump(${js_dump_dir}, {${load_options}, dryRun: true, ignoreExistingObjects: ${ignore_existing}})" \
  || { echo "The dump can't be loaded (see the error above); the database was not changed." >&2; exit 1; }

ddl_settings() {
  local output
  if ! output="$(root_sql --result-format=tabbed -e "SELECT @@GLOBAL.innodb_ddl_threads, @@GLOBAL.innodb_ddl_buffer_size" 2>&1)"; then
    echo "Could not read the DDL settings from the server: ${output}" >&2
    return 1
  fi
  printf '%s\n' "${output}" | tail -n 1
}

settings="$(ddl_settings)"
read -r previous_ddl_threads previous_ddl_buffer <<< "${settings}"
restore_ddl_settings() {
  trap '' INT TERM HUP
  if ! root_sql -e "SET GLOBAL innodb_ddl_threads = ${previous_ddl_threads}; SET GLOBAL innodb_ddl_buffer_size = ${previous_ddl_buffer};" >/dev/null 2>&1; then
    echo "Warning: could not restore innodb_ddl_threads=${previous_ddl_threads} and innodb_ddl_buffer_size=${previous_ddl_buffer}; 'ddev restart' resets them." >&2
  fi
}
trap restore_ddl_settings EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

ddl_threads=$((threads > 64 ? 64 : threads))
root_sql -e "SET GLOBAL innodb_ddl_threads = ${ddl_threads}; SET GLOBAL innodb_ddl_buffer_size = ${ddl_buffer};"
settings="$(ddl_settings)"
read -r ddl_threads ddl_buffer <<< "${settings}"
echo "DDL settings for this import: innodb_ddl_threads=${ddl_threads}, innodb_ddl_buffer_size=${ddl_buffer}"

sql=""
if [ "${mode}" = "drop" ]; then
  sql+="DROP DATABASE IF EXISTS \`${database}\`; "
fi
sql+="GRANT ALL ON \`${database}\`.* TO 'db'@'%';"
root_sql -e "${sql}"

if ! mysqlsh --no-defaults --uri=root:root@127.0.0.1:3306 --js -e "util.loadDump(${js_dump_dir}, {${load_options}})"; then
  if [ "${mode}" = "drop" ]; then
    echo "The import failed after database ${database} was dropped, so it is now empty or incomplete. Fix the cause and import again." >&2
  fi
  exit 1
fi
