# We wrap the standard module signature to inject the flake's `self`
{ self }: 

{ config, lib, options, pkgs, ... }@args:

let
  cfg = config.services.metallic-flock;

  # OpenTofu for the SSO quick setup (sso-quick-setup.md §OpenTofu version).
  # The Okta and Keycloak setup modules need tofu >= 1.11 (ephemeral
  # variables carry the admin credential); nixos-25.05 ships 1.9.1. When the
  # node's pkgs is older, take the leaf package from the separately pinned
  # unstable set the cluster flake passes as the `unstablePkgs` specialArg
  # (read through `args` so a cluster repo that predates it still evaluates
  # and keeps the stable tofu — the controller then reports Okta/Keycloak
  # setup unavailable, tofu_too_old, instead of failing). A leaf binary only:
  # nothing else is taken from unstable.
  unstablePkgs = args.unstablePkgs or null;
  tofuPackage =
    if lib.versionAtLeast pkgs.opentofu.version "1.11" || unstablePkgs == null
    then pkgs.opentofu
    else unstablePkgs.opentofu;

  # The ssh-agent socket both metallic-flock and its transient reconcile unit
  # authenticate git through. Under /run/metallic-flock so it shares the tmpfs
  # RuntimeDirectory the deploy key already lives in (config.RunDir in Go).
  sshAgentSocket = "/run/metallic-flock/ssh-agent.sock";

  # Since NixOS 25.11 postgresql.service being active does not mean the roles and
  # databases exist; postgresql.target groups the follow-up units. 25.05 has no
  # such target. This module ships from the release flake and meets clusters on
  # either channel until every cluster has moved, so pick per channel (#1719).
  pgUnit = if config.systemd.targets ? postgresql then "postgresql.target" else "postgresql.service";

  # The k3s package the node's template chose (modules/k3s.nix, read from
  # cluster/platform.json). Live installers have no template modules and get
  # pkgs.k3s. The Go agent finds k3s and its host tools on this PATH.
  k3sPackage = lib.attrByPath [ "flock" "k3s" "package" ] pkgs.k3s config;
