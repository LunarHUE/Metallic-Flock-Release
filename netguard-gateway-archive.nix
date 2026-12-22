# The NAT gateway image archive of a release, the one
# apps/netguard/gateway-archive.nix builds. Nix's built-in fetcher downloads
# the release's NAR, whose root is the archive file, and unpacks it. The hash
# is the NAR hash of that file.
#
# The store name has no version, so a release whose archive is unchanged
# reuses the previous release's store path and nothing is downloaded.
# imageRef is the digest reference pods name. The archive's index names the
# same manifest by its airgap- tag (nix/airgap/oci-archive.nix), and
# release.yml derives imageRef from that index. The vmnet module imports the
# archive only when its pods ask for exactly that reference.
#
# Only `url`: Nix's builtin:fetchurl reads no other URL attribute.
let
  version = "0.0.3894-branch.issue-4635-yield-waiting-operations.51167064043";
  url = "https://abstract-s3.lunarhue.com/releases/download/branch-issue-4635-yield-waiting-operations-51167064043/netguard-gateway-image-linux-amd64.nar";
in
derivation {
  name = "oci-image-netguard-gateway.tar.gz";
  pname = "netguard-gateway-archive";
  inherit version url;
  imageRef = "ghcr.io/lunarhue/netguard-gateway@sha256:281aafa828280c3bada7fcb693c02ff054bf626c6d18e88509e4896ed406da76";
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-Fq5/BKNJ8kHZtuNhcaGoV7CQA8ANqtFlNXHEv3LqX8Q=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
