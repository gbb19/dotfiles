#!/usr/bin/env bash
set -e

# devcontainer/install-dotfiles
# Install tools once and sync changing dotfiles on every container start.

SETUP_MODE="${1:---all}"

# Only enable container-specific CLI setup when the runtime identifies itself
# as a container. Mounted home directories alone are not treated as detection.
IN_CONTAINER=0
if [ -f /.dockerenv ] || [ -f /run/.containerenv ] || [ -n "${DEVCONTAINER:-}" ]; then
    IN_CONTAINER=1
fi

case "$SETUP_MODE" in
    --all|--install-only|--sync-only)
        ;;
    *)
        echo "Usage: $0 [--all|--install-only|--sync-only]" >&2
        exit 2
        ;;
esac

echo "🚀 Starting DevContainer Dotfiles setup ($SETUP_MODE)..."

# Determine script directory
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"

# Keep user-installed portable tools available to the rest of this script and
# to Neovim's external LSP clients.
mkdir -p "$HOME/.local/bin"
export PATH="$HOME/.local/bin:$PATH"

if [ "$SETUP_MODE" != "--sync-only" ]; then

# 1. Detect OS/Package Manager and privilege level
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1; then
        SUDO="sudo"
    fi
fi

# Check if we can run commands with root privileges (either as root or via passwordless sudo)
can_run_root() {
    [ "$(id -u)" -eq 0 ] || { [ -n "$SUDO" ] && $SUDO -n true 2>/dev/null; }
}

# Detect package manager and install packages
install_packages() {
    if ! can_run_root; then
        echo "⚠️ Warning: No root or passwordless sudo privileges. Skipping system package installation."
        echo "   Please ensure zsh, git, curl, tar, and unzip are pre-installed in the container image."
        return 0
    fi

    # Packages to install: zsh, git, curl, tar, unzip, ripgrep
    # Neovim and ripgrep are handled as binary releases below.
    echo "📦 Installing system packages (zsh, git, curl, tar, unzip, ripgrep)..."
    if command -v apt-get >/dev/null 2>&1; then
        $SUDO apt-get update -y
        $SUDO apt-get install -y zsh git curl tar unzip ripgrep
    elif command -v apk >/dev/null 2>&1; then
        $SUDO apk add --no-cache zsh git curl tar unzip ripgrep
    elif command -v dnf >/dev/null 2>&1; then
        $SUDO dnf install -y zsh git curl tar unzip ripgrep
    elif command -v pacman >/dev/null 2>&1; then
        $SUDO pacman -S --noconfirm zsh git curl tar unzip ripgrep
    elif command -v xbps-install >/dev/null 2>&1; then
        $SUDO xbps-install -y zsh git curl tar unzip ripgrep
    elif command -v zypper >/dev/null 2>&1; then
        $SUDO zypper install -y zsh git curl tar unzip ripgrep
    else
        echo "⚠️ Unknown package manager. Skipping package installation. Please ensure zsh, git, curl, and tar are installed."
    fi
}

install_packages

# Ensure git is available (required for cloning plugins/themes later)
if ! command -v git >/dev/null 2>&1; then
    echo "📥 git not found. Attempting to install git..."
    if can_run_root; then
        if command -v apt-get >/dev/null 2>&1; then
            $SUDO apt-get update -y && $SUDO apt-get install -y git
        elif command -v apk >/dev/null 2>&1; then
            $SUDO apk add --no-cache git
        elif command -v dnf >/dev/null 2>&1; then
            $SUDO dnf install -y git
        elif command -v pacman >/dev/null 2>&1; then
            $SUDO pacman -S --noconfirm git
        elif command -v xbps-install >/dev/null 2>&1; then
            $SUDO xbps-install -y git
        elif command -v zypper >/dev/null 2>&1; then
            $SUDO zypper install -y git
        else
            echo "❌ Unable to install git: unknown package manager."
            exit 1
        fi
    else
        echo "❌ git is required but not installed, and no root/sudo privileges available."
        echo "   Please install git in the container image before running this script."
        exit 1
    fi
fi

# Detect system architecture
ARCH=$(uname -m)
RG_ARCH=""

case "$ARCH" in
    x86_64)
        RG_ARCH="x86_64-unknown-linux-musl"
        ;;
    aarch64|arm64)
        RG_ARCH="aarch64-unknown-linux-gnu"
        ;;
    *)
        echo "⚠️ Warning: Unsupported architecture ($ARCH) for the portable Ripgrep binary. Will default to x86_64."
        RG_ARCH="x86_64-unknown-linux-musl"
        ;;
