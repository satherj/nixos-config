# Cua Driver on the mini: Claude Code drives Xcode, App Store Connect and Play Console through it
# (store uploads by computer use). Registered with Claude Code once, by hand:
#   claude mcp add --scope user cua-driver -- /run/current-system/sw/bin/cua-driver mcp
# The app checks its own path and macOS ties the Accessibility and Screen Recording grants to it, so it
# must live at /Applications/CuaDriver.app: activation copies it there from the store when it changed.
# After a copy, the grants may need `cua-driver permissions grant` again (over Screen Sharing).
{ pkgs, ... }:

let
  cua-driver = pkgs.callPackage ../pkgs/cua-driver.nix { };
  app = "${cua-driver}/share/cua-driver/CuaDriver.app";
  dest = "/Applications/CuaDriver.app";
in
{
  environment.systemPackages = [
    # No telemetry and no update nags: the version comes from pkgs/cua-driver.nix
    (pkgs.writeShellScriptBin "cua-driver" ''
      export CUA_DRIVER_RS_TELEMETRY_ENABLED=0
      export CUA_DRIVER_RS_UPDATE_CHECK=0
      exec ${dest}/Contents/MacOS/cua-driver "$@"
    '')
  ];

  system.activationScripts.postActivation.text = ''
    if ! cmp -s ${app}/Contents/MacOS/cua-driver ${dest}/Contents/MacOS/cua-driver; then
      echo "installing CuaDriver.app ${cua-driver.version}"
      rm -rf ${dest}
      /usr/bin/ditto ${app} ${dest}
      /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f ${dest}
    fi
  '';
}
