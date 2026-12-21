# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluation check for modules/tiny-vm.nix, modules/nano.nix,
# modules/standard.nix, and modules/deploy-target.nix.
{
  pkgs,
  nixpkgs,
  system,
}:

let
  lib = nixpkgs.lib;

  baseSystem = {
    networking.hostName = "profiles-eval-test";
    boot.loader.grub.enable = false;
    fileSystems."/" = {
      device = "/dev/disk/by-label/root";
      fsType = "btrfs";
    };
    system.stateVersion = "26.05";
  };

  evalSystem =
    mod: extra:
    lib.nixosSystem {
      inherit system;
      modules = [
        mod
        baseSystem
        extra
      ];
    };

  baselineCfg =
    (lib.nixosSystem {
      inherit system;
      modules = [ baseSystem ];
    }).config;

  failedAssertions = cfg: builtins.filter (a: !a.assertion) cfg.assertions;

  exampleCache = "https://cache.example.invalid";
  placeholderKey = builtins.concatStringsSep "" [
    "cache.example.invalid-1:"
    "example-placeholder-"
    "signing-key-value="
  ];

  # 1. tiny-vm enabled with defaults.
  tinyVmSys = evalSystem ../modules/tiny-vm.nix {
    nixvps.tinyVm.enable = true;
  };

  # 2. tiny-vm with custom overrides, plus a consumer-declared root option.
  tinyVmCustomSys = evalSystem ../modules/tiny-vm.nix {
    nixvps.tinyVm = {
      enable = true;
      journalMaxUse = "500M";
      nixMaxJobs = 2;
      rootMountOptions = [
        "compress=zstd:3"
        "noatime"
      ];
    };
    fileSystems."/".options = [ "subvol=@root" ];
  };

  # 2b. tiny-vm enabled with a non-btrfs (ext4) root.
  tinyVmExt4Cfg =
    (lib.nixosSystem {
      inherit system;
      modules = [
        ../modules/tiny-vm.nix
        {
          networking.hostName = "profiles-eval-test";
          boot.loader.grub.enable = false;
          fileSystems."/" = {
            device = "/dev/disk/by-label/root";
            fsType = "ext4";
          };
          system.stateVersion = "26.05";
          nixvps.tinyVm.enable = true;
        }
      ];
    }).config;

  # 2c. tiny-vm composed with lifeline console journal caps.
  tinyVmWithConsoleCfg =
    (lib.nixosSystem {
      inherit system;
      modules = [
        ../modules/tiny-vm.nix
        ../modules/lifeline.nix
        baseSystem
        {
          nixvps.tinyVm.enable = true;
          nixvps.lifeline.console = {
            enable = true;
            systemMaxUse = "50M";
          };
        }
      ];
    }).config;

  # 3. tiny-vm disabled.
  tinyVmDisabledSys = evalSystem ../modules/tiny-vm.nix {
    nixvps.tinyVm.enable = false;
  };

  # 4. nano enabled with defaults.
  nanoCfg =
    (evalSystem ../modules/nano.nix {
      nixvps.nano.enable = true;
    }).config;

  # 5. nano with enableManPages = true.
  nanoManCfg =
    (evalSystem ../modules/nano.nix {
      nixvps.nano = {
        enable = true;
        enableManPages = true;
      };
    }).config;

  # 6. nano disabled.
  nanoDisabledCfg =
    (evalSystem ../modules/nano.nix {
      nixvps.nano.enable = false;
    }).config;

  # 7. standard enabled with defaults.
  standardCfg =
    (evalSystem ../modules/standard.nix {
      nixvps.standard.enable = true;
    }).config;

  # 8. standard disabled.
  standardDisabledCfg =
    (evalSystem ../modules/standard.nix {
      nixvps.standard.enable = false;
    }).config;

  # 9. deploy-target enabled, requireSigs = false, empty defaults, disabled.
  deployCfg =
    (evalSystem ../modules/deploy-target.nix {
      nixvps.deployTarget = {
        enable = true;
        caches = [ exampleCache ];
        trustedPublicKeys = [ placeholderKey ];
      };
    }).config;

  deployNoSigsCfg =
    (evalSystem ../modules/deploy-target.nix {
      nixvps.deployTarget = {
        enable = true;
        caches = [ exampleCache ];
        trustedPublicKeys = [ placeholderKey ];
        requireSigs = false;
      };
    }).config;

  deployEmptyCfg =
    (evalSystem ../modules/deploy-target.nix {
      nixvps.deployTarget.enable = true;
    }).config;

  deployDisabledCfg =
    (evalSystem ../modules/deploy-target.nix {
      nixvps.deployTarget = {
        enable = false;
        caches = [ exampleCache ];
        trustedPublicKeys = [ placeholderKey ];
        requireSigs = false;
      };
    }).config;

  assertionCleanConfigs = [
    tinyVmSys.config
    tinyVmCustomSys.config
    tinyVmExt4Cfg
    tinyVmWithConsoleCfg
    tinyVmDisabledSys.config
    nanoCfg
    nanoManCfg
    nanoDisabledCfg
    standardCfg
    standardDisabledCfg
    deployCfg
    deployNoSigsCfg
    deployEmptyCfg
    deployDisabledCfg
  ];
