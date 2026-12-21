# dotfiles

Personal dotfiles for tmux, zsh, Kitty, Hyprland, Neovim, Omarchy, and Antigravity CLI (`agy`).

## `agy` + `tmux` Passthrough Notifications (Termius on iOS)

Forwards `agy` lifecycle states (**done**, **failed**, and **waiting for input**) through `tmux` (including from background windows) to Termius on iPhone using DCS-wrapped **OSC 7501** (Program Status Protocol), **OSC 9**, and **BEL**.

### Files

- `.tmux.conf` — enables `allow-passthrough all`, `focus-events on`, `set-titles on`, `monitor-bell on` / `bell-action any` / `visual-bell off`, `AGY_CLI_OSC7501`, and `AGY_CLI_OSC94`, with `monitor-activity off` so background output does not trigger spurious bells.
- `scripts/agy-tmux-notify.py` — hook script that resolves the pane TTY (`#{pane_tty}` via `TMUX_PANE` with a `/proc` fallback) and writes DCS-wrapped escape sequences without interfering with hook JSON `stdout`.
- `.gemini/config/hooks.json` — global `agy` hook config registering `tmux-notify` on `PreInvocation`, `PreToolUse` (`ask_question|notify_user|run_command`), `PostToolUse`, and `Stop`.

### Setup

1. **Symlink the configs and script** (assuming this repo is cloned at `~/projects/dotfiles`):
   ```bash
   mkdir -p ~/.gemini/config ~/.local/bin
   ln -sf ~/projects/dotfiles/.tmux.conf ~/.tmux.conf
   ln -sf ~/projects/dotfiles/.gemini/config/hooks.json ~/.gemini/config/hooks.json
   ln -sf ~/projects/dotfiles/scripts/agy-tmux-notify.py ~/.local/bin/agy-tmux-notify
   ```

2. **Reload `tmux`** (requires tmux 3.4+ for `allow-passthrough all`):
   ```bash
   tmux source-file ~/.tmux.conf
   ```
   *(Or press `Ctrl-a r` inside tmux.)*

3. **Enable notifications in `agy` and Termius**:
   - In `agy`, open `/config` and enable **Notifications**.
   - On iPhone, use **Termius v8.2.0+** (for OSC 7501 Program Status Protocol), allow notifications in **iOS Settings → Notifications → Termius**, and enable **Live Activities** in Termius settings.

4. **Test notifications inside `tmux`**:
   ```bash
   agy-tmux-notify --test waiting
   agy-tmux-notify --test done
   agy-tmux-notify --test failed
   ```

### Optional Environment Toggles

| Variable | Default | Description |
| :--- | :---: | :--- |
| `AGY_NOTIFY_OSC7501` | `1` | Emit OSC 7501 status updates (`working`, `blocked`, `done`, `error`, `clear`) |
| `AGY_NOTIFY_OSC9` | `1` | Emit OSC 9 notification banner on alert states |
| `AGY_NOTIFY_OSC777` | `0` | Emit OSC 777 (`notify;title;body`) on alert states |
| `AGY_NOTIFY_BEL` | `1` | Emit `BEL` (`\a`) on alert states |
| `AGY_NOTIFY_BYPASS_SANDBOX` | `1` | Alert as `waiting for permission` on unsandboxed `run_command` calls |
| `AGY_NOTIFY_DISABLED` | `0` | Set to `1` to disable the hook |
