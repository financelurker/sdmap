# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Container image of the sdmap command line tool, built from this repository
# as a Mix release (see cli/mix.exs) in /opt/sdmap.
# Works with Docker and Podman alike.
#
#   docker build -t sdmap .                                  # Alpine (default)
#   docker build -t sdmap:debian --build-arg BASE=debian .   # Debian
#   docker run --rm -v "$PWD":/work sdmap build
#
# --build-arg BROWSER=chromium adds Chromium from the base's packages, for
# sdmap diagnose map (a few hundred MB more); without it, that command finds
# no browser in the image.
#
# With SELinux enforcing, mount with :Z (-v "$PWD":/work:Z).
#
# The Erlang/OTP and Elixir versions match .tool-versions; keep them in step.
# Base images are pinned by digest. The build stage (--target build) has
# Elixir, Hex and the sources and can serve as a development environment.

ARG BASE=alpine

ARG ALPINE_BUILD_IMAGE=hexpm/elixir:1.20.5-erlang-29.2-alpine-3.24.4@sha256:39be45edbca6b0428c1a5c17eac16141907cd9530ee9b891ab1bdf93709a3fd4
ARG ALPINE_RUNTIME_IMAGE=hexpm/erlang:29.2-alpine-3.24.4@sha256:3355fa5f49639bdddb4291b7ca83b29f1b5ebd7ed6e0caca0c6a8821a862abb6
ARG DEBIAN_BUILD_IMAGE=hexpm/elixir:1.20.5-erlang-29.2-debian-trixie-20261123-slim@sha256:0f79ca207fc3e2974f95b5f820361dd771262d91217e9ac4d62a91483fee6b05
ARG DEBIAN_RUNTIME_IMAGE=hexpm/erlang:29.2-debian-trixie-20261123-slim@sha256:18dd97128e3f2130620fd84396e43350df84ec0814ce1c29b00781fdf0bbe428

FROM ${ALPINE_BUILD_IMAGE} AS build-alpine
FROM ${DEBIAN_BUILD_IMAGE} AS build-debian
FROM ${ALPINE_RUNTIME_IMAGE} AS runtime-alpine
FROM ${DEBIAN_RUNTIME_IMAGE} AS runtime-debian

FROM build-${BASE} AS build
ENV LANG=C.UTF-8 \
    MIX_HOME=/opt/mix \
    HEX_HOME=/opt/hex
RUN mix local.hex --force
WORKDIR /src
# The CLI uses its siblings as path dependencies, so the whole repository is
# copied (without local build output, see .dockerignore).
COPY . .
WORKDIR /src/cli
RUN MIX_ENV=prod mix deps.get --only prod --check-locked \
 && MIX_ENV=prod mix release

FROM runtime-${BASE} AS runtime
ARG BASE
ARG BROWSER=
ENV LANG=C.UTF-8
RUN if [ "$BROWSER" = chromium ]; then \
      if [ "$BASE" = debian ]; then \
        apt-get update \
        && apt-get install -y --no-install-recommends chromium \
        && rm -rf /var/lib/apt/lists/*; \
      else \
        apk add --no-cache chromium; \
      fi; \
    elif [ -n "$BROWSER" ]; then \
      echo "BROWSER must be empty or chromium" >&2; exit 1; \
    fi
# The release brings its own Erlang runtime; the runtime base provides the
# system libraries it links against. bin/sdmap is the command line tool.
COPY --from=build /src/cli/_build/prod/rel/sdmap /opt/sdmap
ENV PATH=/opt/sdmap/bin:$PATH
WORKDIR /work
ENTRYPOINT ["sdmap"]
CMD ["help"]
