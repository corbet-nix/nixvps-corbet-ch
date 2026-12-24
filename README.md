# nixvps

NixOS modules for cloud-hosted VPS guests, grouped by RAM class: `nano` for
the ~256 MB floor, `tiny-vm` for the ~1 GB class, and `standard` for 4 GB and
larger. The repository also provides modules for a minimal deploy target
(binary-cache trust), a systemd-repart disk-image bake, Limine hybrid
BIOS/UEFI boot, a parameterized node self-recovery watchdog (`cnwd`),
and a set of headless-VM recovery mechanisms.

The split of responsibilities is stated in the module headers:
`modules/boot-hybrid.nix` does not implement boot logic; it configures
[nixboot](https://git.corbet.ch/corbet-nix/nixboot-corbet-ch), which owns the
loader policy. Delivery logic (update triggers, signed targets, receivers,
activation, rollback, image upload) is not part of this repository; the
source comments record that `pull-update.nix` and the delivery half of
`deploy-target.nix` were removed, and that delivery belongs to
nixdeploy. `modules/deploy-target.nix` now only configures binary-cache
trust. `modules/image-bake.nix` composes nixboot's image artifact (which
owns the ESP, systemd-boot entry, Nix-state derivation and
store-registration unit) and only supplies the provider-guest disk geometry.

## Flake outputs

`flake.nix` evaluates for `x86_64-linux` and `aarch64-linux` and provides:

