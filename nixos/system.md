# Mac Pro system notes

- **Machine:** Apple Mac Pro 2019 (`MacPro7,1`), x86_64, NixOS 26.11, kernel 6.18.59 at last inspection.
- **Configuration:** Flake at `/etc/nixos_config/nixos`; host output `macpro`, defined in `hosts/macpro/configuration.nix`. Generated hardware settings are in `hosts/macpro/hardware-configuration.nix`.
- **Apple/T2 support:** The flake imports `inputs.nixos-hardware.nixosModules.apple-t2`; the flake input is a local path at `/etc/nixos-hw`. The host sets `hardware.apple-t2.kernelChannel = "stable"`.
- **Desktop and services:** KDE Plasma 6 with SDDM, X11, PipeWire, NetworkManager, OpenSSH, Flatpak, and Podman. Time zone: `America/New_York`.
- **Wi-Fi:** PCI device `14e4:4464` uses the kernel `brcmfmac` driver. Firmware for the Mac Pro's `brcmfmac4364b3-pcie.apple,hanauma` board is in `hosts/macpro/firmware/brcm/` and added through `hardware.firmware`. `hanauma.bin` depends on the included `bali.bin` hard-link target. The flake build succeeded after adding the firmware; Wi-Fi was not runtime-tested because the new system was not activated.
- **Build:** `nix build --no-link /etc/nixos_config/nixos#nixosConfigurations.macpro.config.system.build.toplevel`
- **Activate after reviewing the build:** `sudo nixos-rebuild switch --flake /etc/nixos_config/nixos#macpro`
- **Cautions:** Keep `system.stateVersion = "25.11"` unless intentionally migrating stateful data. Review host-specific settings before reusing this flake output on another machine.
