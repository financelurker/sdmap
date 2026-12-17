<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Installation

SDM's `sdm` command comes in two forms. Pick one:

- [**Container image**](#container-image): needs only Docker or Podman.
- [**Release**](#release-without-a-container): a folder with the `sdm`
  command and its own Erlang runtime, built with Mix, for running without a
  container.

Both build byte-identical maps, which CI checks. Either way, build from a
full clone of this repository:

```sh
git clone https://github.com/financelurker/software-documentation-map.git
cd software-documentation-map
```

## Container image

Build the image from the repository root, with Docker or Podman and no local
Erlang or Elixir. Alpine is the default base; Debian is available too:

```sh
docker build -t sdm .                                  # Alpine
docker build -t sdm:debian --build-arg BASE=debian .   # Debian
```

Add `--build-arg BROWSER=chromium` to put Chromium into the image, for
`sdm diagnose map` (it makes the image a few hundred MB larger).

### Running the image

Mount the folder that holds `sdm.json` at `/work`:

```sh
docker run --rm -v "$PWD":/work sdm run   # acquire, then build
```

- **File owner:** with Docker, add `--user "$(id -u):$(id -g)"` so that the
  files belong to you. Rootless Podman does that already.
- **SELinux:** on hosts with SELinux enforcing (for example Fedora or RHEL),
  the container cannot read a mounted folder until it is relabeled. Append
  `:Z` to the volume, as in `-v "$PWD":/work:Z`; otherwise reading
  `sdm.json` fails with "permission denied".

### Shell function

To type `sdm` instead of `docker run …`, source
[`cli/shell/sdm.sh`](../cli/shell/sdm.sh) from Bash. Link it rather than copy
it, so that every new shell loads the version of your checkout:

```sh
mkdir -p ~/.bashrc.d   # then, in this repository:
ln -s "$PWD/cli/shell/sdm.sh" ~/.bashrc.d/sdm.sh
```

Fedora and RHEL read `~/.bashrc.d` by default. Elsewhere, add this to
`~/.bashrc`:

```sh
for f in ~/.bashrc.d/*.sh; do [ -r "$f" ] && . "$f"; done
```

It defines the function `sdm` and loads the Bash completion of `sdm` from
[`cli/shell/sdm-completion.sh`](../cli/shell/sdm-completion.sh) (commands,
options, `.json` files after `--config`, and the elements of `sdm query`
and `sdm diagram`, at once while the map server runs):

- `sdm ...` runs the image with the nearest folder, from the current one
  upwards, that holds `sdm.json` mounted at `/work`. It adds `:Z` when
  SELinux is enabled and, with Docker, `--user`.
- `sdm update` runs in the shell, not in the container: it pulls this
  repository (fast-forward only), rebuilds the image and reloads the function
  and the completion in the current shell, so new commands are ready right
  away. It prints one line per step and shows the output of git and the
  build only for a step that fails; `-v` or `--verbose` shows all of it. Its
  own options come first: the first other argument and all after it go to
  the build command, and `--` ends its own options
  (`sdm update -v -- --no-cache`, `sdm update --build-arg BROWSER=chromium`).
  The CLI's own `update` command does nothing but print a hint.

`SDM_ENGINE` (`podman` or `docker`; default: Podman if installed) and
`SDM_IMAGE` (default: `sdm`) change the engine and image, for example
`SDM_IMAGE=sdm:debian sdm update --build-arg BASE=debian`.

## Release without a container

Build the Mix release with the Erlang/OTP and Elixir versions in
[`.tool-versions`](../.tool-versions). The CLI uses its sibling folders
(`core/`, `libs/`, `plugins/…`) as path dependencies, so building the `cli/`
folder on its own fails with "the dependency is not available".

```sh
cd cli
mix local.hex --force         # once per machine; Mix needs Hex to fetch dependencies
MIX_ENV=prod mix deps.get
MIX_ENV=prod mix release      # writes _build/prod/rel/sdm
_build/prod/rel/sdm/bin/sdm help
```

Both Mix commands need `MIX_ENV=prod`. If a wrapper or container runs `mix`,
it must see the whole repository and pass `MIX_ENV` through.

The folder `_build/prod/rel/sdm` is self-contained: it brings its own Erlang
runtime and needs no Erlang or Elixir where it runs, only the system
libraries of the machine it was built on (C library, OpenSSL, ncurses). Copy
or move it as a whole, and put its `bin` folder on the `PATH` or link
`bin/sdm` into a folder on the `PATH`:

```sh
ln -s "$PWD/_build/prod/rel/sdm/bin/sdm" ~/.local/bin/sdm
```

- `bin/sdm` is the command line tool, the same `sdm` as in the container
  image.
- `bin/sdm-release` is the start script that Mix generates for the release.
  `sdm` does not need it directly.
- `LICENSES/` holds the license texts and `DEPENDENCIES.md`, the list of
  every application in the release with its version and license.

For Bash completion, link only the completion script, from the repository
root:

```sh
ln -s "$PWD/cli/shell/sdm-completion.sh" ~/.bashrc.d/sdm-completion.sh
```

## Next steps

Write an `sdm.json` and run SDM: see [Usage](usage.md).
