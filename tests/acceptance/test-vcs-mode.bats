#!/usr/bin/env bats
bats_require_minimum_version 1.5.0

# Acceptance tests for the jj/git mode-detection preflight in hooks/session-start.
#
# The preflight (see hooks/session-start) does two things at the edge:
#   1. Decides vcs_mode: ".jj/" → "jj", ".git/" → "git", else log a warning.
#   2. Decides remote_host from the first fetch remote URL:
#        github.com    → "github"
#        git.fnox.se   → "bitbucket"
#        anything else → "other"
#
# Both land in .qrspi/state.json so skills + hooks can branch on the result.
# state_detect_vcs_mode / state_detect_remote_host are the unit-level primitives;
# we exercise them through the hook here so the end-to-end wiring is covered.

setup() {
  WORK_DIR=$(mktemp -d)
  export WORK_DIR
  cd "$WORK_DIR"

  export PLUGIN_ROOT
  PLUGIN_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

  # Hooks expect CLAUDE_PLUGIN_ROOT to select Claude Code output shape.
  export CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"
  unset CURSOR_PLUGIN_ROOT
}

teardown() {
  cd /
  rm -rf "$WORK_DIR"
}

# ── Helpers ──────────────────────────────────────────────────────────────────

run_session_start() {
  # session-start reads nothing from stdin in its main path but some shells get
  # confused without a redirect, so feed it an empty string.
  "$PLUGIN_ROOT/hooks/session-start" </dev/null
}

make_git_repo() {
  git init -q
}

make_jj_repo() {
  # jj colocated repos always also have .git/. `git init` + `mkdir .jj` is a
  # faithful-enough simulation for mode-detection tests.
  make_git_repo
  mkdir -p .jj
}

set_git_remote() {
  local url="$1"
  # Use `git remote add` so `git remote -v` sees it. A stray 'origin' entry
  # from a previous test of this helper is unlikely in our fresh tmpdir setup,
  # but tolerate it defensively.
  git remote remove origin 2>/dev/null || true
  git remote add origin "$url"
}

state_field() {
  jq -r "$1" .qrspi/state.json
}

# ── vcs_mode detection ───────────────────────────────────────────────────────

@test "vcs_mode: .jj/ + .git/ (colocated) → 'jj' wins" {
  make_jj_repo
  mkdir -p .qrspi
  echo '{"version":1}' > .qrspi/state.json

  run run_session_start
  [ "$status" -eq 0 ]
  [ "$(state_field '.vcs_mode')" = "jj" ]
}

@test "vcs_mode: .git/ only (no .jj) → 'git'" {
  make_git_repo
  mkdir -p .qrspi
  echo '{"version":1}' > .qrspi/state.json

  run run_session_start
  [ "$status" -eq 0 ]
  [ "$(state_field '.vcs_mode')" = "git" ]
}

@test "vcs_mode: .jj/ only, no .git/ (hypothetical non-colocated) → 'jj'" {
  mkdir -p .jj .qrspi
  echo '{"version":1}' > .qrspi/state.json

  run run_session_start
  [ "$status" -eq 0 ]
  [ "$(state_field '.vcs_mode')" = "jj" ]
}

@test "vcs_mode: neither .jj/ nor .git/ → warning on stderr, state not written" {
  # No repo at all.
  run run_session_start
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Neither .jj/ nor .git/"* ]] || [[ "$output" == *"Neither .jj/ nor .git/"* ]]
  # No state.json should be created by session-start in this case.
  [ ! -f .qrspi/state.json ]
}

# ── remote_host detection ────────────────────────────────────────────────────

@test "remote_host: github.com origin → 'github'" {
  make_git_repo
  set_git_remote "https://github.com/example/repo.git"
  mkdir -p .qrspi
  echo '{"version":1}' > .qrspi/state.json

  run run_session_start
  [ "$status" -eq 0 ]
  [ "$(state_field '.remote_host')" = "github" ]
}

@test "remote_host: git.fnox.se origin → 'bitbucket'" {
  make_git_repo
  set_git_remote "ssh://git@git.fnox.se/team/repo.git"
  mkdir -p .qrspi
  echo '{"version":1}' > .qrspi/state.json

  run run_session_start
  [ "$status" -eq 0 ]
  [ "$(state_field '.remote_host')" = "bitbucket" ]
}

