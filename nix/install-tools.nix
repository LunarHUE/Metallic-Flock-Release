# The shared install toolset. It feeds three surfaces, and on two of them it
# is the agent's runtime PATH, not an installer PATH:
#   - installed node and agent ISO: the list lands on the metallic-flock
#     service `path` (system.nix), the agent's runtime PATH (and, on the agent
#     ISO, where the install itself runs).
#   - controller ISO: the ISO disables the metallic-flock service and runs the
#     installer from an autologin shell, so it adds this list to
#     environment.systemPackages itself (metallic-image/controller-image.nix).
# One list for all three, with no per-surface subset, so the install-critical
# PATH cannot drift between them.
#
# Core installer deps: gitMinimal for the cluster repo, nix and nixos-install-tools
# for nixos-install/-enter/-generate-config, disko for partitioning, and the
# base utilities nixos-install runs while populating /mnt.
#
# The Lode claim and unlock tools: cryptsetup, smartmontools, gptfdisk
# (`sgdisk`, the partition step), xfsprogs (`mkfs.xfs`, the content-format
# step; docs/artifacts/lode-claim-pipeline.md) and lvm2 (pvcreate and vgcreate
# for an alloy-lvm claim, vgchange -ay at boot unlock). The agent runs them,
# not the installer. An installed node's service `path` comes from this file
# alone, with no base profile, so a tool missing here fails a real claim
# mid-way. storage/claimtools names the binaries its preflight needs, and its
# Nix drift test reads this list.
#
# installToolBinaries in node/install/doctor.go mirrors only the subset the
# installer runs: the doctor looks up each entry before wiping, so listing the
# claim tools there would fail an install over tools it never calls.
#
# Runtime-only tools the installer never runs (procps, iptables, k3s, openssh,
# nixos-option, nixos-rebuild) are appended in system.nix, which keeps them off
# the controller live ISO.
pkgs: with pkgs; [
  gitMinimal
  nix nixos-install-tools
  disko jq
  util-linux coreutils gnugrep gnused gawk findutils diffutils ethtool
  e2fsprogs dosfstools parted systemd
  cryptsetup smartmontools
  gptfdisk xfsprogs
  lvm2
]
