# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Known do
  @moduledoc """
  Lists of what a check would complain about and still accepts: a line
  with a file, a name and how often the file holds it. The numbers may only
  go down, so what is gone from the code must leave the list too.
  """

  @typedoc "The names by file, each as often as the file holds it."
  @type t :: %{String.t() => [String.t()]}

  @doc """
  Reads a list, without its comments.

      iex> SdmapTools.Known.parse("# Names\\na.ex x 2\\na.ex y 1\\n")
      %{"a.ex" => ["x", "x", "y"]}
  """
  @spec parse(String.t()) :: t()
  def parse(text) do
    for line <- String.split(text, "\n", trim: true), not String.starts_with?(line, "#") do
      [path, name, count] = String.split(line, " ")
      {path, List.duplicate(name, String.to_integer(count))}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {path, names} -> {path, Enum.concat(names)} end)
  end

  @doc """
  What `found` has more of than `known` (`{path, :new, name}`), and what it
  has less of (`{path, :gone, name}`).
  """
  @spec compare(t(), t()) :: [{String.t(), :new | :gone, String.t()}]
  def compare(found, known) do
    for path <- Enum.sort(Map.keys(Map.merge(found, known))),
        {kind, names} <- [
          new: Map.get(found, path, []) -- Map.get(known, path, []),
          gone: Map.get(known, path, []) -- Map.get(found, path, [])
        ],
        name <- Enum.uniq(names),
        do: {path, kind, name}
  end
end
