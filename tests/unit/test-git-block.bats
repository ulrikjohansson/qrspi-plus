#!/usr/bin/env bats

# Unit tests for hooks/lib/git-block.sh.
#
# Contract recap:
#   git_block_check <vcs_mode> <command>
#     exit 0 → allowed, no output
#     exit 1 → blocked, actionable reason on stdout
#
#   vcs_mode == "jj" enforces; any other value passes through.

setup() {
  source "$BATS_TEST_DIRNAME/../../hooks/lib/git-block.sh"
}

# ── Mode behavior ────────────────────────────────────────────────────────────

@test "git-block: git mode allows everything, including 'git commit'" {
  run git_block_check "git" "git commit -am 'x'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "git-block: unknown mode (e.g. 'none') allows everything" {
  run git_block_check "none" "git push origin main"
  [ "$status" -eq 0 ]
}

@test "git-block: empty command is allowed" {
  run git_block_check "jj" ""
  [ "$status" -eq 0 ]
}

# ── Blocked-in-jj-mode matrix ────────────────────────────────────────────────

@test "git-block: 'git commit -am ...' blocked in jj mode" {
  run git_block_check "jj" "git commit -am 'approve goals'"
  [ "$status" -eq 1 ]
  [[ "$output" == *"git commit"* ]]
  [[ "$output" == *"JJ-MODE.md"* ]]
  [[ "$output" == *"jj describe"* ]]
}

@test "git-block: 'git commit --amend' blocked" {
  run git_block_check "jj" "git commit --amend"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git push' blocked, suggests jj git push --bookmark" {
  run git_block_check "jj" "git push -u origin qrspi/foo"
  [ "$status" -eq 1 ]
  [[ "$output" == *"jj git push --bookmark"* ]]
}

@test "git-block: 'git fetch' blocked" {
  run git_block_check "jj" "git fetch origin"
  [ "$status" -eq 1 ]
  [[ "$output" == *"jj git fetch"* ]]
}

@test "git-block: 'git pull' blocked" {
  run git_block_check "jj" "git pull"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git merge' blocked, suggests jj rebase" {
  run git_block_check "jj" "git merge qrspi/foo/task-01"
  [ "$status" -eq 1 ]
  [[ "$output" == *"jj rebase"* ]]
}

@test "git-block: 'git rebase' blocked" {
  run git_block_check "jj" "git rebase main"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git cherry-pick' blocked" {
  run git_block_check "jj" "git cherry-pick abc1234"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git revert' blocked" {
  run git_block_check "jj" "git revert HEAD"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git checkout <branch>' blocked" {
  run git_block_check "jj" "git checkout main"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git checkout -b' blocked" {
  run git_block_check "jj" "git checkout -b qrspi/foo"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git switch' blocked" {
  run git_block_check "jj" "git switch main"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git branch <name>' (create positional) blocked" {
  run git_block_check "jj" "git branch qrspi/foo"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git branch -d <name>' blocked" {
  run git_block_check "jj" "git branch -d qrspi/foo"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git branch -D <name>' blocked" {
  run git_block_check "jj" "git branch -D qrspi/foo"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git branch -m <name>' (rename) blocked" {
  run git_block_check "jj" "git branch -m newname"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git branch --set-upstream-to=...' blocked" {
  run git_block_check "jj" "git branch --set-upstream-to=origin/main"
  [ "$status" -eq 1 ]
}

@test "git-block: bare 'git branch' (list) allowed" {
  run git_block_check "jj" "git branch"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch --show-current' allowed" {
  run git_block_check "jj" "git branch --show-current"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch -v' allowed" {
  run git_block_check "jj" "git branch -v"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch -a' allowed" {
  run git_block_check "jj" "git branch -a"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch -r' allowed" {
  run git_block_check "jj" "git branch -r"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch --list' allowed" {
  run git_block_check "jj" "git branch --list"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch --list <pattern>' allowed" {
  run git_block_check "jj" "git branch --list qrspi/*"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch --sort=...' allowed" {
  run git_block_check "jj" "git branch --sort=-committerdate"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch --contains HEAD' (arg-consuming flag) allowed" {
  run git_block_check "jj" "git branch --contains HEAD"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git branch --merged main' (arg-consuming flag) allowed" {
  run git_block_check "jj" "git branch --merged main"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git worktree add' blocked" {
  run git_block_check "jj" "git worktree add .worktrees/task-01 qrspi/foo/task-01"
  [ "$status" -eq 1 ]
  [[ "$output" == *"jj workspace add"* ]]
}

