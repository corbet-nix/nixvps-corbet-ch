# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluation check for modules/lifeline.nix: the four independently
# toggleable mechanisms (watchdog, sshLifeline, console, heartbeat).
{
  pkgs,
  nixpkgs,
  system,
}:

let
  lib = nixpkgs.lib;

  baseSystem = {
    networking.hostName = "lifeline-eval-test";
    boot.loader.grub.enable = false;
    fileSystems."/" = {
      device = "/dev/disk/by-label/root";
      fsType = "ext4";
    };
    system.stateVersion = "26.05";
  };

  evalConfig =
    extra:
    (lib.nixosSystem {
      inherit system;
      modules = [
        ../modules/lifeline.nix
        baseSystem
        extra
      ];
    }).config;

  failedAssertions = cfg: builtins.filter (a: !a.assertion) cfg.assertions;

  # 1. Default import (no options set): sshLifeline is on by default;
  #    watchdog, console and heartbeat stay off.
  defaultCfg = evalConfig { };

  # 2. sshLifeline explicitly disabled.
  sshDisabledCfg = evalConfig {
    nixvps.lifeline.sshLifeline.enable = false;
  };

  # 3. console enabled without journal caps, consumer at mkDefault.
  consoleNoCapsCfg = evalConfig {
    nixvps.lifeline.console.enable = true;
    services.journald.settings.Journal.MaxLevelConsole = lib.mkDefault "warning";
  };

  # 3b. console enabled without journal caps, no consumer contribution.
  # Known defect (verified by evaluation, not assumed): the module wraps
  # the whole Journal attrset in mkDefault, and for a submodule-typed
  # option that whole-attrset default is shadowed by nixpkgs' per-key
  # mkOptionDefault Audit. Per-key mkDefault (the pattern slice 01 uses
  # for tiny-vm) merges correctly; whole-attrset mkDefault does not.
  # So with no caps set, none of the console journal keys reach the
  # evaluated config -- only Audit = "keep" remains. The assertions
  # below pin that actual behaviour; fixing modules/lifeline.nix to
  # per-key mkDefault would (and should) make them fail.
  consolePlainCfg = evalConfig {
    nixvps.lifeline.console.enable = true;
  };

  # 4. console enabled WITH journal caps and serialAutologin, alongside a
  #    competing plain SystemMaxUse.
  consoleCapsCfg = evalConfig {
    nixvps.lifeline.console = {
      enable = true;
      systemMaxUse = "50M";
      systemMaxFileSize = "10M";
      runtimeMaxUse = "20M";
      maxRetentionSec = "2week";
      serialAutologin = true;
    };
    services.journald.settings.Journal.SystemMaxUse = "200M";
  };

  # 5. heartbeat enabled with defaults (no bindInterface).
  heartbeatDefaultCfg = evalConfig {
    nixvps.lifeline.heartbeat = {
      enable = true;
      url = "https://monitor.example.invalid/ping/default";
    };
  };

  # 6. heartbeat enabled with bindInterface and custom timings.
  heartbeatCustomCfg = evalConfig {
    nixvps.lifeline.heartbeat = {
      enable = true;
      url = "https://monitor.example.invalid/ping/test";
      bindInterface = "eth0";
      intervalMinutes = 7;
      timeoutSeconds = 15;
    };
  };

  # 7. watchdog enabled with managementCheck only (empty probeTargets).
  watchdogMgmtCfg = evalConfig {
    nixvps.lifeline.watchdog = {
      enable = true;
      iface = "wt0";
      agentUnit = "overlay.service";
      managementCheck = "true";
    };
  };

  # 8. watchdog enabled with neither probeTargets nor managementCheck.
  badWatchdogCfg = evalConfig {
    nixvps.lifeline.watchdog = {
      enable = true;
      iface = "wt0";
      agentUnit = "overlay.service";
    };
  };

  assertionCleanConfigs = [
    defaultCfg
    sshDisabledCfg
    consoleNoCapsCfg
    consolePlainCfg
    consoleCapsCfg
    heartbeatDefaultCfg
    heartbeatCustomCfg
    watchdogMgmtCfg
  ];
in
# Default import
assert failedAssertions defaultCfg == [ ];
assert defaultCfg.nixvps.lifeline.sshLifeline.enable == true;
assert defaultCfg.services.openssh.enable == true;
assert defaultCfg.services.openssh.settings.ClientAliveInterval == 60;
assert defaultCfg.services.openssh.settings.ClientAliveCountMax == 5;
assert defaultCfg.systemd.services ? lifeline-assert-ssh-listening;
assert !(defaultCfg.systemd.services ? lifeline-watchdog);
assert !(defaultCfg.systemd.timers ? lifeline-watchdog);
assert !(defaultCfg.systemd.services ? lifeline-heartbeat);
assert !(defaultCfg.systemd.timers ? lifeline-heartbeat);
assert !(builtins.elem "console=ttyS0,115200n8" defaultCfg.boot.kernelParams);

