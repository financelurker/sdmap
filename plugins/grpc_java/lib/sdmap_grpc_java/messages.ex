# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.Messages do
  @moduledoc """
  Where Java code creates a Protocol Buffers message with the builder that
  protobuf generates for it (`Hello.newBuilder().setName(name).build()`):
  a step `creation` of the layer `protobuf` for the attribute `steps` of
  the specification (see `SdmapJavaArchive.Creation`).

  A builder is known by the message's class alone (`<class>$Builder`), so
  that the generated code may lie in a library the map does not hold.
  """

  alias SdmapJavaArchive.Creation
  alias SdmapSdk.{Element, Enrichment}

  @doc """
  An enrichment with `steps` for each method among `elements` that creates
  a message of the given Java `classes`.
  """
  @spec enrichments([Element.t()], [String.t()]) :: [Enrichment.t()]
  def enrichments(_elements, []), do: []

  def enrichments(elements, classes) do
    builders = MapSet.new(classes, &(&1 <> "$Builder"))
    functions = for %Element{type: "function"} = e <- elements, do: e
    by_key = Map.new(functions, &{&1.key, &1.attributes})

    for e <- functions,
        steps = steps(e.attributes, builders, &by_key[&1]),
        steps != [],
        do: Enrichment.new(e.id, attributes: %{"steps" => steps})
  end

  defp steps(%{"control_flow" => %{"nodes" => nodes} = flow} = attributes, builders, lookup) do
    ours = for {n, i} <- Enum.with_index(nodes), field(n["method"], builders), do: i

    if ours == [] do
      []
    else
      role = &Creation.Roles.role(&1, lookup, fn key -> field(key, builders) end)

      flow
      |> Creation.of(walking(attributes), "protobuf", role)
      |> Enum.filter(&Enum.any?(ours, fn i -> i in &1["nodes"] end))
    end
  end

  defp steps(_attributes, _builders, _lookup), do: []

  defp walking(attributes),
    do:
      for(
        %{"kind" => kind} = s <- attributes["steps"] || [],
        kind in ["iteration", "mechanics"],
        do: s
      )

  # What a method of a message's builder does: `setName` sets `name`.
  defp field(key, builders) when is_binary(key) do
    with [class, rest] <- String.split(key, "#", parts: 2),
         true <- MapSet.member?(builders, class),
         do: rest |> String.split("(", parts: 2) |> hd() |> does(),
         else: (_ -> nil)
  end

  defp field(_key, _builders), do: nil

  defp does(name) when name in ["build", "buildPartial"], do: :build

  defp does(name) do
    case Regex.run(~r/^(?:set|add|put|addAll|putAll)([A-Z]\w*)$/, name) do
      [_, field] -> {:set, String.downcase(String.first(field)) <> String.slice(field, 1..-1//1)}
      nil -> nil
    end
  end
end
