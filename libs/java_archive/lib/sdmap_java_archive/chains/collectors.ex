# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Chains.Collectors do
  @moduledoc """
  What an operator does that is given a collector of
  `java.util.stream.Collectors`, for the technologies whose chains take
  one (see `SdmapJavaArchive.Chains`).
  """

  alias SdmapJavaArchive.Chains

  @class "java.util.stream.Collectors"

  # In the order they are looked for: a collector may be given another.
  @collectors [
    {~w(toList toUnmodifiableList), "collect_list"},
    {~w(toSet toUnmodifiableSet), "collect_set"},
    {~w(toMap), "collect_map"},
    {~w(groupingBy), "group_by"},
    {~w(joining), "join_text"},
    {~w(counting), "count"}
  ]

  @doc "What `collect` does with the collector that `calls` make."
  @spec collect([{class :: String.t(), name :: String.t()}]) :: {map(), Chains.typing()}
  def collect(calls) do
    given = for {@class, name} <- calls, do: name

    {_names, does} =
      Enum.find(@collectors, {[], "collect"}, fn {names, _} -> names -- given != names end)

    {%{"does" => does}, typing(does)}
  end

  @doc "The type after an operator that gathers the elements as `does` says."
  @spec typing(String.t()) :: Chains.typing()
  def typing("collect_list"), do: {:gives, fn element, _ -> "java.util.List<#{element}>" end}
  def typing("collect_set"), do: {:gives, fn element, _ -> "java.util.Set<#{element}>" end}
  def typing("group_by"), do: {:gives, fn _, key -> "java.util.Map<#{key},…>" end}
  def typing(_does), do: {:gives, nil}
end
