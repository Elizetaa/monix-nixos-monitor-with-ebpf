{
  description = "eBPF telemetry, access control and observability on NixOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
      };
    in {
      devShells.${system} = {
        telemetria = import ./src/telemetria/shell.nix { inherit pkgs; };
        controle = import ./src/controle/shell.nix { inherit pkgs; };
        default = pkgs.mkShell {
          packages = with pkgs; [
            # eBPF
            llvmPackages.clang-unwrapped
            llvm
            bpftools
            bpftrace
            libbpf
            pahole
            elfutils
            zlib
            tcpdump
            gcc

            # Controle PAM
            pam
            systemd
            dbus

            # Development
            python3
            python3Packages.prometheus-client

            # Observability
            prometheus
            grafana

            # Useful tools
            iproute2
            gnumake
            pkg-config
          ];
          # Usa clang sem wrapper no alvo BPF.
          CLANG = "${pkgs.llvmPackages.clang-unwrapped}/bin/clang";
        };
      };
    };
}
