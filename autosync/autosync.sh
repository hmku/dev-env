#!/bin/bash
# Commit, rebase and push a few personal repos. Run every 30 min by launchd (see install.sh); safe to run by hand.
# It never force-pushes. On a conflict it backs out and leaves your commits where they were.
set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export GIT_TERMINAL_PROMPT=0 GIT_EDITOR=true

# path|branch. A repo is skipped when it is missing or has a different branch checked out.
REPOS="${AUTOSYNC_REPOS:-$HOME/dev/rl-bootcamp|harrison
$HOME/dev/ARENA_materials|main}"
STATE="${AUTOSYNC_STATE:-$HOME/Library/Application Support/git-autosync}"
LOG="${AUTOSYNC_LOG:-$HOME/Library/Logs/git-autosync.log}"
MAX_MB=50   # GitHub rejects files over 100 MB
SECRETS='sk-ant-[A-Za-z0-9_-]{20}|sk-(proj|or)-[A-Za-z0-9_-]{20}|gh[pousr]_[A-Za-z0-9]{30}|github_pat_[A-Za-z0-9_]{30}|hf_[A-Za-z0-9]{30}|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY'

mkdir -p "$STATE" "$(dirname "$LOG")"
# One run at a time
if [[ -z "${AUTOSYNC_LOCKED:-}" ]]; then
  export AUTOSYNC_LOCKED=1
  exec /usr/bin/lockf -s -t 0 "$STATE/lock" /bin/bash "$0" "$@"
fi
if [[ -f "$LOG" && $(wc -l <"$LOG") -gt 2000 ]]; then tail -n 1000 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"; fi

HOST="$(scutil --get ComputerName 2>/dev/null || hostname -s)"

# report <repo> <ok|offline|problem> <message>: log it, and show a notification when a new problem appears
report() {
  local f="$STATE/$1.status" old=""
  [[ -f "$f" ]] && old="$(cat "$f")"
  echo "$(date '+%F %T') [$1] $2: $3" >>"$LOG"
  if [[ "$2" == problem && "$old" != "$3" && -z "${AUTOSYNC_QUIET:-}" ]]; then
    osascript -e 'on run a' -e 'display notification (item 2 of a) with title ("Auto-sync: " & item 1 of a)' -e 'end run' "$1" "$3" >/dev/null 2>&1
  fi
  if [[ "$2" == problem ]]; then echo "$3" >"$f"; elif [[ "$2" == ok ]]; then rm -f "$f"; fi
}

sync_repo() {
  local dir="$1" branch="$2" name gd cur f big="" n out ahead
  name="$(basename "$dir")"
  cd "$dir" 2>/dev/null || { report "$name" problem "folder not found"; return; }
  gd="$(git rev-parse --absolute-git-dir 2>/dev/null)" || { report "$name" problem "not a git repo"; return; }
  if [[ -d "$gd/rebase-merge" || -d "$gd/rebase-apply" || -f "$gd/MERGE_HEAD" || -f "$gd/CHERRY_PICK_HEAD" || -f "$gd/index.lock" ]]; then
    report "$name" problem "another git operation is in progress, skipped"; return
  fi
  cur="$(git symbolic-ref --short -q HEAD)"
  [[ "$cur" == "$branch" ]] || { report "$name" problem "on branch '$cur', not '$branch', skipped"; return; }

  if [[ -n "$(git status --porcelain)" ]]; then
    # Check before staging, so a refused run leaves your index alone
    while IFS= read -r -d '' f; do
      [[ -f "$f" ]] || continue
      [[ $(stat -f %z "$f") -le $((MAX_MB * 1024 * 1024)) ]] || big="$f"
      if grep -qE "$SECRETS" -- "$f" 2>/dev/null; then report "$name" problem "possible API key in $f, nothing committed"; return; fi
    done < <(git ls-files -z --modified --others --exclude-standard; git diff --cached --name-only --relative -z)
    [[ -z "$big" ]] || { report "$name" problem "$big is over $MAX_MB MB, nothing committed"; return; }
    git add -A
    n="$(git diff --cached --name-only | wc -l | tr -d ' ')"
    if [[ "$n" != 0 ]]; then
      # [skip ci]: rl-bootcamp's CI expects unsolved exercises, so it would fail on every sync
      # The GitHub no-reply address keeps a personal email out of the public fork
      if ! out="$(git -c user.name=hmku -c user.email=31172836+hmku@users.noreply.github.com \
        commit -q -m "Auto-sync from $HOST: $n file(s) [skip ci]" 2>&1)"; then
        report "$name" problem "commit failed: $(echo "$out" | tail -1)"; return
      fi
    fi
  fi

  if ! out="$(git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=30 fetch -q origin 2>&1)"; then
    report "$name" offline "could not reach GitHub, will retry: $(echo "$out" | tail -1)"; return
  fi
  if git rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null; then
    if ! out="$(git -c user.name=hmku -c user.email=31172836+hmku@users.noreply.github.com rebase -q "origin/$branch" 2>&1)"; then
      git rebase --abort >/dev/null 2>&1
      report "$name" problem "conflicts with changes from your other Mac, needs a manual merge"; return
    fi
    ahead="$(git rev-list --count "origin/$branch..HEAD")"
  else
    ahead=new
  fi
  if [[ "$ahead" != 0 ]]; then
    if ! out="$(git push -q -u origin "$branch:$branch" 2>&1)"; then
      report "$name" problem "push failed: $(echo "$out" | tail -1)"; return
    fi
  fi
  report "$name" ok "up to date (pushed: $ahead)"
}

while IFS='|' read -r d b; do
  [[ -n "$d" ]] && (sync_repo "$d" "$b") </dev/null
done <<<"$REPOS"
exit 0
