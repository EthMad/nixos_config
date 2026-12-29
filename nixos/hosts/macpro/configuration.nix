# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running 'nixos-help').

{ config, pkgs, lib, inputs, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./apps.nix
      ../../modules/apps.nix
      ./llama-cpp-rocm.nix
      #./llama-cpp-rdna2.nix

      # iommu=pt breaks booting with all 8 RDIMMs installed. The upstream
      # apple-t2 module adds it unconditionally; strip it from the final
      # kernel command line while keeping intel_iommu=on.
      ({ lib, ... }: {
        options.boot.kernelParams = lib.mkOption {
          apply = params: lib.filter (p: p != "iommu=pt") params;
        };
      })
    ];

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.memtest86.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Reassign PCI bridge resources at boot; intended to recover BAR/MMIO
  # allocation for the Radeon PRO V620 when present.
  # Keep the PCI resource fix and disable V620 VRAM ECC (GECC).
  # GECC disable may require two boots with this parameter present.
  boot.kernelParams = [ "pci=realloc=on" "amdgpu.ras_enable=0" ];

  # CoolerControl: GUI, hardware-control daemon, and local web/API interface.
  programs.coolercontrol.enable = true;

  # Backport ARCTIC's upstream HID/hwmon driver to this T2-patched kernel.
  # Its single source file is pinned to Linux v7.2; adapt only the DMA
  # cache-line marker names required by the 6.18 headers.
  boot.extraModulePackages = [
    (config.boot.kernelPackages.callPackage
      ({ lib, stdenv, fetchurl, kernel, kernelModuleMakeFlags }:
        stdenv.mkDerivation {
          pname = "arctic-fan-controller";
          version = "7.2";
          src = fetchurl {
            url = "https://raw.githubusercontent.com/torvalds/linux/v7.2/drivers/hwmon/arctic_fan_controller.c";
            hash = "sha256-kILgHwL3w+jTSBIxJPfeyayVZlW0sARAdAX0iAmvFns=";
          };
          dontUnpack = true;
          nativeBuildInputs = kernel.moduleBuildDependencies;
          buildPhase = ''
            runHook preBuild
            cp "$src" arctic_fan_controller.c
            substituteInPlace arctic_fan_controller.c \
              --replace-fail '__dma_from_device_group_begin();' '__dma_from_device_group_begin(arctic_fan_buffer);' \
              --replace-fail '__dma_from_device_group_end();' '__dma_from_device_group_end(arctic_fan_buffer);'
            printf '%s\n' 'obj-m += arctic_fan_controller.o' > Makefile
            make -C "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build" \
              M="$PWD" ${lib.escapeShellArgs kernelModuleMakeFlags} modules
            runHook postBuild
          '';
          installPhase = ''
            runHook preInstall
            make -C "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build" \
              M="$PWD" INSTALL_MOD_PATH="$out" INSTALL_MOD_DIR=extra DEPMOD=true \
              ${lib.escapeShellArgs kernelModuleMakeFlags} modules_install
            runHook postInstall
          '';
          meta = {
            description = "Out-of-tree HID hwmon driver for the ARCTIC Fan Controller";
            homepage = "https://www.arctic.de/us/Fan-Controller/ACFAN00351A";
            license = lib.licenses.gpl2Plus;
            platforms = lib.platforms.linux;
          };
        })
      { })
  ];
  boot.kernelModules = [ "arctic_fan_controller" ];

  # Rebuild the linux-t2 kernel from the upstream nixos-hardware flake input
  # with this box's intentional patch trims re-applied here (previously done
  # by forking the module in /etc/nixos-hw): drop the MBP15.1 i915 lane
  # quirk, the applesmc T2 series, and the T2 trackpad/magicmouse HID
  # patches — this is a desktop Mac Pro 7,1, none of them apply. Every other
  # patch (t2bce driver stack, APFS, etc.) comes from the pinned input.
  boot.kernelPackages = lib.mkForce (
    let
      t2pkg = inputs.nixos-hardware + "/apple/t2/pkgs/linux-t2";
      channel =
        if config.hardware.apple-t2.kernelChannel == "stable" then "stable" else "latest";
      full = builtins.fromJSON (builtins.readFile "${t2pkg}/${channel}.json");
      trimmed = builtins.filter (
        p:
        builtins.match "(2008|3001|3002|3003|3004|3005|3006|3007|3008|3009|4001|4003|4004|4005)-.*" p.name
        == null
      ) full.patches;
      patchset = builtins.toFile "linux-t2-trimmed.json" (
        builtins.toJSON (full // {
          patches = trimmed;
        })
      );
    in
    pkgs.linuxPackagesFor ((pkgs.callPackage "${t2pkg}/generic.nix" { }) patchset)
  );

  # Allow the V620 power cap to be lowered below its VBIOS 250 W minimum.
  boot.kernelPatches = [
    {
      name = "v620-powercap-min-120W";
      patch = ./files/v620-powercap-min-120W.patch;
    }
  ];

  # Apply a 180 W power cap at boot to reduce peak GPU draw.
  systemd.services.v620-powercap = {
    description = "Apply 180 W power cap to Radeon PRO V620";
    wantedBy = [ "multi-user.target" ];
    unitConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${pkgs.bash}/bin/bash ${./files/v620-cap-apply.sh} 180
    '';
  };





  networking.hostName = "macpro"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;
  networking.networkmanager.appendNameservers = [ "1.1.1.1" "8.8.8.8" ];
  hardware.bluetooth.enable = true;
  hardware.apple-t2.firmware.enable = true;

  hardware.firmware = [
    (pkgs.runCommand "macpro-broadcom-wifi-firmware" {} ''
      mkdir -p "$out/lib/firmware/brcm"
      cp -a ${./firmware/brcm}/. "$out/lib/firmware/brcm/"
    '')
  ];

  # Fix macpro build?
  hardware.apple-t2.kernelChannel = "stable";
  

  # Set your time zone.
  time.timeZone = "America/New_York";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  # Enable the X11 windowing system.
  # You can disable this if you're only using the Wayland session.
  services.xserver.enable = true;

  # Enable the KDE Plasma Desktop Environment.
  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    #jack.enable = true;

    # use the example session manager (no others are packaged yet so this is enabled by default,
    # no need to redefine it in your config for now)
    #media-session.enable = true;
  };

  # The T2 BCE driver underruns at the default 2048-frame quantum (xruns /
  # "Deadlock" stalls), and 1560 frames (~32.5 ms at 48 kHz) is the smallest
  # value that keeps the graph stable.
  #
  # Scope this to the T2 outputs only, by node name, so the HDMI sinks on the
  # discrete GPU (alsa_output.pci-0000_09_00.1.*) and any USB adapter stay on
  # low-latency buffers. node.force-quantum only applies while the matching
  # sink is the active graph, and force-quantum is per-graph, so there is no
  # cross-device coupling. Deliberately NOT using the global
  # clock.min-quantum / default-quantum knobs: those would raise the floor for
  # every sink and for the session manager's own negotiation.
  services.pipewire.wireplumber.extraConfig."60-t2-quantum" = {
    "monitor.alsa.rules" = [{
      matches = [ { "node.name" = "~alsa_output.pci-0000_01_00.3.*"; } ];
      actions.update-props = { "node.force-quantum" = 1560; };
    }];
  };

  # Allow locking unlimited memory (required for ROCm/GPU large buffer
  # pinning) for ethan via PAM, and raise the default MEMLOCK limit for
  # user services.
  security.pam.loginLimits = [
    {
      domain = "ethan";
      type = "-";
      item = "memlock";
      value = "unlimited";
    }
  ];

  # DefaultLimitMEMLOCK above can only distribute up to the hard limit the
  # system manager hands user@.service, so raise the unit itself too.
  systemd.services."user@".serviceConfig.LimitMEMLOCK = "infinity";
  systemd.user.settings.Manager.DefaultLimitMEMLOCK = "infinity";

  # Define a user account. Don't forget to set a password with 'passwd'.
  users.users.ethan = {
    isNormalUser = true;
    description = "Ethan Madren";
    extraGroups = [ "networkmanager" "wheel" "gamemode" ];
    packages = with pkgs; [
      kdePackages.kate
    #  thunderbird
    ];
  };

  home-manager = {
    #also pass inputs to home-manger modules
    extraSpecialArgs = { inherit inputs; };
    users = {
      "ethan" = import ./home.nix;
    };
  };

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # List packages installed in system profile. To search, run:
  # $ nix search wget

  # Enable the OpenSSH daemon.
  # services.openssh.enable = true;
  services.openssh = {
    enable = true;
    ports = [ 22 ];
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = "no";
      MaxAuthTries = 3;
      AllowUsers = [ "ethan" ];
    };
  };


  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  networking.firewall = {
    enable = true;
    allowedTCPPorts = [ 22 2222 25566 3000 8080 9090 ];  # Minecraft, Open WebUI, strata, cockpit
    # Optional: allowedUDPPorts = [ 25566 ]; # For LAN discovery
    trustedInterfaces = [ "tailscale0" ];  
  };

  # ============================================================================
  # ADDITIONAL STORAGE DRIVES
  # ============================================================================
  fileSystems."/mnt/sda" = {
    device = "/dev/disk/by-uuid/c73d89d6-4467-4067-946d-01b3d8ccf3ea"; # /dev/sda (465GB)
    fsType = "ext4";
    options = [ "defaults" "nofail" ];
  };

  fileSystems."/mnt/sdb" = {
    device = "/dev/disk/by-uuid/25d5ba27-4044-4311-9633-9030bf7a1f30"; # /dev/sdb (298GB)
    fsType = "ext4";
    options = [ "defaults" "nofail" ];
  };



  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It's perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "25.11"; # Did you read the comment?

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Enabling flatpaks for Sober a way to play roblox on linux
  services.flatpak.enable = true;


  # Enabling virtualization for distrobox
  virtualisation.containers.enable = true;
  
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };
  # Open WebUI — chat frontend for the strata model server.
  # Pinned container instead of services.open-webui: nixpkgs tops out at 0.13.4 (unstable and
  # master tip, checked 2026-12-13), so bumping this host's nixpkgs would rebuild the custom
  # linux-t2 kernel and still not reach 0.14.0.
  # v0.14.0 is the current upstream release; upgrading = bump this tag and switch again.
  virtualisation.oci-containers.backend = "podman";
  virtualisation.oci-containers.containers.open-webui = {
    image = "ghcr.io/open-webui/open-webui:v0.14.0";
    # Host networking: the image's default 8080 belongs to strata, and the model
    # server is only reachable on its tailscale IP. No `ports =` with host networking.
    networks = [ "host" ];
    volumes = [ "open-webui:/app/backend/data" ];   # named volume; sqlite DB + uploads
    environment = {
      PORT = "3000";
      # strata binds 100.69.50.115:8080 only — 127.0.0.1:8080 refuses connections.
      OPENAI_API_BASE_URL = "http://100.69.50.115:8080/v1";
      ENABLE_OLLAMA_API = "false";   # no ollama here; silences a dead localhost:11434 probe
    };
    # WEBUI_SECRET_KEY (hard requirement while WEBUI_AUTH=True) and OPENAI_API_KEY.
    environmentFiles = [ "/var/lib/secrets/open-webui.env" ];
  };
  
  # Hermes Agent
  services.hermes-agent = {
    enable = true;
    package =
    inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
      version = "1.0.6";
    };


    settings = {
      model = {
        default = "DeepSeek-V4.1-Flash-1214-abliterated-Q8";
        provider = "custom:macpro";
	supports_vision = true;
      };

      providers.macpro = {
        api = "http://127.0.0.1:8080/v1";
        key_env = "MACPRO_API_KEY";
        discover_models = true;
      };

      # Allow slower local vision inference
      auxiliary.vision = {
        timeout = 300;
      };

      webapp = {
        enabled = true;
        host = "127.0.0.1";
        port = 9120;
        public_url = "https://macpro.tailccbb86.ts.net";
      };
    };

    environmentFiles = [ "/var/lib/hermes/env" ];
    addToSystemPackages = true;	
    
  };

  services.immich = {
    enable = true;
    port = 2283;
    # host defaults to "localhost" (127.0.0.1)
    # openFirewall defaults to false
    mediaLocation = "/mnt/sdb/immich/library";
  };

  services.postgresql = {
    dataDir = "/mnt/sdb/immich/postgres";
  };

  systemd.targets.postgresql.unitConfig.RequiresMountsFor = [ "/mnt/sdb" ];
  systemd.services.immich-server.unitConfig.RequiresMountsFor = [ "/mnt/sdb" ];
  systemd.services.immich-machine-learning.unitConfig.RequiresMountsFor = [ "/mnt/sdb" ];



  # Enabling support for OpenGL
  hardware.graphics = {
    enable = true;
    enable32Bit = true;  # needed for LWJGL natives
    extraPackages = with pkgs; [
      mesa
      rocmPackages.clr  # OpenCL, optional but useful
    ];
  };	


}
