{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  nodejs_26,
  pnpm_11,
  fetchPnpmDeps,
  pnpmConfigHook,
  python3,
  makeWrapper,
  patchelf,
  bubblewrap,
  rev ? null,
}:

let
  nodejs = nodejs_26;
  pnpm = pnpm_11.override { inherit nodejs; };
  manifest = lib.importJSON ../apps/cli/package.json;
  # node-addon-require-builtin locates V8 accessors by symbol, which nixpkgs' stripped node lacks; dsh runs on the
  # official release of the same version.
  runtimeNode = stdenv.mkDerivation {
    pname = "nodejs-official";
    inherit (nodejs) version;
    src = fetchurl {
      x86_64-linux = {
        url = "https://nodejs.org/dist/v${nodejs.version}/node-v${nodejs.version}-linux-x64.tar.xz";
        hash = "sha256-nXHcF44V61kkfnrPyGOxrVAdDI/v++yB/3ddQ8+w6PE=";
      };
      aarch64-linux = {
        url = "https://nodejs.org/dist/v${nodejs.version}/node-v${nodejs.version}-linux-arm64.tar.xz";
        hash = "sha256-mQZBYttXXmpM93psNOoni0HVNYCAeHZuxuvYM5Fehys=";
      };
    }.${stdenv.hostPlatform.system};
    nativeBuildInputs = [ autoPatchelfHook ];
    buildInputs = [ stdenv.cc.cc.lib ];
    dontStrip = true;
    installPhase = ''
      mkdir -p $out/bin
      cp bin/node $out/bin/node
    '';
    meta.mainProgram = "node";
  };
  fork = lib.fileset.unions [
    ../flake.nix
    ../flake.lock
    ../nix
    ../.github
    ../.mergify.yml
  ];
in
assert lib.assertMsg (lib.versionAtLeast nodejs.version "26.13.1")
  "dsh needs Node ^24.22.3 || >=26.13.1; nixpkgs nodejs_26 is ${nodejs.version}";
stdenv.mkDerivation (finalAttrs: {
  pname = "dsh";
  inherit (manifest) version;

  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.difference ../. fork;
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    inherit pnpm;
    fetcherVersion = 5;
    hash = "sha256-vJvFe/ScJOZZuEtQ62mXnjub4dLqk7ADgtLboM5kbX4=";
  };

  nativeBuildInputs = [
    nodejs
    pnpm
    pnpmConfigHook
    python3
    makeWrapper
    patchelf
  ];

  env = {
    DSH_TYPESCRIPT_COMPILER = "tsrs";
    DSH_CLIENT_COMMIT_HASH = if rev == null then "0000000" else rev;
    npm_config_manage_package_manager_versions = "false";
    npm_config_nodedir = "${nodejs}";
    npm_config_build_from_source = "true";
  };

  buildPhase = ''
    runHook preBuild
    pnpm rebuild esbuild node-pty
    for tsrs in node_modules/.pnpm/@tsrs+linux-*-gnu@*/node_modules/@tsrs/*/tsrs; do
      patchelf --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" \
        --set-rpath ${lib.makeLibraryPath [ stdenv.cc.cc.lib ]} "$tsrs"
    done
    pnpm run build:native-system
    pnpm exec tsx scripts/compile-referenced-projects.ts host-libraries
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin $out/lib/dsh/apps/cli/bin
    cp -a . $out/lib/dsh
    makeWrapper ${lib.getExe runtimeNode} $out/lib/dsh/apps/cli/bin/dsh \
      --add-flags $out/lib/dsh/apps/cli/lib/bin.js \
      --prefix PATH : ${lib.makeBinPath [ bubblewrap ]}
    ln -s $out/lib/dsh/apps/cli/bin/dsh $out/bin/dsh
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    export DSH_HOME=$(mktemp -d)
    [ "$($out/bin/dsh --version)" = "${finalAttrs.version}" ]
    $out/bin/dsh --profile headless --dump-config > /dev/null
    entry=$(realpath "$out/bin/dsh")
    package=$(dirname "$entry")
    found=
    for _ in 1 2 3 4; do
      if [ -f "$package/package.json" ]; then
        found=$package
        break
      fi
      package=$(dirname "$package")
    done
    if [ -z "$found" ]; then
      echo "dsh entry resolves to $entry, with no package.json within four parent directories" >&2
      exit 1
    fi
    name=$(${lib.getExe nodejs} -p "require('$found/package.json').name")
    test "$name" = "@deepseek-ai/dsh"
    lock=$(mktemp)
    ${lib.getExe runtimeNode} --input-type=module -e "
      import { createRequire } from 'node:module';
      const require = createRequire('$out/lib/dsh/packages/session/session-persistence-jsonl/package.json');
      const flock = await import(require.resolve('@deepseek-ai/node-addon-system/flock'));
      console.log(Object.keys(flock));
      const boot = createRequire('$out/lib/dsh/packages/boot/app-boot/package.json');
      console.log(typeof boot('node-addon-require-builtin').requireBuiltin('internal/modules/cjs/loader').Module);
    " "$lock"
    runHook postInstallCheck
  '';

  meta = {
    description = "DeepSeek Harness CLI";
    homepage = "https://github.com/systemfsoftware/deepseek-harness";
    license = lib.licenses.mit;
    mainProgram = "dsh";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
})
