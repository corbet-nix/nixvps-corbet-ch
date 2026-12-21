# SPDX-License-Identifier: MIT OR Apache-2.0
# cnwd.nix -- parameterized NixOS module for the cnwd node self-recovery
# watchdog.
#
# This module lives in a public repository and carries no deployment facts,
# private hostnames, IP addresses, VM identifiers, or secret paths. The
# caller supplies the cnwd binary package, optional cbrm CLI package, node
# table, API server endpoints, and credentials wiring.
#
# Enable via `nixvps.cnwd.enable = true;`.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixvps.cnwd;

  validThresholdKeys = [
    "not_ready_min"
    "cooldown"
    "max_failed_attempts"
    "attempt_timeout"
    "stop_timeout"
    "start_timeout"
    "ready_timeout"
    "poll"
  ];

  invalidThresholdKeys = lib.filter (k: !(builtins.elem k validThresholdKeys)) (
    builtins.attrNames cfg.thresholds
  );

  vmIds = map (n: n.vm) cfg.nodes;

  renderNode =
    node:
    {
      inherit (node)
        name
        vm
        public
        backbone
        ;
    }
    // lib.optionalAttrs (node.netbird != null) {
      inherit (node) netbird;
    };

  configData = {
    nodes = map renderNode cfg.nodes;
    kube_servers = cfg.kubeServers;
    kubeconfig_extract = cfg.kubeconfigExtract;
    log_prefix = cfg.logPrefix;
    cluster_name = cfg.clusterName;
    cfg = cfg.thresholds;
  }
  // lib.optionalAttrs (cfg.kubeconfigSecret != null) {
    kubeconfig_secret = cfg.kubeconfigSecret;
  }
  // lib.optionalAttrs (cfg.heartbeatUrl != null) {
    heartbeat_url = cfg.heartbeatUrl;
  }
  // lib.optionalAttrs (cfg.heartbeatToken != null) {
    heartbeat_token = cfg.heartbeatToken;
  }
  // lib.optionalAttrs (cfg.statusStripPrefix != null) {
    status_strip_prefix = cfg.statusStripPrefix;
  };

  configFile = (pkgs.formats.json { }).generate "${cfg.serviceName}-config.json" configData;

  nodeSubmodule = lib.types.submodule {
    options = {
      name = lib.mkOption {
        type = lib.types.str;
        description = "Cluster node name as reported by the Kubernetes API.";
      };

      vm = lib.mkOption {
        type = lib.types.str;
        description = "Provider VM identifier passed to the panel CLI.";
      };

      public = lib.mkOption {
        type = lib.types.str;
        description = "Public IP address or hostname probed for reachability.";
      };

      backbone = lib.mkOption {
        type = lib.types.str;
        description = "Backbone IP address or hostname probed for reachability.";
      };

      netbird = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional overlay address carried for deployment-table parity.";
      };
    };
  };
