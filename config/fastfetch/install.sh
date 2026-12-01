#!/usr/bin/env bash
set -euo pipefail

REPO_OWNER="Neutron84"
REPO_NAME="my-dotfiles"
REPO_BRANCH="main"
TARBALL_URL="https://github.com/${REPO_OWNER}/${REPO_NAME}/archive/refs/heads/${REPO_BRANCH}.tar.gz"

log() { printf '[fastfetch] %s\n' "$*"; }
warn() { printf '[fastfetch] warning: %s\n' "$*" >&2; }
die() { printf '[fastfetch] error: %s\n' "$*" >&2; exit 1; }

resolve_target_dir() {
  local xdg_cfg="${XDG_CONFIG_HOME:-$HOME/.config}"
  if [ -n "${FASTFETCH_CONFIG_DIR:-}" ]; then
    printf '%s\n' "$FASTFETCH_CONFIG_DIR"
  elif [ -f "$xdg_cfg/fastfetch/config.jsonc" ] || [ -f "$xdg_cfg/fastfetch/config.json" ]; then
    printf '%s\n' "$xdg_cfg/fastfetch"
  else
    printf '%s\n' "$HOME/.config/fastfetch"
  fi
}

check_dependencies() {
  local req=(fastfetch curl bash awk sed grep ip)
  local opt=(gcc clang iw nmcli ethtool ss)
  local missing_req=()
  local missing_opt=()
  local cmd

  for cmd in "${req[@]}"; do
    command -v "$cmd" >/dev/null 2>&1 || missing_req+=("$cmd")
  done
  for cmd in "${opt[@]}"; do
    command -v "$cmd" >/dev/null 2>&1 || missing_opt+=("$cmd")
  done

  if [ "${#missing_req[@]}" -gt 0 ]; then
    warn "missing recommended commands: ${missing_req[*]}"
  fi
  if [ "${#missing_opt[@]}" -gt 0 ]; then
    log "optional commands not found (some modules may show less detail): ${missing_opt[*]}"
  fi
}

main() {
  local script_src="${BASH_SOURCE[0]:-}"
  local script_dir=""
  local src_dir=""
  local tmp_dir=""

  if [ -n "$script_src" ] && [ -f "$script_src" ]; then
    script_dir="$(cd -- "$(dirname -- "$script_src")" && pwd)"
    if [ -f "$script_dir/config.jsonc" ]; then
      src_dir="$script_dir"
    fi
  fi

  if [ -z "$src_dir" ]; then
    command -v curl >/dev/null 2>&1 || die "curl is required to fetch fastfetch config"
    command -v tar >/dev/null 2>&1 || die "tar is required to extract fastfetch config"
    tmp_dir="$(mktemp -d)"
    trap 'rm -rf "$tmp_dir"' EXIT
    log "downloading ${REPO_OWNER}/${REPO_NAME} (${REPO_BRANCH})..."
    curl -fsSL "$TARBALL_URL" | tar -xz -C "$tmp_dir"
    src_dir="$tmp_dir/${REPO_NAME}-${REPO_BRANCH}/config/fastfetch"
    [ -f "$src_dir/config.jsonc" ] || die "config.jsonc not found in downloaded archive"
  fi

  local target_dir
  target_dir="$(resolve_target_dir)"
  mkdir -p "$target_dir/img" "$target_dir/cache"

  if [ -f "$target_dir/config.jsonc" ] && ! cmp -s "$src_dir/config.jsonc" "$target_dir/config.jsonc"; then
    local backup="$target_dir/config.jsonc.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$target_dir/config.jsonc" "$backup"
    log "backed up existing config to $backup"
  fi

  cp -f "$src_dir/config.jsonc" "$target_dir/config.jsonc"
  if [ -d "$src_dir/img" ]; then
    cp -a "$src_dir/img/." "$target_dir/img/"
  fi

  # Ensure ~/.config/fastfetch/img resolves if installed under a custom XDG_CONFIG_HOME
  if [ "$target_dir" != "$HOME/.config/fastfetch" ] && [ ! -e "$HOME/.config/fastfetch/img" ]; then
    mkdir -p "$HOME/.config/fastfetch"
    ln -s "$target_dir/img" "$HOME/.config/fastfetch/img"
  fi

  # Clear compiled module caches so updated C sources recompile cleanly
  rm -f "$target_dir/cache"/ff_cache* "$target_dir/cache"/ff_vm* 2>/dev/null || true
  date +%s > "$target_dir/cache/.last_update_check"

  log "installed fastfetch config to $target_dir"
  check_dependencies
  log "done. Run 'fastfetch' to verify."
}

main "$@"
