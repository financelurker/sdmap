# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.HandedTextsTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSpring.Analyzer

  # The links of the methods of a class that hand a text on: the type, what the
  # method is called, and whether it is only possible.
  defp handed(input, class) do
    {:ok, c} = Analyzer.analyze(input)
    names = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    links =
      for l <- c.links,
          [_, method] <- [String.split(names[l.from], ".#{class}#")],
          l.type != "calls",
          do: {{l.type, method |> String.split("(") |> hd()}, l.attributes}

    {Map.new(links, fn {key, a} -> {key, a["runs"]} end), Map.new(links)}
  end

  defp expected(type),
    do: %{
      {type, "sure"} => nil,
      {type, "both"} => nil,
      {type, "possible"} => "possible",
      {type, "caught"} => "possible"
    }

  # Two clients, or two beans of an interface, use the text, each on its way.
  defp several(type), do: %{{type, "clients"} => nil, {type, "beans"} => nil}

  test "a request to an address handed on is sure only if every way makes one" do
    {runs, links} = handed(http_clients_app(), "HandedRequests")
    assert runs == Map.merge(expected("requests"), several("requests"))
    # The two calls are made on one client.
    assert [_] = links[{"requests", "both"}]["clients"]
    assert [_, _] = clients = links[{"requests", "clients"}]["clients"]
    assert clients == Enum.sort(clients)
  end

  test "a message to a topic handed on is sure only if every way sends one" do
    {runs, links} = handed(messaging_app(), "HandedMessages")
    assert runs == Map.merge(expected("publishes"), several("publishes"))
    assert [_] = links[{"publishes", "both"}]["clients"]
    assert [_, _] = links[{"publishes", "clients"}]["clients"]
  end

  test "Cypher handed on is sure only if every way runs it" do
    {runs, _links} = handed(neo4j_app(), "HandedClientQueries")
    assert runs == Map.merge(expected("reads"), expected("writes"))
  end

  test "a resource handed on is sure only if every way reads it" do
    {runs, _links} = handed(file_app(), "HandedResources")
    assert runs == expected("reads")
  end
end
