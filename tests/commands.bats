#!/usr/bin/env bats

# Command tests for one shared project with the add-on installed.
#   bats ./tests/commands.bats

load_libraries() {
  TEST_BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
  export BATS_LIB_PATH="${BATS_LIB_PATH}:${TEST_BREW_PREFIX}/lib:/usr/lib/bats"
  bats_load_library bats-assert
  bats_load_library bats-file
  bats_load_library bats-support
}

setup_file() {
  set -eu -o pipefail
  load_libraries

  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." >/dev/null 2>&1 && pwd)"
  export PROJNAME="test-mysqlsh-commands"
  mkdir -p "${HOME}/tmp"
  export TESTDIR="$(mktemp -d "${HOME}/tmp/${PROJNAME}.XXXXXX")"
  export DDEV_NONINTERACTIVE=true
  export DDEV_NO_INSTRUMENTATION=true
  export CI=true
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1 || true
  cd "${TESTDIR}"
  run ddev config --project-name="${PROJNAME}" --project-tld=ddev.site --database=mysql:8.4
  assert_success
  run ddev add-on get "${DIR}"
  assert_success
  run ddev start -y
  assert_success
}

teardown_file() {
  set -eu -o pipefail
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1
  if [ -n "${GITHUB_ENV:-}" ]; then
    [ -e "${GITHUB_ENV:-}" ] && echo "TESTDIR=${HOME}/tmp/${PROJNAME}" >> "${GITHUB_ENV}"
  else
    [ "${TESTDIR}" != "" ] && rm -rf "${TESTDIR}"
  fi
}

setup() {
  set -eu -o pipefail
  load_libraries
  cd "${TESTDIR}"
  export OUT="${BATS_TEST_TMPDIR}/out dir"
  seed
}

seed() {
  ddev mysql -e 'DROP TABLE IF EXISTS t; CREATE TABLE t (id INT PRIMARY KEY, v VARCHAR(20)); INSERT INTO t VALUES (1,"one"),(2,"two"),(3,"three");'
}

TMP_NAME=".importdb-mysqlsh"

assert_no_temp_left() {
  if [ -d "${TESTDIR}/.ddev/${TMP_NAME}" ]; then
    run find "${TESTDIR}/.ddev/${TMP_NAME}" -mindepth 1 ! -name .gitignore
    assert_output ''
  fi
}

@test "export writes an archive to an explicit path" {
  mkdir -p "${OUT}"
  run ddev mysqlsh-export "${OUT}/a.tar"
  assert_success
  assert_output --partial "${OUT}/a.tar"
  run tar -tf "${OUT}/a.tar"
  assert_output --partial '@.json'
  assert_output --partial 'db@t'
  assert_no_temp_left
}

@test "export default name lands in the current directory" {
  mkdir -p "${TESTDIR}/sub" && cd "${TESTDIR}/sub"
  run ddev mysqlsh-export
  assert_success
  run bash -c 'ls db-*.mysqlsh.tar'
  assert_success
  rm -f db-*.mysqlsh.tar
}

@test "export resolves a relative path against the current directory" {
  mkdir -p "${TESTDIR}/sub" && cd "${TESTDIR}/sub"
  run ddev mysqlsh-export rel.tar
  assert_success
  assert_file_exist "${TESTDIR}/sub/rel.tar"
  rm -f rel.tar
}

@test "export refuses to overwrite without --force" {
  mkdir -p "${OUT}" && echo keep > "${OUT}/a.tar"
  run ddev mysqlsh-export "${OUT}/a.tar"
  assert_failure
  assert_equal "$(cat "${OUT}/a.tar")" "keep"
  run ddev mysqlsh-export "${OUT}/a.tar" --force
  assert_success
  run tar -tf "${OUT}/a.tar"
  assert_output --partial '@.json'
}

@test "export fails cleanly when the target directory does not exist" {
  run ddev mysqlsh-export "${OUT}/missing/a.tar"
  assert_failure
  assert_no_temp_left
}

@test "export of an unknown database fails without an archive" {
  mkdir -p "${OUT}"
  run ddev mysqlsh-export "${OUT}/x.tar" --database=nope
  assert_failure
  assert_file_not_exist "${OUT}/x.tar"
  assert_file_not_exist "${OUT}/x.tar.partial"
  assert_no_temp_left
}

@test "export rejects an unsafe database name" {
  mkdir -p "${OUT}"
  run ddev mysqlsh-export "${OUT}/x.tar" --database='db"; DROP'
  assert_failure
  assert_output --partial 'database name'
}

