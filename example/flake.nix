{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nix-darwin.url = "github:nix-darwin/nix-darwin";
    home-manager.url = "github:nix-community/home-manager";
    sylvan.url = "./..";
  };

  outputs = inputs: inputs.sylvan inputs ./src;
}
