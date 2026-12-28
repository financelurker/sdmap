<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Installation

SDMap's `sdmap` command comes in two forms. Pick one:

- [**Container image**](#container-image): needs only Docker or Podman.
- [**Release**](#release-without-a-container): a folder with the `sdmap`
  command and its own Erlang runtime, built with Mix, for running without a
  container.

Both build byte-identical maps, which CI checks. Either way, build from a
full clone of this repository:

```sh
git clone https://github.com/financelurker/sdmap.git
cd sdmap
```

## Container image

Build the image from the repository root, with Docker or Podman and no local
Erlang or Elixir. Alpine is the default base; Debian is available too:

```sh
docker build -t sdmap .                                  # Alpine
docker build -t sdmap:debian --build-arg BASE=debian .   # Debian
```

Add `--build-arg BROWSER=chromium` to put Chromium into the image, for
`sdmap diagnose map` (it makes the image a few hundred MB larger).

### Running the image

Mount the folder that holds the configuration at `/work` and name it with
`--config`, for example in a pipeline; the [shell function](#shell-function)
runs the projects that `sdmap add` notes by their names instead:

```sh
docker run --rm -v "$PWD":/work sdmap run --config sdmap.json   # acquire, then build
```

- **File owner:** with Docker, add `--user "$(id -u):$(id -g)"` so that the
  files belong to you. Rootless Podman does that already.
- **SELinux:** on hosts with SELinux enforcing (for example Fedora or RHEL),
  the container cannot read a mounted folder until it is relabeled. Append
  `:Z` to the volume, as in `-v "$PWD":/work:Z`; otherwise reading the
  configuration fails with "permission denied".

### Shell function

To type `sdmap` instead of `docker run …`, source
[`cli/shell/sdmap.sh`](../cli/shell/sdmap.sh) from Bash. Link it rather than copy
it, so that every new shell loads the version of your checkout:

```sh
mkdir -p ~/.bashrc.d   # then, in this repository:
ln -s "$PWD/cli/shell/sdmap.sh" ~/.bashrc.d/sdmap.sh
```

Fedora and RHEL read `~/.bashrc.d` by default. Elsewhere, add this to
`~/.bashrc`:

```sh
for f in ~/.bashrc.d/*.sh; do [ -r "$f" ] && . "$f"; done
```

It defines the function `sdmap` and loads the Bash completion of `sdmap` from
[`cli/shell/sdmap-completion.sh`](../cli/shell/sdmap-completion.sh) (commands,
options, the names of the maps, `.json` files after `--config`, and the
elements of `sdmap query` and `sdmap diagram`, at once while the server
runs):

- `sdmap init` asks for the engine (`podman`, `docker` or `native`) and
  notes it in `~/.config/sdmap/config.json`; `sdmap init --engine docker`
  asks nothing.
- `sdmap add` makes the current folder a project of SDMap (see
  [Usage](usage.md#configure-a-project)).
- `sdmap ...` runs the image, from any folder. It mounts SDMap's folders of
  the user (configuration, cache, data, state) and the folders of the maps
  the command works on at their own paths, so that the paths in the
  configuration hold in the container too: those that `acquire`, `build`,
  `run`, `clean` and `open` name (all with `--all`), those that `query` and
  `diagram` ask (all, or those of `--map`), the project that holds the
  current folder for `diagnose`, the folder of the file that `--config`
  names. The server mounts only SDMap's folders and keeps its state file in
  the state folder then. It relabels them when SELinux is enabled and, with Docker,
  adds `--user`. `sdmap open` asks the container for the path of the web map
  and opens it with the browser of your machine.
- `sdmap update` runs in the shell, not in the container: it pulls this
  repository (fast-forward only), rebuilds the image and reloads the function
  and the completion in the current shell, so new commands are ready right
  away. It prints one line per step and shows the output of git and the
  build only for a step that fails; `-v` or `--verbose` shows all of it. Its
  own options come first: the first other argument and all after it go to
  the build command, and `--` ends its own options
  (`sdmap update -v -- --no-cache`, `sdmap update --build-arg BROWSER=chromium`).
  The CLI's own `update` command does nothing but print a hint.

`SDMAP_ENGINE` (`podman` or `docker`; default: that of `sdmap init`, else
Podman if installed) and
`SDMAP_IMAGE` (default: `sdmap`) change the engine and image, for example
`SDMAP_IMAGE=sdmap:debian sdmap update --build-arg BASE=debian`. With
`SDMAP_ENGINE=native`, the function runs the
[release](#shell-function-for-the-release) instead.

## Release without a container

Building the release needs **Elixir 1.18** and **Erlang/OTP 26**, or later
versions. The packages of these distributions are recent enough:

```sh
sudo apt install git elixir erlang-xmerl   # Ubuntu 26.04, Debian 13
sudo dnf install git elixir erlang-xmerl   # Fedora 44
```

Ubuntu 24.04 and Debian 12 ship older ones. Use the container image there, or
install the versions in [`.tool-versions`](../.tool-versions), which SDMap is
developed with, for example with `asdf` or `mise`. The map does not depend on
the versions: CI builds the release with the oldest ones and the container
images with those in `.tool-versions`, and compares their maps.

The CLI uses its sibling folders (`core/`, `libs/`, `plugins/…`) as path
dependencies, so building the `cli/` folder on its own fails with "the
dependency is not available".

```sh
cd cli
mix local.hex --force         # once per machine; Mix needs Hex to fetch dependencies
MIX_ENV=prod mix deps.get
MIX_ENV=prod mix release      # writes _build/prod/rel/sdmap
_build/prod/rel/sdmap/bin/sdmap help
```

Both Mix commands need `MIX_ENV=prod`. If a wrapper or container runs `mix`,
it must see the whole repository and pass `MIX_ENV` through.

The folder `_build/prod/rel/sdmap` is self-contained: it brings its own Erlang
runtime and needs no Erlang or Elixir where it runs, only the system
libraries of the machine it was built on (C library, OpenSSL, ncurses). Copy
or move it as a whole, and put its `bin` folder on the `PATH` or link
`bin/sdmap` into a folder on the `PATH`:

```sh
ln -s "$PWD/_build/prod/rel/sdmap/bin/sdmap" ~/.local/bin/sdmap
```

- `bin/sdmap` is the command line tool, the same `sdmap` as in the container
  image.
- `bin/sdmap-release` is the start script that Mix generates for the release.
  `sdmap` does not need it directly.
- `LICENSES/` holds the license texts and `DEPENDENCIES.md`, the list of
  every application in the release with its version and license.

### Shell function for the release

The [shell function](#shell-function) `sdmap` runs the release, too, and from
any folder of a project. Link it as shown there, and choose the release:

```sh
sdmap init --engine native
```

In a new shell, `sdmap update` pulls the repository and builds the release, also
for the first time; arguments after its own options go to `mix release`. If the
code does not compile, the last release stays usable. `sdmap ...` runs the
release in the current folder, where it finds the project itself. After an
update, restart a running server with `sdmap server restart`.

Without the function, link only the completion script, from the repository root,
to get Bash completion:

```sh
ln -s "$PWD/cli/shell/sdmap-completion.sh" ~/.bashrc.d/sdmap-completion.sh
```

## Next steps

Make your project a project of SDMap with `sdmap add` and run it: see
[Usage](usage.md).