esac

# 2. Install Zsh if missing (either from package manager above, or portable zsh-bin)
if ! command -v zsh >/dev/null 2>&1; then
    echo "📥 Installing portable Zsh via zsh-bin..."
    sh -c "$(curl -fsSL https://raw.githubusercontent.com/romkatv/zsh-bin/master/install)" -- -d "$HOME/.local" -e no -q
    export PATH="$HOME/.local/bin:$PATH"
fi

# 3. Install Ripgrep if missing
RG_VERSION="15.1.0"
if ! command -v rg >/dev/null 2>&1; then
    echo "📥 Installing Ripgrep (${ARCH})..."
    TEMP_DIR=$(mktemp -d)
    curl -sL "https://github.com/BurntSushi/ripgrep/releases/download/${RG_VERSION}/ripgrep-${RG_VERSION}-${RG_ARCH}.tar.gz" | tar xzf - -C "$TEMP_DIR"
    mkdir -p "$HOME/.local/bin"
    find "$TEMP_DIR" -type f -name "rg" -exec cp {} "$HOME/.local/bin/" \;
    rm -rf "$TEMP_DIR"
    export PATH="$HOME/.local/bin:$PATH"
fi

# 4. Install Delta if missing
DELTA_VERSION="0.19.2"
DELTA_TARGET=""
DELTA_SHA256=""

case "$ARCH" in
    x86_64)
        DELTA_TARGET="x86_64-unknown-linux-musl"
        DELTA_SHA256="f1ea01ca7728ce3462debc359f39dfc7cbbc1a63224b71fefabf92042864aa1b"
        ;;
    aarch64|arm64)
        DELTA_TARGET="aarch64-unknown-linux-gnu"
        DELTA_SHA256="0bfce159a5cddd5feb3d6db4a616d883ff51253ce08ac7ec11cb1d208cfaab9e"
        ;;
esac

if ! command -v delta >/dev/null 2>&1; then
    if [ -z "$DELTA_TARGET" ]; then
        echo "⚠️ Warning: No Delta binary is available for architecture $ARCH."
    else
        echo "📥 Installing Delta ${DELTA_VERSION} (${DELTA_TARGET})..."
        TEMP_DIR=$(mktemp -d)
        DELTA_ARCHIVE="$TEMP_DIR/delta.tar.gz"

        curl -fsSL \
            "https://github.com/dandavison/delta/releases/download/${DELTA_VERSION}/delta-${DELTA_VERSION}-${DELTA_TARGET}.tar.gz" \
            -o "$DELTA_ARCHIVE"

        if command -v sha256sum >/dev/null 2>&1; then
            echo "$DELTA_SHA256  $DELTA_ARCHIVE" | sha256sum -c -
        elif command -v shasum >/dev/null 2>&1; then
            echo "$DELTA_SHA256  $DELTA_ARCHIVE" | shasum -a 256 -c -
        else
            echo "❌ A SHA-256 checksum tool is required to verify Delta." >&2
            rm -rf "$TEMP_DIR"
            exit 1
        fi

        tar xzf "$DELTA_ARCHIVE" -C "$TEMP_DIR"
        mkdir -p "$HOME/.local/bin"
        cp "$TEMP_DIR/delta-${DELTA_VERSION}-${DELTA_TARGET}/delta" "$HOME/.local/bin/"
        chmod +x "$HOME/.local/bin/delta"
        rm -rf "$TEMP_DIR"
        export PATH="$HOME/.local/bin:$PATH"
    fi
fi

# 5. Install/Upgrade Neovim (the config requires v0.12.5+)
bash "$SCRIPT_DIR/install_neovim.sh"
export PATH="$HOME/.local/bin:$PATH"

