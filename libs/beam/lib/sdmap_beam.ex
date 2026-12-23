# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam do
  @moduledoc """
  A bounded reader of BEAM files and of Erlang terms written as text,
  shared by the Software Documentation Map plugins.

  | Module | Reads |
  |---|---|
  | `SdmapBeam.Module` | What a BEAM file says about its module: name, language, kind, behaviours, functions and macros, callbacks, struct fields, the atoms it names, source file |
  | `SdmapBeam.Chunks` | The chunks of a BEAM file |
  | `SdmapBeam.Atoms` | The atom table (`AtU8`, `Atom`) |
  | `SdmapBeam.Exports` | The exported functions (`ExpT`) |
  | `SdmapBeam.Code` | The functions of a module and the calls in their code (`Code`, `ImpT`, `FunT`) |
  | `SdmapBeam.Callbacks` | The callbacks of a behaviour, from `behaviour_info/1` |
  | `SdmapBeam.Struct` | The fields of a struct, from its literals |
  | `SdmapBeam.Literals` | The literal table (`LitT`) |
  | `SdmapBeam.Lines` | The source files and line numbers that the `Line` chunk records |
  | `SdmapBeam.Term` | Erlang's external term format, as in the `Attr` chunk |
  | `SdmapBeam.TermText` | Erlang terms written as text, as in `.app` and `.rel` files |
  | `SdmapBeam.Compact` | The compact term encoding of BEAM files |

  The input is untrusted: it is only parsed, never loaded or evaluated;
  no atom is created from it; nothing raises on malformed input; and the
  readers limit sizes and nesting.
  """
end
