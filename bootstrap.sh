#!/usr/bin/env zsh
set -e

DOTFILES_DIR="$(cd "$(dirname "$0")" && pwd)"
BACKUP_DIR="$HOME/.dotfiles-backup/$(date +%Y-%m-%d-%H%M%S)"

echo "🚀 Rikerizing dotfiles from $DOTFILES_DIR"

# Ensure stow is installed
if ! command -v stow &> /dev/null; then
    echo "Installing stow via Homebrew..."
    brew install stow
fi

# Ensure ~/.config exists (for starship.toml)
mkdir -p "$HOME/.config"

# Ensure ~/.config/mise exists as a real directory, so stow links only
# config.toml and the untracked config.local.toml never lands in the repo
mkdir -p "$HOME/.config/mise"

# Ensure ~/.ssh exists as a real directory, so stow links the files inside it
# instead of folding the whole directory into the repo
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"

# A real (non-symlink) ~/.ssh/config is this machine's own hosts. Move it to
# the untracked ~/.ssh/config.local — which the stowed config includes —
# rather than letting stow --adopt overwrite the repo's copy with it.
if [[ -f "$HOME/.ssh/config" && ! -L "$HOME/.ssh/config" ]]; then
    if [[ -e "$HOME/.ssh/config.local" ]]; then
        echo "✗ ~/.ssh/config is a real file but ~/.ssh/config.local already exists." >&2
        echo "  Merge them by hand, then re-run." >&2
        exit 1
    fi
    mv "$HOME/.ssh/config" "$HOME/.ssh/config.local"
    echo "🔐 Moved existing ~/.ssh/config → ~/.ssh/config.local (untracked, still loaded)"
fi

# --- MACHINE PROFILE ---
# Role tags (e.g. "laptop personal") decide which Brewfile.<tag>, shell,
# git, and ssh layers apply here. Untracked; asked once per machine.
source "$DOTFILES_DIR/lib/profile.zsh"
profile_load
echo "🏷  Profile: ${TAGS[*]}"

# --- BACKUP EXISTING DOTFILES ---
# Snapshot every file that stow is about to touch.
# If anything goes wrong, restore from ~/.dotfiles-backup/<timestamp>/

FILES_TO_BACKUP=(
    .zshrc .mix-aliases .mix-exports .mix-path .mix-tags .mix-extra
    .hushlogin .screenrc
    .gitconfig .global-gitignore
    .ssh/config
    .vimrc .gvimrc
    .wgetrc
    .config/starship.toml
    .config/mise/config.toml
    .p10k.zsh
)

echo ""
echo "📦 Backing up existing dotfiles to $BACKUP_DIR"
mkdir -p "$BACKUP_DIR/.config"
mkdir -p "$BACKUP_DIR/.vim"

for file in "${FILES_TO_BACKUP[@]}"; do
    if [[ -e "$HOME/$file" || -L "$HOME/$file" ]]; then
        # Preserve directory structure in backup
        mkdir -p "$BACKUP_DIR/$(dirname "$file")"
        cp -RP "$HOME/$file" "$BACKUP_DIR/$file" 2>/dev/null && \
            echo "  ✓ ~/$file"
    fi
done

# Backup .vim directory if it exists and isn't already a symlink
if [[ -d "$HOME/.vim" && ! -L "$HOME/.vim" ]]; then
    cp -RP "$HOME/.vim" "$BACKUP_DIR/.vim" 2>/dev/null && \
        echo "  ✓ ~/.vim/"
fi

# Backup ~/bin scripts if they exist
if [[ -d "$HOME/bin" && ! -L "$HOME/bin" ]]; then
    cp -RP "$HOME/bin" "$BACKUP_DIR/bin" 2>/dev/null && \
        echo "  ✓ ~/bin/"
fi

echo "  Backup complete."