# 6. Install Tree-sitter CLI if missing
if ! command -v tree-sitter >/dev/null 2>&1; then
    echo "📥 Installing Tree-sitter CLI (${ARCH})..."
    OS=$(uname -s | tr '[:upper:]' '[:lower:]')
    TS_OS="linux"
    if [ "$OS" = "darwin" ]; then
        TS_OS="macos"
    fi

    TS_ARCH="x64"
    if [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
        TS_ARCH="arm64"
    fi

    VERSIONS=("v0.26.11" "v0.24.7" "v0.22.6")
    INSTALLED=false

    for version in "${VERSIONS[@]}"; do
        echo "   Trying version ${version}..."
        TEMP_DIR=$(mktemp -d)
        if curl -sL --fail "https://github.com/tree-sitter/tree-sitter/releases/download/${version}/tree-sitter-${TS_OS}-${TS_ARCH}.gz" -o "$TEMP_DIR/tree-sitter.gz" 2>/dev/null; then
            gunzip "$TEMP_DIR/tree-sitter.gz"
            chmod +x "$TEMP_DIR/tree-sitter"

            # Test if the binary runs on the current GLIBC/system
            if "$TEMP_DIR/tree-sitter" --version >/dev/null 2>&1; then
                mkdir -p "$HOME/.local/bin"
                cp "$TEMP_DIR/tree-sitter" "$HOME/.local/bin/"
                export PATH="$HOME/.local/bin:$PATH"
                echo "✅ Tree-sitter CLI ${version} installed successfully."
                INSTALLED=true
                rm -rf "$TEMP_DIR"
                break
            else
                echo "   ⚠️ Version ${version} failed to execute (likely due to system GLIBC incompatibility)."
            fi
        else
            echo "   ⚠️ Failed to download Tree-sitter CLI ${version}."
        fi
        rm -rf "$TEMP_DIR"
    done

    if [ "$INSTALLED" = false ]; then
        echo "❌ Unable to install a compatible Tree-sitter CLI binary."
    fi
fi

# 7. Install Codebook LSP (portable release binary)
CODEBOOK_VERSION="v0.3.42"
CODEBOOK_TARGET=""
CODEBOOK_SHA256=""

case "$ARCH" in
    x86_64)
        CODEBOOK_TARGET="x86_64-unknown-linux-musl"
        CODEBOOK_SHA256="979b9a92f7a433c8830b51783dd06aab1d2668aee991c22d42560b593d291f9c"
        ;;
    aarch64|arm64)
        CODEBOOK_TARGET="aarch64-unknown-linux-musl"
        CODEBOOK_SHA256="5f1448369447f0f61e407e0082cd72a89f2ea7e47e3c45692b910a9b03adb6fe"
        ;;
esac

if ! command -v codebook-lsp >/dev/null 2>&1; then
    if [ -z "$CODEBOOK_TARGET" ]; then
        echo "⚠️ Warning: No Codebook binary is available for architecture $ARCH."
    else
        echo "📚 Installing Codebook LSP ${CODEBOOK_VERSION} (${CODEBOOK_TARGET})..."
        TEMP_DIR=$(mktemp -d)
        CODEBOOK_ARCHIVE="codebook-lsp-${CODEBOOK_TARGET}.tar.gz"
        CODEBOOK_ARCHIVE_PATH="$TEMP_DIR/$CODEBOOK_ARCHIVE"

        curl -fsSL \
            "https://github.com/blopker/codebook/releases/download/${CODEBOOK_VERSION}/${CODEBOOK_ARCHIVE}" \
            -o "$CODEBOOK_ARCHIVE_PATH"

        if command -v sha256sum >/dev/null 2>&1; then
            echo "$CODEBOOK_SHA256  $CODEBOOK_ARCHIVE_PATH" | sha256sum -c -
        elif command -v shasum >/dev/null 2>&1; then
            echo "$CODEBOOK_SHA256  $CODEBOOK_ARCHIVE_PATH" | shasum -a 256 -c -
        else
            echo "❌ A SHA-256 checksum tool is required to verify Codebook." >&2
            rm -rf "$TEMP_DIR"
            exit 1
        fi

        tar xzf "$CODEBOOK_ARCHIVE_PATH" -C "$TEMP_DIR"
        if [ ! -x "$TEMP_DIR/codebook-lsp" ]; then
            echo "❌ Codebook archive does not contain an executable codebook-lsp." >&2
            rm -rf "$TEMP_DIR"
            exit 1
        fi
        cp "$TEMP_DIR/codebook-lsp" "$HOME/.local/bin/codebook-lsp"
        chmod +x "$HOME/.local/bin/codebook-lsp"
        rm -rf "$TEMP_DIR"
        echo "✅ Codebook LSP installed successfully."
    fi
fi

