# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.AspectsTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.Aspects

  @by_id %{
    "c" => %Element{id: "c", type: "unit", key: "a.Check", name: "Check", source: "s"},
    "m" => %Element{id: "m", type: "function", key: "m", name: "pre()", parent: "c", source: "s"},
    "n" => %Element{id: "n", type: "function", key: "n", name: "post()", parent: "c", source: "s"}
  }

  defp labels(links) do
    links
    |> Enum.map(&Aspects.entry(Link.new("intercepts", elem(&1, 0), "t", elem(&1, 1)), @by_id))
    |> Aspects.frames()
    |> Enum.map(& &1.json)
  end

  test "a frame says that only the run decides whether the code intercepts" do
    sure = %{"phase" => "before"}
    possible = %{"phase" => "after", "heuristic" => true}

    assert labels([{"m", sure}]) == [["Check.pre", "code", "before"]]
    assert labels([{"n", possible}]) == [["Check.post (possible)", "code", "after"]]

    assert labels([{"m", sure}, {"n", possible}]) == [
             ["Check", "code", "pre before · post (possible) after"]
           ]

    assert labels([{"m", Map.put(sure, "heuristic", true)}, {"n", possible}]) == [
             ["Check (possible)", "code", "pre before · post after"]
           ]
  end
end
