# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluation check for modules/cnwd.nix:
# - Disabled default creates no cnwd service or timer.
# - Enabled configuration produces expected switch-safety flags, hardening,
#   environment, timer settings, and a valid cnwd JSON config.
# - Misconfigurations (invalid threshold keys, empty nodes, empty kubeServers,
#   duplicate or empty VM IDs) fail NixOS assertions.
{
  pkgs,
  nixpkgs,
  system,
}:

let
  lib = nixpkgs.lib;

  dummyCnwd = pkgs.writeShellScriptBin "cnwd" ''
    exit 0
  '';

  dummyCbrm = pkgs.writeShellScriptBin "cbrm" ''
    exit 0
  '';

  baseSystem = {
    networking.hostName = "cnwd-eval-test";
    boot.loader.grub.enable = false;
    fileSystems."/" = {
      device = "/dev/disk/by-label/root";
      fsType = "ext4";
    };
    system.stateVersion = "26.05";
  };

  evalConfig =
    extraModule:
    (lib.nixosSystem {
      inherit system;
      modules = [
        ../modules/cnwd.nix
        baseSystem
        extraModule
      ];
    }).config;

  # 1. Disabled by default: no cnwd service or timer, and required-when-enabled
  #    options (package, user, home) do not need to be set.
  disabledCfg = evalConfig {
    nixvps.cnwd.enable = false;
  };

  # 2. Full enabled configuration with RFC 5737 / example.invalid test inputs.
  customName = "example-watchdog";

  sampleNodes = [
    {
      name = "node-0";
      vm = "91000";
      public = "198.51.100.10";
      backbone = "192.0.2.10";
      netbird = "203.0.113.10";
    }
    {
      name = "node-1";
      vm = "91001";
      public = "198.51.100.11";
      backbone = "192.0.2.11";
      netbird = "203.0.113.11";
    }
    {
      name = "node-2";
      vm = "91002";
      public = "198.51.100.12";
      backbone = "192.0.2.12";
    }
  ];

  enabledBase = {
    nixvps.cnwd = {
      enable = true;
      serviceName = customName;
      package = dummyCnwd;
      cbrmPackage = dummyCbrm;
      user = "cnwd-test";
      home = "/var/lib/example-cnwd";
      sopsAgeKeyFile = "/run/keys/example-age.txt";
      credentialsCommand = "/run/wrappers/bin/example-creds";
      extraEnvironment = {
        EXAMPLE_FLAG = "1";
      };
      nodes = sampleNodes;
      kubeServers = [
        "https://192.0.2.11:6443"
        "https://192.0.2.12:6443"
        "https://192.0.2.10:6443"
      ];
      kubeconfigSecret = "secrets/kubeconfig.yml";
      kubeconfigExtract = "[\"kubeconfig\"]";
      heartbeatUrl = "https://heartbeat.example.invalid/api/v1/endpoints/example-recovery/external";
      logPrefix = "example-watchdog";
      clusterName = "example cluster";
      statusStripPrefix = "node-";
      thresholds = {
        not_ready_min = 600;
        cooldown = 3600;
        max_failed_attempts = 2;
        poll = 5;
      };
      onCalendar = "*:0/5";
      randomizedDelaySec = "30s";
      timeoutStartSec = "3600";
    };
  };

  enabledCfg = evalConfig enabledBase;
  svc = enabledCfg.systemd.services.${customName};
  tmr = enabledCfg.systemd.timers.${customName};

  # 3. Negative cases: assertions must fail.
  failedAssertions = cfg: builtins.filter (a: !a.assertion) cfg.assertions;

  badThresholdsCfg = evalConfig (
    lib.recursiveUpdate enabledBase {
      nixvps.cnwd.thresholds = {
        unknown_threshold = 42;
      };
    }
  );

  emptyNodesCfg = evalConfig (
    lib.recursiveUpdate enabledBase {
      nixvps.cnwd.nodes = [ ];
    }
  );

  emptyKubeServersCfg = evalConfig (
    lib.recursiveUpdate enabledBase {
      nixvps.cnwd.kubeServers = [ ];
    }
  );

  duplicateVmCfg = evalConfig (
    lib.recursiveUpdate enabledBase {
      nixvps.cnwd.nodes = [
        {
          name = "node-0";
          vm = "91000";
          public = "198.51.100.10";
          backbone = "192.0.2.10";
        }
        {
          name = "node-1";
          vm = "91000";
          public = "198.51.100.11";
          backbone = "192.0.2.11";
        }
      ];
    }
  );

  emptyVmCfg = evalConfig (
    lib.recursiveUpdate enabledBase {
      nixvps.cnwd.nodes = [
        {
          name = "node-0";
          vm = "";
          public = "198.51.100.10";
          backbone = "192.0.2.10";
        }
      ];
    }
  );

  evalBadThresholds = builtins.tryEval (
    builtins.seq badThresholdsCfg.system.build.toplevel.drvPath true
  );
  evalEmptyNodes = builtins.tryEval (builtins.seq emptyNodesCfg.system.build.toplevel.drvPath true);
