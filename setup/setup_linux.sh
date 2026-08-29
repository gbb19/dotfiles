#!/usr/bin/env bash

# Exit immediately if a command exits with a non-zero status
set -e

# Determine script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Helper function to print section titles
echo_title() {
  echo -e "\n🔷 $1"
}

# Detect OS distribution
detect_os() {
  if [[ -f /etc/os-release ]]; then
    # Sourcing os-release to get ID
    . /etc/os-release
    OS="$ID"
    # Map derivatives to parent OS if necessary
    if [[ "$OS" == "ubuntu" || "$OS" == "linuxmint" || "$OS" == "pop" ]]; then
      OS="debian"
    elif [[ "$OS" == "opensuse-leap" || "$OS" == "opensuse-tumbleweed" ]]; then
      OS="opensuse"
    fi
  else
    OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
  fi

  # Fallback if OS is empty
  OS="${OS:-unknown}"
}

# Function to install packages
install_packages() {
  # Define common packages
  local common_packages=(
    git
    git-delta
    zsh
    zoxide
    htop
    tmux
    unzip
    zip
    ripgrep
    fzf
    rsync
    curl
    tar
  )

  local os_specific_packages=("${common_packages[@]}") # Start with common packages

  # Add Go, fd-find, and postgresql client based on OS
  if [[ "$OS" == "fedora" ]]; then
    os_specific_packages+=(fd-find postgresql)
  elif [[ "$OS" == "arch" ]]; then
    os_specific_packages+=(fd postgresql-libs)
  elif [[ "$OS" == "void" ]]; then
    os_specific_packages+=(fd postgresql-client)
  elif [[ "$OS" == "debian" ]]; then
    os_specific_packages+=(fd-find postgresql-client)
  elif [[ "$OS" == "opensuse" ]]; then
    os_specific_packages+=(fd postgresql)
  fi

  echo_title "📦 Installing essential packages for $OS..."

  for pkg in "${os_specific_packages[@]}"; do
    if [[ "$OS" == "void" && "$pkg" == "fish" ]]; then
        pkg="fish-shell"
    fi

    echo "➕ Installing $pkg..."
    if [[ "$OS" == "arch" ]]; then
      sudo pacman -S --noconfirm "$pkg" || { echo "❌ Failed to install $pkg. Please check your network or repository settings."; exit 1; }
    elif [[ "$OS" == "fedora" ]]; then
      sudo dnf install -y "$pkg" || { echo "❌ Failed to install $pkg. Please check your network or repository settings."; exit 1; }
    elif [[ "$OS" == "void" ]]; then
      sudo xbps-install -y "$pkg" || { echo "❌ Failed to install $pkg. Please check your network or repository settings."; exit 1; }
    elif [[ "$OS" == "debian" ]]; then
      # For Debian, ensure apt is updated before installing
      sudo apt update -y && sudo apt install -y "$pkg" || { echo "❌ Failed to install $pkg. Please check your network or repository settings."; exit 1; }
    elif [[ "$OS" == "opensuse" ]]; then
      # For openSUSE, use zypper to install packages
      sudo zypper install -y "$pkg" || { echo "❌ Failed to install $pkg. Please check your network or repository settings."; exit 1; }
    else
      echo "Skipping package installation: Unsupported OS."
      return 1 # Exit this function if OS is unknown
    fi
    echo "✅ $pkg installation command sent."
  done
}

# Function to install ghq
install_ghq() {
  if ! command -v ghq &> /dev/null; then
    echo_title "📦 Installing ghq binary..."
    local arch=$(uname -m)
    local target_arch="amd64"
    case "$arch" in
      x86_64) target_arch="amd64" ;;
      aarch64|arm64) target_arch="arm64" ;;
    esac

    local temp_dir
    temp_dir=$(mktemp -d)
    local ghq_version="v1.7.1"
    local ghq_url="https://github.com/x-motemen/ghq/releases/download/${ghq_version}/ghq_linux_${target_arch}.zip"

    if curl -sL "$ghq_url" -o "$temp_dir/ghq.zip"; then
      unzip -q "$temp_dir/ghq.zip" -d "$temp_dir"
      mkdir -p "$HOME/.local/bin"
      find "$temp_dir" -type f -name "ghq" -exec cp {} "$HOME/.local/bin/" \;
      chmod +x "$HOME/.local/bin/ghq"
      echo "✅ ghq installed successfully to ~/.local/bin/ghq."
    else
      echo "⚠️ Failed to download ghq binary."
    fi
    rm -rf "$temp_dir"
  else
    echo "✅ ghq is already installed."
  fi
}

# Function to install devcontainer CLI
install_devcontainer_cli() {
  if ! command -v devcontainer &> /dev/null; then
    echo_title "📦 Installing devcontainer CLI..."
    curl -fsSL https://raw.githubusercontent.com/devcontainers/cli/main/scripts/install.sh | sh
  else
    echo "✅ devcontainer CLI is already installed."
  fi
}

# Main execution
detect_os
install_packages
install_ghq
bash "$SCRIPT_DIR/install_neovim.sh"
install_devcontainer_cli
