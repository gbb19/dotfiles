# Enable 256 color and true color support in terminal
if [[ "$TERM" == "xterm" || "$TERM" == "screen" || "$TERM" == "linux" ]]; then
  export TERM="xterm-256color"
fi
export COLORTERM="truecolor"

export EDITOR=nvim
# Environment variables
export PATH="$HOME/.local/bin:$HOME/.devcontainers/bin:$PATH"

# Go
if command -v go >/dev/null 2>&1; then
  export GOPATH="${GOPATH:-$HOME/Tools/go}"
  export PATH="$PATH:/usr/local/go/bin:$(go env GOBIN 2>/dev/null):$GOPATH/bin"
fi

# Oh My Zsh directory
export ZSH="$HOME/.oh-my-zsh"

# Android SDK
if [[ -d "$HOME/Android/Sdk" ]]; then
  export ANDROID_SDK_ROOT="$HOME/Android/Sdk"
  export PATH="$PATH:$ANDROID_SDK_ROOT/platform-tools:$ANDROID_SDK_ROOT/cmdline-tools/latest/bin"
fi

# LM Studio
[[ -d "$HOME/.lmstudio/bin" ]] && export PATH="$PATH:$HOME/.lmstudio/bin"

# Cargo / Rust
[[ -f "$HOME/.cargo/env" ]] && . "$HOME/.cargo/env"

# Volta
if [[ -d "$HOME/.volta" ]]; then
  export VOLTA_HOME="$HOME/.volta"
  export PATH="$VOLTA_HOME/bin:$PATH"
fi

# SDKMAN
if [[ -d "$HOME/.sdkman" ]]; then
  export SDKMAN_DIR="$HOME/.sdkman"
  [[ -s "$HOME/.sdkman/bin/sdkman-init.sh" ]] && source "$HOME/.sdkman/bin/sdkman-init.sh"
fi

# GPG
export GPG_TTY=$TTY