in
# Disabled assertions
assert !(disabledCfg.systemd.services ? cnwd);
assert !(disabledCfg.systemd.timers ? cnwd);
assert failedAssertions disabledCfg == [ ];

# Enabled switch-safety & hardening assertions
assert failedAssertions enabledCfg == [ ];
assert svc.restartIfChanged == false;
assert svc.stopIfChanged == false;
assert svc.after == [ "network-online.target" ];
assert svc.wants == [ "network-online.target" ];
assert svc.serviceConfig.Type == "oneshot";
assert svc.serviceConfig.User == "cnwd-test";
assert svc.serviceConfig.StateDirectory == customName;
assert svc.serviceConfig.StateDirectoryMode == "0700";
assert svc.serviceConfig.TimeoutStartSec == "3600";
assert svc.serviceConfig.AmbientCapabilities == [ "CAP_NET_RAW" ];
assert svc.serviceConfig.CapabilityBoundingSet == [ "CAP_NET_RAW" ];
assert svc.serviceConfig.NoNewPrivileges == true;
assert svc.serviceConfig.PrivateTmp == true;
assert svc.serviceConfig.ProtectSystem == "strict";
assert svc.serviceConfig.ProtectHome == "read-only";
assert
  svc.serviceConfig.RestrictAddressFamilies == [
    "AF_INET"
    "AF_INET6"
    "AF_UNIX"
    "AF_NETLINK"
  ];
assert svc.serviceConfig.Nice == 10;

# Environment & path assertions
assert svc.environment.HOME == "/var/lib/example-cnwd";
assert svc.environment.CBRM_VMS == "91000 91001 91002";
assert svc.environment.SOPS_AGE_KEY_FILE == "/run/keys/example-age.txt";
assert svc.environment.CBRM_CREDENTIALS_CMD == "/run/wrappers/bin/example-creds";
assert svc.environment.EXAMPLE_FLAG == "1";
assert builtins.elem dummyCbrm svc.path;

# Timer assertions
assert tmr.wantedBy == [ "timers.target" ];
assert tmr.timerConfig.OnCalendar == "*:0/5";
assert tmr.timerConfig.RandomizedDelaySec == "30s";
assert tmr.timerConfig.Persistent == false;

# Negative assertions
assert !evalBadThresholds.success;
assert !evalEmptyNodes.success;
assert builtins.length (failedAssertions badThresholdsCfg) == 1;
assert builtins.length (failedAssertions emptyNodesCfg) == 1;
assert builtins.length (failedAssertions emptyKubeServersCfg) == 1;
assert builtins.length (failedAssertions duplicateVmCfg) == 1;
assert builtins.length (failedAssertions emptyVmCfg) == 1;

# Force full system assertions for both disabled and enabled configs,
# validate the rendered JSON config with jq, and emit it as $out.
builtins.seq disabledCfg.system.build.toplevel.drvPath (
  builtins.seq enabledCfg.system.build.toplevel.drvPath (
    pkgs.runCommand "cnwd-module-eval-check"
      {
        nativeBuildInputs = [ pkgs.jq ];
      }
      ''
        set -euo pipefail

        exec_start=${lib.escapeShellArg svc.serviceConfig.ExecStart}
        case "$exec_start" in
          *" --state-dir %S/${customName} --config "*) ;;
          *)
            echo "unexpected ExecStart: $exec_start" >&2
            exit 1
            ;;
        esac

        config_path="''${exec_start##* --config }"
        test -f "$config_path"

        jq -e '
          (.nodes | length == 3) and
          (.nodes[0] == {
            name: "node-0",
            vm: "91000",
            public: "198.51.100.10",
            backbone: "192.0.2.10",
            netbird: "203.0.113.10"
          }) and
          (.nodes[2] | has("netbird") | not) and
          (.kube_servers == [
            "https://192.0.2.11:6443",
            "https://192.0.2.12:6443",
            "https://192.0.2.10:6443"
          ]) and
          (.kubeconfig_secret == "secrets/kubeconfig.yml") and
          (.kubeconfig_extract == "[\"kubeconfig\"]") and
          (.heartbeat_url == "https://heartbeat.example.invalid/api/v1/endpoints/example-recovery/external") and
          (has("heartbeat_token") | not) and
          (.log_prefix == "example-watchdog") and
          (.cluster_name == "example cluster") and
          (.status_strip_prefix == "node-") and
          (.cfg == {
            not_ready_min: 600,
            cooldown: 3600,
            max_failed_attempts: 2,
            poll: 5
          })
        ' "$config_path" >/dev/null

        cp "$config_path" "$out"
      ''
  )
)
