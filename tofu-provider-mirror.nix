# The OpenTofu provider mirror of a release, the tree
# apps/metallic-flock/nix/tofu-provider-mirror.nix builds. Nix's built-in
# fetcher downloads the release's NAR and unpacks it. The NAR is the
# packages.tofu-provider-mirror tree as-is (release.yml packs it): one
# registry.opentofu.org/<namespace>/<type>/<version>/linux_amd64/ directory per
# pinned provider, with no store references. The hash is the NAR hash of that
# tree.
#
# The store name has no version, so a release whose provider pins are
# unchanged reuses the previous release's store path: nothing is downloaded and
# the metallic-flock unit environment, which names the path, does not change.
#
# Only `url`: Nix's builtin:fetchurl reads no other URL attribute.
let
  version = "0.0.3894-branch.issue-4635-yield-waiting-operations.51167064043";
  url = "https://abstract-s3.lunarhue.com/releases/download/branch-issue-4635-yield-waiting-operations-51167064043/tofu-provider-mirror-linux-amd64.nar";
in
derivation {
  name = "tofu-provider-mirror";
  pname = "tofu-provider-mirror";
  inherit version url;
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-7sV+hqII6ZDH3RzQcRRcNEqUuf7jG+pOiWKBcHavJds=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
