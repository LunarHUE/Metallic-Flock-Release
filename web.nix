# The web app release package, built the same way as the metallic-flock one
# (apps/metallic-flock/release-package.nix.tmpl): Nix's built-in fetcher
# downloads the release's web NAR and unpacks it. The NAR is the
# packages.web tree as-is (release.yml packs it): index.html, assets/,
# web-manifest.json, documents/ and favicon.svg, with no store references. The
# hash is the NAR hash of that tree.
let
  version = "0.0.4726-branch.dev-ui-cleanup-on-main-2026-12-10.48680755469";
  url = "https://github.com/lunarhue/metallic-flock-release/releases/download/branch-dev-ui-cleanup-on-main-2026-12-10-48680755469/metallic-flock-web.nar";
in
derivation {
  name = "metallic-flock-web-${version}";
  pname = "metallic-flock-web";
  inherit version url;
  urls = [ url ];
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-bxX9YBUKKspA87hGhLk5L1vP9vEYtW86T5rGipkDYhE=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
