#!/usr/bin/env bash
set -euo pipefail

DOTFILES_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
OS="$(uname -s)"
SKIP_PACKAGES=0
NO_CHSH=0

usage() {
  cat <<'EOF'
Usage: ./install.sh [options]

Installs terminal/shell tooling (Ghostty, Fish, Starship, Neovim, tmux, Jujutsu,
Herdr, herdr-spacionizer, Monaspace Neon Nerd Font, CLI tools) and symlinks all
dotfiles configs on macOS (Homebrew) or Arch/Omarchy Linux.

Options:
  --skip-packages   Only symlink configs and set up scripts (skip package installs)
  --no-chsh         Do not change the default login shell to Fish
  -h, --help        Show this help
EOF
}

while (($# > 0)); do
  case "$1" in
    --skip-packages) SKIP_PACKAGES=1 ;;
    --no-chsh)       NO_CHSH=1 ;;
    -h|--help)       usage; exit 0 ;;
    *)               echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
  shift
done

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }

link_file() {
  local src="$1"
  local dst="$2"
  mkdir -p "$(dirname -- "$dst")"
  if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then
    return 0
  fi
  if [[ -e "$dst" || -L "$dst" ]]; then
    local backup="${dst}.bak.$(date +%s)"
    mv "$dst" "$backup"
    warn "Backed up existing $dst -> $backup"
  fi
  ln -s "$src" "$dst"
  printf '  linked %s -> %s\n' "$dst" "$src"
}

install_packages_macos() {
  if ! command -v brew >/dev/null 2>&1; then
    if [[ -x /opt/homebrew/bin/brew ]]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
    elif [[ -x /usr/local/bin/brew ]]; then
      eval "$(/usr/local/bin/brew shellenv)"
    else
      info "Installing Homebrew..."
      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
      if [[ -x /opt/homebrew/bin/brew ]]; then
        eval "$(/opt/homebrew/bin/brew shellenv)"
      elif [[ -x /usr/local/bin/brew ]]; then
        eval "$(/usr/local/bin/brew shellenv)"
      fi
    fi
  fi

  info "Installing CLI packages via Homebrew..."
  brew install \
    fish \
    starship \
    neovim \
    tmux \
    jj \
    git \
    ripgrep \
    fd \
    fzf \
    jq \
    zoxide \
    lsd \
    bat \
    mise

  info "Installing Ghostty and Monaspace Neon Nerd Font via Homebrew Cask..."
  brew install --cask ghostty font-monaspice-nerd-font
}

install_packages_arch() {
  info "Installing packages via pacman..."
  sudo pacman -S --noconfirm --needed \
    ghostty \
    fish \
    starship \
    neovim \
    tmux \
    jujutsu \
    git \
    ripgrep \
    fd \
    fzf \
    jq \
    zoxide \
    lsd \
    bat

  if ! fc-list : family 2>/dev/null | grep -qi "MonaspiceNe"; then
    sudo pacman -S --noconfirm --needed otf-monaspace-nerd || \
      warn "Install Monaspace Neon Nerd Font manually if otf-monaspace-nerd is unavailable."
  fi
}

install_herdr() {
  if ! command -v herdr >/dev/null 2>&1 && [[ ! -x "$HOME/.local/bin/herdr" ]]; then
    info "Installing Herdr..."
    curl -fsSL https://herdr.dev/install.sh | sh
  else
    info "Herdr already installed ($(command -v herdr || echo "$HOME/.local/bin/herdr"))"
  fi

  local spacionizer_dir="$HOME/projects/herdr-spacionizer"
  if [[ ! -d "$spacionizer_dir/.git" ]]; then
    info "Cloning herdr-spacionizer..."
    mkdir -p "$HOME/projects"
    if ! git clone git@github.com:ItsChoudhry/herdr-spacionizer.git "$spacionizer_dir" 2>/dev/null; then
      git clone https://github.com/ItsChoudhry/herdr-spacionizer.git "$spacionizer_dir"
    fi
  else
    info "herdr-spacionizer already cloned at $spacionizer_dir"
  fi
  chmod +x "$spacionizer_dir/herdr-spacionizer"
  link_file "$spacionizer_dir/herdr-spacionizer" "$HOME/.local/bin/herdr-spacionizer"
}

setup_submodules() {
  if [[ -f "$DOTFILES_DIR/.gitmodules" ]]; then
    info "Initializing git submodules (nvim)..."
    git -C "$DOTFILES_DIR" submodule update --init --recursive
  fi
}

