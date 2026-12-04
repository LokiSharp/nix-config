{ config
, ...
}:

{
  config = {
    boot = {
      loader = {
        grub = {
          enable = !config.boot.isContainer;
          default = "saved";
          devices = [ "nodev" ];
          efiSupport = true;
          efiInstallAsRemovable = true;
        };
        efi.efiSysMountPoint = "/boot";
        efi.canTouchEfiVariables = false;
        timeout = 0;
      };

      initrd = {
        compressor = "zstd";
        compressorArgs = [
          "-19"
          "-T0"
        ];
        availableKernelModules = [
          "virtio_net"
          "virtio_pci"
          "virtio_mmio"
          "virtio_blk"
          "virtio_scsi"
        ];
        kernelModules = [
          "virtio_balloon"
          "virtio_console"
          "virtio_rng"
        ];
      };
    };
  };
}
