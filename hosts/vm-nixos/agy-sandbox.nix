{ pkgs, ... }:
{
  # agy's sandbox bind-mounts /lib64 and then re-execs /proc/self/exe. It does
  # not mount /nix/store, so the nix-ld symlink and Nix bash cannot be loaded
  # there. This directory is a copy of the loader, glibc, and bash, all reachable
  # from /lib64. The agy launcher patchelf's a copy of the binary onto it.
  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    glibc
  ];

  system.activationScripts.agy-sandbox-libs.text = ''
    libdir=/lib64/agy-sandbox
    mkdir -p "$libdir"
    glibc=${pkgs.glibc}/lib
    for name in ld-linux-x86-64.so.2 libc.so.6 libm.so.6 libdl.so.2 libpthread.so.0 libresolv.so.2 librt.so.1; do
      cp -fL "$glibc/$name" "$libdir/$name"
      chmod 755 "$libdir/$name"
    done

    for f in ${pkgs.readline}/lib/libreadline.so.[0-9] ${pkgs.readline}/lib/libhistory.so.[0-9] ${pkgs.ncurses}/lib/libncursesw.so.[0-9]; do
      cp -fL "$f" "$libdir/$(basename "$f")"
      chmod 755 "$libdir/$(basename "$f")"
    done

    cp -fL ${pkgs.bashInteractive}/bin/bash "$libdir/bash"
    chmod 755 "$libdir/bash"
    ${pkgs.patchelf}/bin/patchelf \
      --set-interpreter "$libdir/ld-linux-x86-64.so.2" \
      --set-rpath "$libdir" \
      "$libdir/bash"
    ln -sfn "$libdir/bash" /bin/bash
  '';

  # patchelf rewrites the agy copy used inside the sandbox.
  # Grok's player sandbox looks up bwrap on PATH. Devbox has it; the system did not.
  environment.systemPackages = with pkgs; [
    bubblewrap
    patchelf
  ];
}
