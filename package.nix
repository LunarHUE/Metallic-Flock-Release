# The metallic-flock release package, with no nixpkgs: Nix's built-in fetcher
# downloads the release NAR from Cloudflare R2 (single node-fetch origin;
# builtin:fetchurl reads only `url`) and unpacks it. The NAR holds
# bin/metallic-flock and the bin/metallic symlink (release.yml packs it), so
# the output keeps the bin/ layout system.nix and `nix run` expect.
# builtin:fetchurl unpacks only in recursive hash mode, so the hash is the NAR
# hash of that tree, not the sha256 of the raw binary asset.
let
  version = "0.0.3894-branch.issue-4635-yield-waiting-operations.51167064043";
  url = "https://abstract-s3.lunarhue.com/releases/download/branch-issue-4635-yield-waiting-operations-51167064043/metallic-flock-linux-amd64.nar";
in
derivation {
  name = "metallic-flock-${version}";
  pname = "metallic-flock";
  inherit version url;
  urls = [ url ];
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-GDShIddR3KP5Qd+ag0ZIAhmIIHD5X9pS1TG/Lapd6F0=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
