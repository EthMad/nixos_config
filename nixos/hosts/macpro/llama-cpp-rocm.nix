{ pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    # Pull the official, cached nixpkgs binary
    llama-cpp-rocm
    # mcp-nixos # Removed for now, had a broken package that needed fastmcp?
  ];
}
