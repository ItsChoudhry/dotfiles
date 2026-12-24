# Fish shell configuration (Ghostty + Starship, cross-platform macOS & Linux/Omarchy)

set -g fish_greeting

# --- Environment & PATH ---
if test -d /opt/homebrew/bin
    fish_add_path -p /opt/homebrew/bin /opt/homebrew/sbin
end

fish_add_path -p \
    "$HOME/.local/state/omarchy/agent-accounts/bin" \
    "$HOME/.local/bin" \
    "$HOME/.opencode/bin" \
    "$HOME/bin" \
    "$HOME/.cargo/bin"

set -gx COLORTERM truecolor
set -gx HELIX_RUNTIME "$HOME/helix/runtime"
if not set -q EDITOR
    if type -q omarchy-launch-editor
        set -gx EDITOR "omarchy-launch-editor --inline"
    else
        set -gx EDITOR nvim
    end
end
set -gx SUDO_EDITOR "$EDITOR"
if not set -q BROWSER; and type -q omarchy-launch-browser
    set -gx BROWSER "omarchy-launch-browser"
end
set -gx BAT_THEME ansi
if type -q bat
    set -gx MANROFFOPT "-c"
    set -gx MANPAGER "sh -c 'col -bx | bat -l man -p'"
end

# Load simple `export KEY=VAL` lines from ~/.profile (API keys, etc.), skipping PATH
if test -r "$HOME/.profile"
    for line in (string match -r '^\s*export\s+[A-Za-z_][A-Za-z0-9_]*=.*' < "$HOME/.profile")
        set -l kv (string replace -r '^\s*export\s+' '' -- "$line")
        set -l parts (string split -m 1 '=' -- "$kv")
        if test "$parts[1]" = PATH
            continue
        end
        set -l val (string trim -c "\"'" -- "$parts[2]")
        set -gx "$parts[1]" "$val"
    end
end

# Load uv/cargo env.fish if present
if test -r "$HOME/.local/bin/env.fish"
    source "$HOME/.local/bin/env.fish"
end

# Re-ensure personal bin directories are on PATH
fish_add_path -p \
    "$HOME/.local/state/omarchy/agent-accounts/bin" \
    "$HOME/.local/bin" \
    "$HOME/.opencode/bin" \
    "$HOME/bin" \
    "$HOME/.cargo/bin"

# Inherit Wayland display inside herdr panes started over SSH (Linux/systemd)
if test "$HERDR_ENV" = 1 -a -z "$WAYLAND_DISPLAY"; and type -q systemctl
    set -l _omarchy_wayland (systemctl --user show-environment 2>/dev/null | string match -r '^WAYLAND_DISPLAY=.*' | string replace 'WAYLAND_DISPLAY=' '')
    if test -n "$_omarchy_wayland" -a -S (set -q XDG_RUNTIME_DIR; and echo "$XDG_RUNTIME_DIR"; or echo "/run/user/"(id -u))"/$_omarchy_wayland"
        set -gx WAYLAND_DISPLAY "$_omarchy_wayland"
    end
end

# Auto-activate ~/venv if present
if test -f "$HOME/venv/bin/activate.fish"
    source "$HOME/venv/bin/activate.fish" 2>/dev/null
end

