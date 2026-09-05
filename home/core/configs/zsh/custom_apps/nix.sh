#!/usr/bin/env bash

# A small, interactive front-end for the Nix commands used by this dotfiles
# repository.  It intentionally has no mandatory dependencies beyond Bash and
# Nix; fzf is used when available to make the menu nicer.

set -o errexit
set -o nounset
set -o pipefail

readonly SCRIPT_NAME="$(basename "$0")"
readonly DOTFILES_DIR="${DOTFILES_DIR:-${HOME}/Repos/github.com/gbb19/dotfiles}"
readonly DEFAULT_HOST="${NIXOS_HOST:-hyperv}"

usage() {
  cat <<EOF
Usage: ${SCRIPT_NAME} [command] [options]

Run without a command to open an interactive menu.

Commands:
  check                 Validate the dotfiles flake
  update                Update flake inputs
  switch [host]         Rebuild and switch NixOS (default: ${DEFAULT_HOST})
  gc [--yes]            Remove old Nix generations
  optimise              Optimise the Nix store
  status                Show flake metadata and the current system
  doctor                Check paths and required commands
  help                  Show this help

Environment:
  DOTFILES_DIR          Dotfiles repository (default: ${DOTFILES_DIR})
  NIXOS_HOST            NixOS flake host (default: ${DEFAULT_HOST})
EOF
}

die() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "required command '$1' was not found"
}

require_flake() {
  [[ -d "$DOTFILES_DIR" ]] || die "dotfiles directory does not exist: $DOTFILES_DIR"
  [[ -f "$DOTFILES_DIR/flake.nix" ]] || die "flake.nix was not found in: $DOTFILES_DIR"
}

confirm_gc() {
  local answer

  if [[ "${1:-}" == "--yes" || "${1:-}" == "-y" ]]; then
    return 0
  fi

  if [[ ! -t 0 ]]; then
    die "garbage collection needs confirmation; rerun with 'gc --yes'"
  fi

  read -r -p "Delete old Nix generations? [y/N] " answer
  [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

run_check() {
  require_command nix
  require_flake
  nix flake check "$DOTFILES_DIR"
}

run_update() {
  require_command nix
  require_flake
  nix flake update --flake "$DOTFILES_DIR"
}

run_switch() {
  local host="${1:-$DEFAULT_HOST}"

  require_command nixos-rebuild
  require_flake
  sudo nixos-rebuild switch --flake "${DOTFILES_DIR}#${host}"
}

run_gc() {
  confirm_gc "${1:-}"
  require_command nix-collect-garbage

  sudo nix-collect-garbage -d
  nix-collect-garbage -d
}

run_optimise() {
  require_command nix-store
  sudo nix-store --optimise
}

run_status() {
  require_command nix
  require_flake

  printf 'Dotfiles: %s\n' "$DOTFILES_DIR"
  printf 'Host:     %s\n\n' "$DEFAULT_HOST"
  nix flake metadata "$DOTFILES_DIR"
}

run_doctor() {
  local command_name
  local failed=0

  printf 'Dotfiles: %s\n' "$DOTFILES_DIR"
  if [[ -d "$DOTFILES_DIR" && -f "$DOTFILES_DIR/flake.nix" ]]; then
    printf '  flake: ok\n'
  else
    printf '  flake: missing\n'
    failed=1
  fi

  for command_name in nix nixos-rebuild nix-collect-garbage nix-store sudo; do
    if command -v "$command_name" >/dev/null 2>&1; then
      printf '  %-18s ok\n' "$command_name"
    else
      printf '  %-18s missing\n' "$command_name"
      failed=1
    fi
  done

  return "$failed"
}

run_menu() {
  local choice

  if command -v fzf >/dev/null 2>&1; then
    choice="$(printf '%s\n' \
      'check - validate flake' \
      'update - update inputs' \
      "switch - rebuild ${DEFAULT_HOST}" \
      'gc - remove old generations' \
      'optimise - optimise store' \
      'status - show flake metadata' \
      'doctor - check dependencies' \
      'quit' | fzf --height=40% --layout=reverse --border --prompt='Nix > ' \
      | cut -d' ' -f1)"
  else
    printf '%s\n' \
      '1) check    Validate flake' \
      '2) update   Update inputs' \
      "3) switch   Rebuild ${DEFAULT_HOST}" \
      '4) gc       Remove old generations' \
      '5) optimise Optimise store' \
      '6) status   Show flake metadata' \
      '7) doctor   Check dependencies' \
      'q) quit'
    read -r -p 'Choose an action: ' choice
    case "$choice" in
      1) choice=check ;;
      2) choice=update ;;
      3) choice=switch ;;
      4) choice=gc ;;
      5) choice=optimise ;;
      6) choice=status ;;
      7) choice=doctor ;;
      q|Q) choice=quit ;;
      *) printf 'Unknown choice: %s\n' "$choice" >&2; return 2 ;;
    esac
  fi

  case "$choice" in
    check) run_check ;;
    update) run_update ;;
    switch) run_switch ;;
    gc) run_gc ;;
    optimise) run_optimise ;;
    status) run_status ;;
    doctor) run_doctor ;;
    quit|'') return 0 ;;
    *) printf 'Unknown action: %s\n' "$choice" >&2; return 2 ;;
  esac
}

command_name="${1:-menu}"
if [[ $# -gt 0 ]]; then
  shift
fi

case "$command_name" in
  menu) run_menu ;;
  check) [[ $# -eq 0 ]] || die "check does not accept arguments"; run_check ;;
  update) [[ $# -eq 0 ]] || die "update does not accept arguments"; run_update ;;
  switch) [[ $# -le 1 ]] || die "switch accepts at most one host"; run_switch "${1:-}" ;;
  gc) [[ $# -le 1 ]] || die "gc accepts only --yes"; run_gc "${1:-}" ;;
  optimise) [[ $# -eq 0 ]] || die "optimise does not accept arguments"; run_optimise ;;
  status) [[ $# -eq 0 ]] || die "status does not accept arguments"; run_status ;;
  doctor) [[ $# -eq 0 ]] || die "doctor does not accept arguments"; run_doctor ;;
  help|-h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
