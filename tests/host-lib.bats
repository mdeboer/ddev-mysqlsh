#!/usr/bin/env bats

# Unit tests for mysqlsh/host-lib.sh; no DDEV project needed.

setup() {
  TEST_BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
  export BATS_LIB_PATH="${BATS_LIB_PATH}:${TEST_BREW_PREFIX}/lib:/usr/lib/bats"
  bats_load_library bats-assert
  bats_load_library bats-support
  DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." >/dev/null 2>&1 && pwd)"
  # shellcheck source=mysqlsh/host-lib.sh
  source "${DIR}/mysqlsh/host-lib.sh"
}

@test "abspath keeps an absolute path" {
  run mysqlsh_abspath /tmp/x.tar
  assert_output /tmp/x.tar
}

@test "abspath resolves a relative path against PWD" {
  cd "${BATS_TEST_TMPDIR}"
  run mysqlsh_abspath "sub dir/x.tar"
  assert_output "${BATS_TEST_TMPDIR}/sub dir/x.tar"
}

@test "abspath converts a Windows drive-letter path with cygpath" {
  mkdir -p "${BATS_TEST_TMPDIR}/bin"
  printf '#!/usr/bin/env bash\n[ "$1" = "-u" ] && echo "/c/dumps/x.tar"\n' > "${BATS_TEST_TMPDIR}/bin/cygpath"
  chmod +x "${BATS_TEST_TMPDIR}/bin/cygpath"
  PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" run mysqlsh_abspath 'C:\dumps\x.tar'
  assert_output /c/dumps/x.tar
}

@test "make_tmp stages under a folder Mutagen ignores" {
  export DDEV_APPROOT="${BATS_TEST_TMPDIR}/project"
  mkdir -p "${DDEV_APPROOT}/.ddev"
  run bash -c 'source "$1"; mysqlsh_make_tmp; echo "${MYSQLSH_TMP_HOST}"; echo "${MYSQLSH_TMP_CONTAINER}"' _ "${DIR}/mysqlsh/host-lib.sh"
  assert_success
  assert_line --index 0 --regexp "^${DDEV_APPROOT}/\.ddev/\.importdb[^/]*/run\."
  assert_line --index 1 --regexp '^/mnt/ddev_config/\.importdb[^/]*/run\.'
  assert_equal "$(cat "${DDEV_APPROOT}/.ddev/.importdb-mysqlsh/.gitignore")" '*'
}

@test "parse_size converts suffixes to bytes" {
  run mysqlsh_parse_size 64M
  assert_output 67108864
  run mysqlsh_parse_size 1g
  assert_output 1073741824
}
