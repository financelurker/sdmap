# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Texts do
  @moduledoc """
  Texts that code builds, such as the path of a file, for analyzers: from
  the data flow of a control flow built with texts
  (`SdmapBeam.ControlFlow`), as parts (`t:t/0`), with the parameters of a
  function replaced by what its callers pass (`trace/4`), written as text
  (`render/1`).

  A value may be one of several texts (`one_of`, or a parameter that
  callers pass in different ways): each function gives all of them, at
  most #{64} and one more, so that the caller can tell there are more.
  """

  @typedoc "A part of a text: known text, a parameter of the function, or unknown."
  @type part :: {:text, String.t()} | {:parameter, non_neg_integer()} | :unknown

  @typedoc "A text as its parts."
  @type t :: [part()]

  @typedoc """
  The texts of a call node of the control flow, given a function for the
  texts of a value (such as one of the node's `from`), or nil if the call
  builds no text that is known.
  """
  @type built :: (map(), (term() -> [t()]) -> [t()] | nil)

  @max_texts 64
  @max_parts 64
  @max_depth 8

  @doc "How many texts a value may stand for before the rest is left out."
  @spec max_texts() :: pos_integer()
  def max_texts, do: @max_texts

  @doc """
  The texts a value of the data flow stands for: a text, the parts of a
  binary or chardata built from them (`concat`, `list`), a parameter, one
  of several, or what `built` gives for the call node (in `nodes`) whose
  result it is; anything else is unknown.

      iex> value = %{"concat" => [%{"parameter" => 0}, %{"text" => ".json"}]}
      iex> SdmapBeam.Texts.parts(value, [], fn _node, _parts -> nil end)
      [[{:parameter, 0}, {:text, ".json"}]]
  """
  @spec parts(term(), [map()], built()) :: [t()]
  def parts(value, nodes, built), do: parts(value, List.to_tuple(nodes), built, 0)

  defp parts(_value, _nodes, _built, depth) when depth > @max_depth, do: [[:unknown]]
  defp parts(%{"text" => text}, _nodes, _built, _depth), do: [[{:text, text}]]
  defp parts(%{"parameter" => i}, _nodes, _built, _depth), do: [[{:parameter, i}]]

  defp parts(%{"one_of" => values}, nodes, built, depth) do
    values
    |> Enum.flat_map(&parts(&1, nodes, built, depth + 1))
    |> Enum.uniq()
    |> Enum.take(@max_texts + 1)
  end

  defp parts(%{"concat" => values}, nodes, built, depth),
    do: concat(Enum.map(values, &parts(&1, nodes, built, depth + 1)))

  defp parts(%{"list" => values}, nodes, built, depth),
    do: concat(Enum.map(values, &parts(&1, nodes, built, depth + 1)))

  defp parts(%{"node" => n}, nodes, built, depth) when n < tuple_size(nodes) do
    case built.(elem(nodes, n), &parts(&1, nodes, built, depth + 1)) do
      nil -> [[:unknown]]
      texts -> texts
    end
  end

  defp parts(_value, _nodes, _built, _depth), do: [[:unknown]]

  @doc """
  The texts of several values one after another: each way of combining
  one text of each.

      iex> SdmapBeam.Texts.concat([[[{:text, "a/"}]], [[{:text, "b"}], [:unknown]]])
      [[{:text, "a/b"}], [{:text, "a/"}, :unknown]]
  """
  @spec concat([[t()]]) :: [t()]
  def concat(alternatives) do
    alternatives
    |> Enum.reduce([[]], fn options, acc ->
      for(done <- acc, option <- options, do: join(done, option))
      |> Enum.uniq()
      |> Enum.take(@max_texts + 1)
    end)
  end

  # Two texts one after the other, with adjacent known texts as one and
  # adjacent unknown parts as one, and at most #{@max_parts} parts.
  defp join(done, []), do: done

  defp join(done, [part | rest]) do
    joined =
      case {List.last(done), part} do
        {{:text, a}, {:text, b}} -> List.replace_at(done, -1, {:text, a <> b})
        {:unknown, :unknown} -> done
        _ -> done ++ [part]
      end

    if length(joined) > @max_parts, do: done ++ [:unknown], else: join(joined, rest)
  end

  @doc """
  Replaces the parameters in a text by what the callers of `function`
  pass, up to `depth` levels of callers: one text per way through the
  callers, without repeats, sorted. A parameter that no caller passes, or
  that is still a parameter after `depth` levels, becomes `:unknown`.

  `callers` gives, for a function and a parameter index, each calling
  function with the text it passes there (whose parameters are its own).

      iex> callers = fn
      ...>   :read, 0 -> [{:load, [{:parameter, 0}, {:text, "/sdmap.json"}]}]
      ...>   :load, 0 -> [{:main, [:unknown]}, {:test, [{:text, "test"}]}]
      ...> end
      iex> SdmapBeam.Texts.trace(:read, [{:parameter, 0}], callers, 3)
      [[:unknown, {:text, "/sdmap.json"}], [{:text, "test/sdmap.json"}]]
  """
  @spec trace(f, t(), (f, non_neg_integer() -> [{f, t()}]), non_neg_integer()) :: [t()]
        when f: term()
  def trace(function, text, callers, depth) do
    text
    |> expand(function, callers, depth, MapSet.new([function]))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.take(@max_texts + 1)
  end

  defp expand(text, function, callers, depth, path) do
    Enum.reduce(text, [[]], fn
      {:parameter, i}, acc ->
        options =
          if depth == 0,
            do: [[:unknown]],
            else: caller_texts(function, i, callers, depth, path)

        for(done <- acc, option <- options, do: join(done, option))
        |> Enum.uniq()
        |> Enum.take(@max_texts + 1)

      part, acc ->
        for done <- acc, do: join(done, [part])
    end)
  end

  defp caller_texts(function, index, callers, depth, path) do
    found =
      for {caller, passed} <- callers.(function, index),
          not MapSet.member?(path, caller),
          expanded <- expand(passed, caller, callers, depth - 1, MapSet.put(path, caller)),
          do: expanded

    if found == [], do: [[:unknown]], else: Enum.uniq(found)
  end

  @doc """
  A text as it is written: known parts as they are, `{}` for a part that
  is not known (and for a parameter).

      iex> SdmapBeam.Texts.render([{:text, "/out/"}, :unknown, {:parameter, 1}, {:text, ".csv"}])
      "/out/{}.csv"
  """
  @spec render(t()) :: String.t()
  def render(text) do
    text
    |> Enum.map(fn
      {:text, t} -> t
      _ -> "{}"
    end)
    |> Enum.dedup_by(&(&1 == "{}"))
    |> Enum.join()
  end
end
