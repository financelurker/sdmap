<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# BEAM I/O plugin (`sdmap_beam_io`)

Finds the files and folders that Elixir and Erlang code reads and writes,
as `dataset` contracts of the technology
[`file`](../../spec/docs/technologies/file.md), and the environment
variables it reads, as `config_source` contracts of the technology
[`env`](../../spec/docs/technologies/env.md), and the commands of a
command line that a program tells apart, as `operation` contracts of the
technology [`cli`](../../spec/docs/technologies/cli.md), with their
options as `config_source` contracts of the technology
[`argument`](../../spec/docs/technologies/argument.md), and the
release's configuration keys (see [Configuration](#configuration)). It
builds on the `beam`
analyzer and reads the BEAM files of the release's own applications
through [`sdmap_beam`](../../libs/beam/). Nothing is loaded or executed.

| Plugin | Type | Does |
|---|---|---|
| `SdmapBeamIo.Analyzer` | analyzer `beam_io` (requires `beam`) | Links functions to the files and folders they read and write, to the environment variables and configuration keys they read, and to the commands and options of the command line they tell apart |

It applies to a release with a configuration (see
[Configuration](#configuration)), with a public `main/1` (see
[Commands](#commands)) or with a function that calls one of these:

| API | Reads | Writes |
|---|---|---|
| Elixir `File` | `read`, `read!`, `stream!`; `ls`, `ls!` (the folder); the source of `cp`, `cp!`, `cp_r`, `cp_r!`; `open`, `open!` without `:write` or `:append` | `write`, `write!`, `touch`, `touch!`, `rm`, `rm!`, `rm_rf`, `rm_rf!` (the folder); the target of `cp`, `cp!`, `cp_r`, `cp_r!`; both paths of `rename`, `rename!`; `open`, `open!` with `:write` or `:append` |
| Erlang `file` | `read_file`, `consult`; `list_dir`, `list_dir_all` (the folder); the source of `copy`; `open` without `write` or `append` | `write_file`, `delete`; `del_dir`, `del_dir_r` (the folder); the target of `copy`; both paths of `rename`; `open` with `write` or `append` |
| Globs: Elixir `Path.wildcard`, Erlang `filelib:wildcard`; `filelib:fold_files` (the folder) | Always | |
| Environment: `System.get_env/1`, `System.fetch_env/1`, `System.fetch_env!/1`, `os:getenv/1`; with a default `System.get_env/2`, `os:getenv/2` | The variable, by a constant name | |

| Element or link | From |
|---|---|
| `dataset` (technology `file`, namespace `null`) | The canonical path, as for Java (`java_io`): a file with a fixed name, such as `/var/counter/count.txt`; for a varying file name, its folder, such as `/var/greeter/out/`, with the file names in `file.patterns` (`{}.txt`); for a listed or removed folder, the folder |
| `reads`, `writes` | The calling function → the dataset, `heuristic: true`, with the source `lines` of the calls where the BEAM file records them |
| `config_source` (technology `env`) | An environment variable by its name; the namespace is the release's name, and `secret: true` marks the name of a secret, such as `API_TOKEN`. Its value is never read |
| `requires` | The calling function → the variable, `heuristic: true`, and `optional: true` if every read has a default |
| Warning `unresolved_file_path` | A path without any segment free of wildcards, such as one only passed in from outside |
| Warning `file_path_limit` | A function with more than 64 paths, or a path of more than 1000 bytes: the first 64 are kept, long ones left out |
| `carries` | A file → the `data_type` of the JSON schema that the option `schemas` names for its address (see below) |

The path is what the code builds, read from the data flow of the
function's control flow with its strings (`SdmapBeam.Texts`): strings
stay, `<>`, interpolation, `Path.join`, `Path.expand`, `Path.absname`,
`filename:join`, `filename:absname`, `++` and the conversions between
binaries and charlists are followed, an option with a default
(`Keyword.get/3`, `Map.get/3`, `maps:get/3`, `proplists:get_value/3`)
stands for its default, as a placeholder `${key:default}` does for Spring,
and a value computed at run time becomes `{}`. A path that a function gets as a parameter is looked up in
its callers, up to three levels. Turning a path into a contract is shared
with the Java analyzers through [`sdmap_files`](../../libs/files/), so
that the same path gives the same contract.

## Commands

A program starts at a public `main/1` of an application of the release
that is not part of Erlang/OTP or Elixir, as an escript does; its argument
is the list of words of the command line. `SdmapBeam.Words` follows that
list, and the values that carry its words (returned, in tuples, maps or
funs), through `main/1` and the functions of the same application they
are passed to, and reads, without running anything, which words the code
compares with constant texts and where it runs each command:

```elixir
def main(args), do: run(args)
defp run(["remote" | rest]), do: remote(rest)       # sample remote add, sample remote list
defp run(args) do
  case OptionParser.parse(args, strict: [config: :string]) do
    {_opts, ["sync"], []} -> :sync                   # sample sync, option --config
    {_opts, [c], []} when c in ["start", "stop"] -> c # sample start, sample stop
  end
end
defp remote(["add"]), do: :add
defp remote(["list"]), do: :list
```

Patterns on strings, `==`, `in` and `Enum.member?/2` count; so do the
words that `OptionParser.parse/2` leaves after the options, and a list
that a function returns for constant arguments, such as `strict:
options("sync")`. Erlang's lists of characters are not read.

| Element or link | From |
|---|---|
| `operation` (technology `cli`) | A command: the words that no longer command extends, after the release's name, such as `sample remote add`; the namespace is the release's name. Attribute `cli`: `program`, `command` (the words), `options` |
| `exposes` | The function a command runs from → the command, `heuristic: true`, with `calls`: for each function on the command's paths, the functions it calls on them (see below) |
| `config_source` (technology `argument`) | An option given to `OptionParser`, by its name without dashes (`dry-run` for `dry_run`) |
| `requires` | The function that calls `OptionParser.parse/2` → the option, `heuristic: true` |

A program that reads all words first and runs the command afterwards,
as SDMap's own command line does, runs it where the code compares a word
it already knows to be the command with the command's text again, such
as a clause `command("build", opts)`. The last function that the call
stacks of all such places of a command share exposes it, and the calls
of each function on the command's paths from there are the link's
`calls`, so that sequence diagrams and the web map show only the
command's branch of each. Where no such place is found, each function
that compares the command's last word exposes it, without `calls`.

## Configuration

The configuration keys of a release are `config_property` elements
under it, with the layer `config`, as for Spring. A key is the
application and the path to it, joined by `.`, module names without
`Elixir.`: `config :my_app, MyApp.Repo, username: …` sets
`my_app.MyApp.Repo.username`. A value that is a keyword list stands for
one key per entry, one level deep. They come from the configuration of
the release's version:

| File | Keys |
|---|---|
| `releases/<version>/sys.config` | The configuration as it was built from `config.exs` and the files it imports: each key of each application. Read as Erlang terms, without creating atoms (`SdmapBeam.TermText`). `elixir.config_provider_init`, which `mix release` writes, is not a key; the `env` it names for `runtime.exs` is the release's environment, such as `prod` |
| `releases/<version>/runtime.exs` | The configuration when the release starts: each call of `config/2` or `config/3` outside of `defmodule` with a constant application, also with a keyword list in a variable or at the head of a pipe. Parsed, never run, and without creating atoms (`SdmapBeamIo.RuntimeConfig`); at most 1 MiB and 64 levels deep. Branches on `config_env()` follow the release's environment; other conditions take all branches |

```elixir
case System.get_env("DATABASE_SOCKET_DIR") do
  nil -> config :my_app, MyApp.Repo, username: Env.fetch!("DATABASE_USER")
  dir -> config :my_app, MyApp.Repo, socket_dir: dir
end
```

| Element or link | From |
|---|---|
| `config_property` | A key; attributes `defined_in` (the files that set it), `required` (the release's environment, if a variable it binds is read without a default) and `secret` (by the name of its last part, as for Spring). Values are never recorded |
| `binds` | A key of `runtime.exs` → the environment variable its value reads by a constant name with `System.get_env/1,2`, `System.fetch_env/1` or `System.fetch_env!/1`: directly, through a variable bound before or a variable of a `case` pattern, or through a function that the file defines and passes the name to (`Env.fetch!/1` above, up to three levels deep) |
| `requires` | The key → each variable it binds, and each variable that a condition around it reads (`DATABASE_SOCKET_DIR` above), `heuristic: true`; `optional: true` unless a value reads it with `System.fetch_env!/1` |
| `config_source` (technology `env`) | Each such variable, as for the code; `secret: true` also for a variable that a secret key binds |
| `reads_config` | A function → the key that it reads with `Application.get_env/2,3`, `Application.fetch_env/2`, `Application.fetch_env!/2` or Erlang's `application:get_env/2,3` with a constant application and key, and each key below it. A key that only code reads is a key too, without `defined_in` |
| Warning `unreadable_config` | A `sys.config` or `runtime.exs` that cannot be read; the other keys stay |

`Application.compile_env` leaves no call in the code, and configuration
that frameworks read through their `otp_app` is not followed.

## Schemas of files

A JSON schema does not say which files follow it, so the option
`schemas` says so, as an editor's `fileMatch` does: for the address of a
file of the release, as the map has it, the `$id` of the schema whose
data type the `beam` analyzer found in `priv/`.

```json
{"analyzers": [{"type": "beam_io", "options": {"schemas": {
  "config.json": "https://example.com/schemas/config.schema.json",
  "{}/state.json": "https://example.com/schemas/state.schema.json"}}}]}
```

Each file with such an address `carries` the data type. An address that
no file of the release has (warning `unknown_file`) or a schema that the
map does not hold (warning `unknown_schema`) gives no link.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
