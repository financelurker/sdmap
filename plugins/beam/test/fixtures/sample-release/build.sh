#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds release/, the part of an OTP release that the otp_release connector
# reads: two applications of src/ (greeter in Elixir with a JSON schema in
# priv/, counter in Erlang),
# the resource files of three applications that Erlang/OTP and Elixir ship,
# and the release files with the release's configuration. The BEAM files
# keep only the chunks that mix release keeps.
#
#   ./build.sh          rebuild release/
#   ./build.sh --check  rebuild into a temporary folder and compare bytes
#
# Needs Erlang/OTP and Elixir as in .tool-versions. The output is
# reproducible: deterministic compilation, relative source paths, no
# debug information and no compile information.
set -eu

cd "$(dirname "$0")"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/release"

mkdir -p "$OUT/releases/0.1.0" "$OUT/lib/greeter-0.1.0/ebin" "$OUT/lib/counter-0.2.0/ebin"
for app in kernel-11.0.5 stdlib-8.1.3 elixir-1.20.5; do
  mkdir -p "$OUT/lib/$app/ebin"
  cp "src/release/${app%-*}.app" "$OUT/lib/$app/ebin/"
done
cp src/release/start_erl.data "$OUT/releases/"
cp src/release/sample.rel src/release/sys.config src/release/runtime.exs "$OUT/releases/0.1.0/"
cp src/greeter/greeter.app "$OUT/lib/greeter-0.1.0/ebin/"
cp -R src/greeter/priv "$OUT/lib/greeter-0.1.0/"
cp src/counter/counter.app "$OUT/lib/counter-0.2.0/ebin/"

(cd src/greeter && ERL_COMPILER_OPTIONS=deterministic elixirc --no-docs --no-debug-info \
  -o "$OUT/lib/greeter-0.1.0/ebin" lib/greeter.ex)
(cd src/counter && erlc +deterministic -o "$OUT/lib/counter-0.2.0/ebin" src/counter_server.erl)

# Keep the chunks that mix release keeps.
elixir -e '
  keep = ~w(Attr Line Type AtU8 Code StrT ImpT ExpT FunT LitT)c
  for file <- Path.wildcard(Path.join(hd(System.argv()), "lib/*/ebin/*.beam")) do
    {:ok, _, chunks} = :beam_lib.all_chunks(String.to_charlist(file))
    {:ok, binary} = :beam_lib.build_module(for {id, _} = c <- chunks, id in keep, do: c)
    File.write!(file, binary)
  end
' "$OUT"

if [ "${1:-}" = "--check" ]; then
  diff -r "$OUT" release
  echo "release/ is reproducible"
else
  rm -rf release
  cp -R "$OUT" release
fi
