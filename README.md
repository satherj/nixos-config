# nixos-config

My NixOS setup. A small flake around one `configuration.nix`, no home-manager: dotfiles in [`dotfiles/`](dotfiles) are symlinked into `~/.config` so they stay live-editable.

- **Compositor:** [niri](https://github.com/YaLTeR/niri), with greetd + tuigreet for login
- **Shell:** a custom [Quickshell](https://quickshell.org) desktop in [`quickshell/`](quickshell): bar, wifi/bluetooth/audio/battery panels, launcher, notifications, OSD, lock screen, polkit dialog and wallpaper picker (dynamic wallpapers that follow the time of day or the sun; import one with `wallpaper-dynamic <dynamicwallpaper.club URL>`), all Catppuccin Mocha
- **Apps:** ghostty + fish, [Helium](https://github.com/imputnet/helium-linux) (packaged in [`pkgs/helium.nix`](pkgs/helium.nix)) with Google Chrome as fallback, yazi, Nautilus

Design rules for the shell (motion, materials, layout) and the reasoning behind them: [`docs/design.md`](docs/design.md).

`nixos-apply` (defined in `configuration.nix`) rebuilds from this flake, restarts the shell and pushes the result here, after a gitleaks scan.

`xfer` (`pkgs/xfer.sh`, on both machines) sends files to or fetches them from the other machine over Tailscale SSH and rsync, by default through `~/Transfer`; the ThinkPad's sshd listens on the tailnet only.

Taildrop (iPhone share sheet → Tailscale → thinkpad) lands in the same `~/Transfer`: the `taildrop-receive` user service pulls files out of tailscaled's inbox and shows the `xfer-notify` notification.

## Screen recording

Super+Shift+S (or Shift+PrtSc for the whole screen) records with `screenrec` (`pkgs/screenrec.py`), which writes `~/Videos/Recordings/Recording <date>.mp4` and, beside it, `Recording <date>.track.json`: the cursor (position and image, from niri's screencast cursor metadata), clicks (taps included), wheel scrolls and Ctrl/Alt/Super shortcuts, all on the video's timeline. Fondaro studio reads the track to suggest zooms and to draw a smoothed cursor and click rings (fondaro-studio `docs/screen-track.md`).

- **The pieces:** gpu-screen-recorder with `patches/gpu-screen-recorder-cursor-track.patch` (asks the portal for the metadata cursor mode and logs it, with the monotonic time of the video's first frame, when `GSR_CURSOR_TRACK` is set), and `screenrec-input` (`pkgs/screenrec-input.py`), a socket-activated service that reads the input devices only while a recording is connected. Typing is never sent: only shortcuts made with Ctrl, Alt or Super.
- **Capture menu switches:** *Track cursor & clicks* (default on), *Cursor in video* (default on; turn it off for recordings that go through studio, which then draws the cursor itself), *Record microphone* (lets studio sync the recording to a camera by sound) and *Record system sound*.
- **First screen recording:** the portal asks which screen; the choice is remembered in `~/.local/state/screenrec/screen.token`. Delete that file to pick again.
- Region recordings still use wf-recorder and have no track. If the track can't be built, `screenrec` keeps the raw `.cursor.jsonl` / `.input.jsonl` logs and `screenrec merge <video.mp4>` rebuilds it.

## Theming

Colour presets are JSON files in [`themes/`](themes) (palette keys = Quickshell's `Theme.qml` tokens, plus `accent`, `barOpacity` (the glass opacity shared by the bar, panels and ghostty), `iconWeight` for menus (default bold) and `barIconWeight` for the bar (default fill)). The `theme` command (`pkgs/theme.nix`) renders them through [`themes/templates/`](themes/templates) into ghostty, niri borders and overview backdrop, GTK3/4, zathura and mpv (uosc), and writes the resolved preset to `~/.local/state/theme/current.json` last, which the shell watches.

```
theme list [--json]   # preset ids (or full objects)
theme set midnight    # switch + reload apps
theme next            # cycle
theme apply           # re-render the stored one (niri runs this at startup)
```

Each preset has `"variant": "dark"` or `"light"`; applying one also switches the system colour scheme (dconf `color-scheme`, adw-gtk3 / Papirus variant, GTK `settings.ini`), so libadwaita, GTK and Chrome follow. Light counterparts: `latte`, `latte-deep`, `gruvbox-light`, `gruvbox-hard-light`, `midnight-light`, `doom-one-light`, `tokyo-night-day`, `rose-pine-dawn`, `kanagawa-lotus`, `everforest-light`, `nord-light` (unofficial), `alucard` (Dracula). Light presets keep the same token order (base lightest, text darkest); ghostty ANSI black/white are swapped for them.

Add a preset: copy a file from `themes/` to `themes/<id>.json` (tracked, needs `nixos-apply`) or to `~/.config/theme/themes/<id>.json` (untracked, instant; wins over a built-in with the same id). Generated files never land in the repo; the dotfiles reach them through gitignored links created by `modules/theme.nix`. Running GTK3 apps (Chrome set to Appearance > Theme > GTK) recolour live, GTK4/libadwaita apps (Nautilus) on their next launch, because each preset is rendered as its own generated GTK theme; zathura and mpv pick up a switch on restart; the Papirus folder colour is not themed.
