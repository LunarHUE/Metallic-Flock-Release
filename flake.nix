{
  nixConfig = {
    extra-substituters = [
      "https://metallic.cachix.org"
    ];
    extra-trusted-public-keys = [
      "metallic.cachix.org-1:ETkGy1z4wMK9/UBOJ2nxliDATYvKhV5DAoRYeFA8beY="
    ];
  };

  description = "Metallic Flock - Public Release";

  # x86_64-linux ONLY by design: the install target is x86_64-linux. No inputs at
  # all: the release package is a fixed-output builtin:fetchurl of the release
  # NAR (package.nix), so its store path depends only on its name and NAR hash
  # and is identical at ISO prebuild, at install and on every cluster channel.
  # The flake.lock beside this file is the root-only lock release.yml writes.
  inputs = { };

  # `...`: a cluster lock written against an older release still passes that
  # release's `nixpkgs` input until the next relock drops it.
  outputs = { self, ... }:
    let
      system = "x86_64-linux";
    in
    {
      # Every package system.nix reads from `self` must be here. platformNodes
      # evaluates nodes against exactly these names.
      packages.${system} = {
        metallic-flock = import ./package.nix;
        # The lab-network binaries (flock.vms.networks), its own NAR.
        netguard = import ./netguard.nix;
        # The netguard DaemonSet image archive k3s imports, its own NAR.
        # The name matches this monorepo's packages.netguard-image.
        netguard-image = import ./netguard-image.nix;
        # The NAT gateway and Multus image archives k3s imports, each its own
        # NAR. The names match this monorepo's packages.
        netguard-gateway-archive = import ./netguard-gateway-archive.nix;
        multus-cni-archive = import ./multus-cni-archive.nix;
        # The controller's web app and docs site, each its own NAR.
        # The names match this monorepo's packages.web and
        # packages.docs-controller.
        web = import ./web.nix;
        docs-controller = import ./docs.nix;
        # The cluster flake template with the option schema and platform
        # target beside it, its own NAR. The name matches this
        # monorepo's packages.flake-template.
        flake-template = import ./flake-template.nix;
        # The OpenTofu providers SSO setup installs offline, its own NAR.
        # The name matches this monorepo's packages.tofu-provider-mirror.
        tofu-provider-mirror = import ./tofu-provider-mirror.nix;
        default = self.packages.${system}.metallic-flock;
      };
      # The exact version, commit and series of this release, a plain
      # JSON file release.yml renders beside this one. A path, not a package:
      # the file has no NAR and no release asset, and reading it needs no
      # build. The binary stops compiling these values in once system.nix
      # mounts this file at /etc/metallic/release-info.json.
      releaseInfo = ./release-info.json;
      nixosModules = {
        metallic-flock = import ./system.nix { inherit self; };
        default = self.nixosModules.metallic-flock;
      };
    };
}
