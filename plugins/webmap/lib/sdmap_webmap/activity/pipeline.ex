# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Pipeline do
  @moduledoc """
  Pipelines in a method's activity: the steps `chain` of the specification
  in plain words.

  What a chain does is read from the map alone (`does`, `elements`, `type`,
  … of its operators). The words for it (`keep if` for `keep_if`) come from
  one fixed table; an operator that the map says nothing about keeps its
  own name.
  """

  @words %{
    "also_each" => "also, for each",
    "also_on_error" => "also, on error",
    "also_when_done" => "also, when done",
    "batch" => "group into batches",
    "call_and_wait" => "call and wait",
    "call_and_wait_at_once" => "call and wait, several at once",
    "call_and_wait_for_many" => "call and wait for many",
    "call_and_wait_in_order" => "call and wait, one after another",
    "check_all" => "check if all",
    "check_any" => "check if any",
    "check_none" => "check if none",
    "collect" => "collect",
    "collect_list" => "collect into a list",
    "collect_map" => "collect into a map",
    "collect_set" => "collect into a set",
    "combine" => "combine with",
    "count" => "count",
    "drop_duplicates" => "drop duplicates",
    "expand" => "expand each into many with",
    "for_each" => "for each, do",
    "give_up_after" => "give up after a time",
    "group_by" => "group by",
    "if_none" => "if none, use",
    "if_none_instead" => "if none, use instead",
    "join_text" => "join into one text",
    "keep_if" => "keep if",
    "on_error_instead" => "on error, instead",
    "on_error_return" => "on error, return",
    "on_error_turn_into" => "on error, turn into",
    "remove_if" => "remove if",
    "retry" => "retry",
    "skip_first" => "skip the first",
    "sort" => "sort",
    "sort_by" => "sort by",
    "start" => "start",
    "start_and_wait" => "start and wait",
    "take_any" => "take any",
    "take_first" => "take the first",
    "take_largest" => "take the largest by",
    "take_smallest" => "take the smallest by",
    "transform" => "transform with",
    "when_done" => "when all are done",
    "when_done_return" => "when done, return"
  }

  @on_error ~w(also_on_error on_error_instead on_error_return on_error_turn_into)

  @doc """
  The parts of a chain that are drawn as one pipeline each. A node among
  the arguments of an operator that is `drawn?` on its own, such as a call
  of another bean, ends the pipeline before it, and the operator starts
  the next one.
  """
  @spec parts(map(), (non_neg_integer() -> boolean())) :: [map()]
  def parts(%{"operators" => operators} = chain, drawn?) do
    of_operators = Enum.flat_map(operators, &[&1["node"] | arguments(&1)])
    first = %{chain | "nodes" => chain["nodes"] -- of_operators, "operators" => []}

    {parts, last} =
      Enum.reduce(operators, {[], first}, fn operator, {parts, part} ->
        case after_drawn(arguments(operator), drawn?) do
          :all -> {parts, add(part, operator)}
          rest -> {[part | parts], part |> next() |> add(%{operator | "nodes" => rest})}
        end
      end)

    [last | parts] |> Enum.reject(&(&1["operators"] == [])) |> Enum.reverse()
  end

  defp arguments(operator), do: Map.get(operator, "nodes", [])

  defp after_drawn(nodes, drawn?) do
    case nodes |> Enum.reverse() |> Enum.split_while(&(not drawn?.(&1))) do
      {_all, []} -> :all
      {rest, _} -> Enum.reverse(rest)
    end
  end

  defp add(part, operator) do
    %{
      part
      | "nodes" => part["nodes"] ++ arguments(operator) ++ [operator["node"]],
        "operators" => part["operators"] ++ [operator]
    }
  end

  # What goes on after a part: the elements that its last operator gives.
  defp next(part) do
    given = List.last(part["operators"], part)

    part
    |> Map.delete("type")
    |> Map.merge(if given["elements"], do: Map.take(given, ["elements", "type"]), else: %{})
    |> Map.merge(%{"nodes" => [], "operators" => []})
  end

  @doc """
  What an operator does, in plain words, with the constants it is given
  (`limit`, `error`) in their place; `nil` if the map does not say.
  """
  @spec label(map()) :: String.t() | nil
  def label(%{"does" => "if_none_instead", "fails" => true}), do: "if none, fail with"

  def label(%{"does" => "if_none", "elements" => "none"}), do: "if none, do"

  def label(%{"does" => "call_and_wait_at_once", "limit" => n}),
    do: "call and wait, up to #{n} at once"

  def label(%{"does" => "batch", "limit" => n}), do: "group into batches of #{n}"

  def label(%{"does" => does, "limit" => n}) when does in ["take_first", "skip_first"],
    do: "#{@words[does]} #{n}"

  def label(%{"does" => "on_error" <> _ = does, "error" => error}),
    do: String.replace(@words[does], "error", error, global: false)

  def label(operator), do: @words[operator["does"]]

  @doc "The style of an operator: `err` for errors, `code` for one without words."
  @spec style(map()) :: String.t() | nil
  def style(operator) do
    cond do
      operator["fails"] == true or operator["does"] in @on_error -> "err"
      label(operator) == nil -> "code"
      true -> nil
    end
  end

  @doc """
  The headline of a chain whose elements have the type `type`, as it is
  shown.
  """
  @spec header(map(), String.t() | nil) :: String.t()
  def header(%{"elements" => "many"} = chain, type),
    do:
      "↻ for each " <> (type || "element") <> if(chain["later"], do: ", as it arrives", else: "")

  def header(%{"elements" => elements} = chain, type) do
    "one " <>
      (type || "element") <>
      if(elements == "optional", do: " or none", else: "") <>
      if(chain["later"], do: ", later", else: "")
  end

  @doc """
  What goes into a chain or comes out of an operator: the type `type`, as
  it is shown, with how many there are (`Order [*]`, `Order [0..1]`).
  """
  @spec data(map(), String.t() | nil) :: String.t()
  def data(%{"elements" => "none"}, _type), do: "no result"
  def data(_step, nil), do: "…"
  def data(%{"elements" => "many"}, type), do: type <> " [*]"
  def data(%{"elements" => "optional"}, type), do: type <> " [0..1]"
  def data(%{"elements" => "one"}, type), do: type <> " [1]"
  def data(_step, type), do: type
end
