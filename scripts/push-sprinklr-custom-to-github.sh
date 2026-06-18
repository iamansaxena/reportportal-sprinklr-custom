#!/usr/bin/env bash
# Push sprinklr-custom branches to iamansaxena forks and open PRs.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BRANCH="sprinklr-custom"
GITHUB_USER="${GITHUB_USER:-iamansaxena}"

if ! command -v gh >/dev/null 2>&1; then
  echo "gh CLI is required. Install: brew install gh" >&2
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  if [[ -z "${GITHUB_TOKEN:-}" ]]; then
    echo "Authenticate first: gh auth login --with-token" >&2
    exit 1
  fi
  echo "$GITHUB_TOKEN" | gh auth login --hostname github.com --with-token
fi

get_base() {
  case "$1" in
    service-api) echo "5.15.1" ;;
    service-ui) echo "5.15.2" ;;
    commons) echo "develop" ;;
    commons-dao) echo "5.15.1" ;;
    plugin-bts-jira-cloud) echo "5.13.9" ;;
    migrations) echo "5.15.1" ;;
    kubernetes-helm) echo "master" ;;
    *) echo "develop" ;;
  esac
}

get_fork_name() {
  case "$1" in
    kubernetes-helm) echo "kubernetes" ;;
    *) echo "$1" ;;
  esac
}

REPOS="service-api service-ui commons commons-dao plugin-bts-jira-cloud migrations kubernetes-helm"

for repo in $REPOS; do
  dir="$ROOT/$repo"
  fork_repo="$(get_fork_name "$repo")"
  upstream="reportportal/$fork_repo"

  echo "=== $repo ==="
  cd "$dir"
  git checkout "$BRANCH"

  if ! gh repo view "$GITHUB_USER/$fork_repo" >/dev/null 2>&1; then
    echo "Forking $upstream -> $GITHUB_USER/$fork_repo"
    gh repo fork "$upstream" --clone=false
  fi

  git remote remove fork 2>/dev/null || true
  git remote add fork "https://github.com/$GITHUB_USER/$fork_repo.git"
  git push -u fork "$BRANCH" --force-with-lease

  base="$(get_base "$repo")"
  if [[ "$repo" != "kubernetes-helm" ]]; then
    base_branch="base-${base}"
    tag_commit="$(git rev-parse "$base^{commit}" 2>/dev/null || git rev-parse "origin/$base^{commit}" 2>/dev/null || true)"
    if [[ -n "$tag_commit" ]]; then
      git push fork "$tag_commit:refs/heads/$base_branch" 2>/dev/null || true
      base="$base_branch"
    fi
  fi

  existing_pr="$(gh pr list --repo "$GITHUB_USER/$fork_repo" --head "$BRANCH" --json url --jq '.[0].url' 2>/dev/null || true)"
  if [[ -n "$existing_pr" && "$existing_pr" != "null" ]]; then
    echo "PR exists: $existing_pr"
  else
    gh pr create \
      --repo "$GITHUB_USER/$fork_repo" \
      --base "$base" \
      --head "$BRANCH" \
      --title "Sprinklr custom: 5.15 Test Stability + Jira enhancements" \
      --body "$(cat <<EOF
## Summary
- Test Stability / Flakiness multilevel widget (API, DAO, UI, migration 113)
- Jira Cloud plugin: ERROR/FATAL-only logs, extended ticket tooltip fields
- Post Issue display-name and integration fixes

## Test plan
- [ ] Build service-api with includeBuild commons + commons-dao
- [ ] Build custom JIRA Cloud plugin JAR
- [ ] Verify widget on dashboard and Jira hover tooltip on step page
EOF
)"
  fi
done

echo "Done. Review PRs under https://github.com/$GITHUB_USER"
