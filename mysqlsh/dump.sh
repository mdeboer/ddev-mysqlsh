#!/usr/bin/env bash
#ddev-generated
# Runs in the db container: dump.sh <database> <threads|auto> <out_dir>

set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "Usage: dump.sh <database> <threads|auto> <out_dir>" >&2
  exit 1
fi

database="$1"
threads="$2"
out_dir="$3"

[[ "${database}" =~ ^[A-Za-z0-9_]+$ ]] || { echo "Invalid database name '${database}'." >&2; exit 1; }
[ "${threads}" = "auto" ] && threads="$(nproc)"
[[ "${threads}" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid thread count '${threads}'." >&2; exit 1; }
[[ "${out_dir}" =~ ^[A-Za-z0-9_./-]+$ ]] || { echo "Invalid output directory '${out_dir}'." >&2; exit 1; }
[ ! -e "${out_dir}" ] || { echo "Output directory ${out_dir} already exists." >&2; exit 1; }

mysqlsh --no-defaults --uri=root:root@127.0.0.1:3306 --js \
  -e "util.dumpSchemas(['${database}'], '${out_dir}', {threads: ${threads}})"
