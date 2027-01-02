<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_beam_analyzer` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The connector `otp_release` reads other forms than a release folder, too: a release as `.tar.gz`, `.tar`
  or ZIP archive, an escript, an `.ez` archive, and compiled applications without a release, such as
  `_build/prod` or the folder of one application in it. The `layout` of the artifact says which one it is.
  A program packed with Burrito or Bakeware and a package of Hex are errors that say what to name instead.
- With the files of Mix, Rebar or Hex in the source code of a release, its libraries have their package
  (`purl`) and licenses, and the map has the libraries that only development or the build needs, in
  the versions of the lock file. The artifact names the project's own applications, also of an umbrella,
  and its releases. Warnings say where the versions differ (`other_version`), which libraries are not
  known (`unknown_library`) and which file cannot be read (`unreadable_project_file`).
- With the source code of the release (source type `source_code`), functions, callbacks and modules have
  the names of their parameters, types, descriptions and what is deprecated, structs the types of
  their fields, and Erlang modules the records that are tuples. A warning says where the release and
  its source code differ (`source_code_moved`, `not_in_source_code`, `not_in_release`,
  `module_not_in_source_code`), and that a release has none (`no_source_code`).
- `generated: true` on a function that a macro wrote, such as `child_spec/1` by `use GenServer` or
  `__struct__/0` by `defstruct`.
- The unit of an Erlang module has its native `records` (Erlang/OTP 29) and the `features` it was
  compiled with.
- A library has its `optional_applications`, and its `depends_on` link to one `optional: true`.
- `cookie` on the artifact says that the release has the file `releases/COOKIE`. The file is never
  opened.
- The warning `not_evaluated` says what the map lacks of what the code does, such as calls of a
  function that is a value (`fun.(x)`), how often, and names a function that does it.
- The warning `truncated_control_flow` names a function whose control flow has only
  its first steps.
- The connector finds a release built in a folder, in
  `_build/<environment>/rel/<name>` (`detect/1`), which `sdmap add` uses.
- The connector `otp_release` delivers the release's configuration too,
  `releases/<version>/sys.config` and `releases/<version>/runtime.exs`,
  for the `beam_io` analyzer to read its configuration keys.
- Control flows say how Erlang and Elixir write a returned value and a
  reference to a function (`text`), such as `{:ok, …}` and `&Repo.save/1`.
- `shown_in` on the libraries of Erlang/OTP and Elixir and on the data types
  of JSON schemas, for viewers.
- Each file that an application ships in `priv/` is a `resource_file`
  under its library, with its `path`, `size`, `sha256` and `media_type`,
  as the files of a Java archive are. A module that names such a file with
  Elixir's `@external_resource` `reads_resource` it with
  `compile_time: true`. The connector `otp_release` now delivers every
  file of `priv/` of the applications that Erlang/OTP and Elixir do not
  ship, and leaves out a file larger than 64 MiB with a warning instead of
  failing.

- The JSON schemas that an application ships in `priv/` are `data_type`s
  of the layer `json_schema`, as Protocol Buffers messages are for Java:
  each schema, each object or enum among its `$defs`, and each enum of
  their properties, with their fields (type, `required`, `optional` or
  `repeated`) or values. The connector `otp_release` now also delivers
  the JSON files of `priv/`.

- The unit of a struct or exception has its `fields`, in the order of
  `defstruct`, each public and without a type, since a release keeps no
  typespecs. A unit `references` every other unit of the map whose
  module its code or its literals name, such as the module of a struct
  it builds or matches, as a Java class references the classes it names;
  class diagrams show these links as «use».

- The public API of each application of the release as `operation`
  contracts of the technology `beam`: each exported function and macro
  and each callback of a behaviour, without those the compiler generates
  (such as `__struct__/0`), in the namespace of the application, such as
  `beam sdmap_sdk SdmapSdk.Element#new/3`. The function `exposes` its
  contract.

- The control flow of a function has its data flow: each call where its
  arguments come from (`from`), a call on a module known only at run
  time its module (`on`), and each return what it returns (`value`).
  The BEAM files are read on all schedulers, so the analyzer takes less
  time than before despite the extra work.

- A module with a behaviour of an OTP process or application, such as
  `GenServer`, or a behaviour that the release defines, such as
  `SdmapSdk.Analyzer` in SDMap's own release, is represented by a
  `component` (layer `otp`, `framework: "beam"`) with the behaviours as
  stereotypes (`gen_server`, `analyzer`). The map then has the views
  `augmented` and `code`, so `sdmap query` uses `augmented` unless
  `--view code` is given, and the web map shows these modules as
  components with their public functions as behaviours.

- A call on a module known only at run time (`module.run(x)`) `calls`
  the callback of that name and arity, with `dispatch` and `heuristic`:
  the only one of the behaviours in the map, or else the one of the
  calling module's own behaviour. Its node in the control flow names the
  call in `dynamic` (`run/1`), also where no callback matches, and then
  has no `method`.

- Each callback of a behaviour in the map is a `function` with the
  `kind` `callback` (and `optional` or `macro` where it applies), and
  each exported function of a module `implements` the callback of the
  same name and arity of its behaviour. Where the behaviour has a
  function of that name, as a protocol does, the link is `overrides`.
  `behaviour_info/1`, which the compiler generates, is no longer a
  function of the map.

- The control flow of a function shows `receive` and `send`, the errors
  the compiler adds when no clause or pattern matches, and names more
  values in conditions (see `SdmapBeam.ControlFlow`). Each module's code
  is read in a process of its own, which keeps reading a release fast.
- Each function with code gets the attribute `control_flow`, its control
  flow as a UML activity graph, so that the web map can draw Erlang and
  Elixir functions as activities. The option `"control_flow": false`
  leaves it out.
- The analyzer `beam` maps the private functions of a module and the
  bodies of its anonymous functions too (`kind: "anonymous"`, named such
  as `fn 0 in run/2`), gives each function its first line, and links each
  function with `calls` to the functions of the map that its code calls
  and the anonymous functions it creates, in the order of the code.
- The connector `otp_release` delivers the `.app`, `.rel` and `.beam`
  files of an OTP release folder.
- The analyzer `beam` maps the release as an `artifact` with its
  applications as `library` elements linked by `depends_on`, and the
  modules and exported functions of the applications that Erlang/OTP and
  Elixir do not ship as `namespace`, `unit` and `function` elements.

### Changed

- The texts of conditions and returns name the arguments of a call
  (`File.read(arg1)` instead of `File.read(…)`).
- Control flows write string constants as Erlang and Elixir write them
  and name more conditions (see `sdmap_beam`); a return keeps the `text`
  that `SdmapBeam.ControlFlow` gives a computed value
  (`arg1.color == "always"`).

### Fixed

- A function that creates an anonymous function no longer runs it there: the
  link to it has `handed: true`, its node `kept: true`.
- Steps that a macro such as `use GenServer` adds have no line of the macro's
  file any more, and the module keeps its `source_file`. An Erlang module
  compiled with an absolute path has its `source_file` too.
- Macros and other functions that only the compiler or Mix runs have
  `compile_time: true`.
- Paths of the source files on the machine that built the release are written
  from the folder of the project on.
- Protocols are read as the release runs them, from
  `releases/<version>/consolidated`, which the connector delivers now.
- A module with its own behaviour no longer `overrides` itself, which made the
  build report an error.
- Named functions in Erlang (`fun Loop(X) -> … end`) and anonymous functions
  without a place in the source are in the map.
