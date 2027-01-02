#!/bin/sh
set -eu
export GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never GIT_SSH_COMMAND='ssh -o BatchMode=yes'
cd "$1"
exec >"$(git rev-parse --git-path aero-sync.log)" 2>&1
date
skip() { echo "Skipped: $*"; exit 0; }
check_tree() {
    [ "$(git symbolic-ref -q HEAD)" = refs/heads/main ] || skip "not on main"
    [ "$(git rev-parse HEAD)" = "$base" ] || skip "HEAD changed"
    for state in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply sequencer BISECT_LOG index.lock; do
        [ ! -e "$(git rev-parse --git-path "$state")" ] || skip "$state"
    done
    changes=$(git --no-optional-locks status --porcelain --untracked-files=normal)
    [ -z "$changes" ] || skip "local changes"
}
base=$(git rev-parse HEAD)
check_tree
git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=30 fetch --no-write-fetch-head --no-tags origin +refs/heads/main:refs/remotes/origin/main
target=$(git rev-parse refs/remotes/origin/main)
[ "$base" != "$target" ] || { echo "Up to date: $base"; exit 0; }
git merge-base --is-ancestor "$base" "$target" || skip "local commits or divergent history"
check_tree
git merge --ff-only --no-autostash --no-overwrite-ignore "$target"
