{ self }:

{ config, lib, options, pkgs, ... }@args:

let
  cfg = config.services.metallic-flock;

  # The Okta and Keycloak SSO setup modules need tofu >= 1.11. On an older
  # pkgs, take only this leaf package from the cluster flake's `unstablePkgs`
  # specialArg. It is read through `args` so a cluster repo without it still
  # evaluates; the controller then reports tofu_too_old.
  unstablePkgs = args.unstablePkgs or null;
  tofuPackage =
    if lib.versionAtLeast pkgs.opentofu.version "1.11" || unstablePkgs == null
    then pkgs.opentofu
    else unstablePkgs.opentofu;
  # The SSO setup providers, read from the store so `tofu init` never reaches
  # a registry. The metallic-flock unit and login shells both get the path.
  # null when `self` is a release flake that does not export the mirror; SSO
  # setup then downloads providers from the registry.
  tofuProviderMirror = self.packages.${pkgs.stdenv.hostPlatform.system}.tofu-provider-mirror or null;
  # The runtime mode gate, not k3s role or profile (docs/architecture.md).
  tofuProviderMirrorEnv = lib.optionalAttrs (cfg.mode == "controller" && tofuProviderMirror != null) {
    METALLIC_FLOCK_TOFU_PROVIDER_MIRROR = "${tofuProviderMirror}";
  };

  # Shared with the transient reconcile unit, on the tmpfs RuntimeDirectory.
  sshAgentSocket = "/run/metallic-flock/ssh-agent.sock";

  # From NixOS 25.11, an active postgresql.service does not mean the roles and
  # databases exist; postgresql.target groups the follow-up units. 25.05 has
  # no such target, and this module meets clusters on either channel.
  pgUnit = if config.systemd.targets ? postgresql then "postgresql.target" else "postgresql.service";

  # The template's k3s package (modules/k3s); live installers have no
  # template modules. The Go agent finds k3s and its host tools on this PATH.
  k3sPackage = lib.attrByPath [ "flock" "k3s" "package" ] pkgs.k3s config;
