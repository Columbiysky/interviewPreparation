---
name: git-workflow
description: "Use when branching, rebasing, merging, or recovering git."
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
metadata:
  hermes:
    tags: [git, workflow, rebase, trunk-based, monorepo, recovery, release]
    related_skills: [ci-cd-pipelines, dotnet-microservices, go-microservices, highload-patterns]
---

# Git workflow for a distributed team

Trunk-based discipline, safe history rewriting, GitHub PR operations via `gh`, and recovery recipes
for a high-velocity monorepo.

## When to Use

- Starting/finishing a branch, syncing with main, splitting or squashing commits
- Recovering lost work, undoing a pushed change, finding the commit that broke a test
- Setting up worktrees, sparse checkout, LFS, hooks, or repo conventions
- Don't use for: GitHub Actions pipeline authoring or deploys (`ci-cd-pipelines`)

## Branch and commit rules

- Trunk-based: `main` is always releasable; branches live < 2 days; if a change needs longer, hide it behind a feature flag and merge in slices.
- Branch names `feat/orders-idempotency`, `fix/kafka-rebalance-timeout`, `chore/bump-pgx`.
- Conventional commits (`feat:`, `fix:`, `perf:`, `refactor:`, `test:`, `docs:`, `build:`, `ci:`, `chore:`), scope optional (`feat(orders): …`). Enables changelog generation and semantic version bumps.
- One logical change per commit; the message says **why**, the diff says what.
- Squash-merge to main keeps history linear and bisectable; rebase-merge is also fine — pick one and enforce it in repo settings.
- Never force-push `main`/shared release branches. Force-push only your own feature branch, always with `--force-with-lease`.

## Daily loop

```bash
# start / update
git switch -c feat/orders-idempotency origin/main
git fetch origin && git rebase origin/main        # replay your work on latest main

# clean up before review (interactive, autosquash fixups)
git commit --fixup <sha>          # while working
git rebase -i --autosquash origin/main
git push --force-with-lease

# merge to main on GitHub with squash; then locally
git switch main && git pull --ff-only && git branch -D feat/orders-idempotency
```

- `git config --global rerere.enabled true` — git remembers conflict resolutions and reuses them across rebases.
- `git config --global pull.ff only` — refuse implicit merge commits on pull.
- Resolve conflicts in the rebase sense: `--ours` is the branch being rebased onto (usually main), `--theirs` is your commit; `git checkout --conflict=diff3 <file>` shows the base.
- Abort paths that always work: `git rebase --abort`, `git merge --abort`, `git cherry-pick --abort`.

## Keeping history clean

- `git add -p` for intentional hunks; `git commit --amend --no-edit` for message-free fixes.
- Split a mixed commit: `git reset --soft HEAD~1` then stage in pieces.
- Move commits to another branch: `git rebase --onto main old-base feat/x` or `git cherry-pick A^..B`.
- Reorder/drop commits: `git rebase -i` with `pick`/`reword`/`squash`/`fixup`/`drop`.
- Check what you are about to push: `git log --oneline origin/main..HEAD` and `git diff --stat origin/main...HEAD`.

## PR hygiene

- Aim for < 400 changed lines per PR; split refactors from behaviour changes (refactor PR + behaviour PR).
- PR description: what/why, risk, rollback, how it was tested. Link the issue.
- Self-review the diff before requesting review; run the pipeline locally first.
- Stacked PRs when a change is naturally layered: branch B off A, open toward A, retarget to main after A merges (`git rebase --onto main A B`).
- Reviewers: use `gh pr checkout <n>` to test, not just read.

## GitHub PR loop with `gh`

```bash
gh auth status                                        # preflight every session; repair with: gh auth login
gh pr create --fill                                   # or --title/--body-file
gh pr view --comments                                 # read the thread before acting
gh pr checks                                          # never claim CI green without running this
gh pr diff <n>                                        # review; or gh pr checkout <n> to test it for real
gh pr review <n> --approve | --request-changes --comment "..."
gh pr merge <n> --squash --delete-branch              # after checks pass
gh run watch                                          # watch CI for the current branch
gh pr list --search "review-requested:@me"            # find review work
gh api repos/{owner}/{repo}/pulls/<n> --jq '.state, .mergedAt'   # verify state, never assume
```

