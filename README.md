# Dotfiles (Unified NixOS & Multi-OS Setup)

A unified, modular dotfiles repository supporting:
- ❄️ **NixOS / Hyper-V & Desktop** (Managed via Nix Flakes & Home Manager)
- 🐧 **Linux (Ubuntu, Debian, Arch, Fedora, openSUSE)** (Managed via `setup.sh`)
- 🍏 **macOS** (Managed via `setup.sh` / Home Manager)
- 🐳 **DevContainers & Docker** (Managed via `setup_devcontainer.sh`)

---

## 📁 Repository Structure

```text
.
├── flake.nix                  # Flake entry point (NixOS systems & profiles)
├── hosts/
│   └── hyperv/                # Host-specific settings (Hyper-V VM)
├── modules/
│   ├── core/                  # System-level modules (Locale, Boot, Zsh, Network)
│   └── development/aws.nix    # Optional AWS CLI & SAM CLI tools
├── home/
│   ├── core/                  # Core user environment (Shared across all systems)
│   │   ├── default.nix        # Home Manager core configuration
│   │   ├── configs/           # XDG Configurations (nvim, tmux, zsh, kitty, etc.)
│   │   ├── dotfiles/          # Home dotfiles (.zshrc, .p10k.zsh, .gitconfig, etc.)
│   │   └── bin/               # Custom scripts (clip, etc.)
│   ├── desktop/
│   │   └── default.nix        # GUI & Desktop apps (Firefox, Alacritty, Kitty)
│   ├── onez-hyperv.nix        # Hyper-V user profile (Core only)
│   └── onez-desktop.nix       # Bare-metal desktop profile (Core + Desktop)
├── setup/                     # Automated installation scripts for non-NixOS
│   ├── setup_linux.sh         # Linux package installation
│   ├── setup_macos.sh         # macOS installation with Home Manager
│   ├── setup_devcontainer.sh  # DevContainer non-interactive setup
│   ├── setup_settings.sh      # Symlink helper for non-Nix systems
│   └── install_neovim.sh      # Official Neovim release installer
└── setup.sh                   # Main entry point for non-NixOS systems
```

---

## 🚀 Usage

### 1. On NixOS
Rebuild and switch using Flakes:
```bash
# For Hyper-V VM
sudo nixos-rebuild switch --flake .#hyperv
```

The Hyper-V configuration enables the reusable AWS tooling module. To enable
it on another NixOS host, import `modules/core/default.nix` (which exposes the
option) and set `modules.development.aws.enable = true;` in that host's
configuration.

### 2. On Other Systems (macOS, Ubuntu, Debian, Arch, etc.)
Run the automated setup script:
```bash
./setup.sh
```

### 3. In DevContainers
Set up dotfiles inside containers:
```bash
bash setup/setup_devcontainer.sh
```
