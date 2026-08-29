# Oh My Zsh and Powerlevel10k configuration
export ZSH="$HOME/.oh-my-zsh"

# Set Zsh theme
ZSH_THEME="powerlevel10k/powerlevel10k"

# Define Oh My Zsh plugins
plugins=(git zsh-syntax-highlighting zsh-autosuggestions)

# Source Oh My Zsh
if [[ -f "$ZSH/oh-my-zsh.sh" ]]; then
  source "$ZSH/oh-my-zsh.sh"
fi

# Source Powerlevel10k configuration
if [[ -f "$HOME/.p10k.zsh" ]]; then
  source "$HOME/.p10k.zsh"
fi
