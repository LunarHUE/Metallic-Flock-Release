# The flake-template bundle release package (#3159), built the same way as the
# metallic-flock one (apps/metallic-flock/release-package.nix.tmpl): Nix's
# built-in fetcher downloads the release's flake-template NAR and unpacks it.
# The NAR is the packages.flake-template tree as-is (release.yml packs it):
# flake-template/, flock-options-schema.json, platform-target.json and
# bundle-manifest.json, with no store references. The hash is the NAR hash of
# that tree.
let
  version = "0.0.4956-branch.dev-ui-cleanup-on-main-2026-12-17.49990995537";
  url = "https://github.com/lunarhue/metallic-flock-release/releases/download/branch-dev-ui-cleanup-on-main-2026-12-17-49990995537/metallic-flock-flake-template.nar";
in
derivation {
  name = "metallic-flock-flake-template-${version}";
  pname = "metallic-flock-flake-template";
  inherit version url;
  urls = [ url ];
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-sheHT7VG9xXYfq15005kAQFd035gNNW0feetIYL+nMw=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
