{
  lib,
  pkgs-unstable,
  ...
}:
{
  nixpkgs = {
    hostPlatform = "x86_64-linux";
    config.allowUnfree = true;
  };

  boot.isNspawnContainer = true;
  nix.enable = false;

  time.timeZone = "Europe/Amsterdam";

  # Do not inherit the host's /etc/resolv.conf (shuttle runs Tailscale MagicDNS
  # on 100.100.100.100, which is unreachable from a privateNetwork container).
  # systemd-networkd fetches LAN IP + DNS directly via DHCP from the router
  # (feeding systemd-resolved), and tailscaled takes over MagicDNS once up.
  networking = {
    hostName = "agy";
    useDHCP = false;
    useNetworkd = true;
    useHostResolvConf = lib.mkForce false;
    firewall = {
      enable = true;
      trustedInterfaces = [ "tailscale0" ];
    };
  };

  systemd.network.networks."10-eth0" = {
    matchConfig.Name = "eth0";
    networkConfig.DHCP = "yes";
    dhcpV4Config.ClientIdentifier = "mac";
  };

  services = {
    tailscale = {
      enable = true;
      openFirewall = true;
    };

    # Reachable only over tailscale0 (trustedInterfaces above).
    openssh = {
      enable = true;
      openFirewall = false;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    };
  };

  programs.tmux.enable = true;

  # Deliberately unprivileged inside the container (not in wheel) so an
  # autonomous agy session cannot escalate to container root; host admin can
  # enter as root via `sudo nixos-container root-login agy` for one-time setup
  # such as `tailscale up`.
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
  # Running `agy remote-control serve` declaratively (instead of writing a unit
  # via `agy remote-control start`) keeps ExecStart pinned to the current Nix
  # store path across rebuilds.
  systemd.user.services.agy-remote-control = {
    description = "Antigravity CLI standing Remote Control daemon";
    wantedBy = [ "default.target" ];
    unitConfig = {
      ConditionUser = "silvio";
      StartLimitIntervalSec = 0;
    };
    environment = {
      AGY_CLI_DISABLE_AUTO_UPDATE = "true";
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
