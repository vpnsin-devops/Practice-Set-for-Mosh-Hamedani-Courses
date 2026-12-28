#!/usr/bin/env bash
set -euo pipefail

# ====================== CONFIG ======================
COURSES_DIR="${1:-/d/Courses/Mosh}"   # Path containing course folders
ORG_NAME="${2:-your-github-org}"      # Target GitHub organization name
VISIBILITY="${3:-private}"            # private | public | internal
BRANCH_NAME="main"
DRY_RUN=false                         # Set to true (or pass --dry-run) to preview only
# ====================================================

if [[ "${3:-}" == "--dry-run" || "${4:-}" == "--dry-run" ]]; then
  DRY_RUN=true
fi

if [[ ! -d "$COURSES_DIR" ]]; then
  echo "❌ Directory not found: $COURSES_DIR"
  exit 1
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "❌ GitHub CLI ('gh') is not installed. Install it from https://cli.github.com/"
  exit 1
fi

if ! command -v git >/dev/null 2>&1; then
  echo "❌ 'git' is not installed."
  exit 1
fi

if [[ "$DRY_RUN" == false ]]; then
  gh auth status >/dev/null 2>&1 || {
    echo "❌ Not authenticated with GitHub CLI. Run: gh auth login"
    exit 1
  }
fi

# Convert a folder name like "0.1.Code Refactor" into a clean GitHub repo slug
slugify_repo_name() {
  local raw="$1"
  echo "$raw" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//; s/-+/-/g'
}

shopt -s nullglob
found_any=false

for folder in "$COURSES_DIR"/*/; do
  found_any=true
  folder="${folder%/}"
  folder_name="$(basename "$folder")"
  repo_name="$(slugify_repo_name "$folder_name")"
  full_repo="${ORG_NAME}/${repo_name}"

  if [[ -z "$repo_name" ]]; then
    echo "⚠️ Skipping '$folder_name' (could not form a valid repo name)."
    continue
  fi

  echo "------------------------------------------------------------"
  echo "📁 Course folder : $folder_name"
  echo "📦 Target repo   : $full_repo ($VISIBILITY)"

  # Warn if any single file exceeds 100 MB (GitHub's single-file push limit)
  large_files=$(find "$folder" -not -path '*/.git/*' -type f -size +100M 2>/dev/null || true)
  if [[ -n "$large_files" ]]; then
    echo "⚠️ Warning: Found file(s) > 100 MB (GitHub rejects individual files over 100 MB without Git LFS):"
    echo "$large_files" | sed 's/^/     /'
  fi

  if [[ "$DRY_RUN" == true ]]; then
    echo "   [DRY RUN] Would init/commit in '$folder' and run: gh repo create \"$full_repo\" --$VISIBILITY --source=\"$folder\" --remote=origin --push"
    continue
  fi

  (
    cd "$folder"

    if [[ ! -d .git ]]; then
      git init -b "$BRANCH_NAME"
    else
      current_branch=$(git symbolic-ref --short HEAD 2>/dev/null || true)
      if [[ -z "$current_branch" ]]; then
        git checkout -b "$BRANCH_NAME"
      elif [[ "$current_branch" != "$BRANCH_NAME" ]]; then
        git branch -M "$BRANCH_NAME"
      fi
    fi

    git add -A

    if git diff --cached --quiet; then
      echo "   ℹ️ No staged changes to commit."
    else
      git commit -m "Initial commit: $folder_name"
    fi

    if gh repo view "$full_repo" >/dev/null 2>&1; then
      echo "   ℹ️ Repo '$full_repo' already exists. Ensuring 'origin' remote and pushing..."
      remote_url=$(gh repo view "$full_repo" --json url -q .url).git
      if git remote get-url origin >/dev/null 2>&1; then
        git remote set-url origin "$remote_url"
      else
        git remote add origin "$remote_url"
      fi
      git push -u origin "$BRANCH_NAME"
    else
      gh repo create "$full_repo" \
        "--${VISIBILITY}" \
        --description "$folder_name" \
        --source="." \
        --remote="origin" \
        --push
    fi

    echo "   ✅ Done: $full_repo"
  )
done

if [[ "$found_any" == false ]]; then
  echo "No subdirectories found in '$COURSES_DIR'."
fi