in {
  options.services.metallic-flock = with lib; {
    enable = mkEnableOption "Compute Flock Service";

    package = mkOption {
      type = types.package;
      # Grab the package we built in package.nix dynamically based on the target system
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.metallic-flock;
      description = "The Compute Flock package to use.";
    };

    # The externalized flake-template bundle (#3159). The shipped binary no
    # longer embeds flake-template/, flock-options-schema.json or
    # platform-target.json: this derivation is their on-disk home, mounted
    # read-only at /etc/metallic/flake-template below, and the agent opens
    # that directory at startup through nix.Load.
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

  # netguard of this release, for the lab network module. Live installers have
  # no template modules, and a cluster repo may be older than the option. The
  # option's value is read only with flock.vms.networks.enable on.
  config = lib.mkMerge [
    # #3159: the externalized flake-template bundle must be mounted at
    # /etc/metallic/flake-template on EVERY node this module imports,
    # including the controller live ISO where services.metallic-flock.enable
    # is force-disabled (apps/metallic-image/controller-image.nix). On that
    # ISO the installer runs as `metallic-flock controller iso` from an
    # autologin shell (not the systemd unit), and that process still calls
    # nix.Load at startup; without this mount it would error out on a missing
    # /etc/metallic/flake-template before it ever reached the disk picker.
    # The mount is a NixOS environment.etc .source pointing at a store path,
    # so it costs nothing on a node whose unit is disabled, and it tracks
    # cfg.flakeTemplatePackage (the option carries a default from this
    # release's self.packages.<system>.flake-template, overridden per image
    # where the controller/agent ISO modules need to pin a specific bundle).
    {
      environment.etc."metallic/flake-template".source = cfg.flakeTemplatePackage;
    }
    (lib.mkIf cfg.enable (lib.optionalAttrs (lib.hasAttrByPath [ "flock" "vms" "networks" "netguardPackage" ] options) {
    flock.vms.networks.netguardPackage = lib.mkDefault self.packages.${pkgs.stdenv.hostPlatform.system}.netguard;
  } // {
    # OpenTofu rides with the binary on controllers only: `metallic-flock sso
    # setup` (run as root on the controller, sso-quick-setup.md) shells out to
    # `tofu` to apply the embedded IdP module. Gated on cfg.mode == "controller"
    # (the runtime-mode axis, docs/architecture.md), the same gate as the
    # dashboard ports below, NOT k3s role or profile. tofu binds nothing; it
    # reaches the provider registry and the IdP API outbound over HTTPS.
    # Provider plugins are fetched on first use (not pre-fetched: air-gapped
    # controllers need a mirror, a follow-up).
    environment.systemPackages = [ cfg.package ]
      ++ lib.optional (cfg.mode == "controller") tofuPackage;

    # #3159: the externalized flake-template bundle mount lives in the
    # always-on mkMerge block above, not here — the controller live ISO
    # force-disables this service and still needs the mount. The reload
    # trigger on cfg.flakeTemplatePackage further down this block picks up
    # package bumps on the installed node via the systemd unit.

    networking.firewall = {
      # Ports 80 (plaintext) and 443 (HTTPS, 3c-6) are the controller dashboard
      # (1c/3c). Both gated on cfg.mode == "controller" — NOT profile/solo
      # (adopted solo agents must not open them). In HA every server-role node
      # resolves mode=controller and would open 80/443; acceptable for Phase 1
      # (solo has one server), revisited in phase 6. k3s runs with
      # --disable=traefik --disable=servicelb (see modules/k3s.nix +
      # nix/k3s_airgap_test.go), so nothing else claims :80/:443 via the silent
      # servicelb hostPort/PREROUTING DNAT — the controller binds them directly.
      # No 6443 here (#1238): the k3s apiserver port opens in modules/k3s.nix on
      # role=server nodes only. This unit also runs on k3s-less ISO installers.
      allowedTCPPorts = [ 10250 9000 22 ]
        ++ lib.optionals (cfg.mode == "controller") [ 80 443 ];
      allowedUDPPorts = [ 8472 5353 ];
    };

    # The ssh-agent that holds the node's git deploy key.
    #
    # It exists because git now runs IN-PROCESS (apps/metallic-flock/git) rather
    # than by exec'ing the git binary, and go-git cannot see GIT_SSH_COMMAND — it
    # never spawns ssh. Remote authentication therefore resolves through
    # SSH_AUTH_SOCK, and the key lives in this agent instead of in the
    # metallic-flock process, so it is not resident in that process's memory for
    # the life of the node.
    #
    # A separate unit rather than an in-process keyring: an in-process one would
    # put the key straight back into the address space this moves it out of.
    #
    # The socket path is FIXED rather than agent-chosen (-a). metallic-flock and
    # the transient reconcile unit both need to name it, and a path systemd owns
    # is one neither has to discover. RuntimeDirectory places it on tmpfs, so the
    # key never touches persistent storage through this path.
    systemd.services.metallic-flock-ssh-agent = {
      description = "Compute Flock SSH agent (git deploy key)";
      wantedBy = [ "multi-user.target" ];
      before = [ "metallic-flock.service" ];

      serviceConfig = {
        Type = "forking";
        # -D would keep it in the foreground and never fork; ssh-agent's own
        # daemonisation is what Type=forking is waiting for.
        ExecStart = "${pkgs.openssh}/bin/ssh-agent -a ${sshAgentSocket}";
        ExecStopPost = "${pkgs.coreutils}/bin/rm -f ${sshAgentSocket}";
        # The agent is a credential holder with no persistent state; if it dies
        # the keys die with it and metallic-flock reloads them on its next
        # credential install or restore.
        Restart = "always";
        RestartSec = 1;
        RuntimeDirectory = "metallic-flock";
        RuntimeDirectoryMode = "0700";
        RuntimeDirectoryPreserve = true;

        # #1706. The agent only creates one AF_UNIX path socket in its
        # RuntimeDirectory and answers on it. It stays root with no DynamicUser and no
        # PrivateUsers: ssh-agent accepts only peers with its own UID or root, and both
        # clients (metallic-flock, the transient reconcile unit) are root.
        # ProtectSystem=strict leaves the RuntimeDirectory writable, so -a and the
        # ExecStopPost rm still work. A path socket is not netns-scoped, so
        # PrivateNetwork does not hide it. No ~@resources: ssh-agent sets
        # RLIMIT_CORE=0 at start and exits if setrlimit fails.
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

        # #1319: the deploy key lives only in this process, so losing it to the
        # OOM killer breaks git until the next credential install. A few MiB.
        MemoryMin = "16M";
        OOMScoreAdjust = -900;
        ManagedOOMPreference = "omit";
      };
    };

    systemd.services.metallic-flock = {
      description = "Compute Flock Agent";
      after = [ "network-online.target" ]
        # The agent holds the deploy key that in-process git authenticates with;
        # starting before it would make the first fetch of a freshly booted node
        # fail on a socket that does not exist yet.
        ++ [ "metallic-flock-ssh-agent.service" ]
        ++ lib.optional (cfg.mode == "controller") pgUnit;
      # No k3s.service here, in any mode (#1273). metallic-flock starts k3s
      # itself (k3s's wantedBy is empty), so the ordering bought nothing.
      # On a server-role node k3s is Type=notify, and systemd holds any
      # metallic-flock start job behind a pending k3s start job, so every
      # crash or self-apply restart waited up to 90s per k3s attempt. That
      # is the process that recovers k3s and must keep node liveness up
      # through a k3s outage. The role is not the runtime mode, so an agent
      # on a server-role node had the same stall.
      requires = lib.optional (cfg.mode == "controller") pgUnit;
      # wants, not requires: if the agent dies for good, metallic-flock should keep
      # heartbeating and serving rather than be stopped with it. Git breaks, which
      # is loud on its own; losing liveness too would be worse.
      wants = [ "network-online.target" "metallic-flock-ssh-agent.service" ];
      wantedBy = [ "multi-user.target" ];

      # Never give up restarting the controller. With Restart=always but the default
      # start-limit (5 starts / 10s), systemd would mark the unit failed and stop after
      # a few fast crashes — leaving the node with no controller and no self-repair.
      # startLimitIntervalSec=0 disables that limit so it keeps retrying indefinitely.
      startLimitIntervalSec = 0;

      # Install-critical tools (git, nix, nixos-install-tools, disko, util-linux,
      # …) are factored into ./nix/install-tools.nix and SHARED with the
      # controller ISO's autologin installer shell (controller-image.nix) so the
      # two install paths can never drift. nixos-install needs the base utilities
      # during its "setting up /etc" and "installing the boot loader" phases.
      # Runtime-only tools below are appended here — the installer never execs
      # them, so they stay out of install-tools.nix (and off the controller ISO).
      path = (import ./nix/install-tools.nix pkgs) ++ (with pkgs; [
        procps iptables k3sPackage openssh nixos-option nixos-rebuild dmidecode
      ])
        # The controller's setup API (ssosetup) execs tofu itself; the unit's
        # PATH is not the system profile's. Same mode gate as above.
        ++ lib.optional (cfg.mode == "controller") tofuPackage;

      environment = {
        # NOT "${pkgs.path}": pkgs.path is a PATH value, and interpolating it
        # re-imports the whole nixpkgs tree as a SECOND store path
        # (<hash>-<orig-hash>-source: 425 MiB, ~81k files) — measured on a
        # v0.0.1637 agent closure, where that duplicate was the single largest
        # file count an install copies into /mnt. nixpkgs.flake.source is the
        # flake's own source (a string with context, already in the closure via
        # the nix registry); toString on the non-flake fallback never copies.
        NIX_PATH = "nixpkgs=${toString (if config.nixpkgs.flake.source != null then config.nixpkgs.flake.source else pkgs.path)}";
        # In-process git (apps/metallic-flock/git) authenticates to remotes
        # through this agent; go-git never spawns ssh, so GIT_SSH_COMMAND is
        # invisible to it. Threaded UNCONDITIONALLY: an agent node that loses
        # this cannot fetch, and installDeployCredentials refuses to adopt
        # rather than adopt a node that will never reconcile.
        SSH_AUTH_SOCK = sshAgentSocket;
        # Threaded UNCONDITIONALLY (never under optionalAttrs): every installed
        # node must always carry its profile so the process resolves
        # source=env. Gating this would reintroduce source=default and break
        # the metallic.local path. See config.resolveProfile.
        METALLIC_FLOCK_PROFILE = cfg.profile;
        # Update channel + PR number, threaded UNCONDITIONALLY alongside PROFILE
        # (same source=env invariant — the controller's updatecheck poller reads
        # METALLIC_UPDATE_CHANNEL and METALLIC_UPDATE_PR). Both options live in
        # the flock.* drop-in library (modules/update.nix), which installed nodes
        # always import.
        #
        # The `or` fallbacks cover TWO distinct absences, not one:
        #   (a) the two live ISOs enable this service but do NOT import the flock
        #       modules, so flock.update.* is undeclared there (host-verified:
        #       config.<undeclared>.x or default → default);
        #   (b) a one-generation SKEW window — the binary and the cluster module
        #       set land in different generations (the controller re-pushes
        #       modules/ on boot), so a node can carry this system.nix while
        #       modules/update.nix still predates flock.update.pullRequest.
        # On a settled installed node both options are declared, so the real
        # values always thread (source=env holds).
        METALLIC_UPDATE_CHANNEL = config.flock.update.channel or "stable";
        # Empty-string-when-null DELIBERATELY, not the releaseRef optionalAttrs
        # precedent below: the variable must always be PRESENT so source=env
        # holds on installed nodes, and updatecheck.ParsePullRequest reads an
        # empty value as "unset" (0 — no PR configured).
        METALLIC_UPDATE_PR =
          let pr = config.flock.update.pullRequest or null;
          in if pr == null then "" else toString pr;
        # FIPS 140-3 mode (#429), threaded UNCONDITIONALLY and EXPLICITLY. The
        # binary is built with GOFIPS140=v1.26.0, which bakes
        # DefaultGODEBUG=fips140=on into it — so leaving GODEBUG unset would turn
        # FIPS mode ON for every node, and an "off" here is load-bearing, not
        # redundant. The value is read once at process start; an env change
        # restarts this unit (see reloadTriggers below), never reloads it.
        #
        # `or "off"` covers the same two absences as METALLIC_UPDATE_CHANNEL:
        # the live ISOs (no flock modules imported) and a one-generation skew
        # where this system.nix lands before modules/security.nix. Both get the
        # pre-#429 behaviour, which is the safe direction.
        GODEBUG = lib.concatStringsSep "," (cfg.godebug
          ++ [ "fips140=${config.flock.security.fips or "off"}" ]);
      } // lib.optionalAttrs (cfg.releaseRef != "") {
        METALLIC_RELEASE_REF = cfg.releaseRef;
      }
      # Controller runtime settings (modules/controller.nix, modules/update.nix).
      # Threaded ONLY when the operator set them, unlike PROFILE/UPDATE_CHANNEL
      # above, for two reasons: (1) a node that sets none keeps a byte-identical
      # unit, so the upgrade that ships these options reloads (fd handoff)
      # instead of restarting; (2) the libs-go loader treats an env var as an
      # override, so an always-present empty METALLIC_FLOCK_AUTH_EXTERNAL_URL
      # would mask a hand-written config.yaml value, the only way to set it
      # before this option existed. The process's own defaults
      # (config/default.config.yaml) are today's behaviour. The `or` fallbacks
      # cover the same ISO and one-generation-skew absences as
      # METALLIC_UPDATE_CHANNEL.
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
      # Offline mode and fleet telemetry (modules/telemetry.nix, #2141).
      # Threaded only when set, like the controller settings above, so a node
      # that sets none keeps a byte-identical unit; unset means on
      # (telemetry.Resolve). The `or`
      # fallbacks cover the ISO and one-generation-skew absences.
      // lib.optionalAttrs (config.flock.offlineMode or false) {
        # config.Config.OfflineMode (offline_mode), shared with OTEL (#2050).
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
        # DELIBERATELY the systemPackages symlink, NOT "${cfg.package}/bin/...".
        #
        # Two things depend on it. (1) The unit body must not change on a
        # metallic-flock-only bump, or reloadTriggers below can never produce a
        # reload — an ExecStart carrying the store path changes on every version
        # and forces a restart, silently killing the whole fd-handoff path.
        # (2) tableflip re-execs os.Args[0] and offers no way to override it, so
        # with a store path the successor would re-exec the OLD binary and the
        # upgrade would be a no-op. LookPath passes a slash-containing path
        # through verbatim, so the symlink is resolved at exec time — and
        # activation (where /run/current-system flips) strictly precedes the
        # reload step, so by the time SIGHUP lands this already points at the new
        # binary. Valid only because environment.systemPackages = [ cfg.package ]
        # above guarantees the symlink exists and tracks cfg.package.
        ExecStart = "/run/current-system/sw/bin/metallic-flock ${cfg.mode}";
        DynamicUser = false;
        User = "root";
        Group = "root";
        Restart = "always";
        RestartSec = "5s";
        # Backstop for the stop path, NOT the fix. The process bounds its own
        # shutdown legs in-process (bounded gRPC drain + joined HTTP drain); this
        # only keeps a future unbounded wait from costing systemd's 90s default
        # and a SIGKILL — which is what every controller stop cost until
        # 2026-07-25, on every update, since a self-apply restarts this unit.
        #
        # > **Stale (corrected 2026-07-31)** — the "bounds its own shutdown legs
        # > in-process" claim above was TRUE OF THE DESIGN but FALSE OF THE
        # > RUNTIME until this date. The binary installed no signal handler at
        # > all (cmd/root.go called rootCmd.Execute(), never ExecuteContext), so
        # > SIGTERM hit Go's default disposition and killed the process
        # > instantly: the errgroup teardown, the bounded gRPC drain and the 30s
        # > detached terminal-generation write never ran, and this 45s budget
        # > bounded a drain that could not happen. The SIGTERM/SIGINT handler
        # > added in the same change as the reload wiring below makes the claim
        # > true for the first time. Kept rather than rewritten per docs/spec.md
        # > §8.4.
        #
        # 45s is derived, not guessed: the errgroup's legs stop CONCURRENTLY, so
        # the budget is a max, not a sum — the longest legitimate leg is the 30s
        # terminal-generation write (adoption/reconcile.go completeDetached),
        # which must survive a Postgres that is itself restarting in the same
        # switch. 30s + slack, well under the 90s default. Applies to both modes
        # deliberately: the agent's reconcile stop is bounded the same way.
        TimeoutStopSec = "45s";
        StateDirectory = "metallic-flock";
        CacheDirectory = "metallic-flock";

        # #1319: the heartbeat beats from this process every 5 s; under thrash
        # it stalls with everything else and the node goes dark without anything
        # having been killed. memory.min keeps its working set resident (about
        # 512M on a controller, less on an agent) and omit keeps systemd-oomd
        # (memory.nix in the template) from choosing its cgroup. The template's
        # system.slice carries the matching parent protection. No OOMScoreAdjust
        # yet: every child inherits it (shell scopes exec in place through
        # systemd-run --scope, and the nix flake/eval children), so a runaway
        # controller shell command would outlive every other process. It comes
        # with the Go side resetting the score in children (#1319 item 6).
        # Adding these lines changes the unit, so the first switch to a release
        # with them restarts metallic-flock once instead of reloading it.
        MemoryMin = if cfg.mode == "controller" then "512M" else "256M";
        MemoryLow = if cfg.mode == "controller" then "1G" else "512M";
        ManagedOOMPreference = "omit";

      }
      # Type=notify is what lets the fd handoff survive. Under the default
      # Type=simple systemd tracks the ExecStart pid as MAINPID; after a handoff
      # that process exits, systemd sees the main process die and — with
      # Restart=always and the default KillMode=control-group — kills the whole
      # cgroup including the brand-new successor, then restarts the unit. Worse
      # than no handoff at all. The successor instead sends MAINPID+READY=1 over
      # $NOTIFY_SOCKET, which re-points systemd at it before the old process
      # exits. NotifyAccess=all is required because that datagram comes from a
      # process that is not yet MAINPID (safe here: the unit runs as root).
      #
      # ISO-GATED. The live ISO runs this same unit with mode "agent iso" and
      # deliberately grows no upgrade machinery. It does send READY=1 anyway
      # (cmd/agent/iso.go), so this gate is belt-and-braces rather than the sole
      # protection — but without it, one edit that dropped that call would leave
      # the ISO hanging until TimeoutStartSec and then restart-looping forever
      # on startLimitIntervalSec=0. Only "agent iso" can reach this: the
      # controller ISO force-disables the service entirely and runs its
      # installer from a login shell, so "controller iso" is never a cfg.mode.
      // lib.optionalAttrs (!(lib.hasSuffix " iso" cfg.mode)) {
        Type = "notify";
        NotifyAccess = "all";

        # #1377: how long systemd waits for READY=1 before it kills the start
        # and (Restart=always, startLimitIntervalSec=0) tries again from zero.
        # The 90s default is shorter than the boot steps the Go side budgets
        # before READY. On a controller: db-connect pings up to 60 times 2s
        # apart (db.Connect, connectAttempts/connectDelay), about 2 min when
        # each ping fails fast, as it does on the local unix socket (a ping has
        # no timeout of its own, so a blackholed TCP db host can take longer);
        # then
        # db.Migrate runs under migrationTimeout, 10 min, which already holds
        # any wait for another controller's migration lock; then git-init, repo-access-guard,
        # hardware-config, the nixos snapshot and finalize steps, CA init and
        # the listeners, which take seconds. 10 + 2 + the rest is about 13 min,
        # so 20 min leaves headroom. The agent's pre-READY steps are shorter
        # and share the value. It stays finite so a start that truly hangs is
        # still killed and retried. Two costs: a hung start now holds a
        # switch's restart job for up to 20 min instead of 90s, and 20 min must
        # stay under selfapply's applyingDeadline (30 min) and reconcile's
        # nodeReconcileTimeout (45 min). db/unit_timeout_test.go fails if the
        # Go budgets outgrow this line. Adding it changes the unit, so the
        # first switch to a release with it restarts metallic-flock once
        # instead of reloading it. Inside the ISO gate: the ISO unit is not
        # Type=notify and keeps the default.
        TimeoutStartSec = "20min";

        # SIGHUP to the main pid triggers the in-process listener handoff.
        #
        # coreutils, NOT "${cfg.package}/bin/...", and this is load-bearing: any
        # cfg.package interpolation in the unit body re-embeds a store path that
        # moves on every version bump, which changes the unit, which forces a
        # restart instead of a reload — silently disabling the entire path this
        # block exists to enable. coreutils does not move when metallic-flock
        # does.
        #
        # Inside the ISO gate with Type/NotifyAccess: the ISO binary installs no
        # HUP handler, so an ExecReload there would let a manual
        # `systemctl reload` kill the process on HUP's default disposition
        # (Restart=always recovers, but a reload verb that kills is worse than
        # no reload verb). Without ExecReload, reload on the ISO is simply
        # refused.
        ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
      };

      # A package-only bump must RELOAD (fd handoff, no downtime) rather than
      # stop/start. switch-to-configuration reloads when the only unit-file
      # delta is X-Reload-Triggers or ExecReload, and restarts on any other
      # delta — restart winning when a unit lands on both lists. Combined with
      # the store-path-free ExecStart above, that gives exactly the split we
      # need:
      #
      #   package bump only  → X-Reload-Triggers differs → reload → fd handoff
      #   env / mode change  → [Service] body differs    → restart (fresh env)
      #   both               → body differs              → restart
      #
      # The restart case is the important one to preserve. reloadIfChanged was
      # REJECTED precisely because it converts any unit change into a reload,
      # including a changed environment= block — and a re-exec'd process
      # inherits the OLD environ, so METALLIC_FLOCK_PROFILE and
      # METALLIC_UPDATE_CHANNEL would silently go stale and break the
      # source=env invariant. Env changes must restart.
      # cfg.flakeTemplatePackage reloads the unit only for controllers: agents
      # never read /etc/metallic/flake-template, so a template-only bump has
      # no effect on them, and listing it would HUP every agent on every
      # template bump (noise + brief downtime for no behavior change).
      reloadTriggers = lib.optionals (!(lib.hasSuffix " iso" cfg.mode))
        ([ cfg.package ] ++ lib.optional (cfg.mode == "controller") cfg.flakeTemplatePackage);

      # Turns the restart case from stop → activate → start into a single
      # systemctl restart, removing the activation-window gap. This is the
      # baseline for every path that still restarts.
      stopIfChanged = false;
    };

    # GC roots for the baked offline flake-input sources. The controller self-install
    # copies the cluster input SOURCES into this node's store and records them in
    # /etc/metallic/offline-inputs (node/install persistOfflineSources). Those sources
    # are flake INPUTS, not part of any system closure, so `nix-collect-garbage` would
    # delete them and break offline reconcile. This oneshot (re)creates one GC root per
    # manifest entry on every boot — idempotent, and a no-op when the manifest is absent
    # (adopted agents, or a controller from a non-offline ISO), so it is safe on every
    # node. A failed root is surfaced as a failed unit (diagnosable), not swallowed.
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
