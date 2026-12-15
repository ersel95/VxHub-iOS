#!/bin/bash
# Prints the version HEAD should be released as, or nothing when it is already released.
# From the commits since the highest version tag: "feat!:" or a "BREAKING CHANGE:" line raises the
# major, "feat:" the minor, anything else the patch. The first version is 1.0.0.
set -euo pipefail

last=$(git tag --list | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1 || true)
if [ -z "$last" ]; then echo "1.0.0"; exit 0; fi
if git merge-base --is-ancestor HEAD "$last"; then exit 0; fi

IFS=. read -r major minor patch <<< "$last"
subjects=$(git log --no-merges --format=%s "$last..HEAD")
bodies=$(git log --no-merges --format=%b "$last..HEAD")
if grep -qE '^[a-z]+(\([^)]*\))?!:' <<< "$subjects" || grep -qE '^BREAKING[ -]CHANGE:' <<< "$bodies"; then
  echo "$((major + 1)).0.0"
elif grep -qE '^feat(\([^)]*\))?:' <<< "$subjects"; then
  echo "$major.$((minor + 1)).0"
else
  echo "$major.$minor.$((patch + 1))"
fi
