# JJ-MODE.md — jj equivalents for the qrspi-plus pipeline

This file is the central reference for running the QRSPI pipeline against a
**jj (Jujutsu) repo** instead of plain git. It is deliberately small: one
section per VCS command that appears in a skill, showing the upstream git
form alongside the jj form.

Skills do **not** rewrite their git prose. Instead, each VCS command site
carries a one-line marker:

> **If `state.vcs_mode == "jj"`, use the jj equivalent — see `JJ-MODE.md`.**

The preflight in `hooks/session-start` writes `vcs_mode` ("jj" | "git") and
`remote_host` ("github" | "bitbucket" | "other") into `.qrspi/state.json`
once per session. Skills read those fields to pick the right form.

In jj mode, `hooks/pre-tool-use` additionally blocks state-mutating `git …`
commands via `hooks/lib/git-block.sh`. Read-only git commands still work
because colocated jj+git shares the underlying `.git/` object store.

## Assumptions

- The repo is **colocated** (`jj git init --colocate`). Commit IDs are
  git-compatible, so `phase_start_commit` keeps its name and shape.
- **Never auto-push.** Every push command is printed for the user to run.
  Bitbucket enforces one ref per push; explicit bookmark names keep that
  constraint visible.
- Conflicts in jj land **in-tree** — they do not block the command. Skills
  must surface any conflicts to the user, not silently resolve them.

---

## Worktree creation

Used by: `skills/worktree/SKILL.md`

Git (upstream):

```bash
git worktree add .worktrees/task-NN qrspi/{slug}/task-NN
```

jj:

```bash
jj workspace add .worktrees/task-NN
# then, inside the new workspace, create the task bookmark:
cd .worktrees/task-NN
jj bookmark create qrspi/{slug}/task-NN -r @
```

Notes:

- The path `.worktrees/task-NN` stays identical so `hooks/lib/worktree.sh`
  path detection keeps working unchanged.
- `.worktrees/` should still be listed in `.gitignore` (jj respects it).

---

## Feature branch creation

Used by: `skills/worktree/SKILL.md` (first phase)

Git (upstream):

```bash
git checkout -b qrspi/{slug}
```

jj:

```bash
jj bookmark create qrspi/{slug} -r @
```

---

## Commit after approval

Used by: `skills/using-qrspi/SKILL.md`, `skills/replan/SKILL.md`.

Git (upstream):

```bash
git commit -am "docs(qrspi): approve {step} for {project-slug}"
```

jj:

```bash
jj describe -m "docs(qrspi): approve {step} for {project-slug}"
jj new   # start a fresh working commit for the next edit
```

Notes:

- `jj describe` sets the message on the **current** working change. Follow it
  with `jj new` so the next file edit lands on a new commit rather than
  reopening the approval commit.
- Do not batch approvals across steps — one `jj describe` per step.

---

## Phase boundary (Plan)

Used by: `skills/plan/SKILL.md` — records `state.phase_start_commit` when
`plan.md` is approved. This SHA is the diff boundary for post-integration
reviews.

Git (upstream):

```bash
git rev-parse HEAD   # record into state.phase_start_commit
```

jj:

```bash
jj new
jj log -r @- -T commit_id --no-graph   # record into state.phase_start_commit
```

Notes:

- `commit_id` (not `change_id`) is the git-compatible SHA; downstream review
  tooling that diffs against `phase_start_commit` keeps working.
- `jj new` first, so the recorded commit is stable (not the mutable working
  copy).

---

## Merge at Integrate

Used by: `skills/integrate/SKILL.md` — fold task branches into the feature
branch.

Git (upstream):

```bash
git checkout qrspi/{slug}
git merge qrspi/{slug}/task-NN   # STOP on conflict
```

jj:

```bash
# Rebase the task change onto the feature bookmark's tip.
jj rebase -d qrspi/{slug} -s <task-change-id>
# Then move the feature bookmark forward:
jj bookmark set qrspi/{slug} -r <new-tip>
```

Notes:

- jj rebases instead of merging. The history stays linear, which matches how
  Bitbucket PRs prefer to see stacks.
- **Conflicts land in-tree** in jj — the command succeeds and the conflict
  sits inside the commit. Integrate must detect this (`jj status` shows
  "There are unresolved conflicts") and surface it to the user before
  proceeding. Do not attempt auto-resolution.

---

## CI push / feature-branch push

Used by: `skills/integrate/SKILL.md`.

Git (upstream):

```bash
git push -u origin qrspi/{slug}
```

jj:

```bash
jj git push --bookmark qrspi/{slug}
```

Notes:

- The command is **printed** for the user to run — never executed by a skill
  or hook. This preserves the "never auto-push" invariant.
- Bitbucket rejects multi-ref pushes; naming the bookmark explicitly keeps
  the user safe.

---

## PR creation — remote-host branching

Used by: `skills/test/SKILL.md`.

The correct path depends on `state.remote_host`, which the preflight sets
from `git remote -v`:

### `remote_host == "github"`

Git (upstream, still works in jj mode):

```bash
gh pr create --title "..." --body "..."
```

Print the command as a copy-pasteable block for the user to run. `gh`
invokes git internally; this is allowed under the git-block hook.

### `remote_host == "bitbucket"` (git.fnox.se)

`gh pr create` does **not** work. Print:

1. The push command:
   - Git upstream: `git push -u origin qrspi/{slug}`
   - jj:          `jj git push --bookmark qrspi/{slug}`
2. A pre-filled PR title and body block the user can paste into the web UI.
3. A link or hint pointing at the Bitbucket "Create pull request" page for
   this repo.

### `remote_host == "other"`

Same as Bitbucket — print push + PR title/body — but **include a warning**:

> "Remote host not recognized ({actual URL}). Treating as manual-PR mode.
>  If this repo is GitHub-hosted under a custom domain, update
>  `state_detect_remote_host` in `hooks/lib/state.sh`."

---

## Fetch from remote

Used rarely by skills — included here for completeness and so the block
message has somewhere to point.

Git (upstream):

```bash
git fetch origin
```

jj:

```bash
jj git fetch
```

Notes:

- `jj git fetch` pulls remote tracking bookmarks into the jj view. It does
  **not** move the working copy — use `jj new -r <bookmark>` for that.

---

## Tags

The QRSPI pipeline does not create git tags in its default flow, so this
section exists mainly to explain the git-block's refusal of `git tag -a`
and `git tag -d`.

jj has no separate tag concept — use a named bookmark instead:

```bash
jj bookmark create v1.0 -r <rev>
jj git push --bookmark v1.0
```

`git tag` (list-only) is allowed in jj mode because it is read-only.

---

## Status / log / inspection

Used by: any skill needing to inspect the repo. Read-only git commands work
identically in colocated jj+git and are **allowed** by `hooks/lib/git-block.sh`:

- `git status`, `git log`, `git diff`, `git show`, `git blame`
- `git remote -v`, `git remote get-url`
- `git rev-parse`, `git ls-files`, `git ls-tree`, `git cat-file`
- `gh …` (entire `gh` CLI)

jj equivalents exist (`jj status`, `jj log`, `jj diff`) and are preferred in
jj mode for clarity, but either form works.
