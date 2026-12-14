#!/usr/bin/env bats

# Bats is a testing framework for Bash
# Documentation https://bats-core.readthedocs.io/en/stable/
# Bats libraries documentation https://github.com/ztombol/bats-docs

# For local tests, install bats-core, bats-assert, bats-file, bats-support
# And run this in the add-on root directory:
#   bats ./tests/test.bats
# To exclude release tests:
#   bats ./tests/test.bats --filter-tags '!release'
# For debugging:
#   bats ./tests/test.bats --show-output-of-passing-tests --verbose-run --print-output-on-failure

setup() {
  set -eu -o pipefail

  # Override this variable for your add-on:
  export GITHUB_REPO=mdeboer/ddev-mysqlsh

  TEST_BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
  export BATS_LIB_PATH="${BATS_LIB_PATH}:${TEST_BREW_PREFIX}/lib:/usr/lib/bats"
  bats_load_library bats-assert
  bats_load_library bats-file
  bats_load_library bats-support

  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." >/dev/null 2>&1 && pwd)"
  export PROJNAME="test-$(basename "${GITHUB_REPO}")"
  mkdir -p "${HOME}/tmp"
  export TESTDIR="$(mktemp -d "${HOME}/tmp/${PROJNAME}.XXXXXX")"
  export DDEV_NONINTERACTIVE=true
  export DDEV_NO_INSTRUMENTATION=true
  export CI=true
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1 || true
  cd "${TESTDIR}"
  run ddev config --project-name="${PROJNAME}" --project-tld=ddev.site --database=mysql:8.4
  assert_success
  run ddev start -y
  assert_success
}

health_checks() {
  run ddev exec -s db mysqlsh --no-defaults --version
  assert_success
  assert_output --regexp 'Ver (2[6-9]|[3-9][0-9])\.'

  run ddev mysqlsh --uri=root:root@127.0.0.1:3306 --sql -e 'SELECT 42 AS answer'
  assert_success
  assert_output --partial '42'

  run bash -c "echo 'SELECT DATABASE() AS current_db;' | ddev mysqlsh"
  assert_success
  assert_output --regexp 'current_db.*db'
}

refuses_database() {
  local database="$1"
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1
  run ddev config --project-name="${PROJNAME}" --project-tld=ddev.site --database="${database}"
  assert_success
  run ddev add-on get "${DIR}"
  assert_failure
  assert_output --partial "MySQL 8.4"
  assert_output --partial "${database}"
  assert_file_not_exist .ddev/db-build/Dockerfile.mysqlsh
}

teardown() {
  set -eu -o pipefail
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1
  # Persist TESTDIR if running inside GitHub Actions. Useful for uploading test result artifacts
  # See example at https://github.com/ddev/github-action-add-on-test#preserving-artifacts
  if [ -n "${GITHUB_ENV:-}" ]; then
    [ -e "${GITHUB_ENV:-}" ] && echo "TESTDIR=${HOME}/tmp/${PROJNAME}" >> "${GITHUB_ENV}"
  else
    [ "${TESTDIR}" != "" ] && rm -rf "${TESTDIR}"
  fi
}

@test "install from directory" {
  set -eu -o pipefail
  echo "# ddev add-on get ${DIR} with project ${PROJNAME} in $(pwd)" >&3
  run ddev add-on get "${DIR}"
  assert_success
  run ddev restart -y
  assert_success
  health_checks
}

@test "install refuses a MariaDB project" {
  set -eu -o pipefail
  refuses_database mariadb:11.8
}

@test "install refuses MySQL older than 8.4" {
  set -eu -o pipefail
  refuses_database mysql:8.0
}

@test "install refuses when the Cambrico add-on is present" {
  set -eu -o pipefail
  mkdir -p .ddev/commands/web
  touch .ddev/commands/web/mysqlsh
  run ddev add-on get "${DIR}"
  assert_failure
  assert_output --partial "ddev-mysqlshell"
  assert_output --partial "ddev add-on remove ddev-mysqlshell"
  assert_file_not_exist .ddev/commands/db/mysqlsh
}

# bats test_tags=release
@test "install from release" {
  set -eu -o pipefail
  echo "# ddev add-on get ${GITHUB_REPO} with project ${PROJNAME} in $(pwd)" >&3
  run ddev add-on get "${GITHUB_REPO}"
  assert_success
  run ddev restart -y
  assert_success
  health_checks
}

@test "commands explain why after switching away from MySQL 8.4" {
  set -eu -o pipefail
  run ddev add-on get "${DIR}"
  assert_success
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1
  run ddev config --project-name="${PROJNAME}" --project-tld=ddev.site --database=mariadb:11.8
  assert_success
  run ddev start -y
  assert_success
  run ddev mysqlsh
  assert_failure
  assert_output --partial "MySQL 8.4"
  assert_output --partial "ddev restart"
  run ddev mysqlsh-export "${TESTDIR}/x.tar"
  assert_failure
  assert_output --partial "MySQL 8.4"
}

@test "removing the add-on removes its runtime files" {
  set -eu -o pipefail
  run ddev add-on get "${DIR}"
  assert_success
  mkdir -p .ddev/.importdb-mysqlsh && printf '*\n' > .ddev/.importdb-mysqlsh/.gitignore
  run ddev add-on remove mysqlsh
  assert_success
  assert_dir_not_exist .ddev/.importdb-mysqlsh
  assert_dir_not_exist .ddev/mysqlsh
}
