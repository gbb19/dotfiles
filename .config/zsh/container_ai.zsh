# AI CLI Container Environment (Codex & AGY)
# This file is sourced ONLY when running inside a container environment.

if [[ -f /.dockerenv || -n "$DEVCONTAINER" || -d "/codex-home" || -d "/agy-home" ]]; then

  # Codex CLI Container Configuration
  if [[ -d "/codex-home" ]]; then
    export CODEX_HOME=/codex-home
    export CODEX_INSTALL_DIR="/codex-home/bin-$(uname -m)"
    export PATH="$CODEX_INSTALL_DIR:$PATH"
    export CODEX_SANDBOX=0
    export CODEX_DISABLE_SANDBOX=1
  fi

  # AGY CLI Container Configuration
  if [[ -d "/agy-home" ]]; then
    export AGY_HOME=/agy-home
    export AGY_INSTALL_DIR="/agy-home/bin-$(uname -m)"
    export PATH="$AGY_INSTALL_DIR:$PATH"
    export AGY_SANDBOX=0
  fi

fi
