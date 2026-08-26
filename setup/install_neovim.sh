#!/usr/bin/env bash

# Install a Neovim release that is new enough for this repository's config.
set -euo pipefail

NVIM_MIN_VERSION="${NVIM_MIN_VERSION:-0.12.5}"
NVIM_VERSION_TAG="${NVIM_VERSION_TAG:-v0.12.5}"
NVIM_INSTALL_PREFIX="${NVIM_INSTALL_PREFIX:-$HOME/.local}"

version_is_at_least() {
  local current="$1"
  local required="$2"
  local current_part required_part index
  local -a current_parts required_parts

  IFS=. read -r -a current_parts <<< "$current"
  IFS=. read -r -a required_parts <<< "$required"

  for index in 0 1 2; do
    current_part="${current_parts[$index]:-0}"
    required_part="${required_parts[$index]:-0}"

    # Remove leading zeroes so Bash does not interpret a component as octal.
    current_part="${current_part#"${current_part%%[!0]*}"}"
    required_part="${required_part#"${required_part%%[!0]*}"}"
    current_part="${current_part:-0}"
    required_part="${required_part:-0}"

    if ((current_part > required_part)); then
      return 0
    fi
    if ((current_part < required_part)); then
      return 1
    fi
  done

  return 0
}

detect_nvim_arch() {
  case "$(uname -m)" in
    x86_64|amd64)
      echo "x86_64"
      ;;
    aarch64|arm64)
      echo "arm64"
      ;;
    *)
      echo "❌ No official Neovim ${NVIM_VERSION_TAG} Linux binary is available for architecture $(uname -m)." >&2
      return 1
      ;;
  esac
}

cleanup() {
  if [[ -n "${NVIM_TEMP_DIR:-}" ]]; then
    rm -rf "$NVIM_TEMP_DIR"
  fi
}

main() {
  local current_version nvim_arch archive_name download_url extracted_dir installed_version

  export PATH="$NVIM_INSTALL_PREFIX/bin:$PATH"

  current_version=""
  if command -v nvim >/dev/null 2>&1; then
    current_version="$(nvim --version | sed -n '1s/^NVIM v\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*$/\1/p')"
  fi

  if [[ -n "$current_version" ]] && version_is_at_least "$current_version" "$NVIM_MIN_VERSION"; then
    echo "✅ Neovim $current_version is already installed (required: >= $NVIM_MIN_VERSION)."
    return 0
  fi

  if [[ -n "$current_version" ]]; then
    echo "⚠️ Neovim $current_version is too old (required: >= $NVIM_MIN_VERSION)."
  else
    echo "🔍 A compatible Neovim installation was not found."
  fi

  if [[ "$(uname -s)" != "Linux" ]]; then
    echo "❌ This installer only supports Linux." >&2
    return 1
  fi

  nvim_arch="$(detect_nvim_arch)"
  archive_name="nvim-linux-${nvim_arch}.tar.gz"
  download_url="https://github.com/neovim/neovim/releases/download/${NVIM_VERSION_TAG}/${archive_name}"
  NVIM_TEMP_DIR="$(mktemp -d)"
  trap cleanup EXIT

  echo "📥 Installing Neovim ${NVIM_VERSION_TAG} (${nvim_arch}) to ${NVIM_INSTALL_PREFIX}..."
  curl -fL --retry 3 "$download_url" -o "$NVIM_TEMP_DIR/$archive_name"
  tar -xzf "$NVIM_TEMP_DIR/$archive_name" -C "$NVIM_TEMP_DIR"

  extracted_dir="$NVIM_TEMP_DIR/nvim-linux-${nvim_arch}"
  if [[ ! -x "$extracted_dir/bin/nvim" ]]; then
    echo "❌ Downloaded Neovim archive does not contain bin/nvim." >&2
    return 1
  fi

  mkdir -p "$NVIM_INSTALL_PREFIX"
  cp -R "$extracted_dir"/. "$NVIM_INSTALL_PREFIX"/

  installed_version="$("$NVIM_INSTALL_PREFIX/bin/nvim" --version | sed -n '1s/^NVIM v\([^ ]*\).*$/\1/p')"
  echo "✅ Neovim ${installed_version:-$NVIM_VERSION_TAG} installed successfully."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
