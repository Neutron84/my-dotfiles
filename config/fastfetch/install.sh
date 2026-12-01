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

Install fastfetch configuration with an inline TUI logo picker and live preview.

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
  img_json="$(curl -fsSL --connect-timeout 4 --max-time 12 "$API_IMG" 2>/dev/null || true)"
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
  if curl -fsSL --connect-timeout 4 --max-time 20 "$src_or_url" -o "${dest}.part" 2>/dev/null && [ -s "${dest}.part" ]; then
    mv -f "${dest}.part" "$dest"
    printf '%s\n' "$dest"
    return 0
  fi
  rm -f "${dest}.part"
  return 1
}

render_ansi_logo_lines() {
  local mode="$1"
  local val="${2:-}"
  local cache_file="$3"

  if [ -s "$cache_file" ]; then
    return 0
  fi

  if [ "$mode" = "none" ]; then
    printf '\n\n   [ No logo - compact text layout ]\n' > "$cache_file"
    return 0
  fi

  if ! command -v fastfetch >/dev/null 2>&1; then
    printf '\n  [fastfetch not installed: preview unavailable]\n' > "$cache_file"
    return 0
  fi

  local term_arg="${TERM:-xterm-256color}"
  [ "$term_arg" = "dumb" ] && term_arg="xterm-256color"

  case "$mode" in
    auto)
      TERM="$term_arg" fastfetch -c none -s break --logo-type auto --logo-padding 0 --pipe false </dev/null 2>/dev/null \
        | sed 's/\r$//' | head -n 13 > "$cache_file" || true
      ;;
    small)
      TERM="$term_arg" fastfetch -c none -s break --logo-type small --logo-padding 0 --pipe false </dev/null 2>/dev/null \
        | sed 's/\r$//' | head -n 13 > "$cache_file" || true
      ;;
    builtin)
      TERM="$term_arg" fastfetch -c none -s break --logo-type builtin -l "$val" --logo-padding 0 --pipe false </dev/null 2>/dev/null \
        | sed 's/\r$//' | head -n 13 > "$cache_file" || true
      ;;
  esac

  if [ ! -s "$cache_file" ]; then
    printf '\n  [Preview unavailable for: %s]\n' "${val:-$mode}" > "$cache_file"
  fi
}

render_image_preview_payload() {
  local img_path="$1"
  local out_file="$2"
  local use_kitty="$3"

  if [ -s "$out_file" ]; then
    return 0
  fi
  if ! command -v chafa >/dev/null 2>&1; then
    printf '  [Install chafa for live image preview]\n  File: %s\n' "$(basename "$img_path")" > "$out_file"
    return 0
  fi

  if [ "$use_kitty" -eq 1 ]; then
    chafa -f kitty -s 26x12 --probe=off "$img_path" 2>/dev/null | sed 's/\x1b\[?25[lh]//g' > "$out_file" || true
  else
    chafa -f symbols -s 26x12 --probe=off "$img_path" 2>/dev/null | head -n 12 > "$out_file" || true
  fi
}

