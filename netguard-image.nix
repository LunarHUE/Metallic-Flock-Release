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
  version = "0.0.3618";
  url = "https://abstract-s3.lunarhue.com/releases/download/v0.0.3618/netguard-image-linux-amd64.nar";
in
derivation {
  name = "docker-image-netguard.tar.gz";
  pname = "netguard-image";
  inherit version url;
  imageName = "metallic/netguard";
  imageTag = "2cqf78mk34msqd6w26dj02dl9lnws82d";
  system = "builtin";
  builder = "builtin:fetchurl";
  unpack = true;
  executable = false;
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = "sha256-msTdhBRV/OxFu1kA2pCApCu/tFzGk859lZA+cFVaJqU=";
  preferLocalBuild = true;
  impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
}
