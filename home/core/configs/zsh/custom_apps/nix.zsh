# Nix & NixOS Shortcuts
# These aliases will only be enabled when Nix is present on the system

DOTFILES_DIR="$HOME/Repos/github.com/gbb19/dotfiles"

if command -v nix >/dev/null 2>&1; then
  alias nchk="nix flake check $DOTFILES_DIR"
  alias nup="nix flake update --flake $DOTFILES_DIR"
  alias ngc="sudo nix-collect-garbage -d && nix-collect-garbage -d"
  alias nopt="sudo nix-store --optimise"
fi

if command -v nixos-rebuild >/dev/null 2>&1; then
  alias nsw="sudo nixos-rebuild switch --flake $DOTFILES_DIR#hyperv"
fi