@test "export rejects an unknown option" {
  run ddev mysqlsh-export --bogus
  assert_failure
  assert_output --partial 'Usage'
}

@test "export starts a stopped project" {
  mkdir -p "${OUT}"
  ddev stop
  run ddev mysqlsh-export "${OUT}/s.tar"
  assert_success
  assert_file_exist "${OUT}/s.tar"
}

export_fixture() {
  mkdir -p "${OUT}"
  ddev mysqlsh-export "${OUT}/a.tar" >/dev/null
}

assert_restored() {
  run ddev mysql -N -e 'SELECT GROUP_CONCAT(v ORDER BY id) FROM t'
  assert_output 'one,two,three'
}

@test "import restores an exported archive" {
  export_fixture
  ddev mysql -e 'DELETE FROM t WHERE id = 1; CREATE TABLE extra (x INT);'
  run ddev mysqlsh-import "${OUT}/a.tar"
  assert_success
  assert_restored
  run ddev mysql -N -e "SHOW TABLES LIKE 'extra'"
  assert_output ''
  assert_no_temp_left
}

@test "import accepts a plain dump directory" {
  export_fixture
  mkdir -p "${OUT}/dir" && tar -xf "${OUT}/a.tar" -C "${OUT}/dir"
  ddev mysql -e 'DELETE FROM t;'
  run ddev mysqlsh-import "${OUT}/dir"
  assert_success
  assert_restored
  assert_file_exist "${OUT}/dir/@.json"
}

@test "import accepts an archive with the dump one directory down" {
  export_fixture
  mkdir -p "${OUT}/nest/dumpdir" && tar -xf "${OUT}/a.tar" -C "${OUT}/nest/dumpdir"
  tar -cf "${OUT}/nested.tar" -C "${OUT}/nest" dumpdir
  ddev mysql -e 'DELETE FROM t;'
  run ddev mysqlsh-import "${OUT}/nested.tar"
  assert_success
  assert_restored
}

@test "import --no-drop fails on existing tables and keeps the data" {
  export_fixture
  ddev mysql -e 'UPDATE t SET v = "changed" WHERE id = 1;'
  run ddev mysqlsh-import "${OUT}/a.tar" --no-drop
  assert_failure
  run ddev mysql -N -e 'SELECT v FROM t WHERE id = 1'
  assert_output 'changed'
  assert_no_temp_left
}

@test "import into another database creates it and grants the db user" {
  export_fixture
  run ddev mysqlsh-import "${OUT}/a.tar" --database=other
  assert_success
  run ddev mysql -udb -pdb -N -e 'SELECT COUNT(*) FROM other.t'
  assert_success
  assert_line '3'
}

@test "import refuses a multi-schema dump before dropping anything" {
  mkdir -p "${OUT}"
  ddev mysql -e 'CREATE DATABASE IF NOT EXISTS second; CREATE TABLE IF NOT EXISTS second.s (i INT);'
  rm -rf .ddev/multi
  ddev mysqlsh --uri=root:root@127.0.0.1:3306 --js -e "util.dumpSchemas(['db','second'], '/mnt/ddev_config/multi')"
  mv .ddev/multi "${OUT}/multi"
  run ddev mysqlsh-import "${OUT}/multi"
  assert_failure
  assert_output --partial 'schema'
  run ddev mysql -N -e 'SELECT COUNT(*) FROM t'
  assert_output '3'
  assert_no_temp_left
}

@test "import refuses something that is not a mysqlsh dump, data intact" {
  mkdir -p "${OUT}/junk" && echo hi > "${OUT}/junk/readme.txt"
  tar -cf "${OUT}/junk.tar" -C "${OUT}/junk" .
  run ddev mysqlsh-import "${OUT}/junk.tar"
  assert_failure
  assert_output --partial 'not a MySQL Shell dump'
  run ddev mysql -N -e 'SELECT COUNT(*) FROM t'
  assert_output '3'
  assert_no_temp_left
}

@test "import of a missing path fails" {
  run ddev mysqlsh-import "${OUT}/nope.tar"
  assert_failure
  assert_output --partial 'nope.tar'
}

@test "import without a path prints usage" {
  run ddev mysqlsh-import
  assert_failure
  assert_output --partial 'Usage'
}

@test "import rejects an unsafe database name" {
  run ddev mysqlsh-import "${OUT}/a.tar" --database='x`; DROP'
  assert_failure
  assert_output --partial 'database name'
}

