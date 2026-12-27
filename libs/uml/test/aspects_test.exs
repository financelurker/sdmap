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

  test "a frame says what code that does not always proceed lets run" do
    outer = %{"phase" => "around", "order" => 1}
    inner = %{"phase" => "before", "order" => 2}

    assert labels([{"m", Map.put(outer, "proceeds", "never")}, {"n", inner}]) == [
             ["Check", "code", "post (never runs) before · pre around, never proceeds"]
           ]

    assert labels([
             {"m", Map.put(outer, "proceeds", "possible")},
             {"n", Map.put(inner, "heuristic", true)}
           ]) == [
             ["Check", "code", "post (possible) before · pre around, may not proceed"]
           ]
  end

  test "a frame names what intercepts its code" do
    link = &Link.new("intercepts", &1, "t", &2)

    nested =
      {link.("m", %{"phase" => "after_throwing"}), [{link.("n", %{"phase" => "before"}), []}]}

    entry = Aspects.entry(nested, @by_id)

    assert [%{json: ["Check.pre", "code", "after_throwing · before Check.post"]}] =
             Aspects.frames([entry])

    assert Aspects.ids(entry) == ["m", "n"]
  end
end
