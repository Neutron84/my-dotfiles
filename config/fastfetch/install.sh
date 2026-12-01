#!/usr/bin/env bash
set -euo pipefail

REPO_OWNER="Neutron84"
REPO_NAME="my-dotfiles"
REPO_BRANCH="main"
RAW_BASE="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_BRANCH}/config/fastfetch"
API_IMG="https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/contents/config/fastfetch/img"

log() { printf '[fastfetch] %s\n' "$*"; }
warn() { printf '[fastfetch] warning: %s\n' "$*" >&2; }
die() { printf '[fastfetch] error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]

Install fastfetch configuration interactively with live logo preview.

Options:
  --logo <spec>         Set logo non-interactively:
                          auto           OS full distro logo
                          small          OS compact distro logo
                          none           Disable logo
                          builtin:<name> Builtin fastfetch logo (e.g. builtin:arch_small)
                          images         Rotating custom images (img/*.png)
                          image:<file>   Single image from repo img/ (e.g. image:arch_girl.png)
  --dir <path>          Override target fastfetch config directory
  -y, --yes             Non-interactive install (defaults to OS small logo)
  -h, --help            Show this help message
EOF
}

resolve_target_dir() {
  local override="${1:-}"
  local xdg_cfg="${XDG_CONFIG_HOME:-$HOME/.config}"
  if [ -n "$override" ]; then
    printf '%s\n' "$override"
  elif [ -n "${FASTFETCH_CONFIG_DIR:-}" ]; then
    printf '%s\n' "$FASTFETCH_CONFIG_DIR"
  elif [ -f "$xdg_cfg/fastfetch/config.jsonc" ] || [ -f "$xdg_cfg/fastfetch/config.json" ]; then
    printf '%s\n' "$xdg_cfg/fastfetch"
  else
    printf '%s\n' "$HOME/.config/fastfetch"
  fi
}

detect_os_info() {
  OS_ID="linux"
  OS_PRETTY="Linux"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_ID="${ID:-linux}"
    OS_PRETTY="${PRETTY_NAME:-${NAME:-$OS_ID}}"
  fi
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

build_logo_block() {
  local kind="$1"
  local val="${2:-}"
  case "$kind" in
    auto)
      cat <<'EOF'
  "logo": {
    "type": "auto",
    "padding": {
      "top": 2,
      "left": 2,
      "right": 1,
    },
  },
EOF
      ;;
    small)
      cat <<'EOF'
  "logo": {
    "type": "small",
    "padding": {
      "top": 2,
      "left": 2,
      "right": 1,
    },
  },
EOF
      ;;
    none)
      cat <<'EOF'
  "logo": {
    "type": "none",
  },
EOF
      ;;
    builtin)
      cat <<EOF
  "logo": {
    "type": "builtin",
    "source": "${val}",
    "padding": {
      "top": 2,
      "left": 2,
      "right": 1,
    },
  },
EOF
      ;;
    image)
      cat <<EOF
  "logo": {
    "source": "${val}",
    "height": 27,
    "padding": {
      "top": 2,
      "left": 2,
      "right": 1,
    },
  },
EOF
      ;;
    *)
      die "unknown logo kind: $kind"
      ;;
  esac
}

patch_config_logo() {
  local src_cfg="$1"
  local block_file="$2"
  local out_cfg="$3"
  awk '
    NR==FNR { rep = rep $0 ORS; next }
    !done && /^  "logo": \{/ { skip=1; printf "%s", rep; next }
    skip && /^  \},/ { skip=0; done=1; next }
    !skip { print }
  ' "$block_file" "$src_cfg" > "$out_cfg"
}

render_live_preview() {
  local base_cfg="$1"
  local tmp_dir="$2"
  local kind="$3"
  local val="${4:-}"
  local preview_height="${5:-}"

  if ! command -v fastfetch >/dev/null 2>&1; then
    warn "fastfetch is not installed yet; skipping live preview"
    return 0
  fi

  local block_file="$tmp_dir/preview_logo.block"
  local preview_cfg="$tmp_dir/preview.jsonc"
  build_logo_block "$kind" "$val" > "$block_file"
  if [ -n "$preview_height" ] && [ "$kind" = "image" ]; then
    sed -i "s/\"height\": 27/\"height\": ${preview_height}/" "$block_file"
  fi
  patch_config_logo "$base_cfg" "$block_file" "$preview_cfg"

  printf '\n--- Live Preview (%s%s) ---\n' "$kind" "${val:+: $val}" >/dev/tty
  fastfetch -c "$preview_cfg" --structure "title:os:kernel:shell:uptime:memory:colors" </dev/tty >/dev/tty 2>/dev/null || true
  printf '--------------------------------------\n' >/dev/tty
}

collect_image_list() {
  local local_img_dir="${1:-}"
  local out_tsv="$2"
  : > "$out_tsv"

  if [ -n "$local_img_dir" ] && [ -d "$local_img_dir" ]; then
    local f
    for f in "$local_img_dir"/*.png; do
      [ -f "$f" ] || continue
      printf '%s\t%s\t%s\n' "$(basename "$f")" "$(wc -c < "$f" | tr -d ' ')" "$f" >> "$out_tsv"
    done
    return 0
  fi

  local img_json
  img_json="$(curl -fsSL --connect-timeout 5 --max-time 15 "$API_IMG" 2>/dev/null || true)"
  [ -n "$img_json" ] || return 1
  printf '%s\n' "$img_json" \
    | awk -F'"' '
        /"name":/{n=$4}
        /"size":/{s=$0; sub(/.*"size":[[:space:]]*/,"",s); sub(/[^0-9].*/,"",s)}
        /"download_url":/{u=$4; if(n ~ /\.png$/ && u ~ /^https:\/\//){print n "\t" s "\t" u; n=""; s=""; u=""}}
      ' > "$out_tsv"
}

ensure_preview_image() {
  local fname="$1"
  local src_or_url="$2"
  local preview_cache="$3"
  local dest="$preview_cache/$fname"

  if [ -f "$src_or_url" ]; then
    printf '%s\n' "$src_or_url"
    return 0
  fi
  if [ -s "$dest" ]; then
    printf '%s\n' "$dest"
    return 0
  fi
  printf '[fastfetch] fetching preview %s...\n' "$fname" >/dev/tty
  if curl -fsSL --connect-timeout 5 --max-time 25 "$src_or_url" -o "${dest}.part" 2>/dev/null && [ -s "${dest}.part" ]; then
    mv -f "${dest}.part" "$dest"
    printf '%s\n' "$dest"
    return 0
  fi
  rm -f "${dest}.part"
  return 1
}

interactive_image_browser() {
  local base_cfg="$1"
  local tmp_dir="$2"
  local local_img_dir="${3:-}"
  local img_tsv="$tmp_dir/images.tsv"
  local preview_cache="$tmp_dir/img_preview"
  mkdir -p "$preview_cache"

  if ! collect_image_list "$local_img_dir" "$img_tsv" || [ ! -s "$img_tsv" ]; then
    warn "could not fetch image list"
    return 1
  fi

  local names=() sources=()
  local n s u
  while IFS=$'\t' read -r n s u; do
    [ -n "$n" ] || continue
    names+=("$n")
    sources+=("$u")
  done < "$img_tsv"

  local total="${#names[@]}"
  [ "$total" -gt 0 ] || return 1

  local idx=0
  local show_preview=1
  local action=""

  while true; do
    local cur_name="${names[$idx]}"
    local cur_src="${sources[$idx]}"
    if [ "$show_preview" -eq 1 ]; then
      local ppath=""
      if ppath="$(ensure_preview_image "$cur_name" "$cur_src" "$preview_cache")"; then
        render_live_preview "$base_cfg" "$tmp_dir" "image" "$ppath" "18"
      else
        warn "failed to load preview for $cur_name"
      fi
    fi

    printf '\nImage [%d/%d]: %s\n' "$((idx + 1))" "$total" "$cur_name" >/dev/tty
    printf '  [n/Enter] Next image   [p] Previous image\n' >/dev/tty
    printf '  [s] Use ONLY this image\n' >/dev/tty
    printf '  [a] Use ALL images (random rotation, downloads all %d PNGs)\n' "$total" >/dev/tty
    printf '  [b] Back to logo menu\n' >/dev/tty
    tty_read "Choice [n]: " action
    case "${action:-n}" in
      n|N)
        idx=$(( (idx + 1) % total ))
        show_preview=1
        ;;
      p|P)
        idx=$(( (idx - 1 + total) % total ))
        show_preview=1
        ;;
      s|S)
        CHOSEN_KIND="image"
        CHOSEN_VAL="~/.config/fastfetch/img/${cur_name}"
        CHOSEN_IMG_MODE="single"
        CHOSEN_IMG_NAME="$cur_name"
        CHOSEN_IMG_SRC="$cur_src"
        return 0
        ;;
      a|A)
        CHOSEN_KIND="image"
        CHOSEN_VAL="~/.config/fastfetch/img/*.png"
        CHOSEN_IMG_MODE="all"
        return 0
        ;;
      b|B)
        return 1
        ;;
      *)
        show_preview=0
        ;;
    esac
  done
}

