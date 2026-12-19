# sudo on Cortex: Touch ID via forwarded Secure Enclave SSH key (pam_rssh), with password fallback.
{ config, lib, pkgs, ... }:
{
  security.sudo.wheelNeedsPassword = true;
  security.sudo.extraConfig = "Defaults !pam_silent";

  security.pam.rssh = {
    enable = true;
    settings = {
      auth_key_file = "/etc/ssh/authorized_keys.d/\${user}";
      cue = true;
      cue_prompt = "Touch ID on your Mac to continue...";
    };
  };
  security.pam.services.sudo.rssh = true;
  security.pam.services.sudo.rules.auth = {
    rssh.control = lib.mkForce "[success=ok default=2]";
    touch-ok = {
      control = "optional";
      modulePath = "${pkgs.pam}/lib/security/pam_echo.so";
      order = config.security.pam.services.sudo.rules.auth.rssh.order + 1;
      args = [ "Authenticated; running it now." ];
    };
    touch-done = {
      control = "sufficient";
      modulePath = "${pkgs.pam}/lib/security/pam_permit.so";
      order = config.security.pam.services.sudo.rules.auth.rssh.order + 2;
    };
  };
}
