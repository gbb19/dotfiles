{ config, pkgs, inputs, ... }:

{
  home.username = "onez";
  home.homeDirectory = "/home/onez";
  home.stateVersion = "26.05";

  # Common CLI Tools & Development Packages
  home.packages = with pkgs; [
    # Search & Inspection
    ripgrep
    fd
    fzf
    jq
    tree
    bat
    delta
    hurl
    zoxide
    fastfetch
    htop
    openssl

    # Editors & Toolchains
    neovim
    gcc
    gnumake
    tree-sitter
    codebook
    pandoc
    ghq
    python3
    opencode

    # Git utilities
    lazygit
    git-town
    gh
    devcontainer

    # Network & Utilities
    unzip
    zip
    rsync
    curl
    gnupg
    tmux
    zsh

    postgresql


    # Zsh Theme, Plugins & Fonts
    oh-my-zsh
    zsh-powerlevel10k
    zsh-autosuggestions
    zsh-syntax-highlighting
    nerd-fonts.meslo-lg
  ];

  # Symlink XDG configurations (~/.config/...)
  # vim.pack writes its tracked lockfile; keep Neovim on the writable checkout.
  xdg.configFile."nvim".source = config.lib.file.mkOutOfStoreSymlink
    "${config.home.homeDirectory}/Repos/github.com/gbb19/dotfiles/home/core/configs/nvim";
  xdg.configFile."tmux".source = ./configs/tmux;
  xdg.configFile."zsh".source = ./configs/zsh;
  xdg.configFile."kitty".source = ./configs/kitty;
  xdg.configFile."vscode".source = ./configs/vscode;
  xdg.configFile."zed".source = ./configs/zed;

  # Symlink Home dotfiles (~/...)
  home.file.".editorconfig".source = ./dotfiles/.editorconfig;
  home.file.".gitconfig".source = ./dotfiles/.gitconfig;
  home.file.".gitignore_global".source = ./dotfiles/.gitignore_global;
  home.file.".ideavimrc".source = ./dotfiles/.ideavimrc;
  home.file.".p10k.zsh".source = ./dotfiles/.p10k.zsh;
  home.file.".visidatarc".source = ./dotfiles/.visidatarc;
  home.file.".zshrc".source = ./dotfiles/.zshrc;

  # Symlink Custom Binaries & Scripts (~/.local/bin/...)
  home.file.".local/bin/clip" = {
    source = ./bin/clip;
    executable = true;
  };

  # Declarative Oh My Zsh, Powerlevel10k & Plugins setup via Nix
  home.file.".oh-my-zsh/oh-my-zsh.sh".source = "${pkgs.oh-my-zsh}/share/oh-my-zsh/oh-my-zsh.sh";
  home.file.".oh-my-zsh/lib".source = "${pkgs.oh-my-zsh}/share/oh-my-zsh/lib";
  home.file.".oh-my-zsh/plugins".source = "${pkgs.oh-my-zsh}/share/oh-my-zsh/plugins";
  home.file.".oh-my-zsh/templates".source = "${pkgs.oh-my-zsh}/share/oh-my-zsh/templates";
  home.file.".oh-my-zsh/custom/themes/powerlevel10k".source = "${pkgs.zsh-powerlevel10k}/share/zsh-powerlevel10k";
  home.file.".oh-my-zsh/custom/plugins/zsh-autosuggestions".source = "${pkgs.zsh-autosuggestions}/share/zsh-autosuggestions";
  home.file.".oh-my-zsh/custom/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh".source = "${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh";
  home.file.".oh-my-zsh/custom/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.plugin.zsh".source = "${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh";
  home.file.".oh-my-zsh/custom/plugins/zsh-syntax-highlighting/highlighters".source = "${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/highlighters";

  # Direnv & Nix-Direnv Integration
  programs.direnv = {
    enable = true;
    enableZshIntegration = true;
    nix-direnv.enable = true;
    config = {
      global = {
        hide_env_diff = true;
      };
    };
  };
}
