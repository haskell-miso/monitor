{
  description = "Pulse: a desktop system monitor in miso, hosted by Lynxtron";

  # The Lynxtron bridge (Miso.Native.Lynxtron) is not on miso's master yet.
  # Until dmjio/miso#1604 lands, this pins that work rebased onto master.
  inputs.miso.url = "github:dmjio/miso/lynxtron-rebased";
  inputs.flake-utils.follows = "miso/flake-utils";

  outputs = { self, miso, flake-utils, ... }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        lib = miso.lib.${system};
        # ghcNative is the GHC JS backend package set with miso built -fnative
        pulse = lib.ghcNative.callCabal2nix "miso-monitor" ./. {
          miso = lib.ghcNative.miso-native;
        };
      in {
        # result/main.lynx.bundle, which desktop/main.js loads
        packages.default = lib.mkLynxBundle {
          name = "pulse-bundle";
          jsDrv = pulse;
          exeName = "pulse";
          styles = ./styles.css;
        };
      });
}
