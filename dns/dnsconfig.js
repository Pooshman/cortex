// poosh.dev DNS as code (Cloudflare, applied by modules/dns.nix via DNSControl).
// Every active record for poosh.dev lives here; records removed from this file are deleted on push.
var REG_NONE = NewRegistrar("none");
var CLOUDFLARE = NewDnsProvider("cloudflare");

D("poosh.dev", REG_NONE, DnsProvider(CLOUDFLARE), DefaultTTL(1),
  // Never prune Let's Encrypt DNS-01 challenge records managed by NixOS ACME.
  IGNORE("_acme-challenge", "TXT"),
  IGNORE("_acme-challenge.*", "TXT"),
  IGNORE("_acme-challenge.**", "TXT"),

  // homeBase personal store (tailnet-only IPv4/IPv6 on Cortex, never Cloudflare-proxied).
  A("homebase", "100.97.53.0", TTL(300)),
  AAAA("homebase", "fd7a:115c:a1e0::ae2f:3501", TTL(300)),

  // Read-only WhatsApp MCP server (tailnet-only IPv4/IPv6 on Cortex, never Cloudflare-proxied).
  A("whatsapp", "100.97.53.0", TTL(300)),
  AAAA("whatsapp", "fd7a:115c:a1e0::ae2f:3501", TTL(300)),

  // No mail is sent from poosh.dev.
  TXT("@", "v=spf1 -all"),
  TXT("_dmarc", "v=DMARC1; p=reject; sp=reject; adkim=s; aspf=s;")
);
