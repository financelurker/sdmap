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
  def texts(%{attributes: attributes}), do: texts_of(Map.get(attributes, "diagnostics", []))

  defp texts_of(diagnostics) do
    lines = Enum.group_by(diagnostics, &what/1, & &1["line"])
    for what <- diagnostics |> Enum.map(&what/1) |> Enum.uniq(), do: text(what, lines[what])
  end

  @typedoc "An element and the name to put before its gaps, if any."
  @type named :: {Element.t(), String.t() | nil}

  @typedoc "A gap in words, or many in one line with each of them."
  @type note :: String.t() | {String.t(), [String.t()]}

  # More libraries than these are only counted in the line for all.
  @max_libraries 20

  @doc """
  The gaps of several elements by weight: first each place where one effect stays
  unknown, such as SQL that the code computes, then in one line the libraries that
  the code calls and whose effects are not known (`library` of a diagnostic), with
  each of these places. Last, in one line too, come the constructs that the analyzers
  leave out (`not_evaluated`). A single such place stands for itself.

      iex> call = fn library -> %{"code" => "external_call", "detail" => "calls it", "library" => library} end
      iex> gaps = [call.("org.b"), call.("org.a"), %{"code" => "unresolved_sql"}]
      iex> SdmapUml.Gaps.brief([{%{attributes: %{"diagnostics" => gaps}}, "Shop.save"}])
      [
        "Shop.save: unresolved sql",
        {"2 libraries with unknown effects: org.a, org.b (2 calls)", ["Shop.save: calls it"]}
      ]

      iex> gaps = for {name, line} <- [{"if: Branch", 4}, {"for: Loop", 2}],
      ...>          do: %{"code" => "not_evaluated", "detail" => name, "path" => "a.ts", "line" => line}
      iex> SdmapUml.Gaps.brief([{%{attributes: %{"diagnostics" => gaps}}, nil}])
      [{"2 constructs that the analysis does not evaluate", ["a.ts, line 4: if: Branch", "a.ts, line 2: for: Loop"]}]
  """
  @spec brief([named() | {%{attributes: map()}, String.t() | nil}]) :: [note()]
  def brief(elements) do
    {calls, others} =
      elements
      |> Enum.map(fn {e, name} -> {Map.get(e.attributes, "diagnostics", []), name} end)
      |> split(& &1["library"])

    {constructs, others} = split(others, &(&1["code"] == "not_evaluated"))

    Enum.flat_map(others, &told/1) ++
      libraries(Enum.flat_map(calls, &elem(&1, 0)), calls) ++
      constructs(Enum.flat_map(constructs, &told/1))
  end

  defp split(named, fun) do
    named
    |> Enum.map(fn {gaps, name} ->
      {these, others} = Enum.split_with(gaps, fun)
      {{these, name}, {others, name}}
    end)
    |> Enum.unzip()
  end

  defp constructs([_, _ | _] = told),
    do: [{"#{length(told)} constructs that the analysis does not evaluate", told}]

  defp constructs(told), do: told

  @doc "All gaps of several elements, each place for itself."
  @spec all([named()]) :: [String.t()]
  def all(elements), do: Enum.flat_map(elements, fn {e, name} -> named(texts(e), name) end)

  defp libraries([], _calls), do: []
  defp libraries([_], calls), do: Enum.flat_map(calls, &told/1)

  defp libraries(places, calls) do
    names = places |> Enum.map(& &1["library"]) |> Enum.uniq() |> Enum.sort()
    {shown, more} = Enum.split(names, @max_libraries)
    more = if more == [], do: [], else: ["#{length(more)} more"]

    text =
      "#{counted(length(names), "library", "libraries")} with unknown effects: " <>
        "#{Enum.join(shown ++ more, ", ")} (#{length(places)} calls)"

    [{text, Enum.flat_map(calls, &told/1)}]
  end

  defp counted(1, one, _many), do: "1 #{one}"
  defp counted(n, _one, many), do: "#{n} #{many}"

  defp told({diagnostics, name}), do: diagnostics |> texts_of() |> named(name)

  defp named(texts, nil), do: texts
  defp named(texts, name), do: Enum.map(texts, &"#{name}: #{&1}")

  @doc """
  The gaps to tell at each element, by its id, as `brief/1` words them: its own; at a
  class also those of its methods, and at a method those of its class, each with the
  name of the one it is of; at a component those of the class it `represents`.
  Elements without any are left out. The links are read once if there is any gap.
  """
  @spec at_elements([Element.t()], [SdmapSdk.Link.t()]) :: %{String.t() => [note()]}
  def at_elements(elements, links) do
    own =
      for %{attributes: %{"diagnostics" => [_ | _]}} = e <- elements, into: %{}, do: {e.id, e}

    if own == %{}, do: %{}, else: at_elements(elements, links, own)
  end

  defp at_elements(elements, links, own) do
    inside =
      for({_id, %{type: "function"} = e} <- own, do: e)
      |> Enum.group_by(& &1.parent)
      |> Map.new(fn {class, methods} ->
        {class, methods |> Enum.sort_by(&{&1.key, &1.id}) |> Enum.map(&{&1, short(&1)})}
      end)

    all =
      for e <- elements,
          found =
            if(is_map_key(own, e.id), do: [{e, nil}], else: []) ++
              Map.get(inside, e.id, []) ++ around(e, own),
          found != [],
          into: %{},
          do: {e.id, found}

    all =
      for %{type: "represents", from: from, to: to} <- links, is_map_key(all, to), reduce: all do
        all -> Map.update(all, from, all[to], &Enum.uniq(&1 ++ all[to]))
      end

    Map.new(all, fn {id, found} -> {id, brief(found)} end)
  end

  defp around(%{type: "function", parent: class}, own) when is_map_key(own, class),
    do: [{own[class], short(own[class])}]

  defp around(_element, _own), do: []

  defp short(e), do: hd(String.split(e.name, "("))

  defp what(d), do: {d["path"], d["detail"] || String.replace(d["code"], "_", " ")}

  defp text({path, text}, lines) do
    lines = lines |> Enum.reject(&is_nil/1) |> Enum.uniq()
    line = if lines != [], do: "line#{if tl(lines) != [], do: "s"} #{Enum.join(lines, ", ")}"

    [Enum.reject([path, line], &is_nil/1) |> Enum.join(", "), text]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(": ")
  end
end
