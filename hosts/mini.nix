# Mac mini M4: headless dev server (herdr, Claude Code sessions, worktrees, dev servers).
# No FileVault, so it logs itself in, never sleeps or locks, and comes back after a power cut.
# Auto-login itself is set once in System Settings > Users & Groups (it needs the password).
{ pkgs, ... }:

let
  # Proton Drive (File Provider) evicts files to cloud-only placeholders. macOS only fetches one for a
  # process whose dataless-materialization iopolicy is ON, and the system default is OFF, so anything
  # launchd starts gets "Resource deadlock avoided" on them while Finder and Terminal.app work. This
  # turns it ON and execs the command; children inherit it. It still downloads only what is read:
  # listing a folder fetches names, opening a file fetches that file. `sysctl vfs.nspace.prevent_materialization`
  # in a pane prints 0 when it's in effect.
  materialize-on-demand = pkgs.writeCBin "materialize-on-demand" ''
    #include <stdio.h>
    #include <sys/resource.h>
    #include <unistd.h>

    int main(int argc, char **argv) {
      if (argc < 2) {
        fprintf(stderr, "usage: materialize-on-demand <command> [args...]\n");
        return 2;
      }
      if (setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                         IOPOL_MATERIALIZE_DATALESS_FILES_ON) != 0)
        perror("materialize-on-demand: setiopolicy_np");
      execvp(argv[1], argv + 1);
      perror("materialize-on-demand: exec");
      return 127;
    }
  '';
