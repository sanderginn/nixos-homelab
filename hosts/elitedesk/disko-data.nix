# Second disk: the 2.5" HDD, btrfs with snapshots.
{
  disko.devices.disk.data = {
    type = "disk";
    device = "/dev/disk/by-id/ata-Hitachi_HTS545050A7E380_TA85123VJ567JT";

    content = {
      type = "gpt";
      partitions.data = {
        size = "100%";
        content = {
          type = "btrfs";
          extraArgs = [ "-f" "-L" "data" ];

          # The filesystem's top level: only btrbk works here
          mountpoint = "/mnt/data-root";
          mountOptions = [ "compress=zstd" "noatime" "nofail" ];

          subvolumes = {
            "@data" = {
              mountpoint = "/data"; # applications use this
              mountOptions = [ "compress=zstd" "noatime" "nofail" ];
            };
            "@snapshots" = { }; # btrbk stores snapshots here
          };
        };
      };
    };
  };
}