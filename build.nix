{ toolchain ? false, check ? false }:
let
  project = builtins.getFlake "path:${toString ./.}";
  system = "x86_64-linux";
  pkgs = import project.inputs.nixpkgs { inherit system; };
  ghc = pkgs.haskellPackages.ghcWithPackages (p: [ p.cborg p.ieee ]);
  agda = project.packages.${system}.fls-agdaWithPackages;
  engine = pkgs.runCommand "ledger-oracle" {
    nativeBuildInputs = [ agda ghc pkgs.python3 ];
    src = builtins.path {
      path = ./.;
      name = "specification";
      filter = path: _: !(builtins.elem path (map toString [ ./scripts ./test ./dataset ]));
    };
    LANG = "C.UTF-8";
  } ''
    cp -R "$src" project
    chmod -R u+w project
    cd project
    mkdir -p "$out" generated scripts
    cp app/Oracle/*.agda src/
    agda src/Rules.agda
    agda -c --ghc-dont-call-ghc --no-main --compile-dir=generated src/Oracle.agda
    cp ${./scripts/conway.py} scripts/conway.py
    cp ${./scripts/oracle.py} scripts/oracle.py
    python scripts/oracle.py > app/Generation/Instances.inc
    ghc --make -O0 -XDeriveGeneric -Werror=missing-fields -igenerated \
      -ibuild-tools/static/hs-src/src -iapp/Generation exe/Generate.hs -o "$out/oracle"
    cp -r src/Ledger/Conway/Specification "$out/"
    cp app/Oracle/{Completeness,Rules}.agda "$out/"
    ln -s ${pkgs.python3}/bin/python "$out/python"
  '';
in
if toolchain then pkgs.buildEnv { name = "conway-tools"; paths = [ agda ghc pkgs.python3 ]; }
else if !check then engine else pkgs.runCommand "ledger-check" {
  nativeBuildInputs = [ agda pkgs.python3 pkgs.gcc ];
} ''
  cp -R ${./.} project
  chmod -R u+w project
  cd project
  cp -R ${engine} oracle
  chmod -R u+w oracle
  cp test/cpp/* scripts/*.py oracle/
  python oracle/dataset.py generate first
  python oracle/dataset.py generate second
  diff -r first second
  diff -ru dataset/conway/proofs first/conway/proofs
  cp first/conway/proofs/completeness.agda src/Completeness.agda
  cp first/conway/proofs/rules.agda src/Rules.agda
  cp first/conway/proofs/obligations.agda src/Obligations.agda
  agda src/Obligations.agda
  g++ -std=c++23 -fsyntax-only first/conway/proofs/interval.cpp
  echo '#include "first/conway/proofs/reduction.hpp"' | g++ -std=c++23 -fsyntax-only -x c++ -
  python test/check.py first/conway
  touch "$out"
''
