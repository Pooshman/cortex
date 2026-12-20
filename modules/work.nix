# Dedicated unprivileged `work` account on Cortex for casual thread/agent offloading and long builds.
# Keeps `pooshman` (Touch ID sudo + wheel + homebase admin) separate from unattended coding/research sessions,
# bounds aggregate RAM/CPU via systemd user slice so homeBase stays snappy, and blocks access to homeBase's
# unauthenticated loopback private API (:8765).
{ lib, pkgs, ... }:
{
  users.groups.work = { gid = 1001; };
  users.users.work = {
    isNormalUser = true;
    uid = 1001;
    group = "work";
    description = "Unprivileged workspace for offloaded coding, research, and agent sessions";
    openssh.authorizedKeys.keys =
      builtins.filter (s: s != "") (lib.splitString "\n" (lib.fileContents ../keys/work.pub))
      ++ builtins.filter (s: s != "") (lib.splitString "\n" (lib.fileContents ../keys/pooshman.pub));
    packages = with pkgs; [
      claude-code
      codex
      gh
      git
      tmux
      mosh
      nodejs_22
      uv
      python3
      gcc
      gnumake
      cmake
      ninja
      verilator
      ripgrep
      fd
      bat
      fzf
      jq
      curl
      htop
    ];
  };

  # Resilient interactive sessions across Wi-Fi/iPhone switches over Tailscale.
  programs.mosh.enable = true;

  # Cap aggregate resources for uid 1001 (`work`) so heavy builds/agents never starve homeBase or the host.
  systemd.slices."user-1001".sliceConfig = {
    MemoryHigh = "16G";
    MemoryMax = "18G";
    CPUQuota = "2400%";
  };

  # Prevent `work` processes from reaching homeBase's unauthenticated loopback private API (:8765).
  # Token-authenticated MCP (:8766 or https://homebase.poosh.dev/mcp) remains available when explicitly configured.
  networking.nftables.tables.work-isolation = {
    family = "inet";
    content = ''
      chain output {
        type filter hook output priority 0; policy accept;
        meta skuid 1001 ip daddr 127.0.0.0/8 tcp dport 8765 reject with tcp reset
        meta skuid 1001 ip6 daddr ::1 tcp dport 8765 reject with tcp reset
      }
    '';
  };
}