@test "git-block: 'git worktree remove' blocked" {
  run git_block_check "jj" "git worktree remove .worktrees/task-01"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git reset' blocked" {
  run git_block_check "jj" "git reset --hard"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git restore' blocked" {
  run git_block_check "jj" "git restore file.txt"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git add' blocked" {
  run git_block_check "jj" "git add src/foo.ts"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git rm' blocked" {
  run git_block_check "jj" "git rm file.txt"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git mv' blocked" {
  run git_block_check "jj" "git mv a.txt b.txt"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git tag -a' blocked" {
  run git_block_check "jj" "git tag -a v1.0 -m 'release'"
  [ "$status" -eq 1 ]
}

@test "git-block: 'git tag -d' blocked" {
  run git_block_check "jj" "git tag -d v1.0"
  [ "$status" -eq 1 ]
}

# ── Allowed-in-jj-mode matrix ────────────────────────────────────────────────

@test "git-block: 'git status' allowed" {
  run git_block_check "jj" "git status"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git log' allowed" {
  run git_block_check "jj" "git log --oneline -n 10"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git diff' allowed" {
  run git_block_check "jj" "git diff HEAD~1"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git show' allowed" {
  run git_block_check "jj" "git show HEAD"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git blame' allowed" {
  run git_block_check "jj" "git blame src/foo.ts"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git remote -v' allowed" {
  run git_block_check "jj" "git remote -v"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git remote get-url origin' allowed" {
  run git_block_check "jj" "git remote get-url origin"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git remote add ...' blocked, anchor resolves to real section" {
  run git_block_check "jj" "git remote add origin https://example.com/repo.git"
  [ "$status" -eq 1 ]
  # Anchor must point at a real JJ-MODE.md section, not the dead '#remote'
  # anchor the previous version emitted.
  [[ "$output" == *"JJ-MODE.md#status--log--inspection"* ]]
}

@test "git-block: 'git rev-parse' allowed" {
  run git_block_check "jj" "git rev-parse HEAD"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git ls-files' allowed" {
  run git_block_check "jj" "git ls-files"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git ls-tree' allowed" {
  run git_block_check "jj" "git ls-tree HEAD"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git cat-file -p HEAD' allowed" {
  run git_block_check "jj" "git cat-file -p HEAD"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git tag' (list) allowed" {
  run git_block_check "jj" "git tag"
  [ "$status" -eq 0 ]
}

@test "git-block: 'git worktree list' allowed" {
  run git_block_check "jj" "git worktree list"
  [ "$status" -eq 0 ]
}

# ── gh is always a separate tool ─────────────────────────────────────────────

@test "git-block: 'gh pr create ...' allowed in jj mode" {
  run git_block_check "jj" "gh pr create --title 'x' --body 'y'"
  [ "$status" -eq 0 ]
}

@test "git-block: 'gh repo view' allowed in jj mode" {
  run git_block_check "jj" "gh repo view"
  [ "$status" -eq 0 ]
}

# ── Compound commands ───────────────────────────────────────────────────────

@test "git-block: compound command with && — blocked segment trips the check" {
  run git_block_check "jj" "git status && git commit -am 'oops'"
  [ "$status" -eq 1 ]
  [[ "$output" == *"git commit"* ]]
}

@test "git-block: compound command with ; — blocked segment trips the check" {
  run git_block_check "jj" "echo hi ; git push"
  [ "$status" -eq 1 ]
}

@test "git-block: compound command where every segment is allowed — passes" {
  run git_block_check "jj" "git status && git log --oneline && git diff"
  [ "$status" -eq 0 ]
}

@test "git-block: pipe does not trip the check for read-only pipelines" {
  run git_block_check "jj" "git log --oneline | head -5"
  [ "$status" -eq 0 ]
}

# ── Non-git commands pass through ────────────────────────────────────────────

@test "git-block: non-git command (ls) allowed" {
  run git_block_check "jj" "ls -la"
  [ "$status" -eq 0 ]
}

@test "git-block: command containing 'git' in argument (not subcommand) allowed" {
  run git_block_check "jj" "echo 'git commit is blocked'"
  [ "$status" -eq 0 ]
}

@test "git-block: 'grep git src/' allowed" {
  run git_block_check "jj" "grep git src/"
  [ "$status" -eq 0 ]
}

# ── Library conventions ──────────────────────────────────────────────────────

@test "git-block.sh: starts with #!/usr/bin/env bash" {
  head -1 "$BATS_TEST_DIRNAME/../../hooks/lib/git-block.sh" | grep -q '^#!/usr/bin/env bash'
}

@test "git-block.sh: has 'set -euo pipefail' as early line" {
  head -2 "$BATS_TEST_DIRNAME/../../hooks/lib/git-block.sh" | tail -1 | grep -q '^set -euo pipefail'
}
