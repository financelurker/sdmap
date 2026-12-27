# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Appends do
  @moduledoc """
  Finds lists that grow at their end in a loop.

  `list ++ more` copies `list`, so a loop that does this for each of N
  elements copies about N * N / 2 of them. Add to the front and reverse at
  the end, or collect with `Enum.flat_map/2` or `Enum.group_by/3`. The check
  finds `v ++ more` where

    * `v` is in the accumulator of a function given to `Enum.reduce/3` and
      its like, or of `for` with `:reduce`;
    * `v` is in a parameter of a function that calls itself with `v ++ more`
      in its place;
    * a map is updated with `&(&1 ++ more)`.

  It does not know how long a list gets. `priv/appends.txt` lists where it
  stays short, by file, variable and how often (see `SdmapTools.Known`).
  """

  @known_file Path.expand("../../priv/appends.txt", __DIR__)
  @external_resource @known_file
  @known @known_file |> File.read!() |> SdmapTools.Known.parse()

  @loops ~w(reduce reduce_while map_reduce flat_map_reduce scan foldl foldr chunk_while transform)a

  @doc "What the code still holds, by file."
  @spec known() :: SdmapTools.Known.t()
  def known, do: @known

  @doc """
  The variables that grow at their end in a loop, sorted.

      iex> SdmapTools.Appends.names("Enum.reduce(xs, [], fn x, acc -> acc ++ [x] end)")
      ["acc"]
      iex> SdmapTools.Appends.names("Enum.reduce(xs, [], fn x, acc -> [x] ++ acc end)")
      []
  """
  @spec names(String.t()) :: [String.t()]
  def names(code) do
    code
    |> Code.string_to_quoted!()
    |> collect(&in_loop/1)
    |> Enum.uniq()
    |> Enum.map(fn {_at, name} -> name end)
    |> Enum.sort()
  end

  defp in_loop({{:., _, [_, loop]}, _, args}) when loop in @loops,
    do: for({:fn, _, clauses} <- args, found <- clauses(clauses), do: found)

  defp in_loop({{:., _, [_, update]}, _, args}) when update in [:update, :update!],
    do: for({:&, _, [{:++, at, [{:&, _, [1]}, _]}]} <- args, do: {at, "&1"})

  defp in_loop({:for, _, [_ | _] = args}) do
    options =
      for list when is_list(list) <- args, {key, value} <- list, into: %{}, do: {key, value}

    if is_map_key(options, :reduce), do: clauses(options[:do]), else: []
  end

  defp in_loop({kind, _, [head, body]}) when kind in [:def, :defp] do
    {name, _, params} = with {:when, _, [head | _]} <- head, do: head
    params = Enum.reverse(params || [])

    # Compared from the last, as a pipe gives the first argument.
    collect(body, fn
      {^name, _, args} when is_list(args) ->
        for {param, arg} <- Enum.zip(params, Enum.reverse(args)),
            found <- appends(arg, variables(param)),
            do: found

      _ ->
        []
    end)
  end

  defp in_loop(_node), do: []

  # The accumulator is the last parameter.
  defp clauses(clauses) do
    for {:->, _, [params, body]} <- clauses,
        found <- appends(body, variables(List.last(params))),
        do: found
  end

  defp appends(code, variables) do
    collect(code, fn
      {:++, at, [left, _]} ->
        for {name, _, _} <- [first(left)], name in variables, do: {at, "#{name}"}

      _ ->
        []
    end)
  end

  # `a ++ b ++ c` is `a ++ (b ++ c)`, and `(a ++ b) ++ c` copies `a` too.
  defp first({:++, _, [left, _]}), do: first(left)
  defp first(code), do: code

  defp variables(code) do
    collect(code, fn
      {name, _, context} when is_atom(name) and is_atom(context) -> [name]
      _ -> []
    end)
  end

  defp collect(code, find) do
    {_, found} = Macro.prewalk(code, [], &{&1, find.(&1) ++ &2})
    found
  end
end