| Output | Value |
| --- | --- |
| `nixosModules.tiny-vm` | `modules/tiny-vm.nix` |
| `nixosModules.standard` | `modules/standard.nix` |
| `nixosModules.nano` | `modules/nano.nix` |
| `nixosModules.deploy-target` | `modules/deploy-target.nix` |
| `nixosModules.image-bake` | An attribute set with `imports = [ nixboot.nixosModules.nixboot ./modules/image-bake.nix ]` |
| `nixosModules.lifeline` | `modules/lifeline.nix` |
| `nixosModules.cnwd` | `modules/cnwd.nix` |
| `nixosModules.boot-hybrid` | An attribute set with `imports = [ nixboot.nixosModules.nixboot ./modules/boot-hybrid.nix ]` |
| `lib.mkInstallerIso` | `lib/mk-installer-iso.nix`: builder for a provider-wide, MAC-matched minimal NixOS installer ISO with a syslinux local-disk timeout fallback (see [Installer ISO](#installer-iso)) |
| `checks.<system>.<name>` | The evaluation and VM checks described under [Checks and tests](#checks-and-tests) |
| `formatter.<system>` | `nixfmt-rfc-style` from the pinned nixpkgs |

There are no `homeManagerModules`, `systemManagerModules` or package outputs.

## Options

### `nixvps.standard`

Baseline profile for a VPS with roughly 4 GB of RAM or more. When enabled it
sets journald `SystemMaxUse`, `RuntimeMaxUse` and `Compress`, enables
`nix.settings.auto-optimise-store`, and schedules weekly automatic garbage
collection with `--delete-older-than`. It deliberately sets no `max-jobs` or
`cores`.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.standard.enable` | bool | `false` | Enable the standard-tier profile. |
| `nixvps.standard.journalMaxUse` | string | `"1G"` | `SystemMaxUse=` for the persistent journal. |
| `nixvps.standard.journalRuntimeMaxUse` | string | `"200M"` | `RuntimeMaxUse=` for the in-memory journal. |
| `nixvps.standard.gcOlderThan` | string | `"14d"` | Age threshold passed to the weekly `--delete-older-than` GC. |

### `nixvps.tinyVm`

Baseline profile for the approximately 1 vCPU / 1 GB RAM class. When enabled
it sets journald size caps, `max-jobs` and `cores`,
`auto-optimise-store`, a weekly GC, `boot.loader.systemd-boot.configurationLimit = 10`,
and, unless disabled, `rm`/`cp`/`mv` aliases to their `-i` forms. All values
are set with `lib.mkDefault`.

`rootMountOptions` is applied only when `/` has `fsType = "btrfs"`, at normal
list-merge priority alongside nixpkgs' own root mount options; override or
clear it via `nixvps.tinyVm.rootMountOptions`. The journald caps are set per
key under `services.journald.settings.Journal` (`SystemMaxUse`,
`RuntimeMaxUse` and `Compress`), each with `lib.mkDefault`.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.tinyVm.enable` | bool | `false` | Enable the tiny-VM profile. |
| `nixvps.tinyVm.rootMountOptions` | list of string | `[ "compress=zstd" "noatime" "space_cache=v2" ]` | Mount options applied to `/` when `/` is btrfs. |
| `nixvps.tinyVm.journalMaxUse` | string | `"200M"` | `SystemMaxUse=` for the persistent journal. |
| `nixvps.tinyVm.journalRuntimeMaxUse` | string | `"50M"` | `RuntimeMaxUse=` for the in-memory journal. |
| `nixvps.tinyVm.nixMaxJobs` | positive integer | `1` | `nix.settings.max-jobs`. |
| `nixvps.tinyVm.nixCores` | unsigned integer | `1` | `nix.settings.cores`, the cores offered to each build job. |
| `nixvps.tinyVm.gcOlderThan` | string | `"30d"` | Age threshold passed to the weekly `--delete-older-than` GC. |
| `nixvps.tinyVm.interactiveShellSafety` | bool | `true` | Install `rm -i`, `cp -i` and `mv -i` shell aliases. |

### `nixvps.nano`

Profile for the ~256 MB extreme low end. When enabled it disables
documentation output (except man pages if opted in), `command-not-found` and
`udisks2`; sets `nix.settings.max-jobs = 0` (substitute-only operation),
`cores = 1`, and `keep-outputs`/`keep-derivations` to `false`; caps the
nix-daemon service cgroup with `MemoryMax`; and sets
`boot.loader.systemd-boot.configurationLimit = 3`.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.nano.enable` | bool | `false` | Enable the nano survival profile. |
| `nixvps.nano.enableManPages` | bool | `false` | Opt in to man pages while the rest of the documentation output stays disabled. |
| `nixvps.nano.nixDaemonMemoryMax` | string | `"128M"` | `systemd.services.nix-daemon.serviceConfig.MemoryMax`. |

### `nixvps.deployTarget`

Configures binary-cache trust only. When enabled it appends `caches` to
`nix.settings.substituters` and `trustedPublicKeys` to
`nix.settings.trusted-public-keys`, and sets `nix.settings.require-sigs`.
It creates no timers, SSH keys, staging directories or transfer limits.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.deployTarget.enable` | bool | `false` | Enable cache trust configuration. |
| `nixvps.deployTarget.caches` | list of string | `[ ]` | Signed cache URLs appended to `substituters`. |
| `nixvps.deployTarget.trustedPublicKeys` | list of string | `[ ]` | Signing public keys appended to `trusted-public-keys`. |
| `nixvps.deployTarget.requireSigs` | bool | `true` | Whether the Nix daemon requires a valid signature on substituted paths. |

### `nixvps.imageBake`

Composes nixboot's image artifact and enables `image.repart` (imported by
nixboot from nixpkgs) to build a GPT image with an ESP holding systemd-boot
and a btrfs root partition. The root partition also
receives Nix's store database and generation 1 of the `system` profile, and
the module adds a `nixvps-store-registration` systemd unit that verifies the
profile and the running system with `nix-store --check-validity` at boot.
The module also sets `image.repart.enable`, `image.repart.name`,
`image.repart.sectorSize`, `image.repart.compression` and
`image.repart.partitions`; other `image.repart.*` options come from nixpkgs
and are not documented here.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.imageBake.enable` | bool | `false` | Enable the repart image bake. |
| `nixvps.imageBake.imageName` | string | `config.networking.hostName` | Base filename of the built image. |
| `nixvps.imageBake.format` | enum: `"raw"`, `"raw.zst"` | `"raw"` | Build the image uncompressed or zstd-compressed. |
| `nixvps.imageBake.compressionAlgorithm` | enum: `"zstd"`, `"xz"`, `"zstd-seekable"` | `"zstd"` | Algorithm used when `format = "raw.zst"`. |
| `nixvps.imageBake.sectorSize` | positive integer | `512` | Sector size of the produced image, in bytes. |
| `nixvps.imageBake.imageSize` | null or string (repart size: bytes with an optional K/M/G/T suffix, or `"auto"`) | `null` | Fixed total image size; `null` leaves repart's own `"auto"` sizing. |
| `nixvps.imageBake.espSize` | string | `"512M"` | Fixed minimum and maximum ESP size. |
| `nixvps.imageBake.rootSize` | string | `"2G"` | Minimum root-partition size at bake time. |

### `nixvps.boot.hybrid`

Configures nixboot for Limine hybrid BIOS and UEFI boot. When enabled it sets
`nixboot.enable`, `nixboot.loader.program = "limine"`,
`nixboot.loader.efiVariables = "removable"`, the BIOS device and partition
index, `nixboot.loader.fileChecksums`, the ESP mount point, the generation
count, and `boot.loader.efi.efiSysMountPoint`. It does not partition a disk.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.boot.hybrid.enable` | bool | `false` | Enable Limine hybrid BIOS/UEFI boot through nixboot. |
| `nixvps.boot.hybrid.disk` | string | `"/dev/sda"` | Whole disk that receives Limine's BIOS stage 1. |
| `nixvps.boot.hybrid.biosPartitionIndex` | positive integer | `1` | 1-based GPT index of the BIOS boot partition (type EF02). |
| `nixvps.boot.hybrid.espMountPoint` | string | `"/boot"` | Mount point of the FAT ESP. |
| `nixvps.boot.hybrid.generations` | positive integer | `10` | Number of generations kept bootable in the Limine menu. |
| `nixvps.boot.hybrid.fileChecksums` | null or enum: `"off"`, `"warn"`, `"enforce"` | `"enforce"` | Limine's BLAKE2b file-checksum policy; `null` leaves nixboot's default. |

### `nixvps.lifeline.watchdog`

A oneshot service, started five minutes after boot and every five minutes
thereafter, that probes overlay connectivity, records isolation state in
`/var/lib/nixvps-lifeline`, and escalates: it restarts `agentUnit` for the
first two attempts, restarts `systemd-networkd` after that, and, when
`allowSelfReboot` is set, reboots once `rebootAfterHours` of continuous
isolation has elapsed. An assertion requires at least one of `probeTargets`
or `managementCheck` when the watchdog is enabled.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.lifeline.watchdog.enable` | bool | `false` | Enable the connectivity watchdog. |
| `nixvps.lifeline.watchdog.iface` | string | no default (required when enabled) | Overlay interface used for `ping -I`. |
| `nixvps.lifeline.watchdog.probeTargets` | list of string | `[ ]` | Addresses pinged through `iface`; all must fail, together with `managementCheck` if set, to declare isolation. |
| `nixvps.lifeline.watchdog.managementCheck` | null or string | `null` | Optional shell command that exits 0 when the overlay control plane considers the node reachable. |
| `nixvps.lifeline.watchdog.hostHealthCheck` | null or string | `null` | Optional non-overlay health command that suppresses tiers 2 and 3 after two tier-1 attempts. |
| `nixvps.lifeline.watchdog.checkTimeoutSeconds` | positive integer | `10` | Timeout applied separately to `managementCheck` and `hostHealthCheck`. |
| `nixvps.lifeline.watchdog.agentUnit` | string | no default (required when enabled) | systemd unit restarted at tier 1. |
| `nixvps.lifeline.watchdog.graceMinutes` | unsigned integer | `15` | Minutes of continuous isolation tolerated before any action. |
| `nixvps.lifeline.watchdog.allowSelfReboot` | bool | `false` | Allow tier 3 (`systemctl reboot`). |
| `nixvps.lifeline.watchdog.rebootAfterHours` | positive integer | `6` | Continuous isolation duration after which tier 3 may fire. |

### `nixvps.lifeline.sshLifeline`

Enabled by default. When enabled it sets `services.openssh.enable` with
`lib.mkDefault`, sets `ClientAliveInterval` and `ClientAliveCountMax`, and
installs a diagnostic oneshot unit that logs whether IPv4 and IPv6 listeners
on port 22 were seen. That unit never fails the boot.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.lifeline.sshLifeline.enable` | bool | `true` | Enable the sshd settings and boot-time listener diagnostic. |
| `nixvps.lifeline.sshLifeline.clientAliveInterval` | positive integer | `60` | `ClientAliveInterval` in seconds. |
| `nixvps.lifeline.sshLifeline.clientAliveCountMax` | positive integer | `5` | `ClientAliveCountMax`. |

### `nixvps.lifeline.console`

A serial "flight recorder". When enabled it adds a `console=<device>,<baud>n8`
kernel parameter and journald settings that forward entries at
`maxLevelConsole` and worse to the console, with a rate limit. Setting any of
`systemMaxUse`, `systemMaxFileSize`, `runtimeMaxUse` or `maxRetentionSec`
makes the module's `services.journald.settings.Journal` definition
`lib.mkForce` instead of `lib.mkDefault`.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.lifeline.console.enable` | bool | `false` | Enable serial console forwarding and the console getty. |
| `nixvps.lifeline.console.device` | string | `"ttyS0"` | Serial device for the kernel console and getty. |
| `nixvps.lifeline.console.baud` | positive integer | `115200` | Baud rate for the kernel console and getty. |
| `nixvps.lifeline.console.maxLevelConsole` | enum: `emerg`, `alert`, `crit`, `err`, `warning`, `notice`, `info`, `debug` | `"err"` | Lowest severity forwarded to the console. |
| `nixvps.lifeline.console.rateLimitIntervalSec` | string | `"30s"` | `RateLimitIntervalSec` in journald.conf. |
| `nixvps.lifeline.console.rateLimitBurst` | positive integer | `100` | `RateLimitBurst` in journald.conf. |
| `nixvps.lifeline.console.serialAutologin` | bool | `false` | Run an unauthenticated root getty autologin on the serial device. |
| `nixvps.lifeline.console.systemMaxUse` | null or string | `null` | `SystemMaxUse=` cap for the journal. |
| `nixvps.lifeline.console.systemMaxFileSize` | null or string | `null` | `SystemMaxFileSize=` cap for individual journal files. |
| `nixvps.lifeline.console.runtimeMaxUse` | null or string | `null` | `RuntimeMaxUse=` cap for the volatile journal. |
| `nixvps.lifeline.console.maxRetentionSec` | null or string | `null` | `MaxRetentionSec=` time-based journal retention. |

### `nixvps.lifeline.heartbeat`

A oneshot service, started two minutes after boot and then every
`intervalMinutes`, that sends a `curl` request to `url`. A failed request is
logged with `logger`; the module takes no other action.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.lifeline.heartbeat.enable` | bool | `false` | Enable the heartbeat timer. |
| `nixvps.lifeline.heartbeat.url` | string | no default (required when enabled) | Dead-man's-switch URL to request. |
| `nixvps.lifeline.heartbeat.intervalMinutes` | positive integer | `5` | Minutes between pings. |
| `nixvps.lifeline.heartbeat.timeoutSeconds` | positive integer | `10` | `curl --max-time` value. |
| `nixvps.lifeline.heartbeat.bindInterface` | null or string | `null` | Optional interface for `curl --interface`. |

### `nixvps.cnwd`

A parameterized node self-recovery watchdog. The caller supplies the
`cnwd` package, an optional `cbrm` panel-CLI package, the node table and
credentials wiring; the module renders the JSON config and the hardened
oneshot-plus-timer units, and asserts that nodes and servers are
non-empty, VM ids are non-empty and unique, and threshold keys are valid.

| Option | Type | Default | Purpose |
| --- | --- | --- | --- |
| `nixvps.cnwd.enable` | bool | `false` | Enable the cnwd node self-recovery watchdog. |
| `nixvps.cnwd.serviceName` | string | `"cnwd"` | Name of the systemd service, timer, and `StateDirectory`; override to preserve an existing unit name and state directory across migrations. |
| `nixvps.cnwd.package` | package | no default (required when enabled) | Package providing the `cnwd` executable (caller-supplied). |
| `nixvps.cnwd.cbrmPackage` | null or package | `null` | Optional package providing the `cbrm` panel CLI; added to unit `PATH` when set. |
| `nixvps.cnwd.user` | string | no default (required when enabled) | System user account under which the watchdog service runs. |
| `nixvps.cnwd.home` | string | no default (required when enabled) | Value of `HOME` for the service environment; `cnwd` resolves relative `kubeconfigSecret` paths against `HOME`. |
| `nixvps.cnwd.sopsAgeKeyFile` | null or string | `null` | Optional path exported as `SOPS_AGE_KEY_FILE` for unsealing the kubeconfig. |
| `nixvps.cnwd.credentialsCommand` | null or (path or string) | `null` | Optional executable path or command exported as `CBRM_CREDENTIALS_CMD`. |
| `nixvps.cnwd.extraEnvironment` | attrs of string | `{ }` | Additional environment variables merged into the watchdog service environment. |
| `nixvps.cnwd.nodes` | list of submodule | `[ ]` | Cluster nodes monitored by `cnwd`; must be non-empty when enabled. Each node has `name` (string, no default), `vm` (string, no default), `public` (string, no default), `backbone` (string, no default) and `netbird` (null or string, default `null`). |
| `nixvps.cnwd.kubeServers` | list of string | `[ ]` | Kubernetes API server URLs tried in order; must be non-empty when enabled. |
| `nixvps.cnwd.kubeconfigSecret` | null or string | `null` | Optional path to the sops-encrypted kubeconfig file (relative to `home` or absolute). |
| `nixvps.cnwd.kubeconfigExtract` | string | `"[\"kubeconfig\"]"` | `sops --extract` expression selecting the kubeconfig value. |
| `nixvps.cnwd.heartbeatUrl` | null or string | `null` | Optional external heartbeat endpoint URL. |
| `nixvps.cnwd.heartbeatToken` | null or string | `null` | Optional bearer token sent with heartbeat POST requests. |
| `nixvps.cnwd.logPrefix` | string | `"cnwd"` | Program prefix emitted on journal lines. |
| `nixvps.cnwd.clusterName` | string | `"cluster"` | Human-readable cluster name used in diagnostic messages. |
| `nixvps.cnwd.statusStripPrefix` | null or string | `null` | Optional prefix stripped from node names in status output. |
| `nixvps.cnwd.thresholds` | attrs of integer | `{ }` | Optional threshold overrides written to the JSON `cfg` object; allowed keys are `not_ready_min`, `cooldown`, `max_failed_attempts`, `attempt_timeout`, `stop_timeout`, `start_timeout`, `ready_timeout` and `poll`. |
| `nixvps.cnwd.onCalendar` | string | `"*:0/5"` | systemd `OnCalendar=` schedule for the watchdog timer. |
| `nixvps.cnwd.randomizedDelaySec` | string | `"30s"` | systemd `RandomizedDelaySec=` jitter for the watchdog timer. |
| `nixvps.cnwd.timeoutStartSec` | string | `"3600"` | systemd `TimeoutStartSec=` bound on a single watchdog run. |
| `nixvps.cnwd.extraPath` | list of package | `[ ]` | Additional packages appended to the watchdog service `PATH`. |

## Usage

The modules are independent. Import only the ones a host needs and set the
corresponding `enable` option.

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixvps.url = "git+https://git.corbet.ch/corbet-nix/nixvps-corbet-ch.git";
  };

  outputs = { self, nixpkgs, nixvps }: {
    nixosConfigurations.host-a = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        nixvps.nixosModules.tiny-vm
        nixvps.nixosModules.deploy-target
        {
          networking.hostName = "host-a";
          system.stateVersion = "25.05";

          nixvps.tinyVm.enable = true;
          nixvps.deployTarget = {
            enable = true;
            caches = [ "https://cache.example.org" ];
            trustedPublicKeys = [
              "cache.example.org-1:base64-encoded-key="
            ];
          };
        }
      ];
    };
  };
}
```

### Boot

Both `nixvps.nixosModules.boot-hybrid` and `nixvps.nixosModules.image-bake`
already import nixboot's module. A consumer that also composes nixboot
directly should make this flake's input follow its own
(`inputs.nixvps.inputs.nixboot.follows = "nixboot"`), so the module file is
imported once:

```nix
{
  inputs.nixvps.inputs.nixboot.follows = "nixboot";
}
```

A host using it configures a GPT disk with a BIOS boot partition (type EF02)
and a FAT ESP; the module never partitions the disk.

```nix
{
  nixvps.boot.hybrid = {
    enable = true;
    disk = "/dev/sda";
    biosPartitionIndex = 1;
    espMountPoint = "/boot";
    generations = 10;
    fileChecksums = "enforce";
  };
}
```

### Image

With `nixvps.imageBake.enable = true;`, the documented build target is:

```sh
nix build .#nixosConfigurations.host-a.config.system.build.image
```

### Installer ISO

`nixvps.lib.mkInstallerIso` (`lib/mk-installer-iso.nix`) builds a
provider-wide minimal NixOS installer ISO for VPS providers whose panel
boots a customer-supplied ISO (`iso_boot`): one ISO serves every machine
of the provider, carrying one MAC-matched systemd-networkd unit per
machine, with a syslinux local-disk fallback after the boot-menu timeout
so the ISO can stay attached in a CD-first boot order. It returns the
installer NixOS system; the image is its `.config.system.build.isoImage`.

Parameters: `nixpkgs` (optional; defaults to this flake's pinned nixpkgs),
`system`, `name` (provider name; the image is named
`nixos-installer-<name>.iso`), `uplinks` (machine name to its
`systemd.network.networks` entry, matched by `matchConfig.MACAddress`,
with `address` and `routes`), `nameservers`, `authorizedKeys` (admin SSH
public keys for key-only root SSH), `timeout` (boot-menu timeout in
seconds, default `30`) and `hostName` (default `"nixos-installer"`). The
ISO carries public keys and public addresses only, never a secret.

`kernelPackages` (optional) is a function from the installer's `pkgs` to a
kernel package set, for example `pkgs: pkgs.linuxPackages_latest`. Without it
the installer runs NixOS' default kernel, the long-term line. `zfsPackage`
(optional, `pkgs: ...`) sets `boot.zfs.package` for a kernel set that brings its
own ZFS.

```nix
{
  # `nixvps` and `nixpkgs` are flake inputs; RFC 5737 / example.invalid
  # values below are placeholders — supply real addresses and keys.
  installer = nixvps.lib.mkInstallerIso {
    system = "x86_64-linux";
    name = "example-provider";
    hostName = "nixos-installer";
    timeout = 30;
    nameservers = [ "198.51.100.53" ];
    authorizedKeys = [ "ssh-ed25519 <public-key>" ];
    uplinks = {
      node-0 = {
        matchConfig.MACAddress = "02:00:00:00:00:01";
        address = [ "198.51.100.10/24" ];
        routes = [ { Gateway = "198.51.100.1"; GatewayOnLink = true; } ];
      };
    };
  };
}
```

Build it with `nix build .#installer.config.system.build.isoImage` once
the value above is bound as an output of the consuming flake.

