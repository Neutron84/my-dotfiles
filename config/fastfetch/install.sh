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
                          images         Rotating repo images (img/*.png)
                          image:<file>   Single image from repo img/ (e.g. image:arch_girl.png)
                          path:<target>  Custom local file, directory, or glob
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

get_term_size() {
  local sz=""
  sz="$(stty size </dev/tty 2>/dev/null || true)"
  if [[ "$sz" =~ ^([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
    TERM_ROWS="${BASH_REMATCH[1]}"
    TERM_COLS="${BASH_REMATCH[2]}"
  else
    TERM_ROWS=30
    TERM_COLS=100
  fi
}

expand_user_path() {
  local p="$1"
  case "$p" in
    "~") printf '%s\n' "$HOME" ;;
    "~/"*) printf '%s/%s\n' "$HOME" "${p#~/}" ;;
    *) printf '%s\n' "$p" ;;
  esac
}

is_image_file() {
  case "${1,,}" in
    *.png|*.jpg|*.jpeg|*.webp|*.gif|*.bmp|*.svg) return 0 ;;
    *) return 1 ;;
  esac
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
    file)
      cat <<EOF
  "logo": {
    "type": "file",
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

collect_builtin_logos() {
  local out_file="$1"
  : > "$out_file"
  if command -v fastfetch >/dev/null 2>&1; then
    fastfetch --list-logos 2>/dev/null \
      | awk -F'"' '/^[0-9]+\)/ && NF>=2 {print $2}' > "$out_file" || true
  fi
  if [ ! -s "$out_file" ]; then
    printf '%s\n' "arch_small" "arch" "cachyos_small" "cachyos" "ubuntu_small" "ubuntu" "fedora_small" "debian_small" "nixos_small" "linux" > "$out_file"
  fi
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

detect_image_protocol() {
  local tmp_dir="$1"
  IMG_PROTO="symbols"

  if command -v chafa >/dev/null 2>&1; then
    local ppm="$tmp_dir/probe.ppm"
    printf 'P6\n1 1\n255\n\x00\x00\x00' > "$ppm"
    local probe_out=""
    probe_out="$(chafa --probe=0.2 --probe-mode=ctty -s 1x1 "$ppm" </dev/tty 2>/dev/null || true)"
    rm -f "$ppm"
    if [[ "$probe_out" == *$'\x1b_G'* ]]; then
      IMG_PROTO="kitty"
      return 0
    elif [[ "$probe_out" == *$'\x1bP'* ]]; then
      IMG_PROTO="sixels"
      return 0
    elif [[ "$probe_out" == *$'\x1b]1337'* ]]; then
      IMG_PROTO="iterm"
      return 0
    fi
  fi

  # Env fallbacks if probe was inconclusive
  if [ -n "${KITTY_WINDOW_ID:-}" ] || [[ "${TERM:-}" == *kitty* ]] || [ -n "${GHOSTTY_RESOURCES_DIR:-}" ]; then
    IMG_PROTO="kitty"
  elif [ -n "${KONSOLE_VERSION:-}" ]; then
    IMG_PROTO="kitty"
  elif [ -n "${WEZTERM_EXECUTABLE:-}" ] || [[ "${TERM_PROGRAM:-}" == "WezTerm" ]]; then
    IMG_PROTO="iterm"
  elif [[ "${TERM:-}" == *foot* ]]; then
    IMG_PROTO="sixels"
  fi
}

render_chafa_payload() {
  local img_path="$1"
  local out_file="$2"
  local proto="$3"
  local img_w="$4"
  local img_h="$5"

  [ -s "$out_file" ] && return 0

  if ! command -v chafa >/dev/null 2>&1; then
    return 1
  fi

  if [ "$proto" = "symbols" ]; then
    chafa -f symbols -s "${img_w}x${img_h}" --probe=off "$img_path" 2>/dev/null \
      | head -n "$img_h" > "$out_file" || true
  else
    chafa -f "$proto" -s "${img_w}x${img_h}" --probe=off "$img_path" 2>/dev/null \
      | sed 's/\x1b\[?[0-9;]*[lh]//g' > "$out_file" || true
  fi
  [ -s "$out_file" ]
}

clip_ansi_lines() {
  local maxw="$1"
  awk -v maxw="$maxw" '
    {
      line = $0
      out = ""; vis = 0; i = 1; n = length(line)
      while (i <= n && vis < maxw) {
        c = substr(line, i, 1)
        if (c == "\033") {
          j = i + 1
          if (substr(line, j, 1) == "[") {
            j++
            while (j <= n && substr(line, j, 1) ~ /[0-9;?]/) j++
            if (j <= n) j++
          }
          out = out substr(line, i, j - i)
          i = j
        } else {
          out = out c
          vis++
          i++
        }
      }
      print out "\033[0m"
    }
  '
}

render_ansi_logo_lines() {
  local mode="$1"
  local val="${2:-}"
  local cache_file="$3"
  local max_w="$4"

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

  local raw_out=""
  case "$mode" in
    auto)
      raw_out="$(TERM="$term_arg" fastfetch -c none -s break --logo-type auto --logo-padding 0 --pipe false </dev/null 2>/dev/null || true)"
      ;;
    small)
      raw_out="$(TERM="$term_arg" fastfetch -c none -s break --logo-type small --logo-padding 0 --pipe false </dev/null 2>/dev/null || true)"
      ;;
    builtin)
      raw_out="$(TERM="$term_arg" fastfetch -c none -s break --logo-type builtin -l "$val" --logo-padding 0 --pipe false </dev/null 2>/dev/null || true)"
      ;;
    file)
      raw_out="$(TERM="$term_arg" fastfetch -c none -s break --logo-type file -l "$val" --logo-padding 0 --pipe false </dev/null 2>/dev/null || true)"
      ;;
  esac

  if [ -n "$raw_out" ]; then
    printf '%s\n' "$raw_out" | sed 's/\r$//' | awk 'NF || NR==1' | clip_ansi_lines "$max_w" > "$cache_file" || true
  fi

  if [ ! -s "$cache_file" ]; then
    printf '\n  [Preview unavailable for: %s]\n' "${val:-$mode}" > "$cache_file"
  fi
}

drain_tty_fd() {
  local _dump=""
  while IFS= read -rsn1 -t 0.01 _dump <&3 2>/dev/null; do :; done
}

interactive_logo_tui() {
  local tmp_dir="$1"
  local local_img_dir="${2:-}"
  local preview_dir="$tmp_dir/tui_preview"
  local img_cache="$tmp_dir/img_preview"
  mkdir -p "$preview_dir" "$img_cache"

  get_term_size
  local max_right_w=$((TERM_COLS - 36))
  [ "$max_right_w" -lt 24 ] && max_right_w=24

  detect_image_protocol "$tmp_dir"

  # Load ALL builtin logos from installed fastfetch
  local all_builtins=()
  local builtins_file="$tmp_dir/all_builtins.txt"
  collect_builtin_logos "$builtins_file"
  mapfile -t all_builtins < "$builtins_file"
  local total_builtins="${#all_builtins[@]}"

  # Pre-warm OS Small & OS Full previews so initial navigation is instant
  render_ansi_logo_lines "small" "" "$preview_dir/small.ansi" "$max_right_w"
  render_ansi_logo_lines "auto" "" "$preview_dir/auto.ansi" "$max_right_w"

  # Filtered list for Builtin Logos sub-view
  local filt_builtins=("${all_builtins[@]}")
  local filt_query=""
  local b_cursor=0
  local b_scroll=0
  local b_view_rows=12

  # Repo images state
  local img_loaded=0
  local img_names=()
  local img_srcs=()
  local img_total=0
  local img_idx=0
  local img_pin=0

  # Custom path state
  local custom_raw=""
  local custom_kind=""
  local custom_spec=""
  local custom_files=()
  local custom_idx=0
  local custom_pin=0

  local view="main"
  local cursor=0
  local total_opts=7       # includes explicit Exit item
  local reserved_h=0
  local left_col_w=31      # "%-31.31s |" -> 33 chars, right preview starts at col 35

  exec 3</dev/tty
  drain_tty_fd

  _TUI_ACTIVE=1
  local gfx_shown=0

  clear_graphics() {
    if [ "$gfx_shown" -eq 1 ]; then
      printf '\033_Ga=d\033\\' >/dev/tty 2>/dev/null || true
      gfx_shown=0
    fi
  }

  # Monotonic box height: starts large enough for OS Full & large images,
  # and if a taller ASCII logo expands it, it stays at that size (never shrinks/jumps).
  ensure_monotonic_height() {
    local need_h="$1"
    local max_h=$((TERM_ROWS - 2))
    [ "$max_h" -lt 11 ] && max_h=11
    [ "$need_h" -gt "$max_h" ] && need_h="$max_h"

    if [ "$need_h" -gt "$reserved_h" ]; then
      printf '\0338' >/dev/tty
      local i
      for ((i = 0; i < need_h; i++)); do
        printf '\n' >/dev/tty
      done
      printf '\033[%dA\r\0337' "$need_h" >/dev/tty
      reserved_h="$need_h"
    fi
  }

  cleanup_tui() {
    if [ "${_TUI_ACTIVE:-0}" -eq 1 ]; then
      _TUI_ACTIVE=0
      clear_graphics
      printf '\0338\033[J\033[?25h' >/dev/tty 2>/dev/null || true
      drain_tty_fd || true
      exec 3<&- 2>/dev/null || true
      trap 'rm -rf "${_TMP_DIR:-}"' EXIT
      trap - INT TERM
    fi
  }
  trap 'cleanup_tui; rm -rf "${_TMP_DIR:-}"' EXIT INT TERM

  # Initial steady inline height (23 lines fits full OS logos & crisp images without resizing)
  reserved_h=23
  local max_init_h=$((TERM_ROWS - 2))
  [ "$max_init_h" -lt 11 ] && max_init_h=11
  [ "$reserved_h" -gt "$max_init_h" ] && reserved_h="$max_init_h"

  local i
  for ((i = 0; i < reserved_h; i++)); do
    printf '\n' >/dev/tty
  done
  printf '\033[%dA\r\0337\033[?25l' "$reserved_h" >/dev/tty

  prompt_custom_path() {
    clear_graphics
    printf '\0338\033[J\033[?25h' >/dev/tty
    printf '\033[1mCustom Logo Path\033[0m (image file, folder of images, glob, or ASCII logo file)\n' >/dev/tty
    printf 'Path (empty to cancel): ' >/dev/tty
    local inp=""
    IFS= read -re inp <&3 || true
    printf '\033[?25l' >/dev/tty
    [ -z "$inp" ] && return 1

    local exp
    exp="$(expand_user_path "$inp")"
    custom_files=()
    custom_idx=0
    custom_pin=0

    if [ -d "$exp" ]; then
      local f
      shopt -s nullglob
      for f in "$exp"/*.png "$exp"/*.jpg "$exp"/*.jpeg "$exp"/*.webp "$exp"/*.gif "$exp"/*.bmp; do
        [ -f "$f" ] && custom_files+=("$f")
      done
      shopt -u nullglob
      if [ "${#custom_files[@]}" -eq 0 ]; then
        printf 'No image files found in directory: %s (press any key)' "$exp" >/dev/tty
        IFS= read -rsn1 <&3 || true
        return 1
      fi
      custom_raw="$inp"
      custom_kind="image"
      local has_non_png=0
      for f in "${custom_files[@]}"; do
        [[ "${f,,}" != *.png ]] && { has_non_png=1; break; }
      done
      if [ "$has_non_png" -eq 0 ]; then
        custom_spec="${exp%/}/*.png"
      else
        custom_spec="${exp%/}/*"
      fi
      return 0
    elif [ -f "$exp" ]; then
      custom_raw="$inp"
      if is_image_file "$exp"; then
        custom_kind="image"
        custom_spec="$exp"
        custom_files=("$exp")
      else
        custom_kind="file"
        custom_spec="$exp"
      fi
      return 0
    else
      local matched=()
      # shellcheck disable=SC2206
      matched=( $exp )
      local f
      for f in "${matched[@]}"; do
        [ -f "$f" ] && is_image_file "$f" && custom_files+=("$f")
      done
      if [ "${#custom_files[@]}" -gt 0 ]; then
        custom_raw="$inp"
        custom_kind="image"
        custom_spec="$exp"
        return 0
      fi
      printf 'Path not found: %s (press any key)' "$exp" >/dev/tty
      IFS= read -rsn1 <&3 || true
      return 1
    fi
  }

  prompt_builtin_filter() {
    printf '\0338\033[%dB\r\033[K\033[?25hSearch logos (empty=all): ' "$((reserved_h - 1))" >/dev/tty
    local q=""
    IFS= read -r q <&3 || true
    printf '\033[?25l' >/dev/tty
    filt_query="$q"
    filt_builtins=()
    if [ -z "$q" ]; then
      filt_builtins=("${all_builtins[@]}")
    else
      local ql="${q,,}" item
      for item in "${all_builtins[@]}"; do
        [[ "${item,,}" == *"$ql"* ]] && filt_builtins+=("$item")
      done
    fi
    b_cursor=0
    b_scroll=0
  }

  while true; do
    get_term_size
    max_right_w=$((TERM_COLS - 36))
    [ "$max_right_w" -lt 24 ] && max_right_w=24

    local right_lines=()
    local gfx_payload_file=""
    local fallback_fastfetch_img=""
    local need_h="$reserved_h"

    if [ "$view" = "builtins" ]; then
      if [ "${#filt_builtins[@]}" -gt 0 ]; then
        local bname="${filt_builtins[$b_cursor]}"
        local safe_b
        safe_b="$(printf '%s' "$bname" | tr -c 'A-Za-z0-9._-' '_')"
        local p_file="$preview_dir/builtin_${safe_b}.ansi"
        render_ansi_logo_lines "builtin" "$bname" "$p_file" "$max_right_w"
        mapfile -t right_lines < "$p_file"
      else
        right_lines=("" "  [No matching logos]")
      fi
      need_h=$((${#right_lines[@]} + 2))
    else
      case "$cursor" in
        0)
          local p_file="$preview_dir/small.ansi"
          render_ansi_logo_lines "small" "" "$p_file" "$max_right_w"
          mapfile -t right_lines < "$p_file"
          need_h=$((${#right_lines[@]} + 2))
          ;;
        1)
          local p_file="$preview_dir/auto.ansi"
          render_ansi_logo_lines "auto" "" "$p_file" "$max_right_w"
          mapfile -t right_lines < "$p_file"
          need_h=$((${#right_lines[@]} + 2))
          ;;
        2)
          right_lines=(
            ""
            "  Browse all ${total_builtins} builtin logos"
            "  supported by your fastfetch."
            ""
            "  Enter / Right : Open list"
            "  /             : Search filter"
          )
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
              local img_h=$((reserved_h - 3))
              local img_w="$max_right_w"
              [ "$img_w" -gt 48 ] && img_w=48
              [ "$img_h" -lt 10 ] && img_h=10
              local p_file="$preview_dir/img_${iname}_${IMG_PROTO}_${img_w}x${img_h}.cache"
              if render_chafa_payload "$ipath" "$p_file" "$IMG_PROTO" "$img_w" "$img_h"; then
                if [ "$IMG_PROTO" = "symbols" ]; then
                  mapfile -t right_lines < "$p_file"
                else
                  gfx_payload_file="$p_file"
                fi
              else
                fallback_fastfetch_img="$ipath"
              fi
            else
              right_lines=("" "  [Failed to load ${iname}]")
            fi
          else
            right_lines=("" "  [Could not load image list]")
          fi
          ;;
        4)
          if [ -z "$custom_kind" ]; then
            right_lines=(
              ""
              "  Enter a local image file, folder"
              "  of images, or ASCII logo file."
              ""
              "  Press Enter to choose a path."
            )
          elif [ "$custom_kind" = "image" ] && [ "${#custom_files[@]}" -gt 0 ]; then
            local cpath="${custom_files[$custom_idx]}"
            local img_h=$((reserved_h - 3))
            local img_w="$max_right_w"
            [ "$img_w" -gt 48 ] && img_w=48
            [ "$img_h" -lt 10 ] && img_h=10
            local safe_c
            safe_c="$(printf '%s' "$cpath" | cksum | awk '{print $1}')"
            local p_file="$preview_dir/cust_${safe_c}_${IMG_PROTO}_${img_w}x${img_h}.cache"
            if render_chafa_payload "$cpath" "$p_file" "$IMG_PROTO" "$img_w" "$img_h"; then
              if [ "$IMG_PROTO" = "symbols" ]; then
                mapfile -t right_lines < "$p_file"
              else
                gfx_payload_file="$p_file"
              fi
            else
              fallback_fastfetch_img="$cpath"
            fi
          elif [ "$custom_kind" = "file" ]; then
            local p_file="$preview_dir/custom_file.ansi"
            rm -f "$p_file"
            render_ansi_logo_lines "file" "$custom_spec" "$p_file" "$max_right_w"
            mapfile -t right_lines < "$p_file"
            need_h=$((${#right_lines[@]} + 2))
          fi
          ;;
        5)
          local p_file="$preview_dir/none.ansi"
          render_ansi_logo_lines "none" "" "$p_file" "$max_right_w"
          mapfile -t right_lines < "$p_file"
          ;;
        6)
          right_lines=(
            ""
            "  Exit installer without making"
            "  any changes to your config."
          )
          ;;
      esac
    fi

    ensure_monotonic_height "$need_h"
    clear_graphics
    printf '\0338\033[J' >/dev/tty

    # If chafa isn't installed and we must fall back to fastfetch for image rendering:
    if [ -n "$fallback_fastfetch_img" ] && command -v fastfetch >/dev/null 2>&1; then
      local img_h=$((reserved_h - 3))
      [ "$img_h" -lt 10 ] && img_h=10
      printf '\0338\033[1B\r' >/dev/tty
      local term_arg="${TERM:-xterm-256color}"
      [ "$term_arg" = "dumb" ] && term_arg="xterm-256color"
      TERM="$term_arg" fastfetch -c none -s break -l "$fallback_fastfetch_img" \
        --logo-height "$img_h" --logo-padding-left 35 --logo-padding-top 0 --logo-padding-bottom 0 --logo-padding-right 0 \
        </dev/tty >/dev/tty 2>/dev/null || true
      drain_tty_fd
      gfx_shown=1
      printf '\0338' >/dev/tty
    fi

    # Build left pane rows
    local left_rows=()
    local left_types=()

    if [ "$view" = "builtins" ]; then
      local b_count="${#filt_builtins[@]}"
      local hdr="Builtin Logos ($b_count)"
      [ -n "$filt_query" ] && hdr="Filter:${filt_query} ($b_count)"
      left_rows+=("$hdr"); left_types+=("h")
      left_rows+=("-------------------------------"); left_types+=("d")

      local max_vis=$((reserved_h - 4))
      [ "$max_vis" -lt 6 ] && max_vis=6
      [ "$max_vis" -gt 18 ] && max_vis=18
      b_view_rows="$max_vis"

      if [ "$b_cursor" -lt "$b_scroll" ]; then
        b_scroll="$b_cursor"
      elif [ "$b_cursor" -ge $((b_scroll + max_vis)) ]; then
        b_scroll=$((b_cursor - max_vis + 1))
      fi

      local vi
      for ((vi = 0; vi < max_vis; vi++)); do
        local bi=$((b_scroll + vi))
        if [ "$bi" -lt "$b_count" ]; then
          if [ "$bi" -eq "$b_cursor" ]; then
            left_rows+=("> ${filt_builtins[$bi]}"); left_types+=("s")
          else
            left_rows+=("  ${filt_builtins[$bi]}"); left_types+=("n")
          fi
        else
          left_rows+=(""); left_types+=("n")
        fi
      done
      left_rows+=("-------------------------------"); left_types+=("d")
      left_rows+=("/:Search Enter:Use b:Back"); left_types+=("f")
    else
      local img_lbl="Repo Images"
      [ "$img_loaded" -eq 1 ] && img_lbl="Repo Images (${img_total})"
      local cust_lbl="Custom Path"
      [ -n "$custom_kind" ] && cust_lbl="Custom [${custom_raw##*/}]"

      local labels=(
        "OS Small (${OS_ID})"
        "OS Full  (${OS_ID})"
        "Builtin Logos (${total_builtins})"
        "$img_lbl"
        "$cust_lbl"
        "No Logo"
        "Exit (Cancel)"
      )

      local footer="Up/Dn:Move Enter:Use q:Exit"
      case "$cursor" in
        2) footer="Enter:Browse all builtin logos" ;;
        3)
          if [ "$img_total" -gt 0 ]; then
            local sn="${img_names[$img_idx]%.png}"
            if [ "$img_pin" -eq 1 ]; then
              footer="Pin:${sn:0:11} s:One Enter:All"
            else
              footer="1s:${sn:0:11} <-/->:Pin s:One"
            fi
          fi
          ;;
        4)
          if [ -z "$custom_kind" ]; then
            footer="Enter:Set file or folder path"
          elif [ "$custom_kind" = "image" ] && [ "${#custom_files[@]}" -gt 1 ]; then
            local cn="${custom_files[$custom_idx]##*/}"
            footer="1s:${cn:0:9} /:Edit Enter:Use"
          else
            footer="/:Edit path  Enter:Install"
          fi
          ;;
        6) footer="Enter or q: Exit installer" ;;
      esac

      left_rows+=("Fastfetch Logo Setup"); left_types+=("h")
      left_rows+=("-------------------------------"); left_types+=("d")
      local oi
      for ((oi = 0; oi < total_opts; oi++)); do
        if [ "$oi" -eq "$cursor" ]; then
          left_rows+=("> ${labels[$oi]}"); left_types+=("s")
        else
          left_rows+=("  ${labels[$oi]}"); left_types+=("n")
        fi
      done
      left_rows+=("-------------------------------"); left_types+=("d")
      left_rows+=("$footer"); left_types+=("f")
    fi

    local r
    for ((r = 0; r < reserved_h; r++)); do
      local lstr="" ltype="n"
      if [ "$r" -lt "${#left_rows[@]}" ]; then
        lstr="${left_rows[$r]}"
        ltype="${left_types[$r]}"
      fi

      local rtxt=""
      local ri=$((r - 1))
      if [ -z "$gfx_payload_file" ] && [ -z "$fallback_fastfetch_img" ] && [ "$r" -ge 1 ] && [ "$ri" -lt "${#right_lines[@]}" ]; then
        rtxt="${right_lines[$ri]}"
      fi

      local lfmt
      case "$ltype" in
        h) printf -v lfmt '\033[1m%-*.*s\033[0m |' "$left_col_w" "$left_col_w" "$lstr" ;;
        s) printf -v lfmt '\033[1;36m%-*.*s\033[0m |' "$left_col_w" "$left_col_w" "$lstr" ;;
        f) printf -v lfmt '\033[2m%-*.*s\033[0m |' "$left_col_w" "$left_col_w" "$lstr" ;;
        *) printf -v lfmt '%-*.*s |' "$left_col_w" "$left_col_w" "$lstr" ;;
      esac

      if [ "$r" -eq 0 ]; then
        local hdr_right="Live Preview"
        if [ -n "$gfx_payload_file" ] || [ -n "$fallback_fastfetch_img" ]; then
          local cur_fn=""
          [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ] && cur_fn="${img_names[$img_idx]}"
          [ "$cursor" -eq 4 ] && [ "${#custom_files[@]}" -gt 0 ] && cur_fn="${custom_files[$custom_idx]##*/}"
          hdr_right="Live Preview (${cur_fn}, ${IMG_PROTO})"
        fi
        printf '%s \033[2m%s\033[0m\n' "$lfmt" "$hdr_right" >/dev/tty
      elif [ -n "$gfx_payload_file" ] || [ -n "$fallback_fastfetch_img" ]; then
        printf '%s\n' "$lfmt" >/dev/tty
      else
        printf '%s %s\033[0m\n' "$lfmt" "$rtxt" >/dev/tty
      fi
    done

    # Draw cached native pixel payload (kitty / sixels / iterm) at row 1, col 36 with ZERO terminal queries
    if [ -n "$gfx_payload_file" ] && [ -s "$gfx_payload_file" ]; then
      printf '\0338\033[1B\033[36G' >/dev/tty
      cat "$gfx_payload_file" >/dev/tty
      gfx_shown=1
    fi

    printf '\0338' >/dev/tty

    # Read key (1s live cycle when on Repo Images or Custom folder of images)
    local do_tick=0
    if [ "$view" = "main" ]; then
      if [ "$cursor" -eq 3 ] && [ "$img_pin" -eq 0 ] && [ "$img_total" -gt 1 ]; then
        do_tick=1
      elif [ "$cursor" -eq 4 ] && [ "$custom_kind" = "image" ] && [ "$custom_pin" -eq 0 ] && [ "${#custom_files[@]}" -gt 1 ]; then
        do_tick=2
      fi
    fi

    local key="" rc=0
    if [ "$do_tick" -ne 0 ]; then
      IFS= read -rsn1 -t 1 key <&3 || rc=$?
    else
      IFS= read -rsn1 key <&3 || rc=$?
    fi

    if [ "$rc" -ne 0 ]; then
      if [ "$do_tick" -eq 1 ]; then
        img_idx=$(( (img_idx + 1) % img_total ))
      elif [ "$do_tick" -eq 2 ]; then
        custom_idx=$(( (custom_idx + 1) % ${#custom_files[@]} ))
      fi
      continue
    fi

    if [ "$key" = $'\x1b' ]; then
      local c1="" seq=""
      IFS= read -rsn1 -t 0.03 c1 <&3 || true
      if [ -z "$c1" ]; then
        # Plain Esc key
        if [ "$view" = "builtins" ]; then
          view="main"
        else
          cleanup_tui
          log "cancelled."
          exit 0
        fi
        continue
      fi
      if [ "$c1" = "[" ]; then
        local c2=""
        while IFS= read -rsn1 -t 0.02 c2 <&3 2>/dev/null; do
          seq+="$c2"
          [[ "$c2" =~ [A-Za-z~] ]] && break
        done
        if [ "$view" = "builtins" ]; then
          local bc="${#filt_builtins[@]}"
          case "$seq" in
            "A") [ "$bc" -gt 0 ] && b_cursor=$(( (b_cursor - 1 + bc) % bc )) ;;
            "B") [ "$bc" -gt 0 ] && b_cursor=$(( (b_cursor + 1) % bc )) ;;
            "5~")
              b_cursor=$((b_cursor - b_view_rows))
              [ "$b_cursor" -lt 0 ] && b_cursor=0
              ;;
            "6~")
              b_cursor=$((b_cursor + b_view_rows))
              [ "$b_cursor" -ge "$bc" ] && b_cursor=$((bc - 1))
              [ "$b_cursor" -lt 0 ] && b_cursor=0
              ;;
            "D") view="main" ;;
          esac
        else
          case "$seq" in
            "A") cursor=$(( (cursor - 1 + total_opts) % total_opts )) ;;
            "B") cursor=$(( (cursor + 1) % total_opts )) ;;
            "C")
              if [ "$cursor" -eq 2 ]; then
                view="builtins"
              elif [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
                img_pin=1; img_idx=$(( (img_idx + 1) % img_total ))
              elif [ "$cursor" -eq 4 ] && [ "${#custom_files[@]}" -gt 1 ]; then
                custom_pin=1; custom_idx=$(( (custom_idx + 1) % ${#custom_files[@]} ))
              fi
              ;;
            "D")
              if [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
                img_pin=1; img_idx=$(( (img_idx - 1 + img_total) % img_total ))
              elif [ "$cursor" -eq 4 ] && [ "${#custom_files[@]}" -gt 1 ]; then
                custom_pin=1; custom_idx=$(( (custom_idx - 1 + ${#custom_files[@]}) % ${#custom_files[@]} ))
              fi
              ;;
          esac
        fi
      fi
      continue
    fi

    if [ "$view" = "builtins" ]; then
      local bc="${#filt_builtins[@]}"
      case "$key" in
        k|K) [ "$bc" -gt 0 ] && b_cursor=$(( (b_cursor - 1 + bc) % bc )) ;;
        j|J) [ "$bc" -gt 0 ] && b_cursor=$(( (b_cursor + 1) % bc )) ;;
        "/") prompt_builtin_filter ;;
        b|B|h|H) view="main" ;;
        q|Q) cleanup_tui; log "cancelled."; exit 0 ;;
        "")
          if [ "$bc" -gt 0 ]; then
            CHOSEN_KIND="builtin"
            CHOSEN_VAL="${filt_builtins[$b_cursor]}"
            CHOSEN_IMG_MODE="none"
            cleanup_tui
            return 0
          fi
          ;;
      esac
      continue
    fi

    case "$key" in
      k|K) cursor=$(( (cursor - 1 + total_opts) % total_opts )) ;;
      j|J) cursor=$(( (cursor + 1) % total_opts )) ;;
      l|L)
        if [ "$cursor" -eq 2 ]; then
          view="builtins"
        elif [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
          img_pin=1; img_idx=$(( (img_idx + 1) % img_total ))
        elif [ "$cursor" -eq 4 ] && [ "${#custom_files[@]}" -gt 1 ]; then
          custom_pin=1; custom_idx=$(( (custom_idx + 1) % ${#custom_files[@]} ))
        fi
        ;;
      h|H)
        if [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
          img_pin=1; img_idx=$(( (img_idx - 1 + img_total) % img_total ))
        elif [ "$cursor" -eq 4 ] && [ "${#custom_files[@]}" -gt 1 ]; then
          custom_pin=1; custom_idx=$(( (custom_idx - 1 + ${#custom_files[@]}) % ${#custom_files[@]} ))
        fi
        ;;
      "/")
        if [ "$cursor" -eq 2 ]; then
          view="builtins"
          prompt_builtin_filter
        elif [ "$cursor" -eq 4 ]; then
          prompt_custom_path || true
        fi
        ;;
      " ")
        if [ "$cursor" -eq 3 ] && [ "$img_total" -gt 0 ]; then
          img_pin=$((1 - img_pin))
        elif [ "$cursor" -eq 4 ] && [ "${#custom_files[@]}" -gt 1 ]; then
          custom_pin=$((1 - custom_pin))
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
        elif [ "$cursor" -eq 4 ] && [ "$custom_kind" = "image" ] && [ "${#custom_files[@]}" -gt 0 ]; then
          CHOSEN_KIND="image"
          CHOSEN_IMG_MODE="none"
          CHOSEN_VAL="${custom_files[$custom_idx]}"
          cleanup_tui
          return 0
        fi
        ;;
      "")
        case "$cursor" in
          0) CHOSEN_KIND="small"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none"; cleanup_tui; return 0 ;;
          1) CHOSEN_KIND="auto"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none"; cleanup_tui; return 0 ;;
          2) view="builtins" ;;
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
            cleanup_tui
            return 0
            ;;
          4)
            if [ -z "$custom_kind" ]; then
              prompt_custom_path || true
            else
              CHOSEN_KIND="$custom_kind"
              CHOSEN_VAL="$custom_spec"
              CHOSEN_IMG_MODE="none"
              cleanup_tui
              return 0
            fi
            ;;
          5) CHOSEN_KIND="none"; CHOSEN_VAL=""; CHOSEN_IMG_MODE="none"; cleanup_tui; return 0 ;;
          6) cleanup_tui; log "cancelled."; exit 0 ;;
        esac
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
      path:*)
        local p_val
        p_val="$(expand_user_path "${logo_spec#path:}")"
        if [ -d "$p_val" ]; then
          CHOSEN_KIND="image"
          CHOSEN_VAL="${p_val%/}/*.png"
        elif [ -f "$p_val" ] && ! is_image_file "$p_val"; then
          CHOSEN_KIND="file"
          CHOSEN_VAL="$p_val"
        else
          CHOSEN_KIND="image"
          CHOSEN_VAL="$p_val"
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
    if [ "$CHOSEN_KIND" = "image" ] && [ "$CHOSEN_IMG_MODE" = "single" ] && [ "$target_dir" != "$HOME/.config/fastfetch" ]; then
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
