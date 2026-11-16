# openGym (github.com/DuarteSantos8/openGym), the self-hosted gym tracker, for the iPhone app.
# Built from the openGym flake (input `opengym`). Its NixOS module is systemd-only, so here the same
# pieces run as launchd daemons: the API, and Caddy serving the built frontend + proxying /api.
# Both are LaunchDaemons (start at boot, before login) running as mac-mini, restarted if they die.
#
#   iPhone ── Tailscale ──▶ tailscale serve (https://<mini>.ts.net, :443)
#                             └─▶ Caddy 127.0.0.1:8460 ── /api/* ─▶ opengym-api 127.0.0.1:3460
#                                                       └─ /     ─▶ frontend (SPA + exercise media)
#
# RP_ID/ORIGIN (the https://mini.<tailnet>.ts.net address) live in ~/.config/opengym/env, outside this
# public repo. Changing them later invalidates every passkey.
# Data: ~/.local/share/opengym (back it up). Logs: ~/Library/Logs/opengym-{api,web}.log.
# Update: `nix flake update opengym`, then darwin-apply.
{ pkgs, opengym, ... }:

let
  ogUpstream = opengym.packages.${pkgs.stdenv.hostPlatform.system};
  og = ogUpstream // {
    # Upstream contrib/nix/api.nix (1.4.5) copies only coach/ and the top-level *.js, so server.js dies with
    # ERR_MODULE_NOT_FOUND on integrations/index.js. Ship the same subdirectories api/Dockerfile does.
    # Harmless once fixed upstream (cp just overwrites); drop it then.
    opengym-api = ogUpstream.opengym-api.overrideAttrs (old: {
      postInstall = (old.postInstall or "") + ''
        for d in library oidc integrations trainers sources; do
          [ -d "$d" ] && cp -r "$d" $out/lib/opengym-api/
        done
      '';
    });
    # Same story for the MCP server: frontend/src/lib imports ../../../api/coach/core, which
    # upstream mcp.nix doesn't ship (mcp/Dockerfile does).
    opengym-mcp = ogUpstream.opengym-mcp.overrideAttrs (old: {
      postInstall = (old.postInstall or "") + ''
        mkdir -p $out/lib/api/coach
        cp -r ${opengym.sourceInfo.outPath}/api/coach/core $out/lib/api/coach/core
      '';
    });
  };
  home = "/Users/mac-mini";
  dataDir = "${home}/.local/share/opengym";
  envFile = "${home}/.config/opengym/env";
  apiPort = "3460";
  webPort = "8460";

  api = pkgs.writeShellScript "opengym-api" ''
    set -euo pipefail
    mkdir -p ${dataDir}
    export PORT=${apiPort} DATA_DIR=${dataDir} TRUST_PROXY=1
    # RP_ID, ORIGIN, FIRST_USER_ADMIN, INVITE_ONLY, ... (KEY=VALUE per line)
    if [ -f ${envFile} ]; then set -a; . ${envFile}; set +a; fi
    exec ${og.opengym-api}/bin/opengym-api
  '';

  caddyfile = pkgs.writeText "opengym-Caddyfile" ''
    {
      admin off
      auto_https off
      servers {
        # tailscale serve sets X-Forwarded-For to the tailnet client; pass it on to the API
        trusted_proxies static 127.0.0.1/32 ::1
      }
    }

    http://:${webPort} {
      bind 127.0.0.1 [::1]
      encode zstd gzip
      request_body {
        max_size 112MB
      }

      handle /api/* {
        reverse_proxy 127.0.0.1:${apiPort}
      }
      handle {
        root * ${og.opengym-frontend}/share/opengym
        try_files {path} /index.html
        file_server
      }
    }
  '';
in
{
  environment.systemPackages = [ og.opengym-mcp ];

  launchd.daemons.opengym-api.serviceConfig = {
    Label = "ch.opengym.api";
    ProgramArguments = [ "${api}" ];
    UserName = "mac-mini";
    EnvironmentVariables.HOME = home;
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 10;
    StandardOutPath = "${home}/Library/Logs/opengym-api.log";
    StandardErrorPath = "${home}/Library/Logs/opengym-api.log";
  };

  launchd.daemons.opengym-web.serviceConfig = {
    Label = "ch.opengym.web";
    ProgramArguments = [ "${pkgs.caddy}/bin/caddy" "run" "--adapter" "caddyfile" "--config" "${caddyfile}" ];
    UserName = "mac-mini";
    EnvironmentVariables.HOME = home;
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 10;
    StandardOutPath = "${home}/Library/Logs/opengym-web.log";
    StandardErrorPath = "${home}/Library/Logs/opengym-web.log";
  };

  # Publish it on the tailnet over HTTPS (needs MagicDNS + HTTPS Certificates on in the Tailscale admin
  # console). tailscaled keeps a --bg Serve config across reboots; re-applying it here keeps it declarative.
  system.activationScripts.postActivation.text = ''
    ${pkgs.coreutils}/bin/timeout 20 ${pkgs.tailscale}/bin/tailscale serve --bg --yes --https=443 http://127.0.0.1:${webPort} >/dev/null 2>&1 \
      || echo "openGym: 'tailscale serve' failed. Enable HTTPS Certificates for the tailnet, then re-run darwin-apply" >&2
  '';
}
