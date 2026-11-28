#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_FILE="${ROOT_DIR}/VERSION"

if [[ ! -f "${VERSION_FILE}" ]]; then
  echo "VERSION file not found: ${VERSION_FILE}" >&2
  exit 1
fi

version="$(tr -d '[:space:]' < "${VERSION_FILE}")"
if [[ ! "${version}" =~ ^([0-9]+)[.]([0-9]+)[.]([0-9]+)(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Unsupported VERSION value: ${version}" >&2
  exit 2
fi

major="${BASH_REMATCH[1]}"
minor="${BASH_REMATCH[2]}"
patch="${BASH_REMATCH[3]}"
if (( 10#${minor} >= 100 || 10#${patch} >= 100 )); then
  echo "Minor and patch components must be < 100 for deterministic build numbers: ${version}" >&2
  exit 2
fi
build_number=$(( 10#${major} * 10000 + 10#${minor} * 100 + 10#${patch} ))

pubspec="${ROOT_DIR}/app/pubspec.yaml"

export JM_MANGA_VERSION="${version}+${build_number}"

LC_ALL=C LC_CTYPE=C LANG=C perl -0pi -e \
  's/^version: .+$/version: $ENV{JM_MANGA_VERSION}/m' \
  "${pubspec}"

echo "Synced version ${version} (build ${build_number})"
echo "Flutter version ${JM_MANGA_VERSION}"