in
# tiny-vm enabled with defaults
assert failedAssertions tinyVmSys.config == [ ];
assert builtins.elem "compress=zstd" tinyVmSys.config.fileSystems."/".options;
assert builtins.elem "noatime" tinyVmSys.config.fileSystems."/".options;
assert builtins.elem "space_cache=v2" tinyVmSys.config.fileSystems."/".options;
assert builtins.elem "x-initrd.mount" tinyVmSys.config.fileSystems."/".options;
assert
  tinyVmSys.config.nixvps.tinyVm.rootMountOptions == [
    "compress=zstd"
    "noatime"
    "space_cache=v2"
  ];
assert tinyVmSys.config.services.journald.settings.Journal.SystemMaxUse == "200M";
assert tinyVmSys.config.services.journald.settings.Journal.RuntimeMaxUse == "50M";
assert tinyVmSys.config.services.journald.settings.Journal.Compress == true;
assert tinyVmSys.config.nix.settings.max-jobs == 1;
assert tinyVmSys.config.nix.settings.cores == 1;
assert tinyVmSys.config.nix.settings.auto-optimise-store == true;
assert tinyVmSys.config.boot.loader.systemd-boot.configurationLimit == 10;
assert tinyVmSys.config.nix.gc.automatic == true;
assert tinyVmSys.config.nix.gc.dates == [ "weekly" ];
assert tinyVmSys.config.nix.gc.options == "--delete-older-than 30d";
assert tinyVmSys.config.environment.shellAliases.rm == "rm -i";
assert tinyVmSys.config.environment.shellAliases.cp == "cp -i";
assert tinyVmSys.config.environment.shellAliases.mv == "mv -i";

# tiny-vm custom overrides
assert failedAssertions tinyVmCustomSys.config == [ ];
assert builtins.elem "subvol=@root" tinyVmCustomSys.config.fileSystems."/".options;
assert builtins.elem "compress=zstd:3" tinyVmCustomSys.config.fileSystems."/".options;
assert builtins.elem "noatime" tinyVmCustomSys.config.fileSystems."/".options;
assert builtins.elem "x-initrd.mount" tinyVmCustomSys.config.fileSystems."/".options;
assert !(builtins.elem "compress=zstd" tinyVmCustomSys.config.fileSystems."/".options);
assert !(builtins.elem "space_cache=v2" tinyVmCustomSys.config.fileSystems."/".options);
assert tinyVmCustomSys.config.services.journald.settings.Journal.SystemMaxUse == "500M";
assert tinyVmCustomSys.config.nix.settings.max-jobs == 2;

# tiny-vm with an ext4 root: btrfs-only options must not leak in
assert failedAssertions tinyVmExt4Cfg == [ ];
assert !(builtins.elem "compress=zstd" tinyVmExt4Cfg.fileSystems."/".options);
assert !(builtins.elem "space_cache=v2" tinyVmExt4Cfg.fileSystems."/".options);

# tiny-vm composed with lifeline console: the console cap wins outright
# (its mkForce attrset replaces lower-priority Journal contributions, so
# tiny-vm's mkDefault Compress does not survive alongside it)
assert failedAssertions tinyVmWithConsoleCfg == [ ];
assert tinyVmWithConsoleCfg.services.journald.settings.Journal.SystemMaxUse == "50M";
assert !(tinyVmWithConsoleCfg.services.journald.settings.Journal ? Compress);

# tiny-vm disabled
assert failedAssertions tinyVmDisabledSys.config == [ ];
assert !(builtins.elem "compress=zstd" tinyVmDisabledSys.config.fileSystems."/".options);
assert !(tinyVmDisabledSys.config.services.journald.settings.Journal ? SystemMaxUse);
assert !(tinyVmDisabledSys.config.services.journald.settings.Journal ? RuntimeMaxUse);
assert tinyVmDisabledSys.config.nix.settings.max-jobs == baselineCfg.nix.settings.max-jobs;
assert tinyVmDisabledSys.config.nix.settings.cores == baselineCfg.nix.settings.cores;
assert tinyVmDisabledSys.config.nix.settings.auto-optimise-store == false;
assert tinyVmDisabledSys.config.boot.loader.systemd-boot.configurationLimit == null;
assert tinyVmDisabledSys.config.nix.gc.automatic == false;
assert !(tinyVmDisabledSys.config.environment.shellAliases ? rm);