### Lifeline

All four mechanisms can be enabled together; the watchdog assertion requires
either `probeTargets` or `managementCheck`.

```nix
{
  nixvps.lifeline = {
    watchdog = {
      enable = true;
      iface = "wt0";
      probeTargets = [ "192.0.2.10" ];
      agentUnit = "netbird.service";
    };

    # sshLifeline is enabled by default once the module is imported.
    sshLifeline.enable = true;

    console = {
      enable = true;
      device = "ttyS0";
      baud = 115200;
    };

    heartbeat = {
      enable = true;
      url = "https://monitor.example.org/ping/00000000-0000-0000-0000-000000000000";
    };
  };
}
```

Further examples are in
[`examples/configuration.nix`](examples/configuration.nix) (tiny-vm and
deploy-target) and [`examples/lifeline.nix`](examples/lifeline.nix) (all four
lifeline mechanisms).

### cnwd

The caller supplies the `cnwd` package, the node table and credentials
wiring; the module renders the JSON config and the hardened
oneshot-plus-timer units.

```nix
{
  nixvps.cnwd = {
    enable = true;
    package = cnwdPackage; # caller-supplied; provides the `cnwd` executable
    user = "cnwd";
    home = "/var/lib/cnwd";
    nodes = [
      {
        name = "node-0";
        vm = "91000";
        public = "198.51.100.10";
        backbone = "192.0.2.10";
      }
    ];
    kubeServers = [ "https://node-0.example.invalid:6443" ];
    thresholds = {
      not_ready_min = 600;
      cooldown = 3600;
    };
  };
}
```

