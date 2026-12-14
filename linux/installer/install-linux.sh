#!/usr/bin/env bash
# Install or update DeepSeek Harness for Linux from GitHub Releases.
#
# The release workflow replaces @REPOSITORY@ and @UPSTREAM_REPOSITORY@ in this
# template. The published asset can then be run with:
#
#   curl -fsSL https://github.com/OWNER/REPO/releases/latest/download/install-linux.sh | bash
#
# Options:
#   --version <tag>   install a specific unified release tag (default: newest release)
#   --prefix <dir>    install prefix (default: ~/.local, or $DSH_PREFIX)
#   --update          install only when a newer release exists or the installed copy is damaged
#   --check           report whether an update is available; install nothing
#   --force           reinstall even when the installed copy is current
#   -h, --help        show this help
set -euo pipefail

REPO="${DSH_REPO:-@REPOSITORY@}"
UPSTREAM_REPO="${DSH_UPSTREAM_REPO:-@UPSTREAM_REPOSITORY@}"
PREFIX="${DSH_PREFIX:-${PREFIX:-$HOME/.local}}"
VERSION=""
MODE="install"
FORCE=0

case "$REPO" in
  ''|*@*) echo "install: this installer template has not been published by a workflow (set DSH_REPO)" >&2; exit 1 ;;
esac
[[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || {
  echo "install: DSH_REPO must have the form owner/repository (got '$REPO')" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Install or update DeepSeek Harness for Linux from GitHub Releases.

Options:
  --version <tag>   install a specific unified release tag (default: newest release)
  --prefix <dir>    install prefix (default: ~/.local, or $DSH_PREFIX)
  --update          install only when a newer release exists or the installed copy is damaged
  --check           report whether an update is available; install nothing
  --force           reinstall even when the installed copy is current
  -h, --help        show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION="${2:?--version requires a release tag}"; shift 2 ;;
    --prefix) PREFIX="${2:?--prefix requires a directory}"; shift 2 ;;
    --update) MODE="update"; shift ;;
    --check) MODE="check"; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "install: unknown argument $1" >&2; exit 2 ;;
  esac
done

MACHINE="$(uname -m)"
case "$MACHINE" in
  x86_64|amd64) ARCH="x64"; ARCH_PATTERN='(x86_64|amd64|x64)' ;;
  aarch64|arm64) ARCH="arm64"; ARCH_PATTERN='(aarch64|arm64)' ;;
  *) echo "install: unsupported architecture $MACHINE" >&2; exit 1 ;;
esac

for tool in curl python3 sha256sum install mktemp; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "install: $tool is required" >&2
    exit 1
  }
done

auth=()
if [ -n "${GITHUB_TOKEN:-}" ]; then
  auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
fi

api_get() {
  curl -fsSL --retry 3 "${auth[@]}" "$1"
}

api="https://api.github.com/repos/$REPO/releases"
if [ -n "$VERSION" ]; then
  tag="v${VERSION#v}"
  release_json="$(api_get "$api/tags/$tag")"
else
  release_json="$(api_get "$api/latest")"
fi

tag="$(printf '%s' "$release_json" | python3 -c '
import json, sys
print(json.load(sys.stdin)["tag_name"])
')"
assets="$(printf '%s' "$release_json" | python3 -c '
import json, sys
for asset in json.load(sys.stdin)["assets"]:
    print(asset["name"] + "\t" + asset["browser_download_url"])
')"

version_file="$PREFIX/share/deepseek-harness/version"
hash_file="$PREFIX/share/deepseek-harness/appimage.sha256"
installed="$PREFIX/bin/deepseek-harness"
current="$(cat "$version_file" 2>/dev/null || true)"
expected_installed="$(cat "$hash_file" 2>/dev/null || true)"
actual_installed=""
[ -f "$installed" ] && actual_installed="$(sha256sum "$installed" | cut -d' ' -f1)"
healthy=0
if [ -n "$expected_installed" ] && [ "$actual_installed" = "$expected_installed" ]; then
  healthy=1
fi

if [ "$MODE" = "check" ]; then
  if [ "$current" != "$tag" ]; then
    echo "update available: ${current:-not installed} -> $tag"
  elif [ "$healthy" != "1" ]; then
    echo "installed copy is missing or modified; run dsh-update"
  else
    echo "up to date: $tag"
  fi
  exit 0
fi

