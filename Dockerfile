# syntax=docker/dockerfile:1
ARG NIX_IMAGE=nixos/nix:2.35.2@sha256:7a007c766426c1877758ddc5cb87a965ac131fc78c582ce0083d922d51ae945c
FROM scratch AS spec
ADD https://github.com/IntersectMBO/formal-ledger-specifications.git#fdb12c13ab647f4d30959961a88c7f01869f25ef /

FROM ${NIX_IMAGE} AS builder
WORKDIR /work
COPY --from=spec /flake.nix /flake.lock /formal-ledger.agda-lib ./
COPY --from=spec /build-tools build-tools
COPY --from=spec /src src
COPY --from=spec /src-lib-exts src-lib-exts
COPY build.nix .
RUN nix --extra-experimental-features "nix-command flakes" --option sandbox false \
        build --impure --file build.nix --arg toolchain true --out-link /tools -L
COPY app/Oracle app/Oracle
COPY app/Generation app/Generation
COPY cddl cddl
COPY scripts/conway.py scripts/oracle.py scripts/
COPY exe/Generate.hs exe/
RUN nix --extra-experimental-features "nix-command flakes" --option sandbox false \
        build --impure --file build.nix --out-link /result -L \
    && mkdir -p /runtime/nix/store \
    && nix-store --query --requisites "$(readlink -f /result)" > /closure \
    && while read -r path; do cp -a "$path" /runtime/nix/store/ || exit 1; done < /closure \
    && cp -R /result/ /runtime/app && chmod -R u+w /runtime/app

FROM builder AS packaged
COPY scripts/dataset.py scripts/cbor.py scripts/typed.py scripts/
COPY test/cpp test/cpp
RUN cp test/cpp/* scripts/cbor.py scripts/conway.py scripts/dataset.py scripts/typed.py /runtime/app/

FROM packaged AS check
COPY test/check.py test/
COPY dataset/conway/proofs dataset/conway/proofs
RUN nix --extra-experimental-features "nix-command flakes" --option sandbox false \
        build --impure --file build.nix --arg check true --out-link /checked -L

FROM scratch
COPY --from=packaged /runtime/ /
COPY cddl /cddl
ENV PYTHONUTF8=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /output
ENTRYPOINT ["/app/python", "/app/dataset.py"]
CMD ["--help"]
