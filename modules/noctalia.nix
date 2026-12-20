{ config, lib, pkgs, ... }:

# The Noctalia suite: Umbriel (compositor), Noctalia (shell), its greetd greeter, and Luciole (files).
# Packages and modules come from nixpkgs-unstable (see flake.nix); 26.05 has no modules for them yet.
let
  user = "jonathans";
  home = config.users.users.${user}.home;
  dotfiles = "${home}/nixos-staging/dotfiles";

  # Clipboard repairs, started by Umbriel
  clipboard-fixes = pkgs.writeShellApplication {
    name = "clipboard-fixes";
    runtimeInputs = with pkgs; [ wl-clipboard coreutils diffutils gnugrep ];
    text = ''
      case "''${1:-}" in
        # Some apps leave NUL bytes in copied text, which breaks pasting: strip them
        strip-nul)
          f=$(mktemp); clean=$(mktemp)
          cat >"$f"
          tr -d '\000' <"$f" >"$clean"
          cmp -s "$clean" "$f" || wl-copy <"$clean"
          rm -f "$f" "$clean" ;;
        # Mail copied without a plain-text version: offer one
        mail-text)
          f=$(mktemp)
          cat >"$f"
          if [ -s "$f" ] && ! wl-paste --list-types | grep -qx text/plain; then
            wl-copy --type text/plain <"$f"
          fi
          rm -f "$f" ;;
        *)
          wl-paste --type text --watch "$0" strip-nul &
          wl-paste --type message/rfc822 --watch "$0" mail-text &
          wait ;;
      esac
    '';
  };

  # Lid closed: take the laptop panel out of the desktop, but only when another screen is on
  # (Umbriel moves its workspaces there, and back when the lid opens).
  umbriel-lid = pkgs.writeShellApplication {
    name = "umbriel-lid";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      outputs=$(umbriel outputs --json)
      panel=$(jq -r '[.. | objects | .name? // empty | strings | select(startswith("eDP"))][0] // empty' <<<"$outputs")
      [ -n "$panel" ] || exit 0
      if [ "''${1:-}" = open ]; then
        umbriel msg output-enable "$panel"
      elif jq -e '[.. | objects | select((.name? | type) == "string" and .enabled? == true) | .name | select(startswith("eDP") | not)] | length > 0' <<<"$outputs" >/dev/null; then
        umbriel msg output-disable "$panel"
      fi
    '';
  };

  # Runs when Noctalia's palette changes (noctaliaSystem below) and at login:
  # themes the other apps, and draws the theme's colours as a wallpaper, a soft fall from base to
  # crust lit by two faint glows. A screen showing a picture keeps it.
  noctalia-theme = pkgs.writeShellApplication {
    name = "noctalia-theme";
    runtimeInputs = with pkgs; [ jq imagemagick coreutils util-linux ];
    text = ''
      preset=''${XDG_CONFIG_HOME:-$HOME/.config}/theme/themes/noctalia.json
      dir=$HOME/Pictures/Wallpapers/Theme
      [ -s "$preset" ] || exit 0
      [ "''${1:-}" = wallpaper ] || theme set noctalia

      mkdir -p "$dir"
      exec 9>"''${XDG_RUNTIME_DIR:?}/noctalia-theme.lock"
      flock 9
      read -r base crust accent mauve < <(jq -r '.colors | "\(.base) \(.crust) \(.primary) \(.mauve)"' "$preset")
      out=$dir/theme-''${base#?}-''${accent#?}-''${mauve#?}.png
      if [ ! -s "$out" ]; then
        tmp=$(mktemp "$dir/.tmp.XXXXXX")
        glow() { echo -size 2560x1440 -define "gradient:center=$2" -define gradient:radii=1920,1920 "radial-gradient:''${1}1f-''${1}00"; }
        read -ra g1 < <(glow "$accent" 2176,1440)
        read -ra g2 < <(glow "$mauve" 256,0)
        # The faint noise hides the banding an 8-bit gradient this dark would show
        magick -size 2560x1440 "gradient:$base-$crust" \( "''${g1[@]}" \) -composite \( "''${g2[@]}" \) -composite \
          -seed 1 -attenuate 0.02 +noise Uniform -depth 8 "png:$tmp"
        chmod 644 "$tmp"
        mv "$tmp" "$out"
      fi

      # At login the shell may still be starting
      for _ in $(seq 100); do scheme=$(noctalia msg color-scheme-get 2>/dev/null) && break; sleep 0.1; done
      # Colours taken from the wallpaper must not change the wallpaper
      case "''${scheme:-}" in ""|wallpaper*) exit 0 ;; esac

      ours() { case "$1" in "$dir"/*|*/share/noctalia/assets/*|"") return 0 ;; *) return 1 ;; esac; }
      follow=(); picture=0
      while read -r name; do
        if ours "$(noctalia msg wallpaper-get "$name")"; then follow+=("$name"); else picture=1; fi
      done < <(umbriel outputs --json | jq -r '.[] | select(.enabled) | .name')
      if [ "$picture" = 0 ]; then
        noctalia msg wallpaper-set "$out"
      else
        for name in "''${follow[@]}"; do noctalia msg wallpaper-set "$name" "$out"; done
      fi
    '';
  };

  # Umbriel has no default for screens it doesn't know, they get scale 1. Pick one from the pixel
  # density, unless config.toml has a section for that screen.
  umbriel-outputs = pkgs.writeShellApplication {
    name = "umbriel-outputs";
    runtimeInputs = [ pkgs.jq noctalia-theme ];
    text = ''
      seen=
      umbriel subscribe outputs | while read -r event; do
        while IFS=$'\t' read -r name id scale; do
          umbriel config get "output.\"$name\".scale" >/dev/null 2>&1 && continue
          umbriel config get "output.$id.scale" >/dev/null 2>&1 && continue
          umbriel config set "output.$id.scale" "$scale" || true
        done < <(jq -r '
          def px(f): (.logical_size | f) * .scale;
          .data[] | select(.enabled and (.physical_size.width_mm // 0) > 0 and (.physical_size.height_mm // 0) > 0)
          | px(.width) as $w | px(.height) as $h
          | ((.physical_size | (.width_mm * .width_mm + .height_mm * .height_mm) | sqrt) / 25.4) as $inches
          | ((($w * $w + $h * $h) | sqrt) / $inches / (if $inches < 20 then 135 else 110 end)) as $ideal
          | ([range(4; 17) / 4 | select(($w / .) * ($h / .) >= 800 * 480)] | min_by(. - $ideal | fabs) // 1) as $scale
          | select($scale != 1) | [.name, (.config_name | @json), $scale] | join("\t")' <<<"$event")

        # A screen that was away during a theme change still has the old colours
        now=$(jq -r '[.data[] | select(.enabled) | .name] | sort | join(" ")' <<<"$event")
        if [ -n "$seen" ] && [ "$now" != "$seen" ]; then (sleep 2; noctalia-theme wallpaper) & fi
        seen=$now
      done
    '';
  };

  # The part of Noctalia's config that needs this system's packages and polkit rule. Linked next to
  # dotfiles/noctalia/config.toml on switch; Noctalia merges every *.toml there.
  noctaliaSystem = (pkgs.formats.toml { }).generate "noctalia-system.toml" {
    # The login screen follows the shell's colours, wallpaper and screen scales
    shell.greeter_sync.auto_sync = true;
    # ghostty, GTK, zathura and mpv: the palette becomes a preset for the `theme` command
    theme.templates.user.apps = {
      input_path = "templates/theme.json";
      output_path = "$XDG_CONFIG_HOME/theme/themes/noctalia.json";
      post_hook = lib.getExe noctalia-theme;
    };
  };
in
{
  # The unstable greeter module sets this option, which 26.05 lacks because it always installs the
  # pkexec wrapper. Delete this when moving to a release that has it ("already declared" error).
  options.security.polkit.enablePkexecWrapper = lib.mkOption {
    type = lib.types.bool;
    default = true;
    internal = true;
  };

  config = {
    programs.umbriel.enable = true;
    # Started by Umbriel's autostart, not systemd
    programs.noctalia.enable = true;

    # Login. Colours, wallpaper and screen scales are copied from Noctalia whenever they change
    # (shell.greeter_sync); passwordlessSyncUsers allows just that copy without a password.
    services.displayManager.noctalia-greeter = {
      enable = true;
      passwordlessSyncUsers = [ user ];
      settings = {
        session.default = "Umbriel";
        user.default = user;
        keyboard.layout = "us";
        cursor = {
          theme = "macOS";
          size = 24;
          path = "${pkgs.apple-cursor}/share/icons";
        };
      };
    };

    # NixOS keeps session files out of the system profile, so point the greeter at them
    # (the nixpkgs module doesn't; without this it only offers a bare shell)
    services.greetd.settings.default_session.command =
      "${pkgs.coreutils}/bin/env XDG_DATA_DIRS=${config.services.displayManager.sessionData.desktops}/share "
      + "${config.services.displayManager.noctalia-greeter.package}/bin/noctalia-greeter-session";

    environment.systemPackages = [ pkgs.luciole clipboard-fixes umbriel-lid umbriel-outputs noctalia-theme ];

    # File picker in apps: Umbriel's portal config already prefers Luciole when it is registered
    xdg.portal.extraPortals = [ pkgs.luciole ];

    systemd.tmpfiles.rules = [
      "L ${home}/.config/umbriel - - - - ${dotfiles}/umbriel"
      "L ${home}/.config/noctalia - - - - ${dotfiles}/noctalia"
      "L+ ${dotfiles}/noctalia/system.toml - - - - ${noctaliaSystem}"
      # Links left by the niri setup
      "r ${home}/.config/niri"
      "r ${home}/.local/share/dbus-1/services/org.freedesktop.FileManager1.service"
    ];
  };
}
