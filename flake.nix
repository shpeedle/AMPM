{
  description = "AMPM: back up your Linux home folder with restic";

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
        ampm = pkgs.callPackage ./nix/package.nix { };
        default = ampm;
      });

      # nixpkgs.overlays = [ ampm.overlays.default ];  then  pkgs.ampm
      overlays.default = final: _prev: { ampm = final.callPackage ./nix/package.nix { }; };

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.ampm}/bin/ampm";
        };
      });

      # nix flake check: the command-line test suite against the packaged ampm.
      checks = forAllSystems (
        pkgs:
        let
          ampm = self.packages.${pkgs.stdenv.hostPlatform.system}.ampm;
        in
        {
          inherit ampm;
          cli =
            pkgs.runCommand "ampm-cli-test"
              {
                nativeBuildInputs = with pkgs; [
                  bash
                  coreutils
                  gnugrep
                  gnused
                  python3
                  restic
                ];
              }
              ''
                cp -r ${./test} test && chmod -R u+w test
                patchShebangs test
                AMPM=${ampm}/bin/ampm bash test/cli.sh
                ${ampm}/bin/ampm --version | grep -q "ampm ${ampm.version}"
                touch $out
              '';
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = with pkgs; [
            restic
            python3
            shellcheck
            tmux
            nixfmt
          ];
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
