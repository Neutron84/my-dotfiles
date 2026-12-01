#!/usr/bin/env bash
set -euo pipefail

REPO_OWNER="Neutron84"
REPO_NAME="my-dotfiles"
REPO_BRANCH="main"
RAW_ROOT="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_BRANCH}"
API_CONFIG="https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/contents/config"

log() { printf '[dotfiles] %s\n' "$*"; }
die() { printf '[dotfiles] error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: ./install.sh [OPTIONS] [MODULE...]

Interactive dotfiles installer. Run without arguments to pick modules
from a menu, or pass module names directly.

Options:
  -a, --all     Install all available modules
  -l, --list    List available modules
  -y, --yes     Non-interactive mode (accept defaults in module installers)
  -h, --help    Show this help message

Examples:
  ./install.sh
  ./install.sh fastfetch
  ./install.sh --all --yes
EOF
}

has_tty() {
  [ -t 1 ] && [ -r /dev/tty ]
}

tty_read() {
  local prompt="$1"
  local varname="$2"
  local input=""
  printf '%s' "$prompt" >/dev/tty
  IFS= read -r input </dev/tty || true
  printf -v "$varname" '%s' "$input"
}

discover_local_modules() {
  local cfg_root="$1"
  local f
  for f in "$cfg_root"/*/install.sh; do
    [ -f "$f" ] || continue
    basename "$(dirname "$f")"
  done
}

discover_remote_modules() {
  local json
  json="$(curl -fsSL --connect-timeout 5 --max-time 15 "$API_CONFIG" 2>/dev/null || true)"
  [ -n "$json" ] || return 1
  printf '%s\n' "$json" \
    | awk -F'"' '
        /"name":/{n=$4}
        /"type":/{t=$4; if(t=="dir" && n!=""){print n; n=""; t=""}}
      '
}

interactive_module_menu() {
  local -n _mods_ref=$1
  local -n _out_ref=$2
  local total="${#_mods_ref[@]}"
  local selected=()
  local i

  for ((i = 0; i < total; i++)); do
    selected+=("1")
  done

  while true; do
    printf '\n=== my-dotfiles Installer ===\n' >/dev/tty
    printf 'Available modules:\n' >/dev/tty
    for ((i = 0; i < total; i++)); do
      local mark="[ ]"
      [ "${selected[$i]}" = "1" ] && mark="[x]"
      printf '  %d) %s %s\n' "$((i + 1))" "$mark" "${_mods_ref[$i]}" >/dev/tty
    done
    printf '\nControls:\n' >/dev/tty
    printf '  [1-%d] Toggle module   [a] Select all   [n] Select none\n' "$total" >/dev/tty
    printf '  [Enter / i] Install selected   [q] Quit\n' >/dev/tty

    local choice=""
    tty_read "Selection [Enter to install]: " choice
    case "$choice" in
      ""|i|I)
        _out_ref=()
        for ((i = 0; i < total; i++)); do
          [ "${selected[$i]}" = "1" ] && _out_ref+=("${_mods_ref[$i]}")
        done
        if [ "${#_out_ref[@]}" -eq 0 ]; then
          printf 'No modules selected.\n' >/dev/tty
          continue
        fi
        return 0
        ;;
      a|A)
        for ((i = 0; i < total; i++)); do selected[$i]="1"; done
        ;;
      n|N)
        for ((i = 0; i < total; i++)); do selected[$i]="0"; done
        ;;
      q|Q)
        log "cancelled."
        exit 0
        ;;
      *)
        local tok
        for tok in $choice; do
          if [[ "$tok" =~ ^[0-9]+$ ]] && [ "$tok" -ge 1 ] && [ "$tok" -le "$total" ]; then
            local idx=$((tok - 1))
            if [ "${selected[$idx]}" = "1" ]; then
              selected[$idx]="0"
            else
              selected[$idx]="1"
            fi
          else
            printf 'Invalid option: %s\n' "$tok" >/dev/tty
          fi
        done
        ;;
    esac
  done
}

main() {
  local list_only=0
  local install_all=0
  local non_interactive=0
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
      -a|--all)
        install_all=1
        ;;
      -y|--yes|--non-interactive)
        non_interactive=1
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
  local remote_mode=0

  if [ -n "$script_src" ] && [ -f "$script_src" ]; then
    local candidate
    candidate="$(cd -- "$(dirname -- "$script_src")" && pwd)"
    if [ -d "$candidate/config" ]; then
      repo_dir="$candidate"
    fi
  fi

  local available=()
  local mod=""
  if [ -n "$repo_dir" ]; then
    while IFS= read -r mod; do
      [ -n "$mod" ] && available+=("$mod")
    done < <(discover_local_modules "$repo_dir/config")
  else
    remote_mode=1
    command -v curl >/dev/null 2>&1 || die "curl is required for remote install"
    while IFS= read -r mod; do
      [ -n "$mod" ] && available+=("$mod")
    done < <(discover_remote_modules || true)
    [ "${#available[@]}" -gt 0 ] || available=("fastfetch")
  fi

  [ "${#available[@]}" -gt 0 ] || die "no modules found under config/"

  if [ "$list_only" -eq 1 ]; then
    printf '%s\n' "${available[@]}"
    exit 0
  fi

  local targets=()
  if [ "${#requested[@]}" -gt 0 ]; then
    targets=("${requested[@]}")
  elif [ "$install_all" -eq 1 ] || [ "$non_interactive" -eq 1 ] || ! has_tty; then
    targets=("${available[@]}")
  else
    interactive_module_menu available targets
  fi

  local tmp_dir=""
  if [ "$remote_mode" -eq 1 ]; then
    _TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "${_TMP_DIR:-}"' EXIT
    tmp_dir="$_TMP_DIR"
  fi

  local mod_args=()
  [ "$non_interactive" -eq 1 ] && mod_args+=("--yes")

  local installer=""
  for mod in "${targets[@]}"; do
    if [ "$remote_mode" -eq 0 ]; then
      installer="$repo_dir/config/$mod/install.sh"
      [ -f "$installer" ] || die "module not found or missing install.sh: $mod"
    else
      installer="$tmp_dir/${mod}_install.sh"
      log "fetching installer for module: $mod"
      curl -fsSL --connect-timeout 5 --max-time 20 "${RAW_ROOT}/config/${mod}/install.sh" -o "$installer" \
        || die "failed to fetch installer for module: $mod"
    fi
    log "running installer for module: $mod"
    bash "$installer" "${mod_args[@]}"
  done

  log "finished installing selected modules"
}

main "$@"
