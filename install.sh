#!/usr/bin/env bash
set -euo pipefail

REPO_OWNER="Neutron84"
REPO_NAME="my-dotfiles"
REPO_BRANCH="main"
TARBALL_URL="https://github.com/${REPO_OWNER}/${REPO_NAME}/archive/refs/heads/${REPO_BRANCH}.tar.gz"

log() { printf '[dotfiles] %s\n' "$*"; }
die() { printf '[dotfiles] error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: ./install.sh [OPTIONS] [MODULE...]

Install all dotfile modules or only the specified modules.

Options:
  -l, --list    List available modules
  -h, --help    Show this help message

Examples:
  ./install.sh
  ./install.sh fastfetch
EOF
}

discover_modules() {
  local cfg_root="$1"
  local f
  for f in "$cfg_root"/*/install.sh; do
    [ -f "$f" ] || continue
    basename "$(dirname "$f")"
  done
}

main() {
  local list_only=0
  local requested=()

  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help)
        usage
        exit 0
        ;;
      -l|--list)
        list_only=1
        ;;
      -*)
        die "unknown option: $1"
        ;;
      *)
        requested+=("$1")
        ;;
    esac
    shift
  done

  local script_src="${BASH_SOURCE[0]:-}"
  local repo_dir=""
  local tmp_dir=""

  if [ -n "$script_src" ] && [ -f "$script_src" ]; then
    local candidate
    candidate="$(cd -- "$(dirname -- "$script_src")" && pwd)"
    if [ -d "$candidate/config" ]; then
      repo_dir="$candidate"
    fi
  fi

  if [ -z "$repo_dir" ]; then
    command -v curl >/dev/null 2>&1 || die "curl is required to download ${REPO_OWNER}/${REPO_NAME}"
    command -v tar >/dev/null 2>&1 || die "tar is required to extract archive"
    tmp_dir="$(mktemp -d)"
    trap 'rm -rf "$tmp_dir"' EXIT
    log "downloading ${REPO_OWNER}/${REPO_NAME} (${REPO_BRANCH})..."
    curl -fsSL "$TARBALL_URL" | tar -xz -C "$tmp_dir"
    repo_dir="$tmp_dir/${REPO_NAME}-${REPO_BRANCH}"
    [ -d "$repo_dir/config" ] || die "config directory not found in downloaded archive"
  fi

  local available=()
  while IFS= read -r mod; do
    [ -n "$mod" ] && available+=("$mod")
  done < <(discover_modules "$repo_dir/config")

  [ "${#available[@]}" -gt 0 ] || die "no installable modules found under config/"

  if [ "$list_only" -eq 1 ]; then
    printf '%s\n' "${available[@]}"
    exit 0
  fi

  local targets=()
  if [ "${#requested[@]}" -eq 0 ]; then
    targets=("${available[@]}")
  else
    targets=("${requested[@]}")
  fi

  local mod installer
  for mod in "${targets[@]}"; do
    installer="$repo_dir/config/$mod/install.sh"
    [ -f "$installer" ] || die "module not found or missing install.sh: $mod"
    log "installing module: $mod"
    bash "$installer"
  done

  log "all selected modules installed"
}

main "$@"