A complete example is in [`examples/cnwd.nix`](examples/cnwd.nix).

## Integration with sibling repositories

`flake.nix` declares two inputs:

| Input | Source | Notes |
| --- | --- | --- |
| `nixpkgs` | `github:NixOS/nixpkgs/nixos-unstable` | Used for the module set, checks and formatter. |
| `nixboot` | A git repository | `inputs.nixpkgs.follows = "nixpkgs"`. Its module is imported by both the `nixosModules.boot-hybrid` and `nixosModules.image-bake` outputs (configured by `nixvps.boot.hybrid` and `nixvps.imageBake` respectively); a consumer composing nixboot directly should set `inputs.nixvps.inputs.nixboot.follows = "nixboot"`. |

A scan of the sibling `nix*` repositories' `flake.nix` files found no
repository that lists nixvps as a flake input. nixdeploy is named in the
module comments as the owner of delivery but is not a flake input here.

Memory-pressure tuning is out of scope: `modules/nano.nix` refers to
[nixram](https://git.corbet.ch/corbet-nix/nixram-corbet-ch) as the project that
owns zram, zswap and OOM policy, and expects `services.nixram.mode = "zram"`
to be set by the consuming configuration.

## Checks and tests

`checks.<system>` is generated for `x86_64-linux` and `aarch64-linux`. The VM
test, `x86_64-linux` only, is not one of them.

| Check | Systems | What it verifies |
| --- | --- | --- |
| `checks.<system>.profiles-module-eval` | both | Evaluates the tiny-vm, nano, standard and deploy-target profiles (enabled, disabled and with overrides) and asserts their resulting options, including the btrfs-only root mount options and the journald caps under `services.journald.settings.Journal` at `lib.mkDefault`. It does not build a system. |
| `checks.<system>.cnwd-module-eval` | both | Evaluates the cnwd module disabled and enabled (asserting the rendered JSON config, switch-safety flags, hardening, environment and timer settings) and asserts that misconfigurations (invalid threshold keys, empty nodes or kube servers, duplicate or empty VM ids) fail NixOS assertions. |
| `checks.<system>.image-bake-module-eval` | both | Evaluates a NixOS system with `nixvps.imageBake.enable`, asserts `config.system.build.image` is a derivation, and forces its `drvPath`. It does not build an image. |
| `checks.<system>.boot-hybrid-module-eval` | both | Evaluates the boot-hybrid and standard modules and asserts that Limine is enabled with BIOS and UEFI support on `/dev/sda` partition 1, installs as removable EFI, keeps 10 generations, validates checksums and panics on mismatch; also asserts GRUB is off, `max-jobs = "auto"` and automatic GC is on. |
| `checks.<system>.lifeline-host-health` | both | Evaluates the lifeline module with `hostHealthCheck` set and greps the generated watchdog script for the health command, the broad-escalation suppression branch and the timeout wrapper. |
| `checks.<system>.lifeline-module-eval` | both | Evaluates all four lifeline mechanisms (watchdog, sshLifeline, console flight recorder and heartbeat) enabled, disabled and with overrides, and asserts the resulting units, journal settings, kernel parameters and assertions. |
| `checks.<system>.installer-iso-eval` | both | Evaluates `lib.mkInstallerIso` and asserts one MAC-matched networkd unit per machine with the exact addresses and gateways, the syslinux local-disk timeout fallback, key-only root SSH, and that `config.system.build.isoImage` is a derivation. It does not build the ISO. |
| `lib.checkSets.on-demand.<system>.lifeline-host-health-vm` | `x86_64-linux` only | A `runNixOSTest` VM test that runs the watchdog four times, asserts two tier-1 agent restarts, asserts that a passing host health check suppresses tier 2 and prevents tier 3, then removes the health file and asserts that tier 2 fires. |

`lifeline-host-health-vm` starts a virtual machine and is not in `checks`: it is in
`lib.checkSets.on-demand.<system>`, which neither `nix flake check` nor a CI job builds. By hand:
`nix build .#lib.checkSets.on-demand.x86_64-linux.lifeline-host-health-vm`.

The repository's checks are run through the ccid job runner declared in
`.ci/ccid.toml`:

- the `verify` job selects the `native` and `list` checks and runs on push
  to `main`, on pull requests, and on manual dispatch (`ci.yml`);
- the `heavy` job selects the `all-systems` checks and runs only on manual
  dispatch (`heavy.yml`);
- both jobs run `bash .ci/run-cached.sh`, which validates the ccid render,
  prints the nix/moon/proto versions, runs `nix flake metadata
  --no-update-lock-file`, and then runs `ccid cached --check <name>` for each
  selected check, requiring a non-empty `.ccid/results/<name>.jsonl`.

The script accepts the selections `native,eval,list`, `native,list` and
`all-systems`.

## History

[`BUILD-CONTRACT.md`](BUILD-CONTRACT.md) is a historical record of the
producer-to-node delivery contract implemented by the removed
`pull-update.nix` and the delivery half of `deploy-target.nix`. It is not an
interface of the current code.

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
