# The netguard release package, built the same way as the metallic-flock one
# (apps/metallic-flock/release-package.nix.tmpl): Nix's built-in fetcher
# downloads the release's netguard NAR and unpacks it. The NAR holds
# bin/netguard, bin/netguard-gate and bin/netguard-gateway (release.yml packs
# it), which is the layout modules/vmnet.nix reads from
# flock.vms.networks.netguardPackage. The hash is the NAR hash of that tree.
let
  version = "0.0.5029-branch.dev-ui-cleanup-on-main-2026-12-17.50365816026";
  url = "https://abstract-s3.lunarhue.com/releases/download/branch-dev-ui-cleanup-on-main-2026-12-17-50365816026/netguard-linux-amd64.nar";
in
derivation {
  name = "netguard-${version}";
  pname = "netguard";
  inherit version url;
  urls = [ url ];
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-Fm5cQK4hpQt6S0HqRAHwmy3vGU2W6ek0A7CbScNqbTc=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
