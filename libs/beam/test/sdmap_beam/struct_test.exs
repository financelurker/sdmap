# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.StructTest do
  use ExUnit.Case, async: true

  alias SdmapBeam.Struct

  doctest SdmapBeam.Struct

  defp info(fields),
    do: for(f <- fields, do: {:map, [{{:atom, "default"}, []}, {{:atom, "field"}, {:atom, f}}]})

  test "keeps the order of a list only if it names exactly the fields" do
    default =
      {:map,
       [
         {{:atom, "__exception__"}, {:atom, "true"}},
         {{:atom, "__struct__"}, {:atom, "Elixir.E"}},
         {{:atom, "b"}, []},
         {{:atom, "a"}, []}
       ]}

    assert Struct.fields([default, info(~w(__exception__ b a))], "Elixir.E") == ["b", "a"]
    assert Struct.fields([info(~w(b a c)), default, info(~w(b a))], "Elixir.E") == ["a", "b"]
    assert Struct.fields([default, [1, 2, 3], {:atom, "x"}], "Elixir.E") == ["a", "b"]
  end
end
