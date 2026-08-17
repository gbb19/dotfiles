# AI CLI Container Environment (Codex & AGY)
# This file is sourced ONLY when running inside a container environment.

if [[ -f /.dockerenv || -f /run/.containerenv || -n "$DEVCONTAINER" ]]; then

  # Codex CLI Container Configuration
  if [[ -d "/codex-home" ]]; then
    export CODEX_HOME=/codex-home
    export CODEX_INSTALL_DIR="/codex-home/bin-$(uname -m)"
    export PATH="$CODEX_INSTALL_DIR:$PATH"

    # The container is already the isolation boundary. Keep Codex prompts and
    # approval behavior at their normal defaults; only disable its sandbox.
  fi

  # AGY CLI Container Configuration
  if [[ -d "/agy-home" ]]; then
    export AGY_HOME=/agy-home
    export AGY_INSTALL_DIR="/agy-home/bin-$(uname -m)"
    export PATH="$AGY_INSTALL_DIR:$PATH"

    # Disable inner sandbox inside container
    export AGY_SANDBOX=0
    export AGY_UNSANDBOXED=1
    export AGY_NO_SANDBOX=1

  fi

fi