- Prefer `gh` porcelain over raw REST; `gh api` only for endpoints the porcelain lacks.
- Every claim about remote state (CI, merge, release, issue) must come from a fresh `gh` read.
- Sweep for duplicates (`gh pr list --search`, `gh issue list --search`) before creating anything.
- Never report a merge or a green pipeline from memory — re-read the PR/run.

## Undo and recovery

| Situation | Command |
|---|---|
| Fix last commit message | `git commit --amend` |
| Unstage, keep changes | `git restore --staged <file>` |
| Discard working-tree changes to a file | `git restore <file>` |
| Undo last commit, keep changes | `git reset --soft HEAD~1` |
| Undo a **pushed** commit on shared branch | `git revert <sha>` (new commit, safe) |
| Wrong branch commit, not pushed | `git switch right && git cherry-pick <sha>` then reset left |
| Recover after bad reset/rebase | `git reflog` → find sha → `git reset --hard <sha>` or `git branch rescue <sha>` |
| Find the commit that broke X | `git bisect start HEAD good-sha` … `git bisect run ./test.sh` |
| Deleted branch with commits | `git reflog` or `git branch name <sha>` from reflog |
| Undo a specific commit's file changes | `git restore --source=<sha>~1 -- <file>` |

`git reflog` keeps 90 days of HEAD movement by default — almost nothing is truly lost locally before GC runs.

## Parallel work: worktrees

```bash
git worktree add ../repo-hotfix main     # separate checkout, same repo
cd ../repo-hotfix && git switch -c fix/urgent
git worktree remove ../repo-hotfix       # when done
git worktree list
```

Use worktrees instead of `git stash` for context switches — no half-applied stashes, no index fights with your editor.

## Monorepo and large repos

- Sparse checkout: `git sparse-checkout set src/orders src/shared tests/orders` (cone mode); `git sparse-checkout add` later.
- Partial clone for huge histories: `git clone --filter=blob:none <url>`.
- Shallow in CI: `fetch-depth: 1` unless you need tags/changelog (→ `fetch-depth: 0`).
- Large binaries: Git LFS (`git lfs track '*.bin'`), not raw blobs; check `git count-objects -vH`.
- Run `git log --oneline -- src/orders` to see a subtree's history; `git blame -w -C` skips whitespace/moved-code noise.

## Hooks and signing

- Local pre-commit: `pre-commit` framework or a `.githooks/` dir with `git config core.hooksPath .githooks` (tracked, shared with the team).
- Server-side/CI gates are the real enforcement — local hooks are convenience and can be skipped with `--no-verify`.
- Signed commits (`git config commit.gpgsign true`) and signed tags for releases; verify with `git log --show-signature`.
- Tags: annotated `git tag -a v1.4.0 -m 'release 1.4.0'`; push `git push origin v1.4.0`; never move a pushed tag (delete + re-tag breaks consumers).

## Pitfalls

- `git reset --hard` after committing to the wrong branch discards nothing until you run it — check `git reflog` first; recovering from a reset is trivial, recovering uncommitted changes is not.
- `--force-with-lease` fails if someone else pushed to the same branch — that is the feature; fetch, inspect, then decide.
- Interactive rebase on a branch others pulled from rewrites their base — coordinate or work on your own branch.
- Line-ending churn creates huge diffs on mixed OS teams: commit `.gitattributes` (`* text=auto eol=lf`) and `git add --renormalize .` once.
- `git stash` is per-worktree and easy to forget; `git stash list` before asking where your work went.
- Renaming a file and changing its content in one commit hides history; do the rename separately.
- `git bisect run` needs a script that exits 0 for good and non-zero for bad; tools that always exit 0 hide failures (use their exit-code flag, e.g. `git diff --quiet --exit-code`).

## Verification

- `git status` clean after each documented step; `git log --oneline --graph origin/main..HEAD` shows exactly the intended commits.
- After a rewrite: `git push --force-with-lease` succeeds and the PR diff shows only intended changes.
- Recovery steps end with the lost commit reachable from a branch or tag, confirmed by `git branch --contains <sha>`.