# sshLifeline disabled
assert failedAssertions sshDisabledCfg == [ ];
assert !(sshDisabledCfg.systemd.services ? lifeline-assert-ssh-listening);

# console enabled without journal caps, consumer mkDefault MaxLevelConsole
assert failedAssertions consoleNoCapsCfg == [ ];
assert builtins.elem "console=ttyS0,115200n8" consoleNoCapsCfg.boot.kernelParams;
assert consoleNoCapsCfg.services.journald.settings.Journal.MaxLevelConsole == "warning";

# console enabled without journal caps, no consumer contribution.
# Pins the known whole-attrset mkDefault defect described above: the
# kernel console parameter lands, but no journal forwarding keys do.
assert failedAssertions consolePlainCfg == [ ];
assert builtins.elem "console=ttyS0,115200n8" consolePlainCfg.boot.kernelParams;
assert consolePlainCfg.services.journald.settings.Journal.Audit == "keep";
assert !(consolePlainCfg.services.journald.settings.Journal ? ForwardToConsole);
assert !(consolePlainCfg.services.journald.settings.Journal ? RateLimitIntervalSec);
assert !(consolePlainCfg.services.journald.settings.Journal ? RateLimitBurst);
assert !(consolePlainCfg.services.journald.settings.Journal ? MaxLevelConsole);

# console enabled with journal caps (mkForce escalation) and serialAutologin
assert failedAssertions consoleCapsCfg == [ ];
assert consoleCapsCfg.services.journald.settings.Journal.SystemMaxUse == "50M";
assert consoleCapsCfg.services.journald.settings.Journal.SystemMaxFileSize == "10M";
assert consoleCapsCfg.services.journald.settings.Journal.RuntimeMaxUse == "20M";
assert consoleCapsCfg.services.journald.settings.Journal.MaxRetentionSec == "2week";
assert consoleCapsCfg.services.journald.settings.Journal.ForwardToConsole == "yes";
assert lib.hasInfix "--autologin root"
  consoleCapsCfg.systemd.services."serial-getty@ttyS0".serviceConfig.ExecStart;

# heartbeat enabled with defaults
assert failedAssertions heartbeatDefaultCfg == [ ];
assert heartbeatDefaultCfg.systemd.services ? lifeline-heartbeat;
assert heartbeatDefaultCfg.systemd.timers ? lifeline-heartbeat;
assert heartbeatDefaultCfg.systemd.timers.lifeline-heartbeat.timerConfig.OnUnitActiveSec == "5min";
assert !(lib.hasInfix "--interface" heartbeatDefaultCfg.systemd.services.lifeline-heartbeat.script);

# heartbeat enabled with bindInterface and custom timings
assert failedAssertions heartbeatCustomCfg == [ ];
assert heartbeatCustomCfg.systemd.services ? lifeline-heartbeat;
assert heartbeatCustomCfg.systemd.timers ? lifeline-heartbeat;
assert heartbeatCustomCfg.systemd.timers.lifeline-heartbeat.timerConfig.OnUnitActiveSec == "7min";
assert lib.hasInfix "--interface" heartbeatCustomCfg.systemd.services.lifeline-heartbeat.script;
assert lib.hasInfix "eth0" heartbeatCustomCfg.systemd.services.lifeline-heartbeat.script;
assert lib.hasInfix "--max-time" heartbeatCustomCfg.systemd.services.lifeline-heartbeat.script;
assert lib.hasInfix "15" heartbeatCustomCfg.systemd.services.lifeline-heartbeat.script;
assert lib.hasInfix "https://monitor.example.invalid/ping/test"
  heartbeatCustomCfg.systemd.services.lifeline-heartbeat.script;

# watchdog enabled with managementCheck only
assert failedAssertions watchdogMgmtCfg == [ ];
assert watchdogMgmtCfg.systemd.services ? lifeline-watchdog;
assert watchdogMgmtCfg.systemd.timers ? lifeline-watchdog;

# watchdog negative assertion (neither probeTargets nor managementCheck)
assert builtins.length (failedAssertions badWatchdogCfg) == 1;
assert lib.hasInfix "probeTargets" (builtins.head (failedAssertions badWatchdogCfg)).message;
assert !(builtins.tryEval (builtins.seq badWatchdogCfg.system.build.toplevel.drvPath true)).success;

# Force full system assertions for every assertion-clean configuration.
builtins.deepSeq (map (cfg: cfg.system.build.toplevel.drvPath) assertionCleanConfigs) (
  pkgs.runCommand "lifeline-module-eval-check" { } ''
    touch "$out"
  ''
)
