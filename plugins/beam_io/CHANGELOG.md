<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_beam_io` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- Links no longer carry `heuristic` for
  files, environment variables, configuration and options that the code tells.
- A configuration source is named without the word for its kind
  (`GREETER_HOME` instead of `env GREETER_HOME`, an argument of a command
  by its name). Keys, ids, links and the attribute `contract` are
  unchanged.

### Added

- The warning `limit_exceeded` names a program whose commands may be missing, because
  it has too many ways to follow.
- Configuration keys of an OTP release, as `config_property` elements
  under the release, such as `my_app.MyApp.Repo.username`: those that
  `releases/<version>/sys.config` sets, those that `runtime.exs` sets in
  the release's environment (read without running it), and those that
  code reads with `Application.get_env/2,3`, `Application.fetch_env/2`,
  `Application.fetch_env!/2` or `application:get_env/2,3`, which
  `reads_config` them. A key `binds` and `requires` the environment
  variables that `runtime.exs` reads for its value, also through
  variables and functions that the file defines; a variable read without
  a default makes the key `required`. Values are never recorded; secret
  keys, and the variables they bind, are `secret`. A configuration that
  cannot be read is the warning `unreadable_config`. The analyzer also
  applies to a release that only has a configuration.

- `shown_in` on the commands of a command line, for viewers.
- Option `schemas`: for the address of a file, the `$id` of the JSON
  schema its content follows. The file `carries` the schema's data type;
  an unknown address or schema is a warning.

- A command of a command line is exposed by the function it runs from,
  such as `SdmapCli.command/2` for `sdmap build`, with the calls of each
  function on the command's paths as the link's `calls`. Where no such
  function is found, the function that compares the command's last word
  exposes it, as before.

- Commands of a command line: the words of the list of arguments of a
  public `main/1` that the code compares with constant texts, followed
  through the functions of the same application, are `operation`
  contracts of the technology `cli` (`sample remote add`), which the
  comparing function `exposes`; the options it gives `OptionParser` are
  `config_source` contracts of the technology `argument`, which the
  parsing function `requires`. The analyzer also applies to a release
  that only has such a `main/1`.

- Analyzer `beam_io`: the files and folders that the Elixir and Erlang
  functions of an OTP release read and write through `File`,
  `Path.wildcard`, `file` and `filelib` are `dataset` contracts of the
  technology `file`, linked with heuristic `reads` and `writes` and the
  source `lines`; their paths follow `<>`, interpolation, `Path.join`,
  `Path.expand`, `filename:join` and `++`, the default of an option
  (`Keyword.get/3`, `Map.get/3`, `maps:get/3`, `proplists:get_value/3`),
  and parameters into the callers, up to three levels. Environment variables read by a constant
  name (`System.get_env`, `System.fetch_env`, `System.fetch_env!`,
  `os:getenv`) are `config_source` contracts of the technology `env`,
  namespaced by the release's name, that the functions require.

### Fixed

- Files, environment variables and configuration that only the compiler or Mix
  reads, such as the folders of Phoenix templates on the machine that built the
  release, are not those of the release any more.
