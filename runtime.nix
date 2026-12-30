pkgs:
pkgs.lib.optional pkgs.stdenv.hostPlatform.isx86_64 pkgs.libxcrypt-legacy
++ [
  pkgs.ocl-icd
  pkgs.vulkan-loader
  pkgs.numactl
  pkgs.libdrm
  pkgs.elfutils
  pkgs.zlib
  pkgs.zstd
  pkgs.pciutils
  pkgs.procps
  pkgs.which
]
