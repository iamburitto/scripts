(
  set -e
  original_branch=$(git branch --show-current)
  trap 'git switch "$original_branch"' EXIT

  git fetch origin

  for branch in $(git for-each-ref --format='%(refname:strip=3)' refs/remotes/origin); do
    [[ "$branch" == HEAD ]] && continue

    git switch "$branch" || git switch --track "origin/$branch"
    git pull --ff-only origin "$branch"
  done
)