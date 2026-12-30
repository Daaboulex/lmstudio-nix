{
  description = "LM Studio, LM Studio Bionic and the headless llmster server for x86-64 and arm64 Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    std = {
      url = "github:Daaboulex/nix-packaging-standard/release";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.git-hooks.follows = "git-hooks";
    };
  };

  outputs =
    inputs@{ flake-parts, self, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      imports = [
        inputs.std.flakeModules.base
        {
          perSystem.std.option-reference = {
            "NixOS module" = ./nixos-module.nix;
            "Home Manager module" = ./hm-module.nix;
          };
        }
      ];

      flake.overlays.default = final: _prev: {
        lmstudio = final.callPackage ./stable.nix { };
        lmstudio-beta = final.callPackage ./beta.nix { };
        lmstudio-bionic = final.callPackage ./bionic.nix { };
        lmstudio-server = final.callPackage ./server.nix { };
      };
      flake.nixosModules.default = import ./nixos-module.nix;
      flake.homeModules.default = import ./hm-module.nix;

      perSystem =
        { system, self', ... }:
        let
          pkgs = import inputs.nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
          leftToTheSystem = {
            "libcuda.so.1" = "it comes with the NVIDIA driver";
            nvidia-smi = "it comes with the NVIDIA driver";
            sharp = "libvips looks for a program of its caller's name to guess its own folder, and works without";
          };
          opensItsWindow =
            app:
            inputs.std.lib.guiStartsBare {
              inherit pkgs app;
              absent = leftToTheSystem // {
                xprop = "xdg-utils asks an X11 desktop for its name with it, and has other ways";
              };
            };
        in
        {
          packages.stable = pkgs.callPackage ./stable.nix { };
          packages.beta = pkgs.callPackage ./beta.nix { };
          packages.bionic = pkgs.callPackage ./bionic.nix { };
          packages.lmstudio = self'.packages.stable;
          packages.lmstudio-beta = self'.packages.beta;
          packages.lmstudio-bionic = self'.packages.bionic;
          packages.lmstudio-server = pkgs.callPackage ./server.nix { };
          packages.default = self'.packages.lmstudio;

          apps.lmstudio = {
            type = "app";
            program = "${self'.packages.lmstudio}/bin/lmstudio";
            meta.description = "LM Studio desktop application, stable channel";
          };
          apps.lmstudio-beta = {
            type = "app";
            program = "${self'.packages.lmstudio-beta}/bin/lmstudio";
            meta.description = "LM Studio desktop application, beta channel";
          };
          apps.lmstudio-bionic = {
            type = "app";
            program = "${self'.packages.lmstudio-bionic}/bin/lmstudio-bionic";
            meta.description = "LM Studio Bionic, the agent desktop application";
          };
          apps.lmstudio-server = {
            type = "app";
            program = "${self'.packages.lmstudio-server}/bin/lms";
            meta.description = "LM Studio headless server (lms) for serving local models";
          };
          apps.default = self'.apps.lmstudio;

          checks.gui-starts-bare = opensItsWindow self'.packages.lmstudio;
          checks.gui-starts-bare-beta = opensItsWindow self'.packages.lmstudio-beta;
          checks.gui-starts-bare-bionic = opensItsWindow self'.packages.lmstudio-bionic;
          checks.server-finds-what-it-asks-for = inputs.std.lib.runtimeLookups {
            inherit pkgs;
            name = "server-finds-what-it-asks-for";
            absent = leftToTheSystem;
            script = ''
              traced ${self'.packages.lmstudio-server}/bin/llmster >daemon.log 2>&1 &
              for _ in $(seq 120); do
                if grep -q "through  'gpu shell'" daemon.log; then break; fi
                sleep 1
              done
              # why: the first start copies the engines into the home, and a stop in between leaves one looked for and not yet there
              unpacked=
              until [ "$unpacked" = "$(du -s "$HOME")" ]; do
                unpacked=$(du -s "$HOME")
                sleep 5
              done
              grep "Hardware survey" daemon.log || { cat daemon.log; exit 1; }
              kill %1
            '';
          };
          std.vm.server = {
            inherit pkgs;
            nodes.machine = {
              imports = [ ./nixos-module.nix ];
              services.lmstudio = {
                enable = true;
                package = self'.packages.lmstudio-server;
              };
              virtualisation = {
                cores = 2;
                memorySize = 4096;
                diskSize = 8192;
              };
            };
            testScript = ''
              import json
              from datetime import timedelta

              PATIENCE = timedelta(minutes=5)


              def models():
                  machine.wait_for_unit("lmstudio.service", timeout=PATIENCE)
                  return json.loads(
                      machine.wait_until_succeeds("curl --fail --silent http://127.0.0.1:1234/v1/models", timeout=PATIENCE)
                  )


              with subtest("the API answers on the module's port"):
                  assert models() == {"data": [], "object": "list"}

              with subtest("no other machine can reach it"):
                  listens = machine.succeed("ss --no-header --listening --tcp --numeric 'sport = :1234'")
                  assert [line.split()[3] for line in listens.splitlines()] == ["127.0.0.1:1234"], listens

              with subtest("it answers again after the machine restarts"):
                  machine.shutdown()
                  machine.start()
                  assert models() == {"data": [], "object": "list"}

              with subtest("nothing is left when the service stops"):
                  machine.succeed("systemctl stop lmstudio.service")
                  machine.fail("systemctl is-failed lmstudio.service")
                  machine.fail("pgrep -u lmstudio")
            '';
          };

          checks.module-eval-nixos = inputs.std.lib.nixosModuleCheck {
            inherit (inputs) nixpkgs;
            inherit system;
            overlays = [ self.overlays.default ];
            module = ./nixos-module.nix;
            config = {
              nixpkgs.config.allowUnfree = true;
              services.lmstudio = {
                enable = true;
                host = "0.0.0.0";
                openFirewall = true;
              };
            };
          };
          checks.module-eval-hm = inputs.std.lib.homeModuleCheck {
            inherit (inputs) nixpkgs home-manager;
            inherit system;
            overlays = [ self.overlays.default ];
            module = ./hm-module.nix;
            config.programs.lmstudio = {
              enable = true;
              bionic.enable = true;
              server = {
                enable = true;
                autostart = true;
              };
            };
          };
        };
    };
}