# 8. Install ghq CLI (portable release binary)
if ! command -v ghq >/dev/null 2>&1; then
    GHQ_ARCH="amd64"
    if [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
        GHQ_ARCH="arm64"
    fi
    echo "📦 Installing ghq CLI (${GHQ_ARCH})..."
    TEMP_DIR=$(mktemp -d)
    GHQ_VERSION="v1.7.1"
    if curl -fsSL "https://github.com/x-motemen/ghq/releases/download/${GHQ_VERSION}/ghq_linux_${GHQ_ARCH}.zip" -o "$TEMP_DIR/ghq.zip"; then
        unzip -q "$TEMP_DIR/ghq.zip" -d "$TEMP_DIR"
        mkdir -p "$HOME/.local/bin"
        find "$TEMP_DIR" -type f -name "ghq" -exec cp {} "$HOME/.local/bin/" \;
        chmod +x "$HOME/.local/bin/ghq"
        echo "✅ ghq CLI installed successfully."
    else
        echo "⚠️ Warning: Failed to install ghq CLI binary."
    fi
    rm -rf "$TEMP_DIR"
fi

# 9. Install Oh My Zsh and plugins (non-interactive)
if [ ! -d "$HOME/.oh-my-zsh" ]; then
    echo "🚀 Installing Oh My Zsh..."
    RUNZSH=no CHSH=no sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
fi

ZSH_CUSTOM="$HOME/.oh-my-zsh/custom"
mkdir -p "$ZSH_CUSTOM/themes" "$ZSH_CUSTOM/plugins"

# Install Powerlevel10k theme
if [ ! -d "$ZSH_CUSTOM/themes/powerlevel10k" ]; then
    echo "🎨 Installing Powerlevel10k theme..."
    git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "$ZSH_CUSTOM/themes/powerlevel10k"
fi

# Install zsh-autosuggestions plugin
if [ ! -d "$ZSH_CUSTOM/plugins/zsh-autosuggestions" ]; then
    echo "🔌 Installing zsh-autosuggestions plugin..."
    git clone https://github.com/zsh-users/zsh-autosuggestions "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
fi

# Install zsh-syntax-highlighting plugin
if [ ! -d "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting" ]; then
    echo "🔌 Installing zsh-syntax-highlighting plugin..."
    git clone https://github.com/zsh-users/zsh-syntax-highlighting.git "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting"
fi

fi

if [ "$SETUP_MODE" != "--install-only" ]; then

# 8. Copy configuration files (avoiding broken symlinks in transient containers)
echo "📋 Copying configuration files..."
mkdir -p "$HOME/.config"

# Copy configurations from repo to ~/.config
for dir in nvim zsh tmux; do
    if [ -d "$REPO_DIR/home/core/configs/$dir" ]; then
        rm -rf "$HOME/.config/$dir"
        cp -R "$REPO_DIR/home/core/configs/$dir" "$HOME/.config/$dir"
        echo "   Copied config: ~/.config/$dir <- $REPO_DIR/home/core/configs/$dir"
    fi
done

# Copy bin scripts to ~/.local/bin
if [ -d "$REPO_DIR/home/core/bin" ]; then
    mkdir -p "$HOME/.local/bin"
    cp -R "$REPO_DIR/home/core/bin"/* "$HOME/.local/bin/" 2>/dev/null || true
    chmod +x "$HOME/.local/bin"/* 2>/dev/null || true
    echo "   Copied bin scripts: ~/.local/bin <- $REPO_DIR/home/core/bin"
fi

# Copy files from repo/home/core/dotfiles to ~
if [ -d "$REPO_DIR/home/core/dotfiles" ]; then
    for file in "$REPO_DIR"/home/core/dotfiles/* "$REPO_DIR"/home/core/dotfiles/.*; do
        if [ -e "$file" ]; then
            basename_file=$(basename "$file")
            if [ "$basename_file" != "." ] && [ "$basename_file" != ".." ] && [ "$basename_file" != ".git" ] && [ "$basename_file" != "*" ]; then
                rm -rf "$HOME/$basename_file"
                cp -R "$file" "$HOME/$basename_file"
                echo "   Copied home: ~/$basename_file <- $file"
            fi
        fi
    done
fi

# 9. Configure Git safe directory for devcontainer
if command -v git >/dev/null 2>&1; then
    echo "⚙️ Configuring Git safe directory for devcontainer..."
    git config --global --add safe.directory "*" 2>/dev/null || true
fi

# 10. Bootstrap Neovim plugins
if command -v nvim >/dev/null 2>&1; then
    echo "⚡ Bootstrapping Neovim plugins (vim.pack)..."
    nvim --headless "+PackRevert" +qa || true
fi

fi

if [ "$SETUP_MODE" != "--sync-only" ]; then

# 11. Bootstrap Codex CLI if /codex-home is mounted
if [ "$IN_CONTAINER" -eq 1 ] && [ -d "/codex-home" ]; then
    export CODEX_HOME=/codex-home
    export CODEX_INSTALL_DIR="/codex-home/bin-$(uname -m)"
    export PATH="$CODEX_INSTALL_DIR:$PATH"

    if can_run_root; then
        $SUDO chown -R "$(id -u):$(id -g)" /codex-home 2>/dev/null || true
    fi
    chmod -R 777 /codex-home 2>/dev/null || true

    if ! command -v codex >/dev/null 2>&1; then
        echo "🤖 Bootstrapping Codex CLI in /codex-home..."
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh || echo "⚠️ Codex bootstrap failed."
        fi
    else
        echo "Cli Suscess"
    fi

    # Keep Codex's native TOML config in the persistent mount. Do not overwrite
    # an existing user config. Approval behavior remains at Codex's default.
    if [ ! -f "/codex-home/config.toml" ]; then
        cat << 'EOF' > /codex-home/config.toml 2>/dev/null || true
# The container is the isolation boundary for this installation.
sandbox_mode = "danger-full-access"
EOF
    fi
fi

# 12. Bootstrap Agy CLI if /agy-home is mounted
if [ "$IN_CONTAINER" -eq 1 ] && [ -d "/agy-home" ]; then
    export AGY_HOME=/agy-home
    export AGY_INSTALL_DIR="/agy-home/bin-$(uname -m)"
    export PATH="$AGY_INSTALL_DIR:$PATH"

    if can_run_root; then
        $SUDO chown -R "$(id -u):$(id -g)" /agy-home 2>/dev/null || true
    fi
    chmod -R 777 /agy-home 2>/dev/null || true

    mkdir -p "$AGY_INSTALL_DIR" "$HOME/.local/bin"

    if [ ! -f "$AGY_INSTALL_DIR/agy" ] && [ ! -f "$HOME/.local/bin/agy" ]; then
        echo "🤖 Bootstrapping Agy CLI in /agy-home..."
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL https://antigravity.google/cli/install.sh | bash -s -- -d "$AGY_INSTALL_DIR" || echo "⚠️ Agy bootstrap failed."
        fi
    fi

    # Ensure binary is stored in persistent mount (/agy-home)
    if [ -f "$HOME/.local/bin/agy" ] && [ ! -f "$AGY_INSTALL_DIR/agy" ]; then
        cp -f "$HOME/.local/bin/agy" "$AGY_INSTALL_DIR/agy"
    fi

    # Sync binary into ~/.local/bin
    if [ -f "$AGY_INSTALL_DIR/agy" ]; then
        cp -f "$AGY_INSTALL_DIR/agy" "$HOME/.local/bin/agy"
        chmod +x "$AGY_INSTALL_DIR/agy" "$HOME/.local/bin/agy" 2>/dev/null || true
    fi
fi

# Ensure user ownership and write permissions of HOME subdirectories
if can_run_root; then
    $SUDO chown -R "$(id -u):$(id -g)" "$HOME/.config" "$HOME/.local" 2>/dev/null || true

    # Export container AI env vars system-wide for sh/bash/zsh subshells
    $SUDO mkdir -p /etc/profile.d
    cat << 'EOF' | $SUDO tee /etc/profile.d/container_ai.sh >/dev/null
if [ -f /.dockerenv ] || [ -f /run/.containerenv ] || [ -n "${DEVCONTAINER:-}" ]; then
if [ -d "/codex-home" ]; then
    export CODEX_HOME=/codex-home
    export CODEX_INSTALL_DIR="/codex-home/bin-$(uname -m)"
    export PATH="$CODEX_INSTALL_DIR:$PATH"
    export CODEX_SANDBOX_MODE=danger-full-access
fi

if [ -d "/agy-home" ]; then
    export AGY_HOME=/agy-home
    export AGY_INSTALL_DIR="/agy-home/bin-$(uname -m)"
    export PATH="$AGY_INSTALL_DIR:$PATH"
    export AGY_SANDBOX=0
    export AGY_UNSANDBOXED=1
    export AGY_NO_SANDBOX=1
fi
fi
EOF
    $SUDO chmod +x /etc/profile.d/container_ai.sh 2>/dev/null || true
fi
chmod -R 755 "$HOME/.config" "$HOME/.local" 2>/dev/null || true

fi

echo "🎉 DevContainer Dotfiles Setup Complete!"
