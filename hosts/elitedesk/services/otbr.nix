# OpenThread Border Router with the Ebyte nRF52840 dongle as radio co-processor.
{
  services.openthread-border-router = {
    enable = true;
    backboneInterfaces = [ "eno1" ];
    radio = {
      device = "/dev/serial/by-id/usb-Nordic_Semiconductor_ASA_Thread_Co-Processor_5F4C160EF5E2C4BF-if00";
      baudRate = 460800;
    };
  };

  # Thread devices talk to the Matter controller over wpan0
  networking.firewall.trustedInterfaces = [ "wpan0" ];
}
