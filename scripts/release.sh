#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_FILE="${ROOT_DIR}/VERSION"
OUT_ROOT="${OUT_ROOT:-${ROOT_DIR}/build}"
APP_NAME="${APP_NAME:-jm-manga}"
ANDROID_ABI="${ANDROID_ABI:-universal}"

export LANG="en_US.UTF-8"
export LC_ALL="en_US.UTF-8"

usage() {
  cat <<'EOF'
Usage: scripts/release.sh [all|mobile|apk|ios|desktop|macos|windows] [abi]

Build release artifacts for the current VERSION.

Targets:
  all      Build mobile (APK + iOS). Default.
  mobile   Build mobile only (APK + iOS).
  apk      Build Android APK only.
  ios      Build unsigned iOS IPA only.
  desktop  Build the desktop artifact for the current host (macOS or Windows).
  macos    Build macOS .app zip only. Requires macOS.
  windows  Build Windows runner zip only. Requires Windows.

Android ABI options (for apk / mobile / all, positional [abi] or --abi <abi> or ANDROID_ABI):
  universal     Single fat APK with all ABIs (default).
  arm64         Single APK for arm64-v8a.
  armeabi-v7a   Single APK for armeabi-v7a.
  x86_64        Single APK for x86_64.
  split         Separate APKs per ABI (`--split-per-abi`).

Environment:
  APP_NAME=jm-manga                  Mobile artifact prefix. Default: jm-manga
  BUILD_MODE=release|debug|profile   Flutter build mode. Default: release
  ANDROID_ABI=universal|arm64|armeabi-v7a|x86_64|split
                                     Android APK ABI mode. Default: universal
  IOS_EXPORT=unsigned-ipa|unsigned-app  iOS output kind. Default: unsigned-ipa
  OUT_ROOT=/path/to/output           Output root. Default: build
  FLUTTER_BIN=/path/to/flutter       Flutter executable. Default: flutter

Outputs are written to the repository-level build/ directory.
EOF
}

normalize_android_abi() {
  case "$1" in
    ""|universal|fat)
      printf "%s" "universal"
      ;;
    arm64|arm64-v8a|android-arm64)
      printf "%s" "arm64-v8a"
      ;;
    armeabi-v7a|armv7|arm32|arm|android-arm)
      printf "%s" "armeabi-v7a"
      ;;
    x86_64|x64|android-x64)
      printf "%s" "x86_64"
      ;;
    split|per-abi|all-abis)
      printf "%s" "split"
      ;;
    *)
      echo "Unsupported ANDROID_ABI: $1 (expected universal, arm64, armeabi-v7a, x86_64, or split)" >&2
      exit 2
      ;;
  esac
}

if [[ ! -f "${VERSION_FILE}" ]]; then
  echo "VERSION file not found: ${VERSION_FILE}" >&2
  exit 1
fi

version="$(tr -d '[:space:]' < "${VERSION_FILE}")"

target=""
positional_abi=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --abi)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --abi" >&2
        exit 2
      fi
      ANDROID_ABI="$2"
      shift 2
      ;;
    --abi=*)
      ANDROID_ABI="${1#*=}"
      shift
      ;;
    *)
      if [[ -z "${target}" ]]; then
        target="$1"
      elif [[ -z "${positional_abi}" ]]; then
        positional_abi="$1"
      else
        echo "Unexpected argument: $1" >&2
        usage >&2
        exit 2
      fi
      shift
      ;;
  esac
done

target="${target:-all}"
if [[ -n "${positional_abi}" ]]; then
  ANDROID_ABI="${positional_abi}"
fi
ANDROID_ABI="$(normalize_android_abi "${ANDROID_ABI}")"
export ANDROID_ABI

case "${target}" in
  all|mobile|apk|ios|desktop|macos|windows)
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

mkdir -p "${OUT_ROOT}"
OUT_ROOT="$(cd "${OUT_ROOT}" && pwd)"
export OUT_ROOT

if ! git -C "${ROOT_DIR}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "Not a git repository: ${ROOT_DIR}" >&2
  exit 1
fi

dirty_files="$(git -C "${ROOT_DIR}" status --porcelain --untracked-files=no)"
if [[ -n "${dirty_files}" ]]; then
  echo "Working tree has uncommitted changes to tracked files:" >&2
  echo "${dirty_files}" >&2
  echo "Commit or stash them, then re-run this script." >&2
  exit 1
fi

pubspec_version="$(awk '/^version:/ {print $2; exit}' "${ROOT_DIR}/app/pubspec.yaml")"
pubspec_version="${pubspec_version%%+*}"
if [[ "${pubspec_version}" != "${version}" ]]; then
  echo "Version mismatch: VERSION=${version}, app/pubspec.yaml=${pubspec_version}" >&2
  echo "Run scripts/sync-version.sh first, then re-run this script." >&2
  exit 1
