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

Compact inline TUI installer for my-dotfiles.

Options:
  -a, --all     Install all available modules
  -l, --list    List available modules
  -y, --yes     Non-interactive mode (accept defaults in module installers)
  -h, --help    Show this help message
EOF
}

has_tty() {
  [ -t 1 ] && [ -r /dev/tty ]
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
  json="$(curl -fsSL --connect-timeout 4 --max-time 12 "$API_CONFIG" 2>/dev/null || true)"
  [ -n "$json" ] || return 1
  printf '%s\n' "$json" \
    | awk -F'"' '
        /"name":/{n=$4}
        /"type":/{t=$4; if(t=="dir" && n!=""){print n; n=""; t=""}}
      '
}

interactive_module_tui() {
  local -n _mods_ref=$1
  local -n _out_ref=$2
  local total="${#_mods_ref[@]}"
  local selected=()
  local cursor=0
  local i

  for ((i = 0; i < total; i++)); do
    selected+=("1")
  done

  local row_count=$((total + 1)) # modules + explicit Exit row
  local box_h=$((row_count + 5))
  exec 3</dev/tty
  _ROOT_TUI_ACTIVE=1

  cleanup_root_tui() {
    if [ "${_ROOT_TUI_ACTIVE:-0}" -eq 1 ]; then
      _ROOT_TUI_ACTIVE=0
      printf '\0338\033[J\033[?25h' >/dev/tty 2>/dev/null || true
      exec 3<&- 2>/dev/null || true
      trap 'rm -rf "${_TMP_DIR:-}"' EXIT
      trap - INT TERM
    fi
  }
  trap 'cleanup_root_tui; rm -rf "${_TMP_DIR:-}"' EXIT INT TERM

  for ((i = 0; i < box_h; i++)); do
    printf '\n' >/dev/tty
  done
  printf '\033[%dA\r\0337\033[?25l' "$box_h" >/dev/tty

  while true; do
    printf '\0338\033[J' >/dev/tty
    printf '\033[1mmy-dotfiles\033[0m\n' >/dev/tty
    printf '%s\n' '---------------------------------------' >/dev/tty
    for ((i = 0; i < total; i++)); do
      local mark="[ ]"
      [ "${selected[$i]}" = "1" ] && mark="[x]"
      if [ "$i" -eq "$cursor" ]; then
        printf '\033[1;36m> %s %s\033[0m\n' "$mark" "${_mods_ref[$i]}" >/dev/tty
      else
        printf '  %s %s\n' "$mark" "${_mods_ref[$i]}" >/dev/tty
      fi
    done
    if [ "$cursor" -eq "$total" ]; then
      printf '\033[1;31m> Exit (Cancel)\033[0m\n' >/dev/tty
    else
      printf '  Exit (Cancel)\n' >/dev/tty
    fi
    printf '%s\n' '---------------------------------------' >/dev/tty
    printf '\033[2mUp/Dn:Move Space:Toggle Enter:Go q:Exit\033[0m\n' >/dev/tty
    printf '\0338' >/dev/tty

    local key="" rc=0
    IFS= read -rsn1 key <&3 || rc=$?
    [ "$rc" -ne 0 ] && continue

    if [ "$key" = $'\x1b' ]; then
      local c1="" seq=""
      IFS= read -rsn1 -t 0.03 c1 <&3 || true
      if [ -z "$c1" ]; then
        cleanup_root_tui
        log "cancelled."
        exit 0
      fi
      if [ "$c1" = "[" ]; then
        IFS= read -rsn1 -t 0.02 seq <&3 || true
        case "$seq" in
          "A") cursor=$(( (cursor - 1 + row_count) % row_count )) ;;
          "B") cursor=$(( (cursor + 1) % row_count )) ;;
        esac
      fi
      continue
    fi

    case "$key" in
      k|K) cursor=$(( (cursor - 1 + row_count) % row_count )) ;;
      j|J) cursor=$(( (cursor + 1) % row_count )) ;;
      " ")
        if [ "$cursor" -lt "$total" ]; then
          if [ "${selected[$cursor]}" = "1" ]; then
            selected[$cursor]="0"
          else
            selected[$cursor]="1"
          fi
        fi
        ;;
      a|A)
        for ((i = 0; i < total; i++)); do selected[$i]="1"; done
        ;;
      n|N)
        for ((i = 0; i < total; i++)); do selected[$i]="0"; done
        ;;
      "")
        if [ "$cursor" -eq "$total" ]; then
          cleanup_root_tui
          log "cancelled."
          exit 0
        fi
        _out_ref=()
        for ((i = 0; i < total; i++)); do
          [ "${selected[$i]}" = "1" ] && _out_ref+=("${_mods_ref[$i]}")
        done
        if [ "${#_out_ref[@]}" -eq 0 ]; then
          continue
        fi
        cleanup_root_tui
        return 0
        ;;
      q|Q)
        cleanup_root_tui
        log "cancelled."
        exit 0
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
    interactive_module_tui available targets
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
