# The web app release package, built the same way as the metallic-flock one
# (apps/metallic-flock/release-package.nix.tmpl): Nix's built-in fetcher
# downloads the release's web NAR and unpacks it. The NAR is the
# packages.web tree as-is (release.yml packs it): index.html, assets/,
# web-manifest.json, documents/ and favicon.svg, with no store references. The
# hash is the NAR hash of that tree.
let
  version = "0.0.5622-branch.dev-ui-test-release-2026-12-24.51541167432";
  url = "https://abstract-s3.lunarhue.com/releases/download/branch-dev-ui-test-release-2026-12-24-51541167432/metallic-flock-web.nar";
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
  outputHash = "sha256-4NkWe+YXuov97KUyl4we81JlGgj0BxFhXG/KZnRLy4o=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
