{
  description = "dsh, the DeepSeek Harness CLI, built for the systemf Nix cache";

  nixConfig = {
    extra-substituters = [ "https://nix.systemfsoftware.com" ];
    extra-trusted-public-keys = [ "nix-cache-1:wXA8I4DayNW9q6enUyQA/P/nT38pGSTLt374t3gsn7M=" ];
  };

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAllSystems (pkgs: rec {
        dsh = pkgs.callPackage ./nix/dsh.nix { rev = self.rev or null; };
        default = dsh;
      });

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = nixpkgs.lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.dsh;
        };
      });

      checks = forAllSystems (pkgs: {
        dsh = self.packages.${pkgs.stdenv.hostPlatform.system}.dsh;
      });
    };
}
