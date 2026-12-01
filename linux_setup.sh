#!/bin/bash
#
# Arch Linux (Omarchy) bootstrap, the counterpart of mac_setup.sh.
# Safe to re-run; steps are idempotent where possible.
#
# Packages come from arch-packages.txt (pacman) and aur-packages.txt (yay).
# Before linking, any existing file rcup would replace is moved to
# ~/.dotfiles-backup/<timestamp>/, keeping its path relative to $HOME.
#
# Options:
#   --no-chsh   skip switching the login shell and Foot to zsh

set -euo pipefail

change_shell=1
for arg in "$@"; do
  case "$arg" in
    --no-chsh) change_shell=0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

# Use sudo when a terminal can prompt for the password, pkexec otherwise.
if [ -t 0 ]; then
  as_root=(sudo)
else
  as_root=(pkexec)
fi

# Keep ~/.dotfiles as the stable entry point, even if this checkout lives
# elsewhere. Existing checkouts are migrated separately, never overwritten.
dotfiles_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
if [ -e "$HOME/.dotfiles" ] || [ -L "$HOME/.dotfiles" ]; then
  if [ "$(cd "$HOME/.dotfiles" && pwd -P)" != "$dotfiles_dir" ]; then
    echo "~/.dotfiles points to another checkout; preserve and migrate it first." >&2
    exit 1
  fi
else
  ln -s "$dotfiles_dir" "$HOME/.dotfiles"
fi

read_packages() {
  sed -e 's/#.*//' -e 's/[[:space:]]//g' "$1" | grep -v '^$'
}

# ----------------------------------------------------------------------
# Packages (pacman + AUR)
# ----------------------------------------------------------------------
mapfile -t pacman_packages < <(read_packages "$dotfiles_dir/arch-packages.txt")
"${as_root[@]}" pacman -S --needed --noconfirm "${pacman_packages[@]}"

if ! command -v yay >/dev/null 2>&1; then
  echo "yay is required for AUR packages (Omarchy ships it)." >&2
  exit 1
fi
mapfile -t aur_packages < <(read_packages "$dotfiles_dir/aur-packages.txt")
yay -S --needed --noconfirm --sudo "${as_root[0]}" "${aur_packages[@]}"

# ----------------------------------------------------------------------
# Back up files rcup would replace
# ----------------------------------------------------------------------
backup_dir="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"

backup() {
  local target="$1"
  local relative="${target#"$HOME"/}"
  mkdir -p "$backup_dir/$(dirname "$relative")"
  mv "$target" "$backup_dir/$relative"
  echo "backed up ~/$relative"
}

# Omarchy's Neovim (LazyVim) config would mix with the dotfiles' Lua modules
# if linked file by file, so move the whole tree and its plugin state aside.
if [ -d "$HOME/.config/nvim" ] && \
   [ "$(readlink -f "$HOME/.config/nvim/init.lua" 2>/dev/null)" != "$dotfiles_dir/config/nvim/init.lua" ]; then
  backup "$HOME/.config/nvim"
  for dir in "$HOME/.local/share/nvim" "$HOME/.local/state/nvim" "$HOME/.cache/nvim"; do
    [ -e "$dir" ] && backup "$dir"
  done
fi

# tmux reads ~/.tmux.conf or ~/.config/tmux/tmux.conf; keep only the shared one.
if [ -f "$HOME/.config/tmux/tmux.conf" ] && [ ! -L "$HOME/.config/tmux/tmux.conf" ]; then
  backup "$HOME/.config/tmux/tmux.conf"
fi

# Every other destination rcup manages: move real files out of the way.
while IFS=: read -r dest _src; do
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    backup "$dest"
  fi
done < <(RCRC="$dotfiles_dir/rcrc" lsrc -d "$HOME/.dotfiles")

# ----------------------------------------------------------------------
# Dotfiles (rcm) — do this before mise so ~/.config/mise/config.toml exists
# ----------------------------------------------------------------------
# rcrc links the pinned Antigen script to ~/antigen.zsh (no leading dot).
RCRC="$dotfiles_dir/rcrc" rcup -v -d "$HOME/.dotfiles"

# ----------------------------------------------------------------------
# mise — manages ruby, node, python versions
# ----------------------------------------------------------------------
# Omarchy ships mise as mise-bin, which conflicts with the mise package, so
# install it only when no mise is present. The helper scripts default to
# ~/.local/bin/mise (the mac install path), so point them at this one.
if ! command -v mise >/dev/null 2>&1; then
  "${as_root[@]}" pacman -S --needed --noconfirm mise
fi
MISE="$(command -v mise)"
export MISE

"$MISE" -C "$HOME" install

# Provision TypeScript LSP and Corepack in the default Node installation.
"$dotfiles_dir/bin/install-node-tools"

# Ensure ruby-lsp exists in every ruby already installed.
"$dotfiles_dir/bin/install-ruby-lsp"

# ----------------------------------------------------------------------
# Shell / editor plugin managers
# ----------------------------------------------------------------------
# tpm (tmux plugins)
if [ ! -d "$HOME/.tmux/plugins/tpm" ]; then
  git clone https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"
fi
"$HOME/.tmux/plugins/tpm/bin/install_plugins"

# Antigen installs the zshrc bundles on first zsh start.
zsh -ic exit

# lazy.nvim installs missing plugins from the shared lockfile.
nvim --headless "+Lazy! restore" +qa

# ----------------------------------------------------------------------
# Login shell and Foot
# ----------------------------------------------------------------------
zsh_path="$(command -v zsh)"
current_shell="$(getent passwd "$USER" | cut -d: -f7)"
if [ "$change_shell" = 1 ] && [ "$current_shell" != "$zsh_path" ]; then
  "${as_root[@]}" chsh -s "$zsh_path" "$USER"
  echo "Login shell changed to $zsh_path; log out and back in to use it."
fi

# Foot prefers the inherited SHELL over the account's login shell. Set
# its shell explicitly so new windows work even in the current desktop session.
if [ "$change_shell" = 1 ] && command -v foot >/dev/null 2>&1; then
  foot_config="${XDG_CONFIG_HOME:-$HOME/.config}/foot/foot.ini"
  foot_shell_setting="$(printf '[main]\nshell=%s\n' "$zsh_path")"
  if [ ! -f "$foot_config" ] || [ "$(tail -n 2 "$foot_config")" != "$foot_shell_setting" ]; then
    mkdir -p "$(dirname "$foot_config")"
    if [ -f "$foot_config" ]; then
      # Keep a unique copy, including on setups repeated within one second.
      foot_backup_dir="$(mktemp -d "$(dirname "$foot_config")/foot-backup.XXXXXX")"
      cp -p "$foot_config" "$foot_backup_dir/foot.ini"
      echo "Backed up Foot configuration to $foot_backup_dir/foot.ini"
    fi
    # Put this after any existing includes so they cannot override it.
    printf '\n%s\n' "$foot_shell_setting" >> "$foot_config"
    echo "New Foot windows will use $zsh_path."
  fi
fi

if [ -d "$backup_dir" ]; then
  echo "Replaced files were moved to $backup_dir"
fi
