# The Multus CNI image archive of a release, the one
# nix/airgap/multus-cni.nix builds. Nix's built-in fetcher downloads the
# release's NAR, whose root is the archive file, and unpacks it. The hash is
# the NAR hash of that file.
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
  url = "https://abstract-s3.lunarhue.com/releases/download/branch-issue-4635-yield-waiting-operations-51167064043/multus-cni-image-linux-amd64.nar";
in
derivation {
  name = "oci-image-multus-cni.tar.gz";
  pname = "multus-cni-archive";
  inherit version url;
  imageRef = "ghcr.io/k8snetworkplumbingwg/multus-cni@sha256:5650fddaf5c1ef3ba573ee3dd7df136dee4db56d2da9e94c759f7d9143b9c9b1";
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-WGrsoz9Ez4IaywZn/Y5zfM32GY0VrCWH7+jVf4FEbbo=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