in
{
  nixpkgs.hostPlatform = "aarch64-darwin";
  nixpkgs.config.allowUnfree = true;

  # Determinate Nix runs the daemon and owns nix.conf
  nix.enable = false;

  networking.hostName = "mini";
  networking.computerName = "mini";
  networking.localHostName = "mini";

  system.primaryUser = "mac-mini";
  users.knownUsers = [ "mac-mini" ];
  users.users.mac-mini = {
    uid = 501;
    home = "/Users/mac-mini";
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = [
      # ThinkPad
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKkAUlqGrJp8GBhDTXPyqz5ejkjG9YQ7J5q92XFe0drj"
    ];
  };
  programs.fish.enable = true;

  environment.systemPackages = with pkgs; [
    git curl rsync tmux btop
    # Claude Code plugins (security-guidance) need a real python3; /usr/bin/python3 is only the Xcode CLT stub.
    # Pillow too, since agents reach for it first when handling images
    (python3.withPackages (ps: [ ps.pillow ]))
    # the Fondaro API runs on Kubernetes; its runbooks and scripts/prod-errors.sh drive it with the ~/.kube/config here.
    # The cluster is DigitalOcean's: kubectl gets its credentials from doctl (logged in via ~/Library/Application Support/doctl)
    kubectl doctl
    # dev stacks: `wt` (fondaro-mono/scripts/wt, always the main checkout's) drives process-compose per slot
    process-compose
    (writeShellScriptBin "wt" ''
      exec "$HOME"/Developer/fondaro-mono/scripts/wt "$@"
    '')
    # `xfer`: send/get files to or from the ThinkPad (pkgs/xfer.sh), see the `thinkpad` ssh alias below
    (callPackage ../pkgs/xfer.nix { peer = "thinkpad"; })
    # xterm-ghostty terminfo, so SSH sessions from ghostty on the ThinkPad render properly
    ghostty-bin.terminfo
    (writeShellScriptBin "darwin-apply" ''
      set -e
      cd "$HOME"/Developer/nixos-config
      # The ThinkPad pushes to the same repo, so start from its latest commits
      git pull -q --rebase --autostash
      # Flakes only see files git knows about, so pick up new ones before building
      git add -A
      sudo darwin-rebuild switch --flake .#mini
      # Publish to github.com/satherj/nixos-config (public!), after a gitleaks scan of the staged changes
      if ! ${gitleaks}/bin/gitleaks git --pre-commit --staged --no-banner --log-level warn .; then
        git reset -q
        echo "⚠ gitleaks flagged something above, not syncing to GitHub"
        exit 0
      fi
      git diff --cached --quiet || git commit -qm "darwin-apply $(date '+%F %R')"
      git push -q || echo "⚠ Config sync to GitHub failed (try git push in ~/Developer/nixos-config)"
    '')
  ];
  environment.variables.TERMINFO_DIRS = [ "/run/current-system/sw/share/terminfo" "/usr/share/terminfo" ];

  # Reachable over Tailscale from anywhere. tailscaled runs as a launchd daemon from boot, before login;
  # `sudo tailscale up` once after the first switch, then disable key expiry for it in the admin console.
  services.tailscale.enable = true;

  # cloudflared: https://tunnel.fondaro.com -> the dev API, for clients that can't be on Tailscale
  # (Zapier, the Android debug build, Twilio). Only that hostname is routed, everything else gets a 404.
  # The credentials JSON stays in ~/.cloudflared (chmod 600, never in this public repo); cert.pem is not
  # needed to run a tunnel, only to create or route one (`cloudflared tunnel login` fetches it again).
  environment.etc."cloudflared/config.yml".text = ''
    tunnel: 996b297a-f9a0-4721-85f5-38990859e4a6
    credentials-file: /Users/mac-mini/.cloudflared/996b297a-f9a0-4721-85f5-38990859e4a6.json
    no-autoupdate: true
    ingress:
      - hostname: tunnel.fondaro.com
        service: http://127.0.0.1:3001
      - service: http_status:404
  '';
  # Runs as you (not root) from login; `launchctl kickstart -k gui/501/org.cloudflare.cloudflared` restarts it
  launchd.user.agents.cloudflared = {
    serviceConfig = {
      Label = "org.cloudflare.cloudflared";
      ProgramArguments = [ "${pkgs.cloudflared}/bin/cloudflared" "tunnel" "--config" "/etc/cloudflared/config.yml" "run" ];
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "/Users/mac-mini/Library/Logs/cloudflared.log";
      StandardErrorPath = "/Users/mac-mini/Library/Logs/cloudflared.log";
    };
  };

  # herdr server, always up from login, so `herdr --remote mini` from the ThinkPad always finds it.
  # Started through a fish login shell: launchd's bare environment would leave panes without the
  # nix PATH, SHELL and mise. Logs: ~/.config/herdr/herdr-server.log. Versions come from nix, not `herdr update`.
  # Through materialize-on-demand (top of this file), so panes can open Proton Drive's cloud-only files.
  launchd.user.agents.herdr = {
    serviceConfig = {
      Label = "org.herdr.server";
      ProgramArguments = [ "${materialize-on-demand}/bin/materialize-on-demand" "/run/current-system/sw/bin/fish" "-l" "-c" "exec ${pkgs.herdr}/bin/herdr server" ];
      EnvironmentVariables.SHELL = "/run/current-system/sw/bin/fish";
      WorkingDirectory = "/Users/mac-mini";
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "/Users/mac-mini/Library/Logs/herdr-launchd.log";
      StandardErrorPath = "/Users/mac-mini/Library/Logs/herdr-launchd.log";
    };
  };

  # Nightly agent review at 03:00, 45 minutes at most, so it ends before the security scan at 04:00: collects
  # the eve agent's flagged conversations of the last 24 h in the cluster (redacted there; findings only reach
  # the mini) and files deduplicated items in ~/work/fondaro. Run log: ~/work/fondaro/logs/agent-review.log.
  # Runbook: fondaro-mono docs/runbooks/agent-review.md.
  launchd.user.agents.agent-review-nightly = {
    serviceConfig = {
      Label = "com.fondaro.agent-review-nightly";
      ProgramArguments = [ "/run/current-system/sw/bin/fish" "-l" "-c" "exec /Users/mac-mini/Developer/fondaro-mono/scripts/agent-review-nightly" ];
      EnvironmentVariables.SHELL = "/run/current-system/sw/bin/fish";
      WorkingDirectory = "/Users/mac-mini/Developer/fondaro-mono";
      StartCalendarInterval = [ { Hour = 3; Minute = 0; } ];
      StandardOutPath = "/Users/mac-mini/work/fondaro/logs/agent-review-launchd.log";
      StandardErrorPath = "/Users/mac-mini/work/fondaro/logs/agent-review-launchd.log";
    };
  };

  # Nightly security scan at 04:00, so even Sunday's 90 minute sweep ends before triage at 06:00:
  # /security reads the code merged since the last good scan (the whole tree on Sunday) and files the
  # findings two verifiers confirm in ~/work/fondaro. Reads code only. Run log:
  # ~/work/fondaro/logs/security.log. Runbook: fondaro-mono docs/runbooks/security-scan.md.
  launchd.user.agents.security-nightly = {
    serviceConfig = {
      Label = "com.fondaro.security-nightly";
      ProgramArguments = [ "/run/current-system/sw/bin/fish" "-l" "-c" "exec /Users/mac-mini/Developer/fondaro-mono/scripts/security-nightly" ];
      EnvironmentVariables.SHELL = "/run/current-system/sw/bin/fish";
      WorkingDirectory = "/Users/mac-mini/Developer/fondaro-mono";
      StartCalendarInterval = [ { Hour = 4; Minute = 0; } ];
      StandardOutPath = "/Users/mac-mini/work/fondaro/logs/security-launchd.log";
      StandardErrorPath = "/Users/mac-mini/work/fondaro/logs/security-launchd.log";
    };
  };

  # Nightly triage at 06:00 (the mini's clock is Europe/Madrid): /triage reads the last 24 h of production
  # errors, Grafana alerts and failed Jobs, and files deduplicated inbox items in ~/work/fondaro.
  # Through a fish login shell, so PATH has nix, mise and ~/.local/bin/claude. Run log:
  # ~/work/fondaro/logs/triage.log. Runbook: fondaro-mono docs/runbooks/errors.md, "Nightly triage".
  launchd.user.agents.triage-nightly = {
    serviceConfig = {
      Label = "com.fondaro.triage-nightly";
      ProgramArguments = [ "/run/current-system/sw/bin/fish" "-l" "-c" "exec /Users/mac-mini/Developer/fondaro-mono/scripts/triage-nightly" ];
      EnvironmentVariables.SHELL = "/run/current-system/sw/bin/fish";
      WorkingDirectory = "/Users/mac-mini/Developer/fondaro-mono";
      StartCalendarInterval = [ { Hour = 6; Minute = 0; } ];
      StandardOutPath = "/Users/mac-mini/work/fondaro/logs/triage-launchd.log";
      StandardErrorPath = "/Users/mac-mini/work/fondaro/logs/triage-launchd.log";
    };
  };

  # Weekly product triage, Mondays at 07:00 (the mini's clock is Europe/Madrid), after the 06:00 triage:
  # /product-triage reads last week's product usage against the four before it (pnpm prod:usage) and
  # files deduplicated product findings in ~/work/fondaro. Reads production only. Run log:
  # ~/work/fondaro/logs/product-triage.log. Runbook: fondaro-mono docs/runbooks/product-usage.md,
  # "Weekly product triage".
  launchd.user.agents.product-triage-weekly = {
    serviceConfig = {
      Label = "com.fondaro.product-triage-weekly";
      ProgramArguments = [ "/run/current-system/sw/bin/fish" "-l" "-c" "exec /Users/mac-mini/Developer/fondaro-mono/scripts/product-triage-weekly" ];
      EnvironmentVariables.SHELL = "/run/current-system/sw/bin/fish";
      WorkingDirectory = "/Users/mac-mini/Developer/fondaro-mono";
      StartCalendarInterval = [ { Weekday = 1; Hour = 7; Minute = 0; } ];
      StandardOutPath = "/Users/mac-mini/work/fondaro/logs/product-triage-launchd.log";
      StandardErrorPath = "/Users/mac-mini/work/fondaro/logs/product-triage-launchd.log";
    };
  };

  # Weekly Xcode and Android cache cleanup, Sundays at 05:00: stale DerivedData, old DeviceSupport, unusable
  # simulator runtimes, unreferenced Gradle wrapper dists. Default tier only (never --deep). One summary line
  # per run in ~/work/fondaro/logs/dev-clean/<date>.log. Docs: fondaro-mono docs/engineering/dev-setup.md,
  # "Cleaning Xcode and Android caches".
  launchd.user.agents.dev-clean = {
    serviceConfig = {
      Label = "com.fondaro.dev-clean";
      ProgramArguments = [ "/run/current-system/sw/bin/fish" "-l" "-c" "mkdir -p /Users/mac-mini/work/fondaro/logs/dev-clean; exec /Users/mac-mini/Developer/fondaro-mono/scripts/dev-clean --quiet >> /Users/mac-mini/work/fondaro/logs/dev-clean/(date +%F).log 2>&1" ];
      EnvironmentVariables.SHELL = "/run/current-system/sw/bin/fish";
      WorkingDirectory = "/Users/mac-mini/Developer/fondaro-mono";
      StartCalendarInterval = [ { Weekday = 0; Hour = 5; Minute = 0; } ];
      StandardOutPath = "/Users/mac-mini/work/fondaro/logs/dev-clean-launchd.log";
      StandardErrorPath = "/Users/mac-mini/work/fondaro/logs/dev-clean-launchd.log";
    };
  };

  # Postgres for the dev stacks: same major version as production (17), with the extensions the
  # schema uses. `fondaro_golden` is a template database; each worktree gets its own clone.
  # Localhost only, and trust auth: a single-user dev box nothing else can reach.
  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_17.withPackages (p: [ p.postgis p.pgvector ]);
    # runs as the user (launchd agent), so the data lives in the home folder
    dataDir = "/Users/mac-mini/.local/share/postgresql/17";
    authentication = ''
      local all all              trust
      host  all all 127.0.0.1/32 trust
      host  all all ::1/128      trust
    '';
    settings = {
      max_connections = 200;
      shared_buffers = "512MB";
    };
  };
  launchd.user.agents.postgresql.serviceConfig = {
    StandardOutPath = "/Users/mac-mini/Library/Logs/postgresql.log";
    StandardErrorPath = "/Users/mac-mini/Library/Logs/postgresql.log";
  };

  # `ssh thinkpad`: the ThinkPad over Tailscale (MagicDNS), for `xfer`. accept-new so a first connection
  # doesn't stop an agent at a host-key prompt.
  home-manager.users.mac-mini.programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings.thinkpad = {
      HostName = "nixos";
      User = "jonathans";
      ServerAliveInterval = 30;
      StrictHostKeyChecking = "accept-new";
    };
  };

  # SSH with keys only
  services.openssh = {
    enable = true;
    extraConfig = ''
      PasswordAuthentication no
      KbdInteractiveAuthentication no
    '';
  };

  # Never sleep (the display may), wake on network, restart after a power cut or freeze
  power.sleep = {
    computer = "never";
    harddisk = "never";
    display = 10;
  };
  power.restartAfterPowerFailure = true;
  power.restartAfterFreeze = true;
  networking.wakeOnLan.enable = true;

  # Never lock: no screensaver, no password after sleep/screensaver
  system.defaults.screensaver.askForPassword = false;
  system.defaults.CustomUserPreferences."com.apple.screensaver".idleTime = 0;

  # No surprise reboots under running agents: macOS updates are installed by hand,
  # security responses and XProtect data still install automatically
  system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false;
  system.defaults.CustomSystemPreferences."/Library/Preferences/com.apple.SoftwareUpdate" = {
    CriticalUpdateInstall = true;
    ConfigDataInstall = true;
  };

  # Screen Sharing (VNC) as a GUI fallback, e.g. for a stuck dialog; connect over Tailscale
  system.activationScripts.postActivation.text = ''
    launchctl enable system/com.apple.screensharing
    launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.screensharing.plist 2>/dev/null || true
  '';

  system.stateVersion = 6;
}
