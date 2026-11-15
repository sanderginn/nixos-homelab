{
  services.btrbk.instances.data = {
    onCalendar = "hourly";
    settings = {
      snapshot_preserve_min = "2d";
      snapshot_preserve = "48h 14d 8w";
      volume."/mnt/data-root" = {
        snapshot_dir = "@snapshots";
        subvolume."@data" = { };
      };
    };
  };
}