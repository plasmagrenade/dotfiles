#!/usr/bin/env bash
#
# Set up a new Mac. Safe to re-run: every step checks whether it's already done.
# Run as your normal user (NOT with sudo): `./fresh.sh`

set -u

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DOTFILES" || exit 1

if [[ "$EUID" -eq 0 ]]; then
  echo "Don't run this with sudo — run it as your normal user. It will ask for your password once." >&2
  exit 1
fi

echo "Setting up your Mac..."

###############################################################################
# sudo: ask once, keep it alive for the whole run                             #
###############################################################################

sudo -v || exit 1

# Longer sudo timeout, shared across terminals/background jobs (instead of per-tty),
# so long-running steps (brew casks, .macos) don't re-prompt.
SUDOERS_FILE=/etc/sudoers.d/timestamp
if [[ ! -f "$SUDOERS_FILE" ]]; then
  tmp="$(mktemp)"
  printf 'Defaults timestamp_timeout=5\nDefaults timestamp_type=global\n' > "$tmp"
  if sudo visudo -cf "$tmp" >/dev/null; then
    sudo install -m 0440 -o root -g wheel "$tmp" "$SUDOERS_FILE"
    echo "Installed $SUDOERS_FILE"
  fi
  rm -f "$tmp"
fi

# Keep-alive in case a step runs longer than the timeout. Killed on exit so it
# doesn't linger as a background job.
while true; do sudo -n true; sleep 60; kill -0 "$$" 2>/dev/null || exit; done 2>/dev/null &
SUDO_KEEPALIVE_PID=$!
trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null' EXIT

###############################################################################
# Xcode Command Line Tools (needed for git, before anything else)             #
###############################################################################

if ! xcode-select -p &>/dev/null; then
  echo "Installing Xcode Command Line Tools (finish the GUI prompt)..."
  xcode-select --install
  until xcode-select -p &>/dev/null; do sleep 5; done
fi

###############################################################################
# Machine info + git                                                          #
###############################################################################

[[ -f ./scripts/info.sh ]] || cp ./info.template ./scripts/info.sh
. ./scripts/info.sh
if [[ -z "${GIT_NAME:-}" || -z "${GIT_EMAIL:-}" || -z "${MY_HOSTNAME:-}" ]]; then
  "${EDITOR:-vi}" ./scripts/info.sh
  . ./scripts/info.sh
fi

. ./scripts/git.sh

###############################################################################
# Oh My Zsh                                                                   #
###############################################################################

if [[ ! -d "$HOME/.oh-my-zsh" ]]; then
  # RUNZSH=no: otherwise the installer exec's a new zsh and this script stops here.
  # KEEP_ZSHRC=yes: don't clobber .zshrc (we symlink ours below anyway).
  RUNZSH=no KEEP_ZSHRC=yes CHSH=no \
    sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/HEAD/tools/install.sh)"
fi

theme_src="$DOTFILES/configs/.oh-my-zsh/themes/cbr.zsh-theme"
theme_dest="$HOME/.oh-my-zsh/themes/cbr.zsh-theme"
ln -sfn "$theme_src" "$theme_dest"
echo "Linked $theme_src → $theme_dest"

# zsh plugins vendored as submodules (ZSH_CUSTOM points at this repo)
git -C "$DOTFILES" submodule update --init --recursive

###############################################################################
# Homebrew                                                                    #
###############################################################################

if [[ ! -x /opt/homebrew/bin/brew ]]; then
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi
grep -qs 'brew shellenv' "$HOME/.zprofile" || echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> "$HOME/.zprofile"
eval "$(/opt/homebrew/bin/brew shellenv)"

###############################################################################
# Symlink configs                                                             #
###############################################################################

bash ./scripts/replace.sh

###############################################################################
# Brew bundle                                                                 #
###############################################################################

brew update

# Homebrew refuses to load formulae/casks from third-party taps until they're
# explicitly trusted, so tap + trust them before `brew bundle`.
for tap in FelixKratz/formulae nikitabobko/tap; do
  brew tap "$tap"
  brew trust --tap "$tap"
done

COMMON="Brewfile.common"
WORK="Brewfile.work"
PERSONAL="Brewfile.personal"

for f in "$COMMON" "$WORK" "$PERSONAL"; do
  [[ -f "$f" ]] || echo "Warning: $f not found in $(pwd)"
done

echo "Select mode:"
echo "  1) Personal"
echo "  2) Work"

choice=""
while [[ -z "$choice" ]]; do
  read -rp "Enter your choice: " input
  case "${input:-}" in
    1) choice="personal";;
    2) choice="work";;
    *) echo "Invalid selection. Please enter 1 or 2.";;
  esac
done

echo "Running 'brew bundle' for common packages..."
brew bundle --file="$COMMON"
if [[ "$choice" == "work" ]]; then
  echo "Running 'brew bundle' for WORK packages..."
  brew bundle --file="$WORK"
else
  echo "Running 'brew bundle' for PERSONAL packages..."
  brew bundle --file="$PERSONAL"
fi

###############################################################################
# Editors                                                                     #
###############################################################################

# Vim: install vim-plug plugins from .vimrc
vim -E -s -u "$HOME/.vimrc" +PlugInstall +qall || true

# Neovim: install LazyVim plugins headlessly
if command -v nvim &>/dev/null; then
  nvim --headless "+Lazy! sync" +qa || true
fi

# VS Code keybindings
VSCODE_DIR="$HOME/Library/Application Support/Code/User"
mkdir -p "$VSCODE_DIR"
cat > "$VSCODE_DIR/keybindings.json" <<'EOF'
[
  {
    "key": "ctrl+tab",
    "command": "workbench.action.nextEditor"
  },
  {
    "key": "ctrl+shift+tab",
    "command": "workbench.action.previousEditor"
  }
]
EOF

###############################################################################
# Other tooling                                                               #
###############################################################################

[[ -d "$HOME/.rvm" ]] || curl -sSL https://get.rvm.io | bash

# tmux plugin manager + plugins
if [[ ! -d "$HOME/.tmux/plugins/tpm" ]]; then
  git clone https://github.com/tmux-plugins/tpm "$HOME/.tmux/plugins/tpm"
fi
"$HOME/.tmux/plugins/tpm/bin/install_plugins" || true

mkdir -p "$HOME/code/junk" "$HOME/media/tv" "$HOME/media/movies"

###############################################################################
# macOS preferences — last, since it restarts Finder/Dock/etc.                #
###############################################################################

# Run as a child process as *this* user (not root, not sourced) so `defaults write`
# lands in your preferences.
bash ./.macos
