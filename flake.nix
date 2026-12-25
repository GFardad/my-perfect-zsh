{
  description = "Fast, private, reversible Linux-first Zsh configuration installer";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      version =
        let
          lines = builtins.filter builtins.isString (builtins.split "\n" (builtins.readFile ./packaging/my-perfect-zsh));
          matches = builtins.filter (line: builtins.substring 0 8 line == "VERSION=") lines;
          line = builtins.head matches;
        in
        builtins.substring 8 (builtins.stringLength line - 8) line;
    in
    {
      packages = forAllSystems (pkgs:
        let
          runtimePath = pkgs.lib.makeBinPath [ pkgs.bash pkgs.coreutils pkgs.git pkgs.zsh ];
        in
        {
          default = pkgs.stdenvNoCC.mkDerivation {
            pname = "my-perfect-zsh";
            inherit version;
            src = self;
            dontBuild = true;
            nativeBuildInputs = [ pkgs.makeWrapper ];
            installPhase = ''
              runHook preInstall
              install -Dm755 packaging/my-perfect-zsh "$out/bin/my-perfect-zsh"
              install -Dm644 LICENSE "$out/share/licenses/my-perfect-zsh/LICENSE"
              runHook postInstall
            '';
            postFixup = ''
              wrapProgram "$out/bin/my-perfect-zsh" --prefix PATH : "${runtimePath}"
            '';
            meta = {
              description = "Fast, private, reversible Linux-first Zsh configuration installer";
              homepage = "https://gfardad.github.io/my-perfect-zsh/";
              license = pkgs.lib.licenses.mit;
              mainProgram = "my-perfect-zsh";
              platforms = pkgs.lib.platforms.linux;
            };
          };
        });

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.system}.default}/bin/my-perfect-zsh";
        };
      });

      checks = forAllSystems (pkgs: {
        default = self.packages.${pkgs.system}.default;
      });
    };
}
