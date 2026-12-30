#!/bin/bash
# Prints the next version: scripts/next_version.sh <major|minor|patch>
# Reads the existing tags from standard input, one per line. Only plain versions count (`1.4.0`, `v1.4.0`);
# without one, it starts from 0.0.0. The result never has a leading `v`.
set -euo pipefail

latest=$( (sed 's/^v//' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' || true) | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
IFS=. read -r major minor patch <<< "${latest:-0.0.0}"

case "${1:-}" in
    major) echo "$((major + 1)).0.0" ;;
    minor) echo "$major.$((minor + 1)).0" ;;
    patch) echo "$major.$minor.$((patch + 1))" ;;
    *) echo "usage: $0 <major|minor|patch>" >&2; exit 64 ;;
esac