@test "remote_host: unknown host → 'other'" {
  make_git_repo
  set_git_remote "https://gitlab.example.com/team/repo.git"
  mkdir -p .qrspi
  echo '{"version":1}' > .qrspi/state.json

  run run_session_start
  [ "$status" -eq 0 ]
  [ "$(state_field '.remote_host')" = "other" ]
}

@test "remote_host: no remote configured → 'other'" {
  make_git_repo
  mkdir -p .qrspi
  echo '{"version":1}' > .qrspi/state.json

  run run_session_start
  [ "$status" -eq 0 ]
  [ "$(state_field '.remote_host')" = "other" ]
}

# ── preservation of other state fields ──────────────────────────────────────

@test "preflight preserves existing state fields" {
  make_jj_repo
  set_git_remote "https://github.com/example/repo.git"
  mkdir -p .qrspi
  cat > .qrspi/state.json <<'JSON'
{"version":1,"current_step":"plan","artifact_dir":"/tmp/a","wireframe_requested":true,"active_task":{"id":3}}
JSON

  run run_session_start
  [ "$status" -eq 0 ]

  [ "$(state_field '.current_step')" = "plan" ]
  [ "$(state_field '.wireframe_requested')" = "true" ]
  [ "$(state_field '.active_task.id')" = "3" ]
  [ "$(state_field '.vcs_mode')" = "jj" ]
  [ "$(state_field '.remote_host')" = "github" ]
}

# ── preflight is skipped when .qrspi/ is absent (no pipeline yet) ────────────

@test "preflight does not create .qrspi/ if it does not already exist" {
  make_jj_repo

  run run_session_start
  [ "$status" -eq 0 ]
  [ ! -d .qrspi ]
}

# ── unit-level helpers: state_detect_vcs_mode / state_detect_remote_host ────

@test "state_detect_vcs_mode: jj wins over git" {
  make_jj_repo
  source "$PLUGIN_ROOT/hooks/lib/state.sh"
  run state_detect_vcs_mode "$PWD"
  [ "$status" -eq 0 ]
  [ "$output" = "jj" ]
}

@test "state_detect_vcs_mode: git only" {
  make_git_repo
  source "$PLUGIN_ROOT/hooks/lib/state.sh"
  run state_detect_vcs_mode "$PWD"
  [ "$status" -eq 0 ]
  [ "$output" = "git" ]
}

@test "state_detect_vcs_mode: neither → 'none'" {
  source "$PLUGIN_ROOT/hooks/lib/state.sh"
  run state_detect_vcs_mode "$PWD"
  [ "$status" -eq 0 ]
  [ "$output" = "none" ]
}

@test "state_detect_remote_host: github" {
  make_git_repo
  set_git_remote "git@github.com:example/repo.git"
  source "$PLUGIN_ROOT/hooks/lib/state.sh"
  run state_detect_remote_host "$PWD"
  [ "$status" -eq 0 ]
  [ "$output" = "github" ]
}

@test "state_detect_remote_host: bitbucket (git.fnox.se)" {
  make_git_repo
  set_git_remote "ssh://git@git.fnox.se/team/repo.git"
  source "$PLUGIN_ROOT/hooks/lib/state.sh"
  run state_detect_remote_host "$PWD"
  [ "$status" -eq 0 ]
  [ "$output" = "bitbucket" ]
}

@test "state_detect_remote_host: unknown → 'other'" {
  make_git_repo
  set_git_remote "https://codeberg.org/team/repo.git"
  source "$PLUGIN_ROOT/hooks/lib/state.sh"
  run state_detect_remote_host "$PWD"
  [ "$status" -eq 0 ]
  [ "$output" = "other" ]
}

@test "state_detect_remote_host: no remote at all → 'other'" {
  source "$PLUGIN_ROOT/hooks/lib/state.sh"
  run state_detect_remote_host "$PWD"
  [ "$status" -eq 0 ]
  [ "$output" = "other" ]
}
