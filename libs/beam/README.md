<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# BEAM file reader (`sdmap_beam`)

A bounded reader of BEAM files and of Erlang terms written as text,
shared by the Software Documentation Map plugins that analyze Elixir and
Erlang code, as the specification's "Attributes of BEAM elements"
describes it.

| Function | Reads |
|---|---|
| `SdmapBeam.Module.read/1` | What a BEAM file says about its module: its name as written in Elixir source, its language, its kind (`module`, `behaviour`, `protocol`, `implementation`, `struct`, `exception`), its behaviours, its exported functions and macros, its callbacks if it is a behaviour, the fields of its struct, the atoms its code and literals name, and its source file |
| `SdmapBeam.Chunks.read/1` | The chunks of a BEAM file |
| `SdmapBeam.Atoms.read/1` | The atom table (`AtU8`, `Atom`) |
| `SdmapBeam.Exports.read/2` | The exported functions (`ExpT`) |
| `SdmapBeam.Code.read/3` | The functions of a module, their first lines and the calls in their code, from the `Code`, `ImpT`, `FunT` and `Line` chunks; with `control_flow:`, also their control flow |
| `SdmapBeam.Code.instructions/3` | The instructions of one function |
| `SdmapBeam.Code.program/2` | The instructions of all functions, with the tables to follow them |
| `SdmapBeam.Words.walk/4` | Which words of a command line a function compares with constant texts, the options it gives `OptionParser`, and where each command runs with the calls on its paths, by following its instructions and the functions it calls without running them |
| `SdmapBeam.Callbacks.read/2` | The callbacks of a behaviour, optional ones and macros, from the code of `behaviour_info/1` and the literals it returns |
| `SdmapBeam.Struct.fields/2` | The fields of a struct in the order of `defstruct`, from its default value and `__info__(:struct)` among the literals |
| `SdmapBeam.Literals.read/1` | The literal table (`LitT`), uncompressed or inflated with zlib up to the size it states, at most 64 MiB |
| `SdmapBeam.Literals.replace/2` | The literals with other texts |
| `SdmapBeam.ControlFlow.build/2` | The control flow of a function as a graph in the terms of a UML activity, with the data flow of its calls and returns, as the specification's `control_flow` |
| `SdmapBeam.Lines.files/1` | The source files that the `Line` chunk records |
| `SdmapBeam.Lines.source/1` | The one of them that is the module's own source |
| `SdmapBeam.Lines.items/1` | The lines of steps and functions in the module's own source, from the `Line` chunk |
| `SdmapBeam.Opcodes.info/1` | The name of an instruction, and whether the analysis reads it |
| `SdmapBeam.Records.read/2` | The native records of an Erlang module, from the `Recs` chunk |
| `SdmapBeam.Source.read/2` | The modules of an Elixir or Erlang source file with what a BEAM file lacks: the names of parameters, the types of `@spec` and `-spec`, descriptions, what is deprecated, the types and required fields of a struct, and the records of Erlang. It parses declarations and expands no macro |
| `SdmapBeam.Term.decode/1` | Erlang's external term format, as in the `Attr` chunk |
| `SdmapBeam.Term.atoms/1` | The atoms a decoded term names |
| `SdmapBeam.Term.texts/1` | The texts in a decoded term |
| `SdmapBeam.TermText.read/1` | Erlang terms written as text, as in `.app` and `.rel` files |

The input is untrusted. It is only parsed: never loaded into the running
system, never evaluated, and no atom is created from it (atoms are
strings). Nothing raises on malformed input, and the readers limit the
size of their input and the nesting of terms. `beam_lib`,
`beam_disasm`, `binary_to_term/1` and `file:consult/1` are not used,
because they create atoms.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
