{
  config,
  inputs,
  lib,
  pkgs-unstable,
  ...
}:
{
  imports = [
    inputs.microvm.nixosModules.microvm
  ];

  nixpkgs = {
    hostPlatform = "x86_64-linux";
    config.allowUnfree = true;
  };

  nix.enable = false;
  time.timeZone = "Europe/Amsterdam";

  microvm = {
    hypervisor = "cloud-hypervisor";
    vcpu = 4;
    mem = 4096;
    balloon = true;
    machineId = "61677900-0000-4000-8000-000000000001";

    # Enables systemd-notify readiness signaling and `microvm -s agy` over
    # VSOCK from shuttle (useful for initial `tailscale up` or recovery).
    vsock = {
      cid = 3;
      ssh.enable = true;
    };

    interfaces = [
      {
        type = "tap";
        id = "vm-agy";
        # Locally-administered unicast MAC (02:"agy":00:01) so the router keeps
        # a stable DHCP lease across VM restarts.
        mac = "02:61:67:79:00:01";
      }
    ];

    # Share shuttle's /nix/store read-only via virtiofs (no store duplication).
    shares = [
      {
        source = "/nix/store";
        mountPoint = "/nix/.ro-store";
        tag = "ro-store";
        proto = "virtiofs";
      }
    ];

    # Persistent sparse ext4 volumes stored under /var/lib/microvms/agy/ on
    # shuttle (inside rpool/var, so sanoid/syncoid snapshot and back them up).
    volumes = [
      {
        image = "var.img";
        mountPoint = "/var";
        size = 2048;
      }
      {
        image = "home.img";
        mountPoint = "/home";
        size = 16384;
      }
    ];
  };

  # Mount persistent volumes in initrd before stage-2 user/linger activation so
  # /home/silvio and /var/lib/systemd/linger are created on disk, not tmpfs.
  fileSystems."/var".neededForBoot = true;
  fileSystems."/home".neededForBoot = true;

  networking = {
    hostName = "agy";
    useDHCP = false;
    useNetworkd = true;
    firewall = {
      enable = true;
      trustedInterfaces = [ "tailscale0" ];
    };
  };

  systemd.network.networks."10-lan" = {
    matchConfig.MACAddress = "02:61:67:79:00:01";
    networkConfig.DHCP = "yes";
    dhcpV4Config.ClientIdentifier = "mac";
  };

  services = {
    tailscale = {
      enable = true;
      openFirewall = true;
      # Allow unprivileged silvio to run `tailscale up` without needing root.
      extraSetFlags = [ "--operator=silvio" ];
    };

    # Reachable only over tailscale0 (trustedInterfaces above) or host VSOCK.
    # Store the host key on persistent /var so it survives VM restarts.
    openssh = {
      enable = true;
      openFirewall = false;
      hostKeys = [
        {
          path = "/var/lib/ssh/ssh_host_ed25519_key";
          type = "ed25519";
        }
      ];
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/ssh 0700 root root -"
  ];

  programs = {
    nix-ld.enable = true;
    tmux.enable = true;
  };

  # Deliberately unprivileged inside the VM (not in wheel) so an autonomous agy
  # session cannot escalate to VM root.
  users.users.silvio = {
    isNormalUser = true;
    uid = 1000;
    linger = true;
    openssh.authorizedKeys.keys = [
      "ecdsa-sha2-nistp521 AAAAE2VjZHNhLXNoYTItbmlzdHA1MjEAAAAIbmlzdHA1MjEAAACFBAHiEKQFsgRXTSzCQnDj/V1o8IeorD17qGOJT1oyZSUOlbE2dLeannUed/J1B9nuRniQlQkzwV+jNWONC3yDEM7ogADLYby9t290VYEm5xL+FpxYAdPpz8oXnGtDoITI8ebxqJry0Y2Sc3a/2lkDMKsRzACdEHS94e2VbDA28NsM8kew9A== silvi@winner"
    ];
  };

  environment = {
    systemPackages = [
      pkgs-unstable.antigravity-cli
    ];

    variables.AGY_CLI_DISABLE_AUTO_UPDATE = "true";
  };

  # Standing Antigravity CLI Remote Control daemon & shared local CLI server.
  # Named antigravity-cli-daemon so `agy remote-control status` reports active,
  # while keeping ExecStart pinned to the current Nix store path across rebuilds.
  systemd.user.services.antigravity-cli-daemon = {
    description = "Antigravity CLI standing Remote Control daemon";
    wantedBy = [ "default.target" ];
    unitConfig = {
      ConditionUser = "silvio";
      StartLimitIntervalSec = 0;
    };
    environment = {
      AGY_CLI_DISABLE_AUTO_UPDATE = "true";
      NIX_LD = config.environment.variables.NIX_LD;
      NIX_LD_LIBRARY_PATH = config.environment.variables.NIX_LD_LIBRARY_PATH;
      PATH = lib.mkForce "/run/wrappers/bin:/run/current-system/sw/bin";
    };
    serviceConfig = {
      ExecStart = "${pkgs-unstable.antigravity-cli}/bin/agy remote-control serve";
      WorkingDirectory = "%h";
      Restart = "always";
      RestartSec = 10;
    };
  };

  system.stateVersion = "26.05";
}