@test "mysqlsh runs without a locale warning" {
  run ddev mysqlsh --uri=root:root@127.0.0.1:3306 --sql -e 'SELECT 1'
  assert_success
  refute_output --partial 'Cannot set LC_ALL'
  mkdir -p "${OUT}"
  run ddev mysqlsh-export "${OUT}/l.tar"
  assert_success
  refute_output --partial 'Cannot set LC_ALL'
}

@test "import handles a nested dump directory with a space and a quote in its name" {
  export_fixture
  mkdir -p "${OUT}/q/Bob's dump" && tar -xf "${OUT}/a.tar" -C "${OUT}/q/Bob's dump"
  tar -cf "${OUT}/quoted.tar" -C "${OUT}/q" "Bob's dump"
  ddev mysql -e 'DELETE FROM t;'
  run ddev mysqlsh-import "${OUT}/quoted.tar"
  assert_success
  assert_restored
}

@test "export into an existing directory uses the default name" {
  mkdir -p "${OUT}/into"
  run ddev mysqlsh-export "${OUT}/into"
  assert_success
  run bash -c "ls \"${OUT}/into\"/db-*.mysqlsh.tar"
  assert_success
}

@test "export and import accept --threads" {
  mkdir -p "${OUT}"
  run ddev mysqlsh-export "${OUT}/t.tar" --threads=2
  assert_success
  ddev mysql -e 'DELETE FROM t;'
  run ddev mysqlsh-import "${OUT}/t.tar" --threads=2
  assert_success
  assert_restored
}

@test "export and import reject an invalid thread count" {
  mkdir -p "${OUT}"
  for value in 0 x -1; do
    run ddev mysqlsh-export "${OUT}/t.tar" "--threads=${value}"
    assert_failure
    assert_output --partial 'thread count'
    run ddev mysqlsh-import "${OUT}/t.tar" "--threads=${value}"
    assert_failure
    assert_output --partial 'thread count'
  done
  assert_file_not_exist "${OUT}/t.tar"
}

@test "export of another database" {
  mkdir -p "${OUT}"
  ddev mysql -e 'CREATE DATABASE IF NOT EXISTS other2; CREATE TABLE IF NOT EXISTS other2.o (i INT); INSERT INTO other2.o VALUES (7);'
  run ddev mysqlsh-export "${OUT}/o.tar" --database=other2
  assert_success
  run tar -tf "${OUT}/o.tar"
  assert_output --partial 'other2@o'
}

interrupt_export() {
  local signal="$1"
  mkdir -p "${OUT}"
  ddev mysql -e 'LOCK TABLES t WRITE; SELECT SLEEP(60);' >/dev/null 2>&1 &
  locker=$!
  sleep 3
  setsid ddev mysqlsh-export "${OUT}/i.tar" </dev/null >"${BATS_TEST_TMPDIR}/export.log" 2>&1 &
  exporter=$!
  for _ in $(seq 60); do
    ddev exec -s db --raw -- pgrep -f "${TMP_NAME}" >/dev/null 2>&1 && break
    sleep 1
  done
  run ddev exec -s db --raw -- pgrep -f "${TMP_NAME}"
  assert_success
  kill "-${signal}" -- "-${exporter}"
  wait "${exporter}" || true
  for _ in $(seq 15); do
    ddev exec -s db --raw -- pgrep -f "${TMP_NAME}" >/dev/null 2>&1 || break
    sleep 1
  done
  run ddev exec -s db --raw -- pgrep -f "${TMP_NAME}"
  assert_failure
  assert_file_not_exist "${OUT}/i.tar"
  assert_no_temp_left
  ddev mysql -N -e "SELECT CONCAT('KILL ', id, ';') FROM information_schema.processlist WHERE info LIKE 'SELECT SLEEP%'" | ddev mysql
  kill "${locker}" 2>/dev/null || true
  wait "${locker}" 2>/dev/null || true
}

@test "an interrupted export stops mysqlsh in the container and cleans up" {
  interrupt_export TERM
}

@test "an export cut off by a hangup stops mysqlsh in the container and cleans up" {
  interrupt_export HUP
}

ddl_settings() {
  ddev mysql -N -e 'SELECT CONCAT(@@GLOBAL.innodb_ddl_threads, " ", @@GLOBAL.innodb_ddl_buffer_size)' 2>/dev/null
}

@test "import tunes the DDL settings and restores them afterwards" {
  export_fixture
  before="$(ddl_settings)"
  run ddev mysqlsh-import "${OUT}/a.tar" --threads=2
  assert_success
  assert_output --partial 'innodb_ddl_threads=2'
  assert_output --partial 'innodb_ddl_buffer_size=268435456'
  assert_equal "$(ddl_settings)" "${before}"
}

