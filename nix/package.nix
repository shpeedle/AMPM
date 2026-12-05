# AMPM as a Nix package: the scripts in $out/share/ampm, and an `ampm` wrapper that
# brings restic, Python (with the keyring bindings) and the tools the scripts use.
{
  lib,
  stdenvNoCC,
  makeWrapper,
  bash,
  coreutils,
  findutils,
  gawk,
  glib,
  gnugrep,
  gnused,
  gobject-introspection,
  libnotify,
  libsecret,
  ncurses,
  python3,
  restic,
  util-linux,
}:

let
  python = python3.withPackages (ps: [ ps.pygobject3 ]);
  runtimePath = lib.makeBinPath [
    bash
    coreutils
    findutils
    gawk
    gnugrep
    gnused
    libnotify # notify-send, for failed scheduled runs
    ncurses # tput
    python
    restic
    util-linux # setsid
  ];
  # bin/secret talks to the system keyring through libsecret's GObject bindings.
  typelibPath = lib.makeSearchPath "lib/girepository-1.0" [
    libsecret
    glib.out
    gobject-introspection
  ];
in
stdenvNoCC.mkDerivation {
  pname = "ampm";
  version = lib.trim (builtins.readFile ../VERSION);

  src = lib.fileset.toSource {
    root = ./..;
    fileset = lib.fileset.unions [
      ../bin
      ../restic
      ../config.example
      ../VERSION
      ../LICENSE
      ../README.md
      ../AGENTS.md
    ];
  };

  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [
    bash
    python
  ]; # for patchShebangs

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/ampm $out/bin
    cp -r bin restic config.example VERSION LICENSE README.md AGENTS.md $out/share/ampm/
    patchShebangs $out/share/ampm/bin
    makeWrapper $out/share/ampm/bin/ampm $out/bin/ampm \
      --prefix PATH : ${runtimePath} \
      --prefix GI_TYPELIB_PATH : ${typelibPath}
    runHook postInstall
  '';

  meta = {
    description = "Back up your Linux home folder with restic: a terminal dashboard and a JSON command line for AI agents";
    homepage = "https://github.com/shpeedle/AMPM";
    license = lib.licenses.mit;
    mainProgram = "ampm";
    platforms = lib.platforms.linux;
  };
}
