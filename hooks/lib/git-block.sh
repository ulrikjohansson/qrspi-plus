#!/usr/bin/env bash
set -euo pipefail

# git_block_check <vcs_mode> <bash_command>
#
# Classifies a Bash command in jj-mode repos as either safe (exit 0, no output)
# or blocked (exit 1, actionable reason on stdout). In git mode, everything is
# allowed.
#
# The rule: colocated jj+git repos share the .git/ object store, so read-only
# git commands behave identically whether jj manages state or not. But any
# mutating git command bypasses jj's change graph and will desynchronise the
# two front-ends in hard-to-debug ways. Those must go through jj instead — see
# JJ-MODE.md for per-command equivalents.
#
# Exit codes:
#   0 — allowed (no output)
#   1 — blocked; stdout contains the user-facing reason
#
# Mode:
#   vcs_mode == "jj"  → enforce
#   anything else     → pass through (git mode, or "none"/unknown → don't trip
#                       existing tests and behaviors)

git_block_check() {
  local vcs_mode="$1"
  local cmd="$2"

  # Git mode (or unknown) — no enforcement.
  if [[ "$vcs_mode" != "jj" ]]; then
    return 0
  fi

  # Walk compound commands ( &&, ||, ; ) and check each segment independently.
  # Reuses bash-detect.sh's splitting style so we stay consistent.
  local parts=()
  local current=""
  local i=0
  while [[ $i -lt ${#cmd} ]]; do
    local next_two="${cmd:$i:2}"
    local char="${cmd:$i:1}"
    if [[ "$next_two" == "&&" || "$next_two" == "||" ]]; then
      [[ -n "$current" ]] && parts+=("$current")
      current=""
      i=$((i+2))
    elif [[ "$char" == ";" || "$char" == "|" ]]; then
      [[ -n "$current" ]] && parts+=("$current")
      current=""
      i=$((i+1))
    else
      current+="$char"
      i=$((i+1))
    fi
  done
  [[ -n "$current" ]] && parts+=("$current")

  local part
  for part in "${parts[@]}"; do
    # Trim surrounding whitespace.
    part="${part#"${part%%[![:space:]]*}"}"
    part="${part%"${part##*[![:space:]]}"}"
    [[ -z "$part" ]] && continue

    local reason
    if reason=$(_git_block_classify_segment "$part"); then
      # Allowed segment — keep checking the rest.
      continue
    else
      echo "$reason"
      return 1
    fi
  done

  return 0
}

# _git_block_classify_segment <segment>
# Returns 0 (allowed) with no output, or 1 (blocked) with a user-facing reason
# on stdout. Internal helper — do not call from outside this file.
_git_block_classify_segment() {
  local seg="$1"

  # `gh …` is always fine: it's a separate tool. It may call git internally,
  # but we don't match on that.
  if [[ "$seg" =~ ^gh([[:space:]]|$) ]]; then
    return 0
  fi

  # Only inspect segments whose first token is literally `git`.
  if [[ ! "$seg" =~ ^git([[:space:]]|$) ]]; then
    return 0
  fi

  # Pull out the subcommand (first word after `git`, ignoring global options
  # like -C or --git-dir we don't expect to see from skills).
  local rest="${seg#git}"
  rest="${rest#"${rest%%[![:space:]]*}"}"   # ltrim
  local sub="${rest%%[[:space:]]*}"         # first token
  local args="${rest#"$sub"}"
  args="${args#"${args%%[![:space:]]*}"}"   # ltrim args

  case "$sub" in
    # ── Read-only commands: always allowed ───────────────────────────────
    status|log|diff|show|blame|rev-parse|ls-files|ls-tree|cat-file)
      return 0
      ;;
    remote)
      # Allow `git remote -v` and `git remote get-url …`. Block other remote
      # mutations.
      if [[ "$args" =~ ^(-v|--verbose)([[:space:]]|$) ]] || \
         [[ "$args" =~ ^get-url([[:space:]]|$) ]] || \
         [[ -z "$args" ]]; then
        return 0
      fi
      _git_block_format_reason "git remote $args" "status--log--inspection" \
        "Use 'jj git remote' commands or edit .git/config directly."
      return 1
      ;;

    # ── Mutating commands: always blocked in jj mode ─────────────────────
    commit)
      _git_block_format_reason "git $sub $args" "commit-after-approval" \
        "jj describe -m \"...\" (then 'jj new' for the next change)"
      return 1
      ;;
    push)
      _git_block_format_reason "git $sub $args" "ci-push--feature-branch-push" \
        "jj git push --bookmark <bookmark-name>"
      return 1
      ;;
    fetch|pull)
      _git_block_format_reason "git $sub $args" "fetch-from-remote" \
        "jj git fetch"
      return 1
      ;;
    merge)
      _git_block_format_reason "git $sub $args" "merge-at-integrate" \
        "jj rebase -d <dest-bookmark> -s <source-change>"
      return 1
      ;;
    rebase|cherry-pick|revert)
      _git_block_format_reason "git $sub $args" "merge-at-integrate" \
        "jj rebase / jj duplicate / jj new -r (see JJ-MODE.md)"
      return 1
      ;;
    checkout)
      # `git checkout <branch>` / `git checkout -b` are mutating. File-level
      # checkout (`git checkout -- path`) is also mutating (discards edits)
      # and should go through `jj restore`. Simplest and safest: block all.
      _git_block_format_reason "git $sub $args" "feature-branch-creation" \
        "jj new -r <revset> / jj edit <change> / jj restore <path>"
      return 1
      ;;
    switch)
      # `git switch` always moves HEAD → always mutating.
      _git_block_format_reason "git $sub $args" "feature-branch-creation" \
        "jj bookmark create|set|delete / jj new -r <bookmark>"
      return 1
      ;;
    branch)
      # Read-only introspection forms must pass through — skills commonly run
      # `git branch --show-current` and similar to figure out where they are.
      # Allow: bare `git branch`, and arg strings that consist only of known
      # read-only flags. Block everything else (positional new-branch-name,
      # -d/-D/-m/-M/-c/-C/-f, --set-upstream-to, etc.).
      if [[ -z "$args" ]]; then
        return 0
      fi
      if _git_block_branch_args_are_readonly "$args"; then
        return 0
      fi
      _git_block_format_reason "git branch $args" "feature-branch-creation" \
        "jj bookmark create|set|delete / jj new -r <bookmark>"
      return 1
      ;;
    worktree)
      # Block `add` and `remove`. `git worktree list` is read-only and fine.
      if [[ "$args" =~ ^list([[:space:]]|$) ]] || [[ -z "$args" ]]; then
        return 0
      fi
      _git_block_format_reason "git worktree $args" "worktree-creation" \
        "jj workspace add <path> / jj workspace forget <name>"
      return 1
      ;;
    reset|restore)
      _git_block_format_reason "git $sub $args" "commit-after-approval" \
        "jj restore <path> / jj abandon / jj undo"
      return 1
      ;;
    add|rm|mv)
      _git_block_format_reason "git $sub $args" "commit-after-approval" \
        "No staging step in jj — just edit files; jj tracks them automatically."
      return 1
      ;;
    tag)
      # `git tag` (list) is read-only; `-a` creates, `-d` deletes — both block.
      if [[ "$args" =~ (^|[[:space:]])(-a|--annotate|-d|--delete|-s|--sign) ]] \
         || [[ "$args" =~ (^|[[:space:]])-[^-]*[ads] ]]; then
        _git_block_format_reason "git tag $args" "tags" \
          "jj bookmark create <name> -r <rev> (jj has no separate tag concept)"
        return 1
      fi
      return 0
      ;;

    # ── Default: unknown subcommand — be conservative and allow. We'd
    #    rather miss a niche mutator than break read-only introspection. ──
    *)
      return 0
      ;;
  esac
}

