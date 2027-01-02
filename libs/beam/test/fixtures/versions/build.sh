#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds the modules of src/ with each supported version of Erlang/OTP and
# of Elixir, with the oldest and the newest Erlang/OTP that it runs on. The
# BEAM files keep only the chunks that a release keeps.
#
#   ./build.sh TOOLCHAINS          rebuild the folders otp-* and elixir-*
#   ./build.sh TOOLCHAINS --check  rebuild into a temporary folder and compare
#
# TOOLCHAINS is a folder with the unpacked archives of
# https://builds.hex.pm: otp24 to otp29 (each after its ./Install -minimal)
# and ex<version>-<otp>, such as ex1.16-24. The output is reproducible:
# deterministic compilation, relative source paths, no debug information.
# The versions are:
#
#   Erlang/OTP 24.3.4.17, 25.3.2.21, 26.2.5.21, 27.3.4.21, 28.5.0.11, 29.2.1
#   Elixir 1.16.3, 1.17.3, 1.18.6 (on 28: 1.18.4), 1.19.7, 1.20.5
set -eu

TOOLCHAINS=$(cd "$1" && pwd)
cd "$(dirname "$0")"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Keeps the chunks that a release needs.
strip_beams() {
  "$1/bin/erl" -noshell -eval '
    Keep = ["AtU8", "Attr", "Code", "ExpT", "FunT", "ImpT", "Line", "LitT", "Meta", "Recs",
            "StrT", "Type"],
    [begin
       {ok, _, Chunks} = beam_lib:all_chunks(F),
       {ok, B} = beam_lib:build_module([C || {Id, _} = C <- Chunks, lists:member(Id, Keep)]),
       ok = file:write_file(F, B)
     end || F <- filelib:wildcard(hd(init:get_plain_arguments()) ++ "/*.beam")],
    halt().' -extra "$2"
}

cd src
for otp in 24 25 26 27 28 29; do
  out="$WORK/otp-$otp"
  mkdir "$out"
  "$TOOLCHAINS/otp$otp/bin/erlc" +deterministic -o "$out" shapes.erl
  [ "$otp" -lt 29 ] || "$TOOLCHAINS/otp$otp/bin/erlc" +deterministic -o "$out" figures.erl
  strip_beams "$TOOLCHAINS/otp$otp" "$out"
done
for pair in 1.16-24 1.16-26 1.17-25 1.17-27 1.18-25 1.18-28 1.19-26 1.19-28 1.20-27 1.20-29; do
  out="$WORK/elixir-$pair"
  otp="$TOOLCHAINS/otp${pair#*-}"
  mkdir "$out"
  PATH="$otp/bin:$PATH" ERL_COMPILER_OPTIONS=deterministic \
    "$TOOLCHAINS/ex$pair/bin/elixirc" --no-docs --no-debug-info -o "$out" orders.ex
  strip_beams "$otp" "$out"
done
cd ..

if [ "${2:-}" = "--check" ]; then
  for d in "$WORK"/*; do diff -r "$d" "$(basename "$d")"; done
  echo "the BEAM files are reproducible"
else
  rm -rf otp-* elixir-*
  cp -R "$WORK"/* .
fi
