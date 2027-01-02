<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_beam` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapBeam.Source.ElixirFile.parse/1` gives the syntax tree of Elixir code without creating atoms.
- `SdmapBeam.Source.read/2` reads what a release does not keep from Elixir and Erlang source files: names of
  parameters, types, descriptions, what is deprecated, the types and required fields of structs, and
  the records of Erlang. It creates no atoms, expands no macro and runs nothing.
- `SdmapBeam.Code.read/3` has the option `names`, which gives the names of a function's parameters; its
  control flow has them instead of `arg1`.
- `SdmapBeam.Opcodes` says of each of the 191 instructions of Erlang/OTP 29 whether the analysis
  reads it, whether it has no effect, or what the map lacks. `SdmapBeam.Code.read/3` counts the
  latter for each function (`unread`) and says whether a macro wrote it (`generated?`).
- `SdmapBeam.Records` reads the native records that Erlang/OTP 29 added, and the control flow reads
  the instructions that test, read and build them (`#circle{} = Arg1`, `Arg1#circle.radius`).
- `SdmapBeam.Module` has the `records` of a module and the `features` of Erlang it was compiled with.
- `SdmapBeam.Module` reads the files that Elixir's `@external_resource`
  names (`external_resources`), such as files of `priv/` that a module
  embeds when it is compiled.

- `SdmapBeam.Module` reads the fields of a struct or exception in the
  order of `defstruct` (`fields`, from `SdmapBeam.Struct`), and the atoms
  that the module's code and literals name (`named`), among them the
  modules it uses. `SdmapBeam.Term` decodes external functions
  (`&Mod.fun/arity`), which can be default values of struct fields, and
  `SdmapBeam.Term.atoms/1` lists the atoms of a term.

- `SdmapBeam.Words.walk/4` follows the calls that pass the words of a
  command line, or values holding them (tuples, maps, funs), into the
  functions they go to, and goes on with what each returns. It finds
  where each command runs (a known command word compared with its text
  again, such as a clause `command("build", opts)`): the function it runs
  from and the calls of each function on its paths. `SdmapBeam.Code.program/2` gives the funs of the
  module for this.

- `SdmapBeam.Words` reads which words of a command line a function tells
  apart: it follows the list of arguments through the instructions
  (`SdmapBeam.Code.program/2`, new) path by path, without running them,
  and finds the words the code compares with constant texts, in patterns
  on strings (also as a decision tree over their first bytes),
  comparisons and lists, with the options given to `OptionParser`.

- For analyzers that need the texts the code works with, such as the
  path of a file: `SdmapBeam.Code.read/3` with `texts: true` gives a data
  flow with strings (`text`) and the parts of binaries and lists the code
  builds, in order (`concat`, `list`), and with `only` builds the control
  flows of the functions named only. `SdmapBeam.Texts` follows such a
  value into the calls that build it and the parameters into the callers,
  and writes it with `{}` for what is not known. The map's data flow is
  unchanged: its strings stay `…`.

- `SdmapBeam.ControlFlow` gives the data flow of calls and returns, as
  the specification's `from`, `on` and `value`: what each argument of a
  call is, the module of a call on a module known only at run time, and
  what a return returns. It follows the values through the registers and
  joins them where ways meet (`one_of`). Tuples keep their values in
  order; literals of atoms and integers are written as the language
  writes them (`{:error, :enoent}`); strings stay `…`.

- `SdmapBeam.Code.read/3` lists a call on a module known only at run time
  (`module.run(x)`, the instructions `apply` and `apply_last`) as
  `{:dynamic, name, arity}` where the code moves the function's name into
  its register in the same block, and `SdmapBeam.ControlFlow` makes it a
  `call` node (with a `return` after a tail call) instead of leaving it
  out.

- `SdmapBeam.Module.read/1` reads the `callbacks` of a behaviour, with
  optional ones and macros, from the code of its `behaviour_info/1`
  (`SdmapBeam.Callbacks`), and no longer lists `behaviour_info/1` among
  its functions. `SdmapBeam.Literals.read/1` reads the literal table
  (`LitT`), uncompressed as Erlang/OTP 28 and later write it or inflated
  with zlib in bounded steps; `SdmapBeam.Code.instructions/3` returns the
  instructions of one function.

- `SdmapBeam.ControlFlow` builds `receive` and `send` nodes, ends paths
  that fail with an error the compiler adds (no clause or pattern
  matches) in a `throw` with its `error` instead of leaving them out,
  names the message, results of calls, parts of values and built-in
  operations in conditions, follows values through loops, gives lines
  only where the BEAM file records them, and leaves out the way Elixir
  adds for `x.field` where `x` is no map.
