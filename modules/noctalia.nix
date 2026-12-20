{ config, lib, pkgs, ... }:

# The Noctalia suite: Umbriel (compositor), Noctalia (shell), its greetd greeter, and Luciole (files).
# Packages and modules come from nixpkgs-unstable (see flake.nix); 26.05 has no modules for them yet.
# niri + quickshell stay installed as a second session in the greeter while this is on trial.
let
  user = "jonathans";
  home = config.users.users.${user}.home;
  dotfiles = "${home}/nixos-staging/dotfiles";

  # Clipboard repairs that used to be inline spawn-at-startup lines in niri's config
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
    # Started by Umbriel's autostart, not systemd: a user service would also start inside niri
    programs.noctalia.enable = true;

    # Login. Colours and wallpaper come from Noctalia: Settings > Security > Noctalia Greeter > Sync Now
    services.displayManager.noctalia-greeter = {
      enable = true;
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

    environment.systemPackages = [ pkgs.luciole clipboard-fixes umbriel-lid ];

    # File picker in apps: Umbriel's portal config already prefers Luciole when it is registered
    xdg.portal.extraPortals = [ pkgs.luciole ];

    systemd.tmpfiles.rules = [
      "L ${home}/.config/umbriel - - - - ${dotfiles}/umbriel"
      "L ${home}/.config/noctalia - - - - ${dotfiles}/noctalia"
      # "Show in folder": Nautilus (kept for niri's file picker) claims the same D-Bus name, and
      # the user directory is searched first
      "d ${home}/.local/share/dbus-1 0755 ${user} users -"
      "d ${home}/.local/share/dbus-1/services 0755 ${user} users -"
      "L+ ${home}/.local/share/dbus-1/services/org.freedesktop.FileManager1.service - - - - ${pkgs.luciole}/share/dbus-1/services/dev.noctalia.luciole.FileManager1.service"
    ];
  };
}