in {
  options.services.metallic-flock = with lib; {
    enable = mkEnableOption "Compute Flock Service";

    package = mkOption {
      type = types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.metallic-flock;
      description = "The Compute Flock package to use.";
    };

    # Mounted at /etc/metallic/flake-template; nix.Load opens it at startup.
    flakeTemplatePackage = mkOption {
      type = types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.flake-template;
      description = "The flake-template bundle package (flake-template/, flock-options-schema.json, platform-target.json, bundle-manifest.json).";
    };

    mode = mkOption {
      type = types.str;
      default = "agent";
      description = ''
        Subcommand passed to metallic-flock. Valid values:
          "agent"         — installed node (heartbeat + reconcile)
          "agent iso"     — live ISO (adoption + install + reboot)
          "controller"    — controller node
      '';
    };

    releaseRef = mkOption {
      type = types.str;
      default = "";
      description = ''
        Git ref in lunarhue/metallic-flock-release this image was built for
        (exported as METALLIC_RELEASE_REF). The agent install does NOT
        override the cluster flake with it: the node always installs the
        release the cluster repo's flake.lock pins, and the install log
        compares the two (#478). Also the controller's dev `?rev=` seed
        fallback and the doctor release-source signal.
      '';
    };

    godebug = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "x509negativeserial=1" ];
      description = ''
        Extra GODEBUG settings (`name=value`) for the metallic-flock unit. A
        list so several modules can contribute and the definitions MERGE —
        systemd.services.<n>.environment.GODEBUG is a single string that two
        modules cannot both define. system.nix joins this list with the
        fips140 setting from flock.security.fips, which is always appended
        LAST so it wins over any fips140 entry here (Go's GODEBUG parser lets
        the later of two duplicate settings win).
      '';
    };

    profile = mkOption {
      type = types.enum [ "solo" "production" ];
      default = "production";
      description = ''
        Operating profile, passed to metallic-flock via METALLIC_FLOCK_PROFILE.
          "solo"        — single-node convenience profile (listens on :80)
          "production"  — multi-node profile (listens on :8080)
        On installed nodes this is set by the generated cluster config
        (services.metallic-flock.profile in node-default.nix), so the process
        resolves profile=...source=env. source=default would mean this thread
        broke.
      '';
    };
  };

  config = lib.mkMerge [
    # Mounted even with the service disabled: the controller live ISO
    # force-disables the unit but runs `metallic-flock controller iso` from a
    # login shell, and that process calls nix.Load at startup.
    {
      environment.etc."metallic/flake-template".source = cfg.flakeTemplatePackage;
    }
    # netguard and the prebuilt images of this release, for the lab network
    # module. Live installers have no template modules, and a cluster repo
    # may predate any of these options.
    # `//` is shallow, so both settings share one flock.vms.networks set.
    (lib.mkIf cfg.enable (lib.optionalAttrs (lib.hasAttrByPath [ "flock" "vms" "networks" "netguardPackage" ] options) {
    flock.vms.networks = {
      netguardPackage = lib.mkDefault self.packages.${pkgs.stdenv.hostPlatform.system}.netguard;
    } // lib.optionalAttrs (lib.hasAttrByPath [ "flock" "vms" "networks" "netguardImagePackage" ] options) {
      netguardImagePackage = lib.mkDefault self.packages.${pkgs.stdenv.hostPlatform.system}.netguard-image;
    } // lib.optionalAttrs (lib.hasAttrByPath [ "flock" "vms" "networks" "gatewayImagePackage" ] options) {
      gatewayImagePackage = lib.mkDefault self.packages.${pkgs.stdenv.hostPlatform.system}.netguard-gateway-archive;
    } // lib.optionalAttrs (lib.hasAttrByPath [ "flock" "vms" "networks" "multusImagePackage" ] options) {
      multusImagePackage = lib.mkDefault self.packages.${pkgs.stdenv.hostPlatform.system}.multus-cni-archive;
    };
  } // {
    # `metallic-flock sso setup` shells out to tofu. The gate is the runtime
    # mode (docs/architecture.md), not k3s role or profile.
    environment.systemPackages = [ cfg.package ]
      ++ lib.optional (cfg.mode == "controller") tofuPackage;
    environment.variables = tofuProviderMirrorEnv;
    # Preserve the mirror path across sudo so `sudo metallic-flock sso setup`
    # stays offline without disabling sudo's env_reset.
    security.sudo.extraConfig = lib.mkIf (cfg.mode == "controller" && tofuProviderMirror != null) ''
      Defaults env_keep += "METALLIC_FLOCK_TOFU_PROVIDER_MIRROR"
    '';

    networking.firewall = {
      # The dashboard's 80 and 443 gate on the runtime mode, not the profile:
      # adopted solo agents must not open them. 6443 opens in modules/k3s
      # on role=server nodes only, since this unit also runs on k3s-less ISOs.
      allowedTCPPorts = [ 10250 9000 22 ]
        ++ lib.optionals (cfg.mode == "controller") [ 80 443 ];
      allowedUDPPorts = [ 8472 5353 ];
    };

    # Holds the git deploy key. In-process go-git never spawns ssh, so remote
    # auth goes through SSH_AUTH_SOCK, and a separate unit keeps the key out of
    # metallic-flock's address space.
    systemd.services.metallic-flock-ssh-agent = {
      description = "Compute Flock SSH agent (git deploy key)";
      wantedBy = [ "multi-user.target" ];
      before = [ "metallic-flock.service" ];

      serviceConfig = {
        Type = "forking";
        # Type=forking waits for ssh-agent's own daemonisation; -D never forks.
        ExecStart = "${pkgs.openssh}/bin/ssh-agent -a ${sshAgentSocket}";
        ExecStopPost = "${pkgs.coreutils}/bin/rm -f ${sshAgentSocket}";
        # Stateless: metallic-flock reloads the key on its next credential
        # install.
        Restart = "always";
        RestartSec = 1;
        RuntimeDirectory = "metallic-flock";
        RuntimeDirectoryMode = "0700";
        RuntimeDirectoryPreserve = true;

        # Root (no DynamicUser or PrivateUsers), since ssh-agent accepts only
        # peers with its own UID or root. A path socket is not netns-scoped, so
        # PrivateNetwork does not hide it. No ~@resources: ssh-agent exits if
        # setting RLIMIT_CORE=0 fails.
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        PrivateNetwork = true;
        IPAddressDeny = "any";
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
        RestrictAddressFamilies = [ "AF_UNIX" ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" ];
        UMask = "0077";

        # The deploy key lives only in this process, so losing it to the OOM
        # killer breaks git until the next credential install.
        MemoryMin = "16M";
        OOMScoreAdjust = -900;
        ManagedOOMPreference = "omit";
      };
    };

    systemd.services.metallic-flock = {
      description = "Compute Flock Agent";
      after = [ "network-online.target" ]
        # Without the agent socket, the first git fetch after boot fails.
        ++ [ "metallic-flock-ssh-agent.service" ]
        ++ lib.optional (cfg.mode == "controller") pgUnit;
      # No k3s.service ordering: a server-role k3s is Type=notify, so every
      # start would queue behind a pending k3s start. This process starts and
      # recovers k3s, and must keep liveness up through a k3s outage.
      requires = lib.optional (cfg.mode == "controller") pgUnit;
      # wants, not requires: if the ssh-agent dies for good, git breaks loudly
      # but metallic-flock keeps heartbeating and serving.
      wants = [ "network-online.target" "metallic-flock-ssh-agent.service" ];
      wantedBy = [ "multi-user.target" ];

      # Never give up restarting. The default start limit would mark the unit
      # failed after a few fast crashes and leave the node with no self-repair.
      startLimitIntervalSec = 0;

      # ./nix/install-tools.nix is shared with the controller ISO's installer
      # shell; runtime-only tools go here and stay off the ISO.
      path = (import ./nix/install-tools.nix pkgs) ++ (with pkgs; [
        procps iptables k3sPackage openssh nixos-option nixos-rebuild dmidecode
      ])
        # The SSO setup API execs tofu; the unit PATH is not the system profile.
        ++ lib.optional (cfg.mode == "controller") tofuPackage
        # The restore-settle boot step execs psql as postgres.
        ++ lib.optional (cfg.mode == "controller" && config.services.postgresql.enable)
          config.services.postgresql.package;

      environment = {
        # Not "${pkgs.path}", which copies nixpkgs into the store a second time.
        # flake.source is already in the closure; toString never copies.
        NIX_PATH = "nixpkgs=${toString (if config.nixpkgs.flake.source != null then config.nixpkgs.flake.source else pkgs.path)}";
        # Unconditional: in-process git authenticates only through this
        # socket, and a node without it can never fetch or reconcile.
        SSH_AUTH_SOCK = sshAgentSocket;
        # Unconditional: an installed node resolves its profile from source=env,
        # and source=default breaks the metallic.local path.
        METALLIC_FLOCK_PROFILE = cfg.profile;
        # Unconditional for the same source=env invariant. Every `or` fallback
        # in this block covers two absences: the live ISOs enable this service
        # without the template modules, and for one generation a node can run
        # this system.nix beside a template that predates the option. A settled
        # node declares every option, so the real value threads.
        METALLIC_UPDATE_CHANNEL = config.flock.update.channel or "stable";
        # Always present, empty when null, so source=env holds; the reader
        # takes an empty value as no PR configured.
        METALLIC_UPDATE_PR =
          let pr = config.flock.update.pullRequest or null;
          in if pr == null then "" else toString pr;
        # Always explicit: the GOFIPS140 build defaults fips140=on, so "off" is
        # load-bearing. Read once at start; a change restarts the unit.
        GODEBUG = lib.concatStringsSep "," (cfg.godebug
          ++ [ "fips140=${config.flock.security.fips or "off"}" ]);
      } // lib.optionalAttrs (cfg.releaseRef != "") {
        METALLIC_RELEASE_REF = cfg.releaseRef;
      } // tofuProviderMirrorEnv
      # The settings below thread only when set: a node that sets none keeps a
      # byte-identical unit, so the upgrade that ships an option reloads. The
      # libs-go loader treats any env var as an override, so an empty one would
      # mask a hand-written config.yaml value.
      // lib.optionalAttrs ((config.flock.controller.advertiseAddress or null) != null) {
        METALLIC_FLOCK_ADVERTISE_ADDRESS = config.flock.controller.advertiseAddress;
      }
      // lib.optionalAttrs ((config.flock.controller.externalURL or null) != null) {
        METALLIC_FLOCK_AUTH_EXTERNAL_URL = config.flock.controller.externalURL;
      }
      // lib.optionalAttrs ((config.flock.controller.graphqlStream.maxStreams or null) != null) {
        METALLIC_FLOCK_GRAPHQL_STREAM_MAX_STREAMS = toString config.flock.controller.graphqlStream.maxStreams;
      }
      // lib.optionalAttrs ((config.flock.controller.graphqlStream.maxReservations or null) != null) {
        METALLIC_FLOCK_GRAPHQL_STREAM_MAX_RESERVATIONS = toString config.flock.controller.graphqlStream.maxReservations;
      }
      // lib.optionalAttrs ((config.flock.controller.graphqlStream.maxOperations or null) != null) {
        METALLIC_FLOCK_GRAPHQL_STREAM_MAX_OPERATIONS = toString config.flock.controller.graphqlStream.maxOperations;
      }
      // lib.optionalAttrs (!(config.flock.update.check or true)) {
        METALLIC_FLOCK_UPDATE_CHECK_ENABLED = "false";
      }
      // lib.optionalAttrs ((config.flock.update.checkInterval or null) != null) {
        METALLIC_FLOCK_UPDATE_CHECK_INTERVAL = config.flock.update.checkInterval or null;
      }
      // lib.optionalAttrs (config.flock.offlineMode or false) {
        METALLIC_FLOCK_OFFLINE_MODE = "true";
      }
      // lib.optionalAttrs ((config.flock.telemetry.enable or null) != null) {
        FLOCK_TELEMETRY = if config.flock.telemetry.enable then "on" else "off";
      }
      // lib.optionalAttrs ((config.flock.telemetry.allLogs or null) != null) {
        FLOCK_TELEMETRY_ALL_LOGS = config.flock.telemetry.allLogs;
      }
      // lib.optionalAttrs ((config.flock.telemetry.endpoint or "") != "") {
        FLOCK_TELEMETRY_ENDPOINT = config.flock.telemetry.endpoint;
      }
      // lib.optionalAttrs ((config.flock.telemetry.tokenFile or null) != null) {
        FLOCK_TELEMETRY_TOKEN_FILE = config.flock.telemetry.tokenFile;
      };

      serviceConfig = {
        # The systemPackages symlink, not "${cfg.package}/bin/...". A store path
        # changes the unit on every bump, so reloadTriggers could never reload.
        # tableflip also re-execs os.Args[0], which would be the old binary.
        # Activation flips the symlink before the reload sends SIGHUP.
        ExecStart = "/run/current-system/sw/bin/metallic-flock ${cfg.mode}";
        DynamicUser = false;
        User = "root";
        Group = "root";
        Restart = "always";
        RestartSec = "5s";
        # A backstop over the longest concurrent shutdown leg, the detached
        # terminal-generation write that must outlast a restarting Postgres.
        TimeoutStopSec = "45s";
        StateDirectory = "metallic-flock";
        CacheDirectory = "metallic-flock";

        # The heartbeat beats from this process; under thrash it stalls and the
        # node goes dark. memory.min keeps its working set resident and omit
        # keeps systemd-oomd off its cgroup. No OOMScoreAdjust: every child
        # inherits it, so a runaway shell command would outlive everything.
        MemoryMin = if cfg.mode == "controller" then "512M" else "256M";
        MemoryLow = if cfg.mode == "controller" then "1G" else "512M";
        ManagedOOMPreference = "omit";
      }
      # Type=notify keeps the fd handoff alive: under Type=simple the old pid
      # exiting makes systemd kill the cgroup, successor included. The successor
      # sends MAINPID+READY=1 before it is MAINPID, so NotifyAccess=all. The
      # "agent iso" unit has no upgrade machinery and keeps Type=simple.
      // lib.optionalAttrs (!(lib.hasSuffix " iso" cfg.mode)) {
        Type = "notify";
        NotifyAccess = "all";

        # Covers the controller's pre-READY budget (db connect retries, then
        # migrations) and stays under selfapply's applyingDeadline and
        # reconcile's nodeReconcileTimeout. db/unit_timeout_test.go checks the
        # Go side. Finite, so a hung start is still killed and retried.
        TimeoutStartSec = "20min";

        # SIGHUP starts the listener handoff. coreutils, not cfg.package, whose
        # path moves on every bump and would turn each reload into a restart.
        # The ISO binary has no HUP handler, so the ISO unit has no reload verb.
        ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
      };

      # switch-to-configuration reloads when only X-Reload-Triggers differs and
      # restarts on any other unit change:
      #   package bump only  -> reload (fd handoff, no downtime)
      #   env or mode change -> restart (fresh environ)
      # Not reloadIfChanged: a re-exec'd process inherits the old environ, so
      # env changes must restart. Agents never read the template bundle, so
      # only controllers reload on it.
      reloadTriggers = lib.optionals (!(lib.hasSuffix " iso" cfg.mode))
        ([ cfg.package ] ++ lib.optional (cfg.mode == "controller") cfg.flakeTemplatePackage);

      # One systemctl restart, with no gap across activation.
      stopIfChanged = false;
    };

    # GC roots for the offline flake-input sources listed in
    # /etc/metallic/offline-inputs. Inputs belong to no system closure, so GC
    # would delete them and break offline reconcile.
    systemd.services.metallic-offline-gcroots = {
      description = "Create/repair GC roots for baked offline flake input sources";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" "nix-daemon.socket" ];
      before = [ "nix-gc.service" ];
      path = with pkgs; [ nix coreutils ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        manifest=/etc/metallic/offline-inputs
        if [ ! -f "$manifest" ]; then
          echo "metallic-offline-gcroots: no manifest at $manifest; nothing to root"
          exit 0
        fi
        rootdir=/nix/var/nix/gcroots/metallic-offline-inputs
        mkdir -p "$rootdir"
        rc=0
        while IFS='=' read -r name path; do
          case "$name" in ""|"#"*) continue ;; esac
          if [ -e "$path" ]; then
            if nix-store --add-root "$rootdir/$name" --realise "$path" >/dev/null; then
              echo "rooted $name -> $path"
            else
              echo "ERROR: failed to root $name -> $path" >&2; rc=1
            fi
          else
            echo "ERROR: offline source $name missing from store: $path" >&2; rc=1
          fi
        done < "$manifest"
        exit $rc
      '';
    };
  }))
  ];
}