@test "import --buffer-size overrides the DDL buffer" {
  export_fixture
  run ddev mysqlsh-import "${OUT}/a.tar" --buffer-size=64M
  assert_success
  assert_output --partial 'innodb_ddl_buffer_size=67108864'
  assert_restored
}

@test "import rejects an invalid buffer size" {
  export_fixture
  for value in 0 10X 1K 4G abc; do
    run ddev mysqlsh-import "${OUT}/a.tar" "--buffer-size=${value}"
    assert_failure
    assert_output --partial 'buffer size'
  done
  assert_restored
}

@test "a failed import restores the DDL settings" {
  export_fixture
  before="$(ddl_settings)"
  run ddev mysqlsh-import "${OUT}/a.tar" --no-drop
  assert_failure
  assert_equal "$(ddl_settings)" "${before}"
}

@test "import keeps a FULLTEXT index" {
  ddev mysql -e 'ALTER TABLE t ADD FULLTEXT INDEX ft_v (v);'
  export_fixture
  ddev mysql -e 'DELETE FROM t;'
  run ddev mysqlsh-import "${OUT}/a.tar"
  assert_success
  assert_restored
  run ddev mysql -N -e "SELECT COUNT(*) FROM information_schema.statistics WHERE table_schema = 'db' AND table_name = 't' AND index_name = 'ft_v' AND index_type = 'FULLTEXT'"
  assert_line '1'
}

@test "import refuses an incomplete dump before dropping anything" {
  export_fixture
  mkdir -p "${OUT}/partial" && tar -xf "${OUT}/a.tar" -C "${OUT}/partial"
  rm "${OUT}/partial/@.done.json"
  run ddev mysqlsh-import "${OUT}/partial"
  assert_failure
  assert_output --partial 'incomplete'
  assert_restored
  assert_no_temp_left
}

@test "import refuses an unsupported dump format before dropping anything" {
  export_fixture
  mkdir -p "${OUT}/future" && tar -xf "${OUT}/a.tar" -C "${OUT}/future"
  sed -i -E 's/"version": *"[0-9.]+"/"version": "99.0.0"/' "${OUT}/future/@.json"
  run ddev mysqlsh-import "${OUT}/future"
  assert_failure
  assert_restored
  assert_no_temp_left
}

@test "import keeps the dump's default character set" {
  ddev mysql -e 'ALTER DATABASE db CHARACTER SET latin1 COLLATE latin1_swedish_ci;'
  export_fixture
  ddev mysql -e 'ALTER DATABASE db CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;'
  run ddev mysqlsh-import "${OUT}/a.tar"
  assert_success
  run ddev mysql -N -e "SELECT DEFAULT_CHARACTER_SET_NAME FROM information_schema.schemata WHERE schema_name = 'db'"
  assert_line 'latin1'
  ddev mysql -e 'ALTER DATABASE db CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;'
}

@test "import ignores a load-progress file in the dump" {
  export_fixture
  rm -rf .ddev/progress && mkdir -p .ddev/progress && tar -xf "${OUT}/a.tar" -C .ddev/progress
  ddev mysql -e 'DROP DATABASE db; CREATE DATABASE db;'
  ddev mysqlsh --uri=root:root@127.0.0.1:3306 --js -e "util.loadDump('/mnt/ddev_config/progress', {schema: 'db', skipBinlog: true})" >/dev/null 2>&1
  mv .ddev/progress "${OUT}/progress"
  run bash -c "ls \"${OUT}/progress\"/load-progress.*.json"
  assert_success
  ddev mysql -e 'DELETE FROM t;'
  run ddev mysqlsh-import "${OUT}/progress"
  assert_success
  assert_restored
}

@test "import refuses a system schema as the target" {
  export_fixture
  for name in sys mysql information_schema performance_schema SYS; do
    run ddev mysqlsh-import "${OUT}/a.tar" "--database=${name}"
    assert_failure
    assert_output --partial 'system schema'
  done
}

@test "import of the project root is refused without copying it" {
  run ddev mysqlsh-import .
  assert_failure
  assert_output --partial 'not a MySQL Shell dump'
  assert_no_temp_left
}

@test "dump.sh rejects an unsafe output path" {
  run ddev exec -s db --raw -- bash /mnt/ddev_config/mysqlsh/dump.sh db auto "/tmp/x'y"
  assert_failure
  assert_output --partial 'Invalid output directory'
}