interactive_logo_menu() {
  local base_cfg="$1"
  local tmp_dir="$2"
  local local_img_dir="${3:-}"

  while true; do
    printf '\n=== Fastfetch Logo Setup ===\n' >/dev/tty
    printf 'Detected OS: %s (%s)\n\n' "$OS_PRETTY" "$OS_ID" >/dev/tty
    printf '  1) OS Small  (compact distro logo) [Recommended]\n' >/dev/tty
    printf '  2) OS Auto   (full distro logo)\n' >/dev/tty
    printf '  3) Custom Builtin Logo (e.g. arch, arch_small, linux)\n' >/dev/tty
    printf '  4) Custom / Anime Images (live preview & select one or all)\n' >/dev/tty
    printf '  5) None (no logo)\n' >/dev/tty

    local choice=""
    tty_read "Select option [1]: " choice
    choice="${choice:-1}"

    case "$choice" in
      1)
        render_live_preview "$base_cfg" "$tmp_dir" "small" ""
        local ok=""
        tty_read "Use OS Small logo? [Y/n]: " ok
        case "${ok:-y}" in
          y|Y|yes|YES) CHOSEN_KIND="small"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none"; return 0 ;;
        esac
        ;;
      2)
        render_live_preview "$base_cfg" "$tmp_dir" "auto" ""
        local ok=""
        tty_read "Use OS Auto logo? [Y/n]: " ok
        case "${ok:-y}" in
          y|Y|yes|YES) CHOSEN_KIND="auto"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none"; return 0 ;;
        esac
        ;;
      3)
        while true; do
          local bname=""
          printf '\nTip: enter a fastfetch logo name (e.g. arch, arch_small, cachyos_small) or "list" to search, "back" to return.\n' >/dev/tty
          tty_read "Builtin logo name: " bname
          [ -z "$bname" ] && continue
          case "$bname" in
            back|BACK) break ;;
            list|LIST)
              if command -v fastfetch >/dev/null 2>&1; then
                local q=""
                tty_read "Filter keyword (empty for first 30): " q
                if [ -n "$q" ]; then
                  fastfetch --list-logos | grep -i "$q" | head -n 40 >/dev/tty || true
                else
                  fastfetch --list-logos | head -n 32 >/dev/tty
                fi
              else
                warn "fastfetch not installed; cannot list logos"
              fi
              continue
              ;;
          esac
          render_live_preview "$base_cfg" "$tmp_dir" "builtin" "$bname"
          local ok=""
          tty_read "Use builtin logo '$bname'? [Y/n]: " ok
          case "${ok:-y}" in
            y|Y|yes|YES) CHOSEN_KIND="builtin"; CHOSEN_VAL="$bname"; CHOSEN_IMG_MODE="none"; return 0 ;;
          esac
        done
        ;;
      4)
        if interactive_image_browser "$base_cfg" "$tmp_dir" "$local_img_dir"; then
          return 0
        fi
        ;;
      5)
        render_live_preview "$base_cfg" "$tmp_dir" "none" ""
        local ok=""
        tty_read "Install with no logo? [Y/n]: " ok
        case "${ok:-y}" in
          y|Y|yes|YES) CHOSEN_KIND="none"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none"; return 0 ;;
        esac
        ;;
      *)
        printf 'Invalid selection.\n' >/dev/tty
        ;;
    esac
  done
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
  local non_interactive=0
  local logo_spec=""
  local dir_override=""

  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help)
        usage
        exit 0
        ;;
      -y|--yes|--non-interactive)
        non_interactive=1
        ;;
      --logo)
        shift
        [ "$#" -gt 0 ] || die "--logo requires a value"
        logo_spec="$1"
        ;;
      --logo=*)
        logo_spec="${1#--logo=}"
        ;;
      --dir)
        shift
        [ "$#" -gt 0 ] || die "--dir requires a path"
        dir_override="$1"
        ;;
      --dir=*)
        dir_override="${1#--dir=}"
        ;;
      *)
        die "unknown option: $1"
        ;;
    esac
    shift
  done

  detect_os_info

  _TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "${_TMP_DIR:-}"' EXIT
  local tmp_dir="$_TMP_DIR"

  local script_src="${BASH_SOURCE[0]:-}"
  local script_dir=""
  local local_img_dir=""
  local base_cfg=""

  if [ -n "$script_src" ] && [ -f "$script_src" ]; then
    script_dir="$(cd -- "$(dirname -- "$script_src")" && pwd)"
    if [ -f "$script_dir/config.jsonc" ]; then
      base_cfg="$script_dir/config.jsonc"
      [ -d "$script_dir/img" ] && local_img_dir="$script_dir/img"
    fi
  fi

  if [ -z "$base_cfg" ]; then
    command -v curl >/dev/null 2>&1 || die "curl is required to download fastfetch config"
    base_cfg="$tmp_dir/config.jsonc"
    log "downloading config.jsonc from ${REPO_OWNER}/${REPO_NAME}..."
    curl -fsSL --connect-timeout 5 --max-time 20 "${RAW_BASE}/config.jsonc" -o "$base_cfg" \
      || die "failed to download config.jsonc"
  fi

  CHOSEN_KIND="small"
  CHOSEN_VAL=""
  CHOSEN_IMG_MODE="none"
  CHOSEN_IMG_NAME=""
  CHOSEN_IMG_SRC=""

  if [ -n "$logo_spec" ]; then
    case "$logo_spec" in
      auto) CHOSEN_KIND="auto" ;;
      small) CHOSEN_KIND="small" ;;
      none) CHOSEN_KIND="none" ;;
      builtin:*) CHOSEN_KIND="builtin"; CHOSEN_VAL="${logo_spec#builtin:}" ;;
      images) CHOSEN_KIND="image"; CHOSEN_VAL="~/.config/fastfetch/img/*.png"; CHOSEN_IMG_MODE="all" ;;
      image:*)
        CHOSEN_KIND="image"
        CHOSEN_IMG_MODE="single"
        CHOSEN_IMG_NAME="${logo_spec#image:}"
        CHOSEN_VAL="~/.config/fastfetch/img/${CHOSEN_IMG_NAME}"
        if [ -n "$local_img_dir" ] && [ -f "$local_img_dir/$CHOSEN_IMG_NAME" ]; then
          CHOSEN_IMG_SRC="$local_img_dir/$CHOSEN_IMG_NAME"
        else
          CHOSEN_IMG_SRC="${RAW_BASE}/img/${CHOSEN_IMG_NAME}"
        fi
        ;;
      *) die "invalid --logo specification: $logo_spec" ;;
    esac
  elif [ "$non_interactive" -eq 0 ] && has_tty; then
    interactive_logo_menu "$base_cfg" "$tmp_dir" "$local_img_dir"
  else
    log "non-interactive mode: defaulting to OS small logo (${OS_ID})"
  fi

  local target_dir
  target_dir="$(resolve_target_dir "$dir_override")"
  mkdir -p "$target_dir/cache"

  local final_cfg="$tmp_dir/final.jsonc"
  local logo_block="$tmp_dir/final_logo.block"

  if [ "$CHOSEN_KIND" = "image" ] && [ "$CHOSEN_IMG_MODE" = "all" ]; then
    cp -f "$base_cfg" "$final_cfg"
    rm -f "$target_dir/cache/.logo_override"
  else
    if [ "$CHOSEN_KIND" = "image" ] && [ "$target_dir" != "$HOME/.config/fastfetch" ]; then
      CHOSEN_VAL="${target_dir}/img/${CHOSEN_IMG_NAME}"
    fi
    build_logo_block "$CHOSEN_KIND" "$CHOSEN_VAL" > "$logo_block"
    patch_config_logo "$base_cfg" "$logo_block" "$final_cfg"
    cp -f "$logo_block" "$target_dir/cache/.logo_override"
  fi

  if [ "$CHOSEN_IMG_MODE" = "all" ]; then
    mkdir -p "$target_dir/img"
    if [ -n "$local_img_dir" ]; then
      cp -a "$local_img_dir/." "$target_dir/img/"
    else
      local img_tsv="$tmp_dir/images.tsv"
      collect_image_list "" "$img_tsv" || die "failed to fetch image list from GitHub"
      local n s u
      while IFS=$'\t' read -r n s u; do
        [ -n "$n" ] || continue
        if [ -s "$tmp_dir/img_preview/$n" ]; then
          cp -f "$tmp_dir/img_preview/$n" "$target_dir/img/$n"
        else
          log "downloading $n..."
          curl -fsSL --connect-timeout 5 --max-time 30 "$u" -o "$target_dir/img/${n}.part" \
            && mv -f "$target_dir/img/${n}.part" "$target_dir/img/$n"
        fi
      done < "$img_tsv"
    fi
    if [ "$target_dir" != "$HOME/.config/fastfetch" ] && [ ! -e "$HOME/.config/fastfetch/img" ]; then
      mkdir -p "$HOME/.config/fastfetch"
      ln -s "$target_dir/img" "$HOME/.config/fastfetch/img"
    fi
  elif [ "$CHOSEN_IMG_MODE" = "single" ]; then
    mkdir -p "$target_dir/img"
    if [ -s "$tmp_dir/img_preview/$CHOSEN_IMG_NAME" ]; then
      cp -f "$tmp_dir/img_preview/$CHOSEN_IMG_NAME" "$target_dir/img/$CHOSEN_IMG_NAME"
    elif [ -f "$CHOSEN_IMG_SRC" ]; then
      cp -f "$CHOSEN_IMG_SRC" "$target_dir/img/$CHOSEN_IMG_NAME"
    else
      log "downloading $CHOSEN_IMG_NAME..."
      curl -fsSL --connect-timeout 5 --max-time 30 "$CHOSEN_IMG_SRC" -o "$target_dir/img/${CHOSEN_IMG_NAME}.part" \
        && mv -f "$target_dir/img/${CHOSEN_IMG_NAME}.part" "$target_dir/img/$CHOSEN_IMG_NAME"
    fi
  fi

  if [ -f "$target_dir/config.jsonc" ] && ! cmp -s "$final_cfg" "$target_dir/config.jsonc"; then
    local backup="$target_dir/config.jsonc.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$target_dir/config.jsonc" "$backup"
    log "backed up existing config to $backup"
  fi

  cp -f "$final_cfg" "$target_dir/config.jsonc"
  rm -f "$target_dir/cache"/ff_cache* "$target_dir/cache"/ff_vm* 2>/dev/null || true
  date +%s > "$target_dir/cache/.last_update_check"

  log "installed fastfetch config to $target_dir (logo: ${CHOSEN_KIND}${CHOSEN_VAL:+ -> $CHOSEN_VAL})"
  check_dependencies
  log "done. Run 'fastfetch' to see your setup."
}

main "$@"