# --- OH-MY-ZSH ---
# .zshrc sources ~/.oh-my-zsh/oh-my-zsh.sh, so a fresh machine needs it before
# the shell will load. --keep-zshrc stops the installer replacing the stowed file.
echo ""
echo "🐚 Checking Oh-My-Zsh..."
ZSH_DIR="${ZSH:-$HOME/.oh-my-zsh}"
if [[ -d "$ZSH_DIR" ]]; then
    echo "  ✓ Oh-My-Zsh already installed"
else
    echo "  Installing Oh-My-Zsh..."
    sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended --keep-zshrc
    echo "  ✓ Oh-My-Zsh installed"
fi

# Custom plugins listed in .zshrc that don't ship with Oh-My-Zsh
ZSH_CUSTOM_DIR="${ZSH_CUSTOM:-$ZSH_DIR/custom}"
if [[ -d "$ZSH_CUSTOM_DIR/plugins/zsh-autosuggestions" ]]; then
    echo "  ✓ zsh-autosuggestions already installed"
else
    echo "  Installing zsh-autosuggestions plugin..."
    git clone --depth 1 https://github.com/zsh-users/zsh-autosuggestions "$ZSH_CUSTOM_DIR/plugins/zsh-autosuggestions"
    echo "  ✓ zsh-autosuggestions installed"
fi

