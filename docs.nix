# The controller docs release package, built the same way as the
# metallic-flock one (apps/metallic-flock/release-package.nix.tmpl): Nix's
# built-in fetcher downloads the release's docs NAR and unpacks it. The NAR is
# the packages.docs-controller tree as-is (release.yml packs it): the static
# Astro site built for the /docs base, with its Pagefind index and no store
# references. The hash is the NAR hash of that tree.
let
  version = "0.0.3894-branch.issue-4635-yield-waiting-operations.51167064043";
  url = "https://abstract-s3.lunarhue.com/releases/download/branch-issue-4635-yield-waiting-operations-51167064043/metallic-flock-docs.nar";
in
derivation {
  name = "metallic-flock-docs-${version}";
  pname = "metallic-flock-docs";
  inherit version url;
  urls = [ url ];
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-FlQJbwsSVKunlnapKzyeb4HSeRIHXhlOQir0tZ9NXMQ=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