# nano enabled with defaults
assert failedAssertions nanoCfg == [ ];
assert nanoCfg.nix.settings.max-jobs == 0;
assert nanoCfg.nix.settings.cores == 1;
assert nanoCfg.nix.settings.keep-outputs == false;
assert nanoCfg.nix.settings.keep-derivations == false;
assert nanoCfg.boot.loader.systemd-boot.configurationLimit == 3;
assert nanoCfg.documentation.enable == false;
assert nanoCfg.documentation.man.enable == false;
assert nanoCfg.documentation.nixos.enable == false;
assert nanoCfg.documentation.info.enable == false;
assert nanoCfg.documentation.doc.enable == false;
assert nanoCfg.documentation.dev.enable == false;
assert
  nanoCfg.systemd.services.nix-daemon.serviceConfig.MemoryMax
  == nanoCfg.nixvps.nano.nixDaemonMemoryMax;
assert nanoCfg.systemd.services.nix-daemon.serviceConfig.MemoryMax == "128M";

# nano with enableManPages = true
assert failedAssertions nanoManCfg == [ ];
assert nanoManCfg.documentation.enable == true;
assert nanoManCfg.documentation.man.enable == true;
assert nanoManCfg.documentation.nixos.enable == false;
assert nanoManCfg.documentation.info.enable == false;
assert nanoManCfg.documentation.doc.enable == false;
assert nanoManCfg.documentation.dev.enable == false;

# nano disabled
assert failedAssertions nanoDisabledCfg == [ ];
assert nanoDisabledCfg.nix.settings.max-jobs == baselineCfg.nix.settings.max-jobs;
assert nanoDisabledCfg.nix.settings.cores == baselineCfg.nix.settings.cores;
assert !(nanoDisabledCfg.nix.settings ? keep-outputs);
assert !(nanoDisabledCfg.nix.settings ? keep-derivations);
assert nanoDisabledCfg.boot.loader.systemd-boot.configurationLimit == null;
assert nanoDisabledCfg.documentation.enable == true;
assert nanoDisabledCfg.documentation.man.enable == true;
assert !(nanoDisabledCfg.systemd.services.nix-daemon.serviceConfig ? MemoryMax);

# standard enabled with defaults
assert failedAssertions standardCfg == [ ];
assert standardCfg.services.journald.settings.Journal.SystemMaxUse == "1G";
assert standardCfg.services.journald.settings.Journal.RuntimeMaxUse == "200M";
assert standardCfg.services.journald.settings.Journal.Compress == true;
assert standardCfg.nix.settings.auto-optimise-store == true;
assert standardCfg.nix.gc.automatic == true;
assert standardCfg.nix.gc.dates == [ "weekly" ];
assert standardCfg.nix.gc.options == "--delete-older-than 14d";
assert standardCfg.nix.settings.max-jobs == baselineCfg.nix.settings.max-jobs;
assert standardCfg.nix.settings.max-jobs != 1;

# standard disabled
assert failedAssertions standardDisabledCfg == [ ];
assert !(standardDisabledCfg.services.journald.settings.Journal ? SystemMaxUse);
assert !(standardDisabledCfg.services.journald.settings.Journal ? RuntimeMaxUse);
assert standardDisabledCfg.nix.settings.auto-optimise-store == false;
assert standardDisabledCfg.nix.gc.automatic == false;
assert standardDisabledCfg.nix.settings.max-jobs == baselineCfg.nix.settings.max-jobs;

# deploy-target enabled
assert failedAssertions deployCfg == [ ];
assert
  deployCfg.nix.settings.substituters == baselineCfg.nix.settings.substituters ++ [ exampleCache ];
assert
  deployCfg.nix.settings.trusted-public-keys
  == baselineCfg.nix.settings.trusted-public-keys ++ [ placeholderKey ];
assert deployCfg.nix.settings.require-sigs == true;

# deploy-target with requireSigs = false
assert failedAssertions deployNoSigsCfg == [ ];
assert deployNoSigsCfg.nix.settings.require-sigs == false;

# deploy-target enabled with empty defaults
assert failedAssertions deployEmptyCfg == [ ];
assert deployEmptyCfg.nix.settings.substituters == baselineCfg.nix.settings.substituters;
assert
  deployEmptyCfg.nix.settings.trusted-public-keys == baselineCfg.nix.settings.trusted-public-keys;
assert deployEmptyCfg.nix.settings.require-sigs == true;

# deploy-target disabled
assert failedAssertions deployDisabledCfg == [ ];
assert deployDisabledCfg.nix.settings.substituters == baselineCfg.nix.settings.substituters;
assert
  deployDisabledCfg.nix.settings.trusted-public-keys == baselineCfg.nix.settings.trusted-public-keys;
assert deployDisabledCfg.nix.settings.require-sigs == baselineCfg.nix.settings.require-sigs;

# Force full system assertions for every assertion-clean configuration.
builtins.deepSeq (map (cfg: cfg.system.build.toplevel.drvPath) assertionCleanConfigs) (
  pkgs.runCommand "profiles-module-eval-check" { } ''
    touch "$out"
  ''
)