symlink_configs() {
  info "Symlinking configs from $DOTFILES_DIR..."

  chmod +x "$DOTFILES_DIR/tmux-sessionizer" "$DOTFILES_DIR/scripts/agy-tmux-notify.py"

  # Cross-platform configs
  link_file "$DOTFILES_DIR/.config/ghostty/config" "$HOME/.config/ghostty/config"
  link_file "$DOTFILES_DIR/.config/fish/config.fish" "$HOME/.config/fish/config.fish"
  link_file "$DOTFILES_DIR/.config/starship.toml" "$HOME/.config/starship.toml"
  link_file "$DOTFILES_DIR/.config/herdr/config.toml" "$HOME/.config/herdr/config.toml"
  link_file "$DOTFILES_DIR/.config/herdr-spacionizer/search-paths" "$HOME/.config/herdr-spacionizer/search-paths"
  link_file "$DOTFILES_DIR/.config/nvim" "$HOME/.config/nvim"
  link_file "$DOTFILES_DIR/.tmux.conf" "$HOME/.tmux.conf"
  link_file "$DOTFILES_DIR/tmux-sessionizer" "$HOME/bin/tmux-sessionizer"
  link_file "$DOTFILES_DIR/scripts/agy-tmux-notify.py" "$HOME/.local/bin/agy-tmux-notify"
  link_file "$DOTFILES_DIR/.gemini/config/hooks.json" "$HOME/.gemini/config/hooks.json"

  case "$OS" in
    Darwin)
      local fish_bin
      fish_bin="$(command -v fish || echo /opt/homebrew/bin/fish)"
      if [[ "$fish_bin" == "/opt/homebrew/bin/fish" ]]; then
        link_file "$DOTFILES_DIR/.config/ghostty/macos.conf" "$HOME/.config/ghostty/platform.conf"
      else
        # Intel Mac or custom Homebrew prefix: generate local platform.conf with the real fish path
        mkdir -p "$HOME/.config/ghostty"
        sed "s|/opt/homebrew/bin/fish|$fish_bin|g" \
          "$DOTFILES_DIR/.config/ghostty/macos.conf" > "$HOME/.config/ghostty/platform.conf"
        printf '  wrote %s (using %s)\n' "$HOME/.config/ghostty/platform.conf" "$fish_bin"
      fi

      local mac_ghostty_cfg="$HOME/Library/Application Support/com.mitchellh.ghostty/config"
      if [[ -f "$mac_ghostty_cfg" && ! -L "$mac_ghostty_cfg" ]]; then
        warn "Found $mac_ghostty_cfg — Ghostty loads it after ~/.config/ghostty/config and it may override settings."
      fi
      ;;
    Linux)
      link_file "$DOTFILES_DIR/.config/ghostty/linux.conf" "$HOME/.config/ghostty/platform.conf"
      if [[ -d "$HOME/.config/hypr" ]]; then
        link_file "$DOTFILES_DIR/.config/hypr/bindings.lua" "$HOME/.config/hypr/bindings.lua"
        link_file "$DOTFILES_DIR/.config/hypr/input.lua" "$HOME/.config/hypr/input.lua"
      fi
      if [[ -d "$HOME/.config/omarchy" ]]; then
        link_file "$DOTFILES_DIR/.config/omarchy/shell.json" "$HOME/.config/omarchy/shell.json"
      fi
      if command -v omarchy >/dev/null 2>&1; then
        omarchy default terminal ghostty || true
      fi
      ;;
  esac
}

set_default_shell() {
  (( NO_CHSH )) && return 0

  local fish_bin
  fish_bin="$(command -v fish || true)"
  if [[ -z "$fish_bin" ]]; then
    warn "fish not found on PATH; skipping chsh."
    return 0
  fi

  if [[ "${SHELL:-}" == "$fish_bin" ]]; then
    info "Default shell is already $fish_bin"
    return 0
  fi

  if ! grep -qxF "$fish_bin" /etc/shells 2>/dev/null; then
    info "Adding $fish_bin to /etc/shells (requires sudo)..."
    if ! printf '%s\n' "$fish_bin" | sudo tee -a /etc/shells >/dev/null; then
      warn "Could not update /etc/shells (Ghostty will still launch $fish_bin via platform.conf)."
      return 0
    fi
  fi

  info "Setting default login shell to $fish_bin..."
  if ! chsh -s "$fish_bin"; then
    warn "chsh failed (common on MDM-managed MacBooks). Ghostty will still launch $fish_bin via platform.conf."
  fi
}

main() {
  info "Detected OS: $OS"

  if (( ! SKIP_PACKAGES )); then
    case "$OS" in
      Darwin) install_packages_macos ;;
      Linux)
        if command -v pacman >/dev/null 2>&1; then
          install_packages_arch
        else
          warn "Unsupported Linux package manager; install packages manually or re-run with --skip-packages."
        fi
        ;;
      *)
        warn "Unsupported OS ($OS); skipping package installation."
        ;;
    esac
    install_herdr
  fi

  setup_submodules
  symlink_configs
  set_default_shell

  info "Done! Open Ghostty to start using Fish + Starship + Kanagawa Dragon + Monaspace Neon."
}

main "$@"