# --- FIGLET FONTS ---
echo ""
echo "🔤 Installing figlet fonts..."
if command -v figlet &> /dev/null; then
    FIGLET_FONTS_DIR=$(figlet -I 2 2>/dev/null || echo "/opt/homebrew/share/figlet/fonts")
    cp -v "$DOTFILES_DIR"/fonts/*.flf "$FIGLET_FONTS_DIR/" 2>/dev/null && echo "  ✓ figlet fonts installed" || echo "  ⚠ Could not install figlet fonts"
else
    echo "  ⚠ figlet not installed — skipping fonts (run: brew install figlet)"
fi

# --- STOW PACKAGES ---
echo ""
echo "🔗 Symlinking packages..."

PACKAGES=(shell git vim wget bin config ssh)

for pkg in "${PACKAGES[@]}"; do
    echo "  Stowing $pkg..."
    # --adopt moves existing target files INTO the package dir,
    # then stow creates symlinks. Safe for migration from rsync copies.
    stow --adopt -v -d "$DOTFILES_DIR" -t "$HOME" "$pkg" 2>/dev/null || true
    # Re-stow to ensure symlinks are correct
    stow -R -v -d "$DOTFILES_DIR" -t "$HOME" "$pkg"
done

# --- CLAUDE CONFIG (personal only) ---
# Claude Code settings, hooks, skills and project memory live in a separate
# private repo. Work machines run a different Claude account and must never
# get this — not even as a checkout — so it's gated on the personal tag and
# the clone only happens here.
if (( ${TAGS[(I)personal]} )); then
    echo ""
    echo "🫟 Claude config (personal)..."
    CLAUDE_DOTFILES="$HOME/.claude-dotfiles"
    CLAUDE_MEMORY=".claude/projects/-Users-michael-Sites-GiftHero-gifthero/memory"
    if [[ ! -d "$CLAUDE_DOTFILES/.git" ]]; then
        git clone git@github.com:radarseven/claude-dotfiles.git "$CLAUDE_DOTFILES"
    fi
    # Keep ~/.claude/skills a real dir: Anthropic's account-synced skills live
    # in ~/.claude/skills/synced and must not get folded into the repo.
    mkdir -p "$HOME/.claude/skills"
    # Anything real (not a symlink) at a stow target blocks stow. Move it to
    # the backup dir; nothing is deleted.
    for rel in .claude/settings.json .claude/hooks .claude/skills/bugherd "$CLAUDE_MEMORY"; do
        target="$HOME/$rel"
        if [[ -e "$target" && ! -L "$target" ]]; then
            if [[ "$rel" == "$CLAUDE_MEMORY" ]]; then
                # Carry memory files this machine wrote into the repo first.
                # -n never overwrites, so MEMORY.md needs a manual merge.
                cp -Rn "$target"/. "$CLAUDE_DOTFILES/claude/$rel/" 2>/dev/null || true
                echo "  ⚠ Local memory merged into the repo. Add this machine's lines from"
                echo "    $BACKUP_DIR/$rel/MEMORY.md to the repo's MEMORY.md, then commit."
            fi
            mkdir -p "$BACKUP_DIR/${rel:h}"
            mv "$target" "$BACKUP_DIR/$rel"
            echo "  ✓ moved ~/$rel to backup"
        fi
    done
    stow -R -v -d "$CLAUDE_DOTFILES" -t "$HOME" claude
    echo "  ✓ Claude config stowed from $CLAUDE_DOTFILES"
else
    echo ""
    echo "🫟 Claude config: skipped (not a personal machine)"
fi

# --- GIT TAG LAYERS ---
# git can't branch on the profile itself, so generate the include list that
# ~/.gitconfig pulls in. Regenerated every run; never committed.
GIT_TAGS_FILE="$(dirname "$DOTFILES_PROFILE")/gitconfig"
echo "# Generated by bootstrap.sh from $DOTFILES_PROFILE — do not edit" > "$GIT_TAGS_FILE"
for tag in "${TAGS[@]}"; do
    if [[ -f "$DOTFILES_DIR/git/.gitconfig.d/$tag" ]]; then
        printf '[include]\n\tpath = ~/.gitconfig.d/%s\n' "$tag" >> "$GIT_TAGS_FILE"
    fi
done

# --- RETIRED CHMOD-444 GUARD ---
# Older checkouts locked shell/.zshrc with git hooks (.githooks/, now gone).
# Drop the dangling hooksPath and make the file writable again.
if [[ "$(git -C "$DOTFILES_DIR" config --get core.hooksPath 2>/dev/null)" == ".githooks" ]]; then
    git -C "$DOTFILES_DIR" config --unset core.hooksPath
    echo "🪝 Removed the retired .githooks hooksPath"
fi
chmod 644 "$DOTFILES_DIR/shell/.zshrc" 2>/dev/null || true

# --- ZSHRC STUB ---
# ~/.zshrc is NOT stowed (see shell/.stow-local-ignore). It is an untracked
# one-line stub that sources the repo file, so tools that append to ~/.zshrc
# on every launch (Herd, Kiro, ...) write to the stub and never dirty the repo.
# An existing stub is left alone so those appended lines survive re-runs.
echo ""
echo "🐚 Checking ~/.zshrc stub..."
ZSHRC_TARGET="${DOTFILES_DIR/#$HOME/\$HOME}/shell/.zshrc"   # ~/.dotfiles → $HOME/.dotfiles
ZSHRC_SOURCE_LINE="source \"$ZSHRC_TARGET\""
if [[ -L "$HOME/.zshrc" ]]; then
    rm "$HOME/.zshrc"
    echo "  Replaced the old ~/.zshrc symlink with a stub"
elif [[ -f "$HOME/.zshrc" ]] && ! grep -qF "/shell/.zshrc" "$HOME/.zshrc"; then
    rm "$HOME/.zshrc"
    echo "  Replaced the existing ~/.zshrc with a stub (backup in $BACKUP_DIR)"
fi
if [[ -f "$HOME/.zshrc" ]]; then
    echo "  ✓ ~/.zshrc stub already in place"
else
    printf '%s\n\n' "$ZSHRC_SOURCE_LINE" > "$HOME/.zshrc"
    echo "  ✓ Wrote ~/.zshrc stub → ${ZSHRC_SOURCE_LINE#source }"
fi

echo ""
echo "✅ All dotfiles symlinked!"
echo ""
echo "Your previous dotfiles are backed up at:"
echo "  $BACKUP_DIR"
echo ""
echo "To restore from backup:"
echo "  cd ~/.dotfiles && stow -D -t ~ shell git vim wget bin config ssh"
echo "  cp -a $BACKUP_DIR/. ~/"
echo ""
echo "Next steps:"
echo "  ./bundle.sh          # Install Homebrew packages for this profile, then Node via mise"
echo "  source ~/.zshrc      # Reload shell config"
echo ""
echo "Make it so. 🖖"