interactive_logo_tui() {
  local tmp_dir="$1"
  local local_img_dir="${2:-}"
  local preview_dir="$tmp_dir/tui_preview"
  local img_cache="$tmp_dir/img_preview"
  mkdir -p "$preview_dir" "$img_cache"

  local use_kitty=0
  if command -v chafa >/dev/null 2>&1 && { [ -n "${KITTY_WINDOW_ID:-}" ] || [[ "${TERM:-}" == *kitty* ]]; }; then
    use_kitty=1
  fi

  # Builtin presets for quick Left/Right cycling on row 2
  local builtins=("arch_small" "arch" "cachyos_small" "cachyos" "ubuntu_small" "fedora_small" "debian_small" "nixos_small" "linux")
  local b_idx=0
  local os_lc="${OS_ID,,}"
  local bi
  for bi in "${!builtins[@]}"; do
    if [ "${builtins[$bi]}" = "${os_lc}_small" ] || [ "${builtins[$bi]}" = "$os_lc" ]; then
      b_idx="$bi"
      break
    fi
  done

  # Lazy-loaded image list (only queried when user visits row 3 or presses Left/Right on it)
  local img_loaded=0
  local img_names=()
  local img_srcs=()
  local img_total=0
  local img_idx=0
  local img_pin=0

  local cursor=0
  local total_opts=5
  local box_h=15
  local right_col=36
  local tty_fd
  exec 3</dev/tty

  _TUI_ACTIVE=1
  local kitty_shown=0

  cleanup_tui() {
    if [ "${_TUI_ACTIVE:-0}" -eq 1 ]; then
      _TUI_ACTIVE=0
      if [ "$kitty_shown" -eq 1 ]; then
        printf '\033_Ga=d\033\\' >/dev/tty 2>/dev/null || true
      fi
      printf '\0338\033[J\033[?25h' >/dev/tty 2>/dev/null || true
      exec 3<&- 2>/dev/null || true
      trap 'rm -rf "${_TMP_DIR:-}"' EXIT
      trap - INT TERM
    fi
  }
  trap 'cleanup_tui; rm -rf "${_TMP_DIR:-}"' EXIT INT TERM

  # Reserve inline box height without taking over altscreen
  local i
  for ((i = 0; i < box_h; i++)); do
    printf '\n' >/dev/tty
  done
  printf '\033[%dA\r\0337\033[?25l' "$box_h" >/dev/tty

  while true; do
    local p_mode="" p_file="" is_kitty_img=0
    local right_lines=()

    case "$cursor" in
      0)
        p_mode="small"
        p_file="$preview_dir/small.ansi"
        render_ansi_logo_lines "small" "" "$p_file"
        ;;
      1)
        p_mode="auto"
        p_file="$preview_dir/auto.ansi"
        render_ansi_logo_lines "auto" "" "$p_file"
        ;;
      2)
        local bcur="${builtins[$b_idx]}"
        p_mode="builtin"
        p_file="$preview_dir/builtin_${bcur}.ansi"
        render_ansi_logo_lines "builtin" "$bcur" "$p_file"
        ;;
      3)
        if [ "$img_loaded" -eq 0 ]; then
          img_loaded=1
          local img_tsv="$tmp_dir/images.tsv"
          if collect_image_list "$local_img_dir" "$img_tsv" && [ -s "$img_tsv" ]; then
            local n s u
            while IFS=$'\t' read -r n s u; do
              [ -n "$n" ] || continue
              img_names+=("$n")
              img_srcs+=("$u")
            done < "$img_tsv"
            img_total="${#img_names[@]}"
          fi
        fi
        if [ "$img_total" -gt 0 ]; then
          local iname="${img_names[$img_idx]}"
          local isrc="${img_srcs[$img_idx]}"
          local ipath=""
          if ipath="$(ensure_preview_image "$iname" "$isrc" "$img_cache")"; then
            local ext="sym"
            [ "$use_kitty" -eq 1 ] && ext="kitty"
            p_file="$preview_dir/img_${iname}.${ext}"
            render_image_preview_payload "$ipath" "$p_file" "$use_kitty"
            if [ "$use_kitty" -eq 1 ] && command -v chafa >/dev/null 2>&1; then
              is_kitty_img=1
            fi
          fi
        else
          right_lines=("" "  [Could not load image list]")
        fi
        ;;
      4)
        p_mode="none"
        p_file="$preview_dir/none.ansi"
        render_ansi_logo_lines "none" "" "$p_file"
        ;;
    esac

    if [ "$is_kitty_img" -eq 0 ] && [ -n "$p_file" ] && [ -s "$p_file" ]; then
      mapfile -t right_lines < "$p_file"
    fi

    # Redraw inline box in place
    if [ "$kitty_shown" -eq 1 ]; then
      printf '\033_Ga=d\033\\' >/dev/tty
      kitty_shown=0
    fi
    printf '\0338\033[J' >/dev/tty

    local img_label="Images    (1s preview)"
    [ "$img_loaded" -eq 1 ] && img_label="Images    (${img_total} PNGs)"
    local labels=(
      "OS Small  (${OS_ID})"
      "OS Full   (${OS_ID})"
      "Builtin   [${builtins[$b_idx]}]"
      "$img_label"
      "No Logo"
    )

    local footer="Up/Dn:Move Enter:Install q:Quit"
    if [ "$cursor" -eq 2 ]; then
      footer="<-/->:Cycle /:Type Enter:Use"
    elif [ "$cursor" -eq 3 ]; then
      if [ "$img_pin" -eq 1 ] && [ "$img_total" -gt 0 ]; then
        local short_n="${img_names[$img_idx]%.png}"
        footer="Pin:${short_n:0:12} s:One Enter:All"
      elif [ "$img_total" -gt 0 ]; then
        local short_n="${img_names[$img_idx]%.png}"
        footer="1s:${short_n:0:12} <-/->:Pin s:One"
      else
        footer="Up/Dn:Move q:Quit"
      fi
    fi

    local r
    for ((r = 0; r < box_h; r++)); do
      local left_str=""
      case "$r" in
        0) left_str="Fastfetch Logo Setup" ;;
        1) left_str="---------------------------------" ;;
        2|3|4|5|6)
          local idx=$((r - 2))
          if [ "$idx" -eq "$cursor" ]; then
            left_str="> ${labels[$idx]}"
          else
            left_str="  ${labels[$idx]}"
          fi
          ;;
        7) left_str="---------------------------------" ;;
        8) left_str="$footer" ;;
        *) left_str="" ;;
      esac

      local rtxt=""
      local ri=$((r - 1))
      if [ "$r" -ge 1 ] && [ "$is_kitty_img" -eq 0 ] && [ "$ri" -lt "${#right_lines[@]}" ]; then
        rtxt="${right_lines[$ri]}"
      fi

      if [ "$r" -eq 0 ]; then
        printf '\033[1m%-33.33s\033[0m | \033[2mLive Preview\033[0m\n' "$left_str" >/dev/tty
      elif [ "$r" -eq 8 ]; then
        printf '\033[2m%-33.33s\033[0m | %s\033[0m\n' "$left_str" "$rtxt" >/dev/tty
      elif [ "$r" -ge 2 ] && [ "$r" -le 6 ] && [ "$((r - 2))" -eq "$cursor" ]; then
        printf '\033[1;36m%-33.33s\033[0m | %s\033[0m\n' "$left_str" "$rtxt" >/dev/tty
      else
        printf '%-33.33s | %s\033[0m\n' "$left_str" "$rtxt" >/dev/tty
      fi
    done

    if [ "$is_kitty_img" -eq 1 ] && [ -s "$p_file" ]; then
      printf '\0338\033[1B\033[%dG' "$((right_col + 1))" >/dev/tty
      cat "$p_file" >/dev/tty
      kitty_shown=1
    fi

    # Return cursor to anchor at top-left of box
    printf '\0338' >/dev/tty

    # Wait for key (1s timeout when cycling Images so preview updates every 1s)
    local key="" rc=0
    if [ "$cursor" -eq 3 ] && [ "$img_pin" -eq 0 ] && [ "$img_total" -gt 1 ]; then
      IFS= read -rsn1 -t 1 key <&3 || rc=$?
    else
      IFS= read -rsn1 key <&3 || rc=$?
    fi

    if [ "$rc" -ne 0 ]; then
      if [ "$cursor" -eq 3 ] && [ "$img_pin" -eq 0 ] && [ "$img_total" -gt 1 ]; then
        img_idx=$(( (img_idx + 1) % img_total ))
      fi
      continue
    fi

    if [ "$key" = $'\x1b' ]; then
      local seq=""
      IFS= read -rsn2 -t 0.05 seq <&3 || true
      case "$seq" in
        "[A") cursor=$(( (cursor - 1 + total_opts) % total_opts )); continue ;;
        "[B") cursor=$(( (cursor + 1) % total_opts )); continue ;;
        "[C")
          if [ "$cursor" -eq 2 ]; then
            b_idx=$(( (b_idx + 1) % ${#builtins[@]} ))
          elif [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
            img_pin=1
            img_idx=$(( (img_idx + 1) % img_total ))
          fi
          continue
          ;;
        "[D")
          if [ "$cursor" -eq 2 ]; then
            b_idx=$(( (b_idx - 1 + ${#builtins[@]}) % ${#builtins[@]} ))
          elif [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
            img_pin=1
            img_idx=$(( (img_idx - 1 + img_total) % img_total ))
          fi
          continue
          ;;
      esac
      continue
    fi

    case "$key" in
      k|K) cursor=$(( (cursor - 1 + total_opts) % total_opts )) ;;
      j|J) cursor=$(( (cursor + 1) % total_opts )) ;;
      l|L)
        if [ "$cursor" -eq 2 ]; then
          b_idx=$(( (b_idx + 1) % ${#builtins[@]} ))
        elif [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
          img_pin=1
          img_idx=$(( (img_idx + 1) % img_total ))
        fi
        ;;
      h|H)
        if [ "$cursor" -eq 2 ]; then
          b_idx=$(( (b_idx - 1 + ${#builtins[@]}) % ${#builtins[@]} ))
        elif [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
          img_pin=1
          img_idx=$(( (img_idx - 1 + img_total) % img_total ))
        fi
        ;;
      "/")
        if [ "$cursor" -eq 2 ]; then
          printf '\0338\033[%dB\r\033[K\033[?25hBuiltin logo name: ' "$((box_h - 1))" >/dev/tty
          local custom_name=""
          IFS= read -r custom_name <&3 || true
          printf '\033[?25l' >/dev/tty
          if [ -n "$custom_name" ]; then
            builtins=("$custom_name" "${builtins[@]}")
            b_idx=0
          fi
        fi
        ;;
      " ")
        if [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
          img_pin=$((1 - img_pin))
        fi
        ;;
      s|S)
        if [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
          CHOSEN_KIND="image"
          CHOSEN_IMG_MODE="single"
          CHOSEN_IMG_NAME="${img_names[$img_idx]}"
          CHOSEN_IMG_SRC="${img_srcs[$img_idx]}"
          CHOSEN_VAL="~/.config/fastfetch/img/${CHOSEN_IMG_NAME}"
          cleanup_tui
          return 0
        fi
        ;;
      "")
        case "$cursor" in
          0) CHOSEN_KIND="small"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none" ;;
          1) CHOSEN_KIND="auto"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none" ;;
          2) CHOSEN_KIND="builtin"; CHOSEN_VAL="${builtins[$b_idx]}"; CHOSEN_IMG_MODE="none" ;;
          3)
            if [ "$img_pin" -eq 1 ] && [ "$img_total" -gt 0 ]; then
              CHOSEN_KIND="image"
              CHOSEN_IMG_MODE="single"
              CHOSEN_IMG_NAME="${img_names[$img_idx]}"
              CHOSEN_IMG_SRC="${img_srcs[$img_idx]}"
              CHOSEN_VAL="~/.config/fastfetch/img/${CHOSEN_IMG_NAME}"
            else
              CHOSEN_KIND="image"
              CHOSEN_IMG_MODE="all"
              CHOSEN_VAL="~/.config/fastfetch/img/*.png"
            fi
            ;;
          4) CHOSEN_KIND="none"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none" ;;
        esac
        cleanup_tui
        return 0
        ;;
      q|Q)
        cleanup_tui
        log "cancelled."
        exit 0
        ;;
    esac
  done
}

check_dependencies() {
  local req=(fastfetch curl bash awk sed grep ip)
  local opt=(gcc clang iw nmcli ethtool ss chafa)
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
    log "optional commands not found: ${missing_opt[*]}"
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
    interactive_logo_tui "$tmp_dir" "$local_img_dir"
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
