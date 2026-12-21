# SPDX-License-Identifier: MIT OR Apache-2.0
# image-bake.nix — bake a bootable NixOS disk image with `systemd-repart`
# (nixpkgs' `image.repart` module), so a tiny cloud VM can be started FROM a
# prebuilt image instead of installed on first boot. This matters whenever
# you cannot build (or even run an installer) on the box itself: the image is
# built once, elsewhere, and the provider just boots it.
#
# `systemd-repart` builds the image without KVM/QEMU — it assembles a GPT
# disk image directly on the build machine (populate partitions, write a
# filesystem, done). That is what makes this usable on a build host that has
# no virtualization available, and it is why this is the mechanism to reach
# for instead of a `disko` + real-VM-install pipeline when you can't build
# on-box.
#
# Layout produced (GPT, two partitions):
#   - an ESP (`vfat`) carrying `systemd-boot` with a single type-1 (BLS) boot
#     entry — NOT a Unified Kernel Image; kernel and initrd are installed as
#     separate files under `/EFI/nixos`, exactly like a normal systemd-boot
#     install would leave them;
#   - a root partition (`btrfs`) with `/@root` `/@nix` `/@log` subvolumes and
#     the toplevel's closure copied straight in under `/@nix` (`nixStorePrefix
#     = "/@nix/store"` — do NOT change the trailing segment to anything other
#     than `store`, or `init=` in the kernel command line stops resolving and
#     you get a silent early-boot hang with no serial output to explain it),
#     PLUS Nix's own state under `/@nix/var/nix`: the store database and
#     generation 1 of the `system` profile. See "Nix state" below — an image
#     without those two is bootable and undeployable.
#
# The root partition is tagged with systemd-repart's `Type = "linux-generic"`,
# which sets the GPT "grow this filesystem" attribute (bit 59). On first boot,
# systemd's own generic generators expand the filesystem to fill whatever the
# real disk turns out to be — so the image only needs to be big enough to
# HOLD its own closure at bake time; it does not need to match the target
# disk size, and no cloud-init `growpart` step is required for this part.
#
# ============================================================================
# HONESTY NOTE — read this before using this on a real provider
# ============================================================================
# This module gives you the generic repart bake: ESP + systemd-boot + btrfs
# root, parameterized. It is a STARTING POINT, not a turnkey per-provider
# image. Every real cloud provider (GCE, Hetzner, Vultr, Oracle, AWS, ...)
# needs a handful of small, provider-specific tweaks on top of this that this
# module deliberately does NOT bake in, because they vary and because baking
# one provider's answer in here would make this module wrong for everyone
# else:
#
#   - Serial console: some providers only expose serial (no framebuffer/VNC)
#     and need a kernel console on e.g. ttyS0 to show you anything during
#     boot. This repo's own `nixvps.lifeline.console` module sets
#     `boot.kernelParams` for you:
#       nixvps.lifeline.console = { enable = true; device = "ttyS0"; baud = 115200; };
#     wire it into the SAME host config that enables imageBake. Setting it
#     by hand instead is just:
#       boot.kernelParams = [ "console=ttyS0,115200n8" "console=tty0" ];
#
#   - Disk growth / cloud-init: the root FILESYSTEM auto-grows via the GPT
#     attribute described above, but the underlying PARTITION TABLE only
#     grows to fill the disk if something re-partitions at boot (`growpart`,
#     `cloud-init`'s `growpart` module, or an equivalent). If your provider's
#     disk is bigger than the baked image and you want that space usable,
#     you need that step — this module does not assume cloud-init exists,
#     because plenty of tiny/cheap VMs boot from a custom image with none.
#
#   - Upload / import mechanics: how the built `.raw`(`.zst`) file actually
#     becomes a bootable disk on your provider — a custom-image API upload, a
#     snapshot-import pipeline, or a raw `dd` onto a rescue-mode disk — is
#     entirely provider-specific and outside this module's scope.
#
#   - Sector size / disk backend quirks: `sectorSize = 512` below is the safe
#     default for UEFI/OVMF boot across virtually every hypervisor. A handful
#     of disk backends care about this; if your image doesn't boot and you've
#     ruled out everything else, this is worth a second look.
#
# In short: this module answers "how do I get systemd-repart to produce a
# bootable image at all", not "how do I ship that image to provider X". The
# per-provider glue is the consumer's job.
#
# OWNERSHIP: the ESP tree, Nix-state derivation and store-registration unit
# now come from nixboot's image artifact (`nixboot.imageArtifact`); nixvps
# only supplies the provider-guest geometry forwarded below. nixboot owns the
# primary boot artifact, nixvps describes the constrained guest disk, and
# nixdeploy owns upload, registration and reimage.
# ============================================================================

{
  config,
  lib,
  ...
}:

let
  cfg = config.nixvps.imageBake;
