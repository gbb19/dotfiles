# Direnv initialization
# Hook direnv into zsh shell
if command -v direnv &>/dev/null; then
  eval "$(direnv hook zsh)"
fi
