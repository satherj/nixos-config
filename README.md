# nixos-config

My NixOS setup. A small flake around one `configuration.nix`, no home-manager: dotfiles in [`dotfiles/`](dotfiles) are symlinked into `~/.config` so they stay live-editable.

- **Desktop:** the [Noctalia](https://noctalia.dev) suite: Umbriel (compositor), Noctalia (bar, launcher, panels, lock screen), its greetd greeter and Luciole (files). Set up in [`modules/noctalia.nix`](modules/noctalia.nix), configured in [`dotfiles/umbriel`](dotfiles/umbriel/config.toml) and [`dotfiles/noctalia`](dotfiles/noctalia/config.toml)
- **Apps:** ghostty + fish, [Helium](https://github.com/imputnet/helium-linux) (packaged in [`pkgs/helium.nix`](pkgs/helium.nix)) with Google Chrome as fallback, yazi

The previous niri + Quickshell desktop is in the history, up to commit `6098bce`.

`nixos-apply` (defined in `configuration.nix`) rebuilds from this flake and pushes the result here, after a gitleaks scan.

`xfer` (`pkgs/xfer.sh`, on both machines) sends files to or fetches them from the other machine over Tailscale SSH and rsync, by default through `~/Transfer`; the ThinkPad's sshd listens on the tailnet only.

Taildrop (iPhone share sheet → Tailscale → thinkpad) lands in the same `~/Transfer`: the `taildrop-receive` user service pulls files out of tailscaled's inbox and shows the `xfer-notify` notification.

## Screen recording

`screenrec` (`pkgs/screenrec.py`) records a screen, or a window with `--window`, to the file it is given, e.g. `~/Videos/Recordings/Recording <date>.mp4` and, beside it, `Recording <date>.track.json`: the cursor (position and image, from the compositor's screencast cursor metadata), clicks (taps included), wheel scrolls and Ctrl/Alt/Super shortcuts, all on the video's timeline. Fondaro studio reads the track to suggest zooms and to draw a smoothed cursor and click rings (fondaro-studio `docs/screen-track.md`).

- **The pieces:** gpu-screen-recorder with `patches/gpu-screen-recorder-cursor-track.patch` (asks the portal for the metadata cursor mode and logs it, with the monotonic time of the video's first frame, when `GSR_CURSOR_TRACK` is set), and `screenrec-input` (`pkgs/screenrec-input.py`), a socket-activated service that reads the input devices only while a recording is connected. Typing is never sent: only shortcuts made with Ctrl, Alt or Super.
- **First screen recording:** the portal asks which screen; the choice is remembered in `~/.local/state/screenrec/screen.token`. Delete that file to pick again.
- Shift+PrtSc uses Noctalia's own recorder instead, which has no track.
- If the track can't be built, `screenrec` keeps the raw `.cursor.jsonl` / `.input.jsonl` logs and `screenrec merge <video.mp4>` rebuilds it.

## Theming

Noctalia's theme picker drives everything. On a palette change it renders `dotfiles/noctalia/templates/theme.json` into a preset for the `theme` command (`pkgs/theme.nix`) and runs `noctalia-theme`, which applies that preset to ghostty, GTK3/4, zathura and mpv through [`themes/templates/`](themes/templates), and draws the theme-colour wallpaper.

The presets in [`themes/`](themes) can still be set by hand for the apps alone, until the next change in Noctalia:

```
theme list [--json]   # preset ids (or full objects)
theme set midnight    # switch + reload apps
theme next            # cycle
theme apply           # re-render the stored one
```

Each preset has `"variant": "dark"` or `"light"`; applying one also switches the system colour scheme (dconf `color-scheme`, adw-gtk3 / Papirus variant, GTK `settings.ini`), so libadwaita, GTK and Chrome follow. Light counterparts: `latte`, `latte-deep`, `gruvbox-light`, `gruvbox-hard-light`, `midnight-light`, `doom-one-light`, `tokyo-night-day`, `rose-pine-dawn`, `kanagawa-lotus`, `everforest-light`, `nord-light` (unofficial), `alucard` (Dracula). Light presets keep the same token order (base lightest, text darkest); ghostty ANSI black/white are swapped for them.

Add a preset: copy a file from `themes/` to `themes/<id>.json` (tracked, needs `nixos-apply`) or to `~/.config/theme/themes/<id>.json` (untracked, instant; wins over a built-in with the same id). Generated files never land in the repo; the dotfiles reach them through gitignored links created by `modules/theme.nix`. Running GTK3 apps (Chrome set to Appearance > Theme > GTK) recolour live, GTK4/libadwaita apps on their next launch, because each preset is rendered as its own generated GTK theme; zathura and mpv pick up a switch on restart; the Papirus folder colour is not themed.
