{
  description = "ClipCast - Raycast & macOS 26-27 style clipboard history picker for macOS 12+";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f (import nixpkgs { inherit system; }));
    in
    {
      packages = forAllSystems (pkgs:
        let
          version = "1.0.1";
          clipcast = pkgs.stdenvNoCC.mkDerivation {
            pname = "clipcast";
            inherit version;
            src = pkgs.fetchurl {
              url = "https://github.com/vohoangankhanh/ClipCast/releases/download/v${version}/ClipCast-${version}-universal.zip";
              sha256 = "sha256-qElum+m1AvY7Wk4B3vYh/jSx05FQEsVNy8atbgz8EKY=";
            };
            nativeBuildInputs = [ pkgs.unzip ];
            sourceRoot = ".";
            dontConfigure = true;
            dontBuild = true;
            unpackPhase = ''
              unzip -q "$src"
            '';
            installPhase = ''
              mkdir -p "$out/Applications" "$out/bin"
              cp -R ClipCast.app "$out/Applications/ClipCast.app"
              cat > "$out/bin/clipcast" <<EOF
              #!/bin/sh
              exec open -a "$out/Applications/ClipCast.app" "\$@"
              EOF
              chmod +x "$out/bin/clipcast"
            '';
            meta = with pkgs.lib; {
              description = "Raycast & macOS 26-27 style clipboard history picker";
              homepage = "https://github.com/vohoangankhanh/ClipCast";
              license = licenses.mit;
              platforms = platforms.darwin;
              mainProgram = "clipcast";
            };
          };
        in
        {
          default = clipcast;
          clipcast = clipcast;
        }
      );
    };
}
