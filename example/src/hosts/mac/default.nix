{ ... }:
{
  nixpkgs.hostPlatform = "aarch64-darwin";
  users.users.alice = {
    isNormalUser = true;
  };
}
