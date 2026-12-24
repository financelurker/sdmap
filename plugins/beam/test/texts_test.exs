# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.TextsTest do
  use ExUnit.Case, async: true

  alias SdmapBeamAnalyzer.Texts

  defp texts(nodes, language, module),
    do: nodes |> Texts.put(language, module) |> Enum.map(& &1["text"])

  defp call(key), do: %{"kind" => "call", "method" => key}
  defp ref(key), do: Map.put(call(key), "lambda", true)

  test "a return says what it returns in the language of the module" do
    returned = fn language, value ->
      nodes = [
        %{"kind" => "initial"},
        call("SdmapCore.Config#read/2"),
        call("Path#expand/1"),
        call("lists#reverse/1"),
        %{"kind" => "return", "value" => value}
      ]

      nodes |> texts(language, "SdmapCore.Config") |> List.last()
    end

    elixir = &returned.(:elixir, &1)
    erlang = &returned.(:erlang, &1)

    assert elixir.(%{"node" => 1}) == "read(…)"
    assert elixir.(%{"node" => 2}) == "Path.expand(…)"
    assert elixir.(%{"node" => 3}) == ":lists.reverse(…)"
    assert elixir.(%{"parameter" => 0}) == "arg1"
    assert elixir.(%{"constant" => ":ok"}) == ":ok"
    assert elixir.(%{"constant" => "…"}) == "…"
    assert elixir.(%{"field" => "name", "of" => %{"parameter" => 1}}) == "arg2.name"
    assert elixir.(%{"computed" => [%{"parameter" => 0}, %{"node" => 1}]}) == nil
    assert elixir.(%{"tuple" => [%{"constant" => ":ok"}, %{"node" => 1}]}) == "{:ok, read(…)}"
    assert elixir.(%{"tuple" => [%{"constant" => ":error"}, nil]}) == "{:error, …}"
    assert elixir.(nil) == nil
    assert erlang.(%{"node" => 3}) == "lists:reverse(…)"
    assert erlang.(%{"field" => "name", "of" => %{"parameter" => 0}}) == "maps:get(name, Arg1)"
  end

  test "a reference to a named function is written as the language captures it" do
    assert texts([ref("My.Rows#row/1"), call("My.Rows#row/1")], :elixir, "My.Rows") ==
             ["&Rows.row/1", nil]

    assert texts([ref("my_rows#row/1")], :erlang, "my_rows") == ["fun my_rows:row/1"]
    assert texts([ref("My.Rows#-all/1-fun-0-/1")], :elixir, "My.Rows") == [nil]
  end
end