if [ "$MODE" = "update" ] && [ "$FORCE" = "0" ] && [ "$current" = "$tag" ] && [ "$healthy" = "1" ]; then
  echo "up to date: $tag"
  exit 0
fi

mapfile -t appimage_candidates < <(
  printf '%s\n' "$assets" | grep -Ei -- "(${ARCH_PATTERN}).*\.AppImage$" || true
)
if [ "${#appimage_candidates[@]}" -ne 1 ]; then
  echo "install: expected exactly one ${ARCH} AppImage in release $tag, found ${#appimage_candidates[@]}" >&2
  exit 1
fi
appimage_line="${appimage_candidates[0]}"
appimage_name="${appimage_line%%$'\t'*}"
appimage_url="${appimage_line#*$'\t'}"
sums_line="$(printf '%s\n' "$assets" | awk -F '\t' '$1 == "SHA256SUMS.txt" { print; exit }')"
[ -n "$sums_line" ] || {
  echo "install: release $tag has no SHA256SUMS.txt" >&2
  exit 1
}
sums_url="${sums_line#*$'\t'}"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

echo "install: downloading $tag ($appimage_name, $ARCH)"
curl -fsSL --retry 3 -o "$tmp/$appimage_name" "$appimage_url"
curl -fsSL --retry 3 -o "$tmp/SHA256SUMS.txt" "$sums_url"

(
  cd "$tmp"
  sha256sum -c SHA256SUMS.txt --ignore-missing
)
appimage_hash="$(awk -v name="$appimage_name" '$2 == name { print $1; exit }' "$tmp/SHA256SUMS.txt")"
[ -n "$appimage_hash" ] || {
  echo "install: SHA256SUMS.txt has no entry for $appimage_name" >&2
  exit 1
}

mkdir -p "$PREFIX/bin" "$PREFIX/share/applications" \
  "$PREFIX/share/icons/hicolor/512x512/apps" "$PREFIX/share/deepseek-harness"
install -m 0755 "$tmp/$appimage_name" "$installed"
printf '%s\n' "$tag" > "$version_file"
printf '%s\n' "$appimage_hash" > "$hash_file"

version="${tag#v}"
if [ "$UPSTREAM_REPO" != "@UPSTREAM_REPOSITORY@" ] && [ -n "$UPSTREAM_REPO" ]; then
  curl -fsSL --retry 2 --max-time 30 \
    -o "$PREFIX/share/icons/hicolor/512x512/apps/deepseek-harness.png" \
    "https://raw.githubusercontent.com/$UPSTREAM_REPO/dsh-v$version/apps/desktop/resources/icon.png" \
    || true
fi

desktop_exec="$installed"
cat > "$PREFIX/share/applications/deepseek-harness.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=DeepSeek Harness
Comment=DeepSeek Harness desktop client
Exec="$desktop_exec" %U
Icon=deepseek-harness
Terminal=false
Categories=Development;
StartupNotify=true
StartupWMClass=DeepSeek Harness
MimeType=x-scheme-handler/dsh;
EOF

shq() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}
repo_q="$(shq "$REPO")"
prefix_q="$(shq "$PREFIX")"
cat > "$PREFIX/bin/dsh-update" <<EOF
#!/bin/sh
set -eu
DSH_REPO=$repo_q
DSH_PREFIX=$prefix_q
export DSH_REPO DSH_PREFIX
installer="\$(mktemp)"
trap 'rm -f "\$installer"' EXIT HUP INT TERM
curl -fsSL "https://github.com/\$DSH_REPO/releases/latest/download/install-linux.sh" -o "\$installer"
sh "\$installer" --update "\$@"
EOF
chmod 0755 "$PREFIX/bin/dsh-update"

command -v update-desktop-database >/dev/null 2>&1 \
  && update-desktop-database "$PREFIX/share/applications" >/dev/null 2>&1 || true
command -v gtk-update-icon-cache >/dev/null 2>&1 \
  && gtk-update-icon-cache -f -t "$PREFIX/share/icons/hicolor" >/dev/null 2>&1 || true

echo "install: installed $tag to $installed"
echo "install: run 'deepseek-harness' or open DeepSeek Harness from your application menu"
echo "install: run 'dsh-update' (or 'dsh-update --check') to fetch later releases"
case ":$PATH:" in
  *":$PREFIX/bin:"*) ;;
  *) echo "install: add $PREFIX/bin to PATH to run it from a terminal" ;;
esac