in
{
  options.nixvps.imageBake = {
    enable = lib.mkEnableOption "baking a bootable disk image for this system with systemd-repart";

    imageName = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      defaultText = lib.literalExpression "config.networking.hostName";
      description = ''
        Base name of the built image file (`<imageName>.raw` or
        `<imageName>.raw.zst`, per `format`). Purely a filename; carries no
        other meaning.
      '';
    };

    format = lib.mkOption {
      type = lib.types.enum [
        "raw"
        "raw.zst"
      ];
      default = "raw";
      description = ''
        Output format of the built image.

        `"raw"` is the uncompressed disk image, byte-for-byte what a real
        disk should contain — the right choice when you `dd` it directly
        onto a target disk, or your provider's upload path accepts raw disk
        images directly.

        `"raw.zst"` is the same image compressed with zstd as a separate
        build output — worth it when the transfer/upload path is the
        bottleneck (a NixOS closure compresses well) and something on the
        receiving end decompresses it (or accepts a compressed custom-image
        upload directly). It is still a raw disk image once decompressed —
        this is transport compression, not a different disk format.
      '';
    };

    compressionAlgorithm = lib.mkOption {
      type = lib.types.enum [
        "zstd"
        "xz"
        "zstd-seekable"
      ];
      default = "zstd";
      description = ''
        Compression algorithm used when `format = "raw.zst"`. Ignored
        otherwise. `zstd` is the fastest to both produce and later
        decompress; `xz` compresses smaller at the cost of more CPU time on
        both ends; `zstd-seekable` trades a little ratio for being seekable
        (useful if something needs to read the compressed image back
        partition-by-partition rather than as one decompress-then-use blob).
      '';
    };

    sectorSize = lib.mkOption {
      type = lib.types.ints.positive;
      default = 512;
      example = 4096;
      description = ''
        Sector size of the produced disk image, in bytes (must be a power of
        two between 512 and 4096). 512 is the safe default for UEFI/OVMF boot
        across virtually every hypervisor and cloud disk backend; raise it
        only if your specific provider's disk backend requires 4096 and you
        have confirmed the image still boots that way.
      '';
    };

    imageSize = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "^([0-9]+[KMGTP]?|auto)$");
      default = null;
      example = "10G";
      description = ''
        Total size of the produced disk image, passed straight through to
        `image.repart.imageSize` (a `systemd-repart` size string: bytes with
        an optional K/M/G/T suffix, or `"auto"`).

        Left `null` (the default) leaves `image.repart.imageSize` at ITS OWN
        default, `"auto"` -- systemd-repart sizes the image to the minimum
        needed to hold the declared partitions, and the root filesystem then
        grows to fill whatever real disk it lands on at first boot (see the
        module header).

        Set this explicitly when the image must come out at a FIXED size up
        front instead -- e.g. because it is `dd`'d byte-for-byte onto a
        target disk of that exact size and nothing at boot performs a
        partition-table grow, so the baked image size IS the final disk
        layout.
      '';
    };

    espSize = lib.mkOption {
      type = lib.types.str;
      default = "512M";
      example = "256M";
      description = ''
        Fixed size of the ESP (`systemd-repart` size string: bytes with an
        optional K/M/G/T suffix). Used as both the minimum and maximum size —
        the ESP does not grow at runtime, so make it generously bigger than
        the systemd-boot binary + one kernel/initrd pair if you expect to
        keep multiple kernel generations on it later.
      '';
    };

    rootSize = lib.mkOption {
      type = lib.types.str;
      default = "2G";
      example = "4G";
      description = ''
        Minimum size of the root partition at bake time (`SizeMinBytes`,
        `systemd-repart` size string). This is a FLOOR, not a cap: if the
        toplevel's actual closure needs more room than this, `systemd-repart`
        makes the partition bigger regardless. It is also not the final size
        on real hardware — the root filesystem auto-grows to fill the real
        disk on first boot (see the module header); this only needs to be
        big enough to hold the baked closure.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # nixboot's loader options have no defaults: every enabled host must
    # state its program and firmware handoff. This wrapper therefore supplies
    # both with mkDefault, so a consumer's own plain assignment (priority
    # 100) still wins over the bake's systemd-boot/removable choice.
    nixboot = {
      enable = lib.mkDefault true;
      loader = {
        program = lib.mkDefault "systemd-boot";
        efiVariables = lib.mkDefault "removable";
      };
      imageArtifact = {
        enable = true;
        deviceClass = "nixvps";
        disk = {
          enable = true;
          inherit (cfg)
            imageName
            format
            compressionAlgorithm
            sectorSize
            espSize
            rootSize
            ;
        }
        // lib.optionalAttrs (cfg.imageSize != null) {
          inherit (cfg) imageSize;
        };
      };
    };
  };
}
