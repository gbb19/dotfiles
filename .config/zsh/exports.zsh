# Keep PATH entries unique in Zsh
typeset -U path PATH

# Enable 256 color and true color support in terminal
if [[ "$TERM" == "xterm" || "$TERM" == "screen" || "$TERM" == "linux" ]]; then
  export TERM="xterm-256color"
fi
export COLORTERM="truecolor"

export EDITOR=nvim
# Environment variables
export PATH=$PATH:/usr/local/go/bin
export GOPATH="$HOME/Tools/go"
export PATH="$PATH:$(go env GOBIN):$(go env GOPATH)/bin"
export PATH="$HOME/.local/bin:$PATH" # Local bin path
export PATH="$HOME/.devcontainers/bin:$PATH" # Devcontainer CLI path

# Codex CLI container setup (active inside devcontainer when /codex-home is mounted)
if [[ -d "/codex-home" ]]; then
  export CODEX_HOME=/codex-home
  export CODEX_INSTALL_DIR="/codex-home/bin-$(uname -m)"
  export PATH="$CODEX_INSTALL_DIR:$PATH"
fi

# Agy CLI container setup (active inside devcontainer when /agy-home is mounted)
if [[ -d "/agy-home" ]]; then
  export AGY_HOME=/agy-home
  export AGY_INSTALL_DIR="/agy-home/bin-$(uname -m)"
  export PATH="$AGY_INSTALL_DIR:$PATH"
fi

# Oh My Zsh directory
export ZSH="$HOME/.oh-my-zsh"

# Android
export ANDROID_SDK_ROOT=$HOME/Android/Sdk
export PATH=$PATH:$ANDROID_SDK_ROOT/platform-tools
export PATH=$PATH:$ANDROID_SDK_ROOT/cmdline-tools/latest/bin

export LM_STUDIO=$HOME/.lmstudio/bin
export PATH=$PATH:$LM_STUDIO

# cargo
. "$HOME/.cargo/env"

# volta
export VOLTA_HOME="$HOME/.volta"
export PATH="$VOLTA_HOME/bin:$PATH"

# SDK
#THIS MUST BE AT THE END OF THE FILE FOR SDKMAN TO WORK!!!
export SDKMAN_DIR="$HOME/.sdkman"
[[ -s "$HOME/.sdkman/bin/sdkman-init.sh" ]] && source "$HOME/.sdkman/bin/sdkman-init.sh"

# GPG
export GPG_TTY=$TTY