# _git_block_branch_args_are_readonly <args-string>
# Returns 0 if every whitespace-separated token in <args-string> is a known
# read-only flag for `git branch` (listing, showing, filtering). Returns 1 if
# any token is missing from the read-only set — including positional arguments
# (which are new-branch-name), short flags like -d/-D/-m/-M/-c/-C/-f, or any
# long flag not in the allow-list. Conservative by design: unknown tokens fall
# through to "mutating" so we don't accidentally allow a new form.
_git_block_branch_args_are_readonly() {
  local args="$1"
  local tok
  local expecting_value=0   # 1 when prior flag takes a space-separated value
  set -f         # disable pathname expansion before word-splitting args
  # shellcheck disable=SC2086
  set -- $args   # split on IFS (spaces/tabs) — branch args don't take filenames
  set +f         # restore pathname expansion
  for tok in "$@"; do
    if (( expecting_value )); then
      expecting_value=0
      continue
    fi
    case "$tok" in
      -v|-vv|--verbose|-a|--all|-r|--remotes|--show-current|--column|--no-column|-i|--ignore-case)
        ;;
      # Flags whose value is joined via =, so the token is self-contained.
      --sort=*|--format=*|--contains=*|--no-contains=*|--merged=*|--no-merged=*|--points-at=*)
        ;;
      # Flags that consume the next token as their value. `-l/--list` takes
      # an *optional* glob pattern; if a positional follows, treat it as the
      # pattern (read-only either way).
      -l|--list|--contains|--no-contains|--merged|--no-merged|--points-at|--format|--sort)
        expecting_value=1
        ;;
      -*)
        # Any other flag — treat as mutating. Common offenders: -d/-D/-m/-M/
        # -c/-C/-f/--force/--set-upstream-to/--unset-upstream/--edit-description.
        return 1
        ;;
      *)
        # Positional argument — that's a branch-name (create/rename target).
        # Read-only forms above consume every expected value via the
        # expecting_value loop, so a positional here is always a mutator arg.
        return 1
        ;;
    esac
  done
  return 0
}

# _git_block_format_reason <attempted-command> <jj-mode-anchor> <suggestion>
# Prints a consistent, actionable block message on stdout.
_git_block_format_reason() {
  local attempted="$1"
  local anchor="$2"
  local suggestion="$3"
  printf 'git command blocked in jj mode: %s\n  See JJ-MODE.md#%s\n  Try: %s\n' \
    "$attempted" "$anchor" "$suggestion"
}
