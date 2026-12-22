#!/usr/bin/env bash
# lab-sync.sh — collect → sanitize → scan → review → (signed) commit → optional push.
#
# Usage:  scripts/lab-sync.sh ["commit message"]
# Default message: "chore(sync): update configs from lab YYYY-MM-DD"
#
# It never pushes without asking, and it stops at the first failed safety check.
set -euo pipefail

REPO="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
RAW="${HOMELAB_RAW:-$HOME/homelab-raw}"
MANAGED=(network proxmox services)      # folders this script owns
cd "$REPO"

ask() { local a; read -rp "$1 [y/N] " a; [[ $a =~ ^[Yy]$ ]]; }

if [[ -n "$(git status --porcelain -- "${MANAGED[@]}")" ]]; then
  echo "✗ Uncommitted changes in ${MANAGED[*]}. Commit or stash them first."
  exit 1
fi

echo "== 1/4 Collect =="
"$REPO/scripts/collect.sh"

echo; echo "== 2/4 Sanitize =="
python3 -I "$REPO/scripts/sanitize.py" "$RAW" "$REPO"

echo; echo "== 3/4 Secret scan (gitleaks) =="
for d in "${MANAGED[@]}"; do
  [[ -d $d ]] && gitleaks dir --no-banner --redact -c "$REPO/.gitleaks.toml" "$d"
done

echo; echo "== 4/4 Review =="
git add -- "${MANAGED[@]}"
if git diff --cached --quiet; then
  echo "✓ No changes: the repo already matches the lab."
  exit 0
fi
git diff --cached --stat
ask "Show the full diff?" && git --no-pager diff --cached

msg="${1:-chore(sync): update configs from lab $(date +%F)}"
if ask "Commit as \"$msg\"?"; then
  git commit -m "$msg"            # pre-commit hooks run again here
else
  git restore --staged -- "${MANAGED[@]}"
  echo "Left the changes in the working tree, unstaged, for you to edit."
  exit 0
fi

if ask "Push to $(git remote get-url origin 2>/dev/null || echo origin)?"; then
  git push
fi