# --- Interactive setup ---
if status is-interactive
    # Kanagawa Dragon syntax highlighting colors
    set -g fish_color_normal c5c9c5
    set -g fish_color_command 7FB4CA
    set -g fish_color_keyword 938AA9
    set -g fish_color_quote 8a9a7b
    set -g fish_color_redirection 7AA89F
    set -g fish_color_end b6927b
    set -g fish_color_error E46876
    set -g fish_color_param c5c9c5
    set -g fish_color_comment a6a69c
    set -g fish_color_operator E6C384
    set -g fish_color_escape 7AA89F
    set -g fish_color_autosuggestion 625e5a
    set -g fish_color_search_match --background=2D4F67
    set -g fish_color_selection --background=2D4F67

    # Readable LS_COLORS highlights on Kanagawa Dragon (dark ink fg on pastel highlight bg)
    set -l _ls_overrides "ow=30;42:tw=30;42:st=30;44:su=30;41:sg=30;43:ca=30;41"
    set -l _ls_base ""
    if type -q dircolors
        set _ls_base (dircolors -c | string match -r "'[^']*'" | string trim -c "'")
    else if type -q gdircolors
        set _ls_base (gdircolors -c | string match -r "'[^']*'" | string trim -c "'")
    else if set -q LS_COLORS
        set _ls_base "$LS_COLORS"
    end
    if test -n "$_ls_base"
        set -gx LS_COLORS (string trim -r -c ':' -- "$_ls_base")":$_ls_overrides:"
    else
        set -gx LS_COLORS "$_ls_overrides:"
    end

    # Aliases (from .zshrc + Oh My Zsh git plugin equivalents)
    alias ls='lsd'
    alias l='ls -l'
    alias la='ls -a'
    alias lla='ls -la'
    alias lt='ls --tree'

    # Git: status & diff
    alias g='git'
    alias gst='git status'
    alias gss='git status --short'
    alias gsb='git status --short -b'
    alias gd='git diff'
    alias gds='git diff --staged'
    alias gdca='git diff --cached'
    alias gdw='git diff --word-diff'
    alias gdt='git diff-tree --no-commit-id --name-only -r'

    # Git: stage, restore & reset
    alias ga='git add'
    alias gaa='git add --all'
    alias gapa='git add --patch'
    alias gau='git add --update'
    alias gav='git add --verbose'
    alias grs='git restore'
    alias grst='git restore --staged'
    alias grh='git reset'
    alias grhh='git reset --hard'

    # Git: commit
    alias gc='git commit --verbose'
    alias gc!='git commit --verbose --amend'
    alias gca='git commit --verbose --all'
    alias gca!='git commit --verbose --all --amend'
    alias gcam='git commit --all --message'
    alias gcmsg='git commit --message'
    alias gcq='git commit -m'
    alias gcn!='git commit --verbose --no-edit --amend'
    alias gcan!='git commit --verbose --all --no-edit --amend'

    # Git: branch, checkout & switch
    alias gb='git branch'
    alias gba='git branch --all'
    alias gbd='git branch --delete'
    alias gbD='git branch -D'
    alias gco='git checkout'
    alias gcb='git checkout -b'
    alias gsw='git switch'
    alias gswc='git switch --create'
    function gcm --wraps='git checkout'
        if git show-ref --verify --quiet refs/heads/main
            git checkout main $argv
        else
            git checkout master $argv
        end
    end

    # Git: fetch, pull, push & remote
    alias gf='git fetch'
    alias gfa='git fetch --all --tags --prune'
    alias gfo='git fetch origin'
    alias gl='git pull'
    alias gpr='git pull --rebase'
    alias gp='git push'
    alias gpf='git push --force-with-lease'
    alias gpf!='git push --force'
    alias grv='git remote --verbose'
    function gpsup --wraps='git push'
        git push --set-upstream origin (git branch --show-current) $argv
    end

    # Git: log & show
    alias glog='git log --oneline --decorate --graph'
    alias gloga='git log --oneline --decorate --graph --all'
    alias glo='git log --oneline --decorate'
    alias glg='git log --stat'
    alias glgp='git log --stat --patch'
    alias gsh='git show'

    # Git: merge, rebase, cherry-pick, stash, clone & clean
    alias gm='git merge'
    alias gma='git merge --abort'
    alias grb='git rebase'
    alias grba='git rebase --abort'
    alias grbc='git rebase --continue'
    alias grbi='git rebase --interactive'
    alias gcp='git cherry-pick'
    alias gcpa='git cherry-pick --abort'
    alias gcpc='git cherry-pick --continue'
    alias gsta='git stash push'
    alias gstaa='git stash apply'
    alias gstp='git stash pop'
    alias gstl='git stash list'
    alias gstd='git stash drop'
    alias gstc='git stash clear'
    alias gcl='git clone --recurse-submodules'
    alias gclean='git clean --interactive -d'
    alias gbl='git blame -w'

    # Keep Ctrl+f -> tmux-sessionizer (overrides Fish's default Ctrl+f accept-autosuggestion; Right Arrow still works)
    bind ctrl-f 'commandline -r "tmux-sessionizer"; commandline -f execute'

    # Tool integrations (Omarchy)
    if type -q mise
        mise activate fish | source
    end
    if type -q zoxide
        zoxide init fish | source
    end
    if type -q fzf
        fzf --fish | source
    end

    # Ghostty shell integration (fallback if not auto-injected)
    if set -q GHOSTTY_RESOURCES_DIR; and test -r "$GHOSTTY_RESOURCES_DIR/shell-integration/fish/vendor_conf.d/ghostty-shell-integration.fish"
        source "$GHOSTTY_RESOURCES_DIR/shell-integration/fish/vendor_conf.d/ghostty-shell-integration.fish"
    end

    # Starship prompt with native Fish transient prompt
    if type -q starship
        starship init fish | source
        enable_transience
    end
end
