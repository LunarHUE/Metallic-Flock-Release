# The netguard DaemonSet image of a release, the archive
# apps/netguard/image.nix builds. Nix's built-in fetcher downloads the
# release's NAR, whose root is the archive file, and unpacks it. The hash is
# the NAR hash of that file.
#
# The store name has no version, so a release whose archive is unchanged
# reuses the previous release's store path and nothing is downloaded.
# imageName and imageTag are the image reference baked into the archive's
# manifest.json; release.yml reads them from the archive it packs. The vmnet
# module names the DaemonSet image from them, never from anything else.
#
# Only `url`: Nix's builtin:fetchurl reads no other URL attribute.
let
  version = "0.0.3894-branch.issue-4635-yield-waiting-operations.51167064043";
  url = "https://abstract-s3.lunarhue.com/releases/download/branch-issue-4635-yield-waiting-operations-51167064043/netguard-image-linux-amd64.nar";
in
derivation {
  name = "docker-image-netguard.tar.gz";
  pname = "netguard-image";
  inherit version url;
  imageName = "metallic/netguard";
  imageTag = "qrm92hi77f53qk0hssy7mc275hprhq1x";
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-qjhlsRNpJFkPVJuF1XNCKbL9Y/Hgf/tFc/r+E7b+26w=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
