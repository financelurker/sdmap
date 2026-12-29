# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Gaps do
  @moduledoc """
  What the analysis reports about an element, mostly what the map does not know
  of it, in words: its attribute `diagnostics` (see the specification) as every
  output shows it.
  """

  alias SdmapSdk.Element

  @doc """
  The gaps of an element, in the order of its diagnostics; those that differ
  only in the line are one.

      iex> gap = %{"code" => "unresolved_sql", "detail" => "the SQL is not known"}
      iex> gaps = [Map.put(gap, "line", 4), Map.put(gap, "line", 9), %{"code" => "limit_exceeded"}]
      iex> SdmapUml.Gaps.texts(%{attributes: %{"diagnostics" => gaps}})
      ["lines 4, 9: the SQL is not known", "limit exceeded"]
  """
  @spec texts(Element.t() | %{attributes: map()}) :: [String.t()]
  def texts(%{attributes: %{"diagnostics" => [_ | _] = diagnostics}}) do
    lines = Enum.group_by(diagnostics, &what/1, & &1["line"])
    for what <- diagnostics |> Enum.map(&what/1) |> Enum.uniq(), do: text(what, lines[what])
  end

  def texts(_element), do: []

  @doc """
  The gaps to tell at each element, by its id: its own; at a class also those
  of its methods, and at a method those of its class, each with the name of the
  one it is of; at a component those of the class it `represents`. Elements
  without any are left out. The links are read once if there is any gap.
  """
  @spec at_elements([Element.t()], [SdmapSdk.Link.t()]) :: %{String.t() => [String.t()]}
  def at_elements(elements, links) do
    own = for e <- elements, texts = texts(e), texts != [], into: %{}, do: {e.id, {e, texts}}
    if own == %{}, do: %{}, else: at_elements(elements, links, own)
  end

  defp at_elements(elements, links, own) do
    inside =
      for({_id, {%{type: "function"} = e, texts}} <- own, do: {e, texts})
      |> Enum.group_by(fn {e, _texts} -> e.parent end)
      |> Map.new(fn {class, methods} ->
        methods = Enum.sort_by(methods, fn {e, _texts} -> {e.key, e.id} end)
        {class, Enum.flat_map(methods, &named/1)}
      end)

    all =
      for e <- elements,
          texts = texts(e) ++ Map.get(inside, e.id, []) ++ around(e, own),
          texts != [],
          into: %{},
          do: {e.id, texts}

    for %{type: "represents", from: from, to: to} <- links, is_map_key(all, to), reduce: all do
      all -> Map.update(all, from, all[to], &Enum.uniq(&1 ++ all[to]))
    end
  end

  defp around(%{type: "function", parent: class}, own) when is_map_key(own, class),
    do: named(own[class])

  defp around(_element, _own), do: []

  defp named({e, texts}), do: Enum.map(texts, &"#{hd(String.split(e.name, "("))}: #{&1}")

  defp what(d), do: {d["path"], d["detail"] || String.replace(d["code"], "_", " ")}

  defp text({path, text}, lines) do
    lines = lines |> Enum.reject(&is_nil/1) |> Enum.uniq()
    line = if lines != [], do: "line#{if tl(lines) != [], do: "s"} #{Enum.join(lines, ", ")}"

    [Enum.reject([path, line], &is_nil/1) |> Enum.join(", "), text]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(": ")
  end
end
