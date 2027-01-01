# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Coded do
  @moduledoc """
  Which fields of numbers and texts hold a status: those that code gives at least two fixed
  texts, or numbers and texts of the constants of an enum, such as

      order.setStatus(Status.PAID.getCode());
      void setStatus(int status) { this.status = status; }

  An amount or a name is given what a user enters, or one fixed value, also where it has a
  default. The values are followed from where the code names them through parameters to the
  fields. The work grows with the calls: each place passes on a few values, each once.
  """

  alias SdmapLifecycle.Model
  alias SdmapReach.Origins
  alias SdmapSdk.Element

  @most 33
  # How far a value is followed within one function.
  @deep 4

  @typedoc "A fixed text, or what a constant of a class gives: its class, the field or method, its name."
  @type value :: {:text, String.t()} | {String.t(), String.t(), String.t()}

  @doc """
  For each of the `fields` that hold a status, the names of its values: by number or text the
  constants that stand for it.
  """
  @spec names([Element.t()], Model.held(), %{String.t() => map()}, %{
          Model.field() => Model.field()
        }) ::
          %{Model.field() => %{String.t() => [String.t()]}}
  def names(_elements, _held, _callees, fields) when fields == %{}, do: %{}

  def names(elements, held, callees, fields) do
    passed =
      for %{type: "function", attributes: %{"control_flow" => %{"nodes" => nodes}}} = e <-
            elements,
          at = %{id: e.id, held: held, nodes: nodes |> Enum.with_index(&{&2, &1}) |> Map.new()},
          {to, value} <- given(nodes, Map.get(callees, e.id, %{}), fields),
          from <- all_origins(value, at, @deep),
          do: {from, to}

    before = passed |> Enum.group_by(&elem(&1, 1), fn {{from, _key}, _to} -> from end)
    leading = Origins.leading(for({_, field} <- fields, uniq: true, do: {:field, field}), before)
    passed = for {_, to} = step <- passed, is_map_key(leading, to), uniq: true, do: step

    next =
      Enum.group_by(passed, fn {{from, _}, _} -> from end, fn {{_, key}, to} -> {key, to} end)

    found =
      for {{:value, value}, steps} <- Enum.sort(next), {key, to} <- steps, reduce: %{} do
        found -> spread(to, keyed(value, key), next, found)
      end

    for {{:field, field}, values} <- found,
        # A constant itself is no number or text.
        values = Enum.reject(values, &match?({:constant, _, _}, &1)),
        status?(values),
        into: %{},
        do: {field, constants(values, held)}
  end

  # A field that also gets texts that the code does not name is a name or a comment.
  defp status?(values) do
    {texts, others} = Enum.split_with(values, &(&1 == :any or elem(&1, 0) == :text))
    match?([_, _ | _], if(:any in texts, do: others, else: values))
  end

  # What the code gives to parameters and fields, by these.
  defp given(nodes, callees, fields) do
    Enum.flat_map(nodes, fn
      %{"kind" => "write", "class" => class, "field" => name} = node ->
        for field <- List.wrap(fields[{class, name}]), do: {{:field, field}, node["value"]}

      %{"kind" => kind, "method" => method} = node when kind in ["call", "create"] ->
        on = if node["on"], do: [{node["on"], :this}], else: []
        from = on ++ Enum.with_index(node["from"] || [])
        for callee <- List.wrap(callees[method]), {value, i} <- from, do: {{callee, i}, value}

      _ ->
        []
    end)
  end

  # Any value, where the code does not tell.
  defp all_origins(value, at, deep) do
    case origins(value, at, deep) do
      [] -> if match?(%{"constant" => _}, value), do: [], else: [{{:value, :any}, nil}]
      origins -> origins
    end
  end

  # Where a value comes from, and which field or method of that gives it.
  defp origins(_value, _at, 0), do: []
  defp origins(%{"parameter" => i}, at, _deep), do: [{{at.id, i}, nil}]
  defp origins(%{"this" => true}, at, _deep), do: [{{at.id, :this}, nil}]
  defp origins(%{"static" => constant}, at, _deep), do: named(constant, at.held)

  defp origins(%{"constant" => <<?", _::binary>> = text}, _at, _deep),
    do: [{{:value, {:text, text}}, nil}]

  defp origins(%{"field" => name, "of" => of}, at, deep), do: of(of, name, at, deep)

  defp origins(%{"one_of" => values}, at, deep),
    do: Enum.flat_map(values, &all_origins(&1, at, deep - 1))

  defp origins(%{"node" => i}, at, deep) do
    case at.nodes[i] do
      %{"same_as" => value} ->
        origins(value, at, deep - 1)

      %{"kind" => "read", "field" => name, "of" => of} ->
        of(of, name, at, deep)

      %{"kind" => "call", "method" => method, "on" => on} = node
      when not is_map_key(node, "from") ->
        with [_, name] <- String.split(method, "#", parts: 2),
             [name, _] <- String.split(name, ")", parts: 2),
             do: of(on, name <> ")", at, deep)

      _ ->
        []
    end
  end

  defp origins(_value, _at, _deep), do: []

  defp of(value, name, at, deep),
    do: for({from, nil} <- origins(value, at, deep - 1), do: {from, name})

  defp named(constant, held) do
    class = Model.class_of(constant)
    if is_map_key(held, class), do: [{{:value, {:constant, class, constant}}, nil}], else: []
  end

  defp keyed(value, key) when key == nil or value == :any, do: value
  defp keyed({:constant, class, constant}, key), do: {class, key, constant}
  defp keyed(_value, _key), do: nil

  defp spread(_to, nil, _next, found), do: found

  defp spread(to, value, next, found) do
    known = Map.get(found, to, [])

    if value in known or length(known) >= @most do
      found
    else
      for {key, further} <- Map.get(next, to, []), reduce: Map.put(found, to, [value | known]) do
        found -> spread(further, keyed(value, key), next, found)
      end
    end
  end

  defp constants(values, held) do
    for({class, key, _} <- values, uniq: true, do: {class, key})
    |> Enum.flat_map(fn {class, key} ->
      for {constant, %{^key => %{"constant" => text}}} <- Map.get(held, class, []),
          do: {text, constant}
    end)
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {text, constants} -> {text, Enum.sort(constants)} end)
  end
end
