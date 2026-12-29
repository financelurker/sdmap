# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.TextsTest do
  use ExUnit.Case, async: true

  alias SdmapBeamAnalyzer.Texts

  defp texts(nodes, language),
    do: nodes |> Texts.put(language) |> Enum.map(& &1["text"])

  defp call(key), do: %{"kind" => "call", "method" => key}
  defp ref(key), do: Map.put(call(key), "lambda", true)

  test "a reference to a named function is written as the language captures it" do
    assert texts([ref("My.Rows#row/1"), call("My.Rows#row/1")], :elixir) ==
             ["&Rows.row/1", nil]

    assert texts([ref("my_rows#row/1")], :erlang) == ["fun my_rows:row/1"]
    assert texts([ref("My.Rows#-all/1-fun-0-/1")], :elixir) == [nil]
  end
end