- `SdmapBeam.ControlFlow`: the control flow of a function as a graph in
  the terms of a UML activity, in the format of `control_flow` in the
  specification: calls, the creation of anonymous functions, decisions
  from tests, `select_val` and `select_tuple_arity`, returns, throws
  (`raise`, `erlang:error/exit/throw`), merges, and the code a `try` or
  `catch` protects as regions. Conditions on constants, types and
  patterns are named, with the function's arguments as `arg1` (`Arg1` in
  Erlang); others are computed. Paths to failures that the compiler adds
  when no clause matches are left out, and the test of a string
  interpolation is a plain call of `to_string`. At most 500 nodes.
- `SdmapBeam.Code.read/3` with `control_flow: :elixir` or `:erlang`
  decodes all instructions and adds each function's `control_flow`.
- `SdmapBeam.Code.read/2`: the functions of a module in the order of its
  code, with their first lines and their calls: local, of other modules
  (`ImpT`) and the creation of anonymous functions (`FunT`). Decodes the
  instructions of the `Code` chunk with the operand counts of Erlang/OTP
  29; a later opcode is reported, not guessed. `SdmapBeam.Compact.operand/1`
  reads the operands, `SdmapBeam.Lines.items/1` the line numbers.
- `SdmapBeam.Module.read/1`: the name, language, kind, behaviours,
  exported functions and macros, and source file of the module of a BEAM
  file, as the specification's "Attributes of BEAM elements" describes
  them.
- Readers of the chunks of a BEAM file (`SdmapBeam.Chunks`), its atom
  table (`SdmapBeam.Atoms`), exports (`SdmapBeam.Exports`) and source
  files (`SdmapBeam.Lines`), of Erlang's external term format
  (`SdmapBeam.Term`) and of Erlang terms written as text, as in `.app`
  and `.rel` files (`SdmapBeam.TermText`). They create no atoms and limit
  sizes and nesting.

### Changed

- Conditions and what returns return name the arguments of a call
  (`MapServer.status(arg1)` instead of `MapServer.status(…)`), with `…` for one
  without a text, and tuples (`{:ok, …}`).
- `SdmapBeam.ControlFlow` writes literals as the module's language
  writes them, strings, floats, maps and keyword lists included
  (`"always"`, `%{"kind" => "decision"}`), in conditions, the edges of a
  `case` and the data flow; before, they stood as `…`. Conditions name
  maps with keys of any constants (`arg1["kind"]`) and the bytes at the
  start of a binary (`match?("--" <> _, arg1)`, Erlang
  `<<"--", _/binary>> = Arg1`), keep the parts they can write of tests
  in a row (`match?({:ok, _}, arg1) and …`) and are cut after 200
  characters instead of being `computed`. A return has the `text` of a
  value computed from named values (`arg1.color == "always"`).

### Fixed

- A part of a binary whose size a variable holds has no size in a condition (`<<…, _/binary>>`). It had
  the number of the register. The rest of a binary, as compilers before Erlang/OTP 26 match it, had
  one too.
- `order.id` in a module that Elixir 1.16 compiled is a field, as for later versions, and no longer also
  a call of a function `id/0`.
- `SdmapBeam.Lines` tells the lines of a module's own source from those of the
  files its macros come from: `items/1` gives both the line of a step and that
  of a function, and `source/1` names the source. `SdmapBeam.Module` has the
  `files` of its code and the absolute `paths` in its literals.
  `SdmapBeam.Code.read/3` takes other texts for literals with `replace`.
- The creation of an anonymous function has `"kept": true` in a control flow.
- A walk that finds more than 200 commands says that it was cut.
- `SdmapBeam.Compact.operand/1` reads an integer of two or more bytes as
  two's complement, so that negative integers and those of 32768 and
  more are right.
- `SdmapBeam.ControlFlow` follows the registers through `trim`, which
  moves the y registers down and keeps the x registers; it took all
  values after it as unknown. It also keeps the registers that a tuple,
  list, map or binary is built from. Conditions name their values in
  more places.

- `SdmapBeam.Code.read/3` reports a function whose `func_info` claims more
  than 255 arguments, the most BEAM allows, as `:malformed`. A damaged or
  crafted BEAM file made `SdmapBeam.ControlFlow` allocate a register for
  each of up to 2^64 arguments, so that the whole run ran out of memory
  instead of reporting the file.