in
{
  options.nixvps.cnwd = {
    enable = lib.mkEnableOption "cnwd node self-recovery watchdog";

    serviceName = lib.mkOption {
      type = lib.types.str;
      default = "cnwd";
      description = ''
        Name of the systemd service, timer, and `StateDirectory`. Override to
        preserve an existing unit name and state directory across migrations.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      description = "Package providing the `cnwd` executable (caller-supplied).";
    };

    cbrmPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "Optional package providing the `cbrm` panel CLI; added to unit `PATH` when set.";
    };

    user = lib.mkOption {
      type = lib.types.str;
      description = "System user account under which the watchdog service runs.";
    };

    home = lib.mkOption {
      type = lib.types.str;
      description = ''
        Value of `HOME` for the service environment. `cnwd` resolves relative
        `kubeconfigSecret` paths against `HOME`.
      '';
    };

    sopsAgeKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional path exported as `SOPS_AGE_KEY_FILE` for unsealing the kubeconfig.";
    };

    credentialsCommand = lib.mkOption {
      type = lib.types.nullOr (lib.types.either lib.types.path lib.types.str);
      default = null;
      description = "Optional executable path or command exported as `CBRM_CREDENTIALS_CMD`.";
    };

    extraEnvironment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Additional environment variables merged into the watchdog service environment.";
    };

    nodes = lib.mkOption {
      type = lib.types.listOf nodeSubmodule;
      default = [ ];
      description = "Cluster nodes monitored by `cnwd`. Must be non-empty when enabled.";
    };

    kubeServers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Kubernetes API server URLs tried in order. Must be non-empty when enabled.";
    };

    kubeconfigSecret = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional path to the sops-encrypted kubeconfig file (relative to `home` or absolute).";
    };

    kubeconfigExtract = lib.mkOption {
      type = lib.types.str;
      default = "[\"kubeconfig\"]";
      description = "`sops --extract` expression selecting the kubeconfig value.";
    };

    heartbeatUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional external heartbeat endpoint URL.";
    };

    heartbeatToken = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional bearer token sent with heartbeat POST requests.";
    };

    logPrefix = lib.mkOption {
      type = lib.types.str;
      default = "cnwd";
      description = "Program prefix emitted on journal lines.";
    };

    clusterName = lib.mkOption {
      type = lib.types.str;
      default = "cluster";
      description = "Human-readable cluster name used in diagnostic messages.";
    };

    statusStripPrefix = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional prefix stripped from node names in status output.";
    };

    thresholds = lib.mkOption {
      type = lib.types.attrsOf lib.types.int;
      default = { };
      description = ''
        Optional threshold overrides written to the JSON `cfg` object. Allowed
        keys: `not_ready_min`, `cooldown`, `max_failed_attempts`,
        `attempt_timeout`, `stop_timeout`, `start_timeout`, `ready_timeout`,
        `poll`.
      '';
    };

    onCalendar = lib.mkOption {
      type = lib.types.str;
      default = "*:0/5";
      description = "systemd `OnCalendar=` schedule for the watchdog timer.";
    };

    randomizedDelaySec = lib.mkOption {
      type = lib.types.str;
      default = "30s";
      description = "systemd `RandomizedDelaySec=` jitter for the watchdog timer.";
    };

    timeoutStartSec = lib.mkOption {
      type = lib.types.str;
      default = "3600";
      description = "systemd `TimeoutStartSec=` bound on a single watchdog run.";
    };

    extraPath = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Additional packages appended to the watchdog service `PATH`.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.nodes != [ ];
        message = "nixvps.cnwd.nodes must not be empty";
      }
      {
        assertion = cfg.kubeServers != [ ];
        message = "nixvps.cnwd.kubeServers must not be empty";
      }
      {
        assertion = lib.all (vm: vm != "") vmIds;
        message = "nixvps.cnwd.nodes: every node.vm must be non-empty";
      }
      {
        assertion = builtins.length (lib.unique vmIds) == builtins.length vmIds;
        message = "nixvps.cnwd.nodes: node.vm values must be unique";
      }
      {
        assertion = invalidThresholdKeys == [ ];
        message = "nixvps.cnwd.thresholds contains unknown key(s): ${lib.concatStringsSep ", " invalidThresholdKeys} (valid: ${lib.concatStringsSep ", " validThresholdKeys})";
      }
    ];

    systemd.services.${cfg.serviceName} = {
      description = "cnwd node self-recovery watchdog (${cfg.serviceName})";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];

      # Switch-safety invariants: never interrupt an in-flight VM stop/start
      # recovery cycle during nixos-rebuild switch.
      restartIfChanged = false;
      stopIfChanged = false;

      path = [
        cfg.package
        pkgs.kubectl
        pkgs.iputils
        pkgs.sops
        pkgs.coreutils
      ]
      ++ lib.optional (cfg.cbrmPackage != null) cfg.cbrmPackage
      ++ cfg.extraPath;

      environment = {
        HOME = cfg.home;
        CBRM_VMS = lib.concatStringsSep " " vmIds;
      }
      // lib.optionalAttrs (cfg.sopsAgeKeyFile != null) {
        SOPS_AGE_KEY_FILE = cfg.sopsAgeKeyFile;
      }
      // lib.optionalAttrs (cfg.credentialsCommand != null) {
        CBRM_CREDENTIALS_CMD = "${cfg.credentialsCommand}";
      }
      // cfg.extraEnvironment;

      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        StateDirectory = cfg.serviceName;
        StateDirectoryMode = "0700";
        ExecStart = "${lib.getExe cfg.package} --state-dir %S/${cfg.serviceName} --config ${configFile}";
        TimeoutStartSec = cfg.timeoutStartSec;
        AmbientCapabilities = [ "CAP_NET_RAW" ];
        CapabilityBoundingSet = [ "CAP_NET_RAW" ];
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = "read-only";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
          "AF_NETLINK"
        ];
        Nice = 10;
      };
    };

    systemd.timers.${cfg.serviceName} = {
      description = "Timer for ${cfg.serviceName}";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        RandomizedDelaySec = cfg.randomizedDelaySec;
        Persistent = false;
      };
    };
  };
}
