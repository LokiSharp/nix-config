{
  # DNS and Tailscale MagicDNS remain available without LLMNR on TCP/UDP 5355.
  services.resolved.settings.Resolve.LLMNR = "no";
}
