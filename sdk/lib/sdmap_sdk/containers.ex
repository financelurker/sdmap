# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Containers do
  @moduledoc """
  The attribute `containers` of an `artifact` or `library`: what the
  generic types that its code names hold (see the specification's
  "Attributes of Java elements").

  Each analyzer says it for the types of its own technology, so an
  enrichment may add to it (`SdmapSdk.Enrichment`).
  """

  @type t :: %{String.t() => %{String.t() => String.t() | pos_integer()}}

  @doc """
  What the elements of a map say together. Where two describe a type
  differently, the one with the smaller id wins.
  """
  @spec all([SdmapSdk.Element.t()]) :: t()
  def all(elements) do
    for(%{attributes: %{"containers" => %{} = c}} = e <- elements, do: {e.id, c})
    |> Enum.sort(:desc)
    |> Enum.reduce(%{}, fn {_id, c}, acc -> Map.merge(acc, c) end)
  end

  @doc """
  Adds the types `new` to those an element has: `{joined, conflicts}`.
  `conflicts` are the names of the types, sorted, that both describe
  differently; what the element has stays.

      iex> list = %{"java.util.List" => %{"holds" => "many"}}
      iex> SdmapSdk.Containers.join(list, %{"a.Box" => %{"holds" => "one"}})
      {%{"a.Box" => %{"holds" => "one"}, "java.util.List" => %{"holds" => "many"}}, []}
      iex> SdmapSdk.Containers.join(list, %{"java.util.List" => %{"holds" => "one"}})
      {%{"java.util.List" => %{"holds" => "many"}}, ["java.util.List"]}
  """
  @spec join(t(), t()) :: {joined :: t(), conflicts :: [String.t()]}
  def join(old, new) do
    conflicts = for {name, holds} <- new, Map.get(old, name, holds) != holds, do: name
    {Map.merge(new, old), Enum.sort(conflicts)}
  end
end