fi

run_flutter() {
  local flutter_target="$1"
  "${ROOT_DIR}/scripts/build-flutter.sh" "${flutter_target}"
}

# Clean current-version artifacts so stale files are not left behind.
add_apk_clean_patterns() {
  local mode_name split_abi
  case "${ANDROID_ABI}" in
    universal)
      for mode_name in release debug profile; do
        patterns+=(
          "${OUT_ROOT}/${APP_NAME}-apk-v${version}-android-${mode_name}.apk"
          "${OUT_ROOT}/${APP_NAME}-apk-v${version}-android-${mode_name}.apk.sha256"
        )
      done
      ;;
    split)
      for split_abi in armeabi-v7a arm64-v8a x86_64; do
        patterns+=(
          "${OUT_ROOT}/${APP_NAME}-apk-v${version}-android-${split_abi}-*.apk"
          "${OUT_ROOT}/${APP_NAME}-apk-v${version}-android-${split_abi}-*.apk.sha256"
        )
      done
      ;;
    *)
      patterns+=(
        "${OUT_ROOT}/${APP_NAME}-apk-v${version}-android-${ANDROID_ABI}-*.apk"
        "${OUT_ROOT}/${APP_NAME}-apk-v${version}-android-${ANDROID_ABI}-*.apk.sha256"
      )
      ;;
  esac
}

clean_current_artifacts() {
  local patterns=()
  case "${target}" in
    all|mobile)
      add_apk_clean_patterns
      patterns+=(
        "${OUT_ROOT}/${APP_NAME}-unsigned-ipa-v${version}-ios-*.ipa"
        "${OUT_ROOT}/${APP_NAME}-unsigned-ipa-v${version}-ios-*.ipa.sha256"
        "${OUT_ROOT}/${APP_NAME}-unsigned-app-v${version}-ios-*.zip"
        "${OUT_ROOT}/${APP_NAME}-unsigned-app-v${version}-ios-*.zip.sha256"
      )
      ;;
    apk)
      add_apk_clean_patterns
      ;;
    ios)
      patterns+=(
        "${OUT_ROOT}/${APP_NAME}-unsigned-ipa-v${version}-ios-*.ipa"
        "${OUT_ROOT}/${APP_NAME}-unsigned-ipa-v${version}-ios-*.ipa.sha256"
        "${OUT_ROOT}/${APP_NAME}-unsigned-app-v${version}-ios-*.zip"
        "${OUT_ROOT}/${APP_NAME}-unsigned-app-v${version}-ios-*.zip.sha256"
      )
      ;;
    desktop)
      local host_os
      case "$(uname -s)" in
        Darwin) host_os="macos" ;;
        MINGW*|MSYS*|CYGWIN*) host_os="windows" ;;
        *) host_os="$(uname -s | tr '[:upper:]' '[:lower:]')" ;;
      esac
      patterns+=(
        "${OUT_ROOT}/${APP_NAME}-desktop-v${version}-${host_os}-*.zip"
        "${OUT_ROOT}/${APP_NAME}-desktop-v${version}-${host_os}-*.zip.sha256"
      )
      ;;
    macos)
      patterns+=(
        "${OUT_ROOT}/${APP_NAME}-desktop-v${version}-macos-*.zip"
        "${OUT_ROOT}/${APP_NAME}-desktop-v${version}-macos-*.zip.sha256"
      )
      ;;
    windows)
      patterns+=(
        "${OUT_ROOT}/${APP_NAME}-desktop-v${version}-windows-*.zip"
        "${OUT_ROOT}/${APP_NAME}-desktop-v${version}-windows-*.zip.sha256"
      )
      ;;
  esac

  local any=0
  # Empty IFS disables word splitting so paths with spaces expand as one
  # word, while pathname expansion (glob) still applies to the pattern.
  local IFS=
  for pattern in "${patterns[@]}"; do
    for f in ${pattern}; do
      if [[ -e "${f}" ]]; then
        rm -f "${f}"
        any=1
      fi
    done
  done
}

clean_current_artifacts

case "${target}" in
  all)
    run_flutter all
    ;;
  mobile)
    run_flutter all
    ;;
  apk)
    run_flutter apk
    ;;
  ios)
    run_flutter ios
    ;;
  desktop|macos|windows)
    run_flutter "${target}"
    ;;
esac

echo ""
echo "==> Release artifacts for v${version}:"
ls -1 "${OUT_ROOT}" | grep -E "${APP_NAME}-(apk|unsigned-ipa|unsigned-app|desktop)-v${version}[-.]" || true
