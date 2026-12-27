# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Fields do
  @moduledoc """
  Which field a read means where a class declares one of the same name as a
  class above it: `Base b = new Order(); b.port` reads the `port` of `Base`,
  the declared type of `b`, although `Order` has its own.
  """

  alias SdmapJavaArchive.ClassFile

  @doc """
  The classes with the `"in"` of the field values in their control flows
  only where the field cannot be told without it, as the class that
  declares it: where a class below that one declares the name too, or, for
  a field of `this`, where the class of the method sees another field
  (`super.port`).
  """
  @spec mark([ClassFile.t()]) :: [ClassFile.t()]
  def mark(classes) do
    ctx = %{
      supers: Map.new(classes, &{&1.name, &1.super}),
      fields: for(c <- classes, f <- c.fields, into: MapSet.new(), do: {c.name, f.name})
    }

    hidden =
      for {class, name} <- ctx.fields,
          above = declarer(ctx.supers[class], name, ctx),
          above != nil,
          into: MapSet.new(),
          do: {above, name}

    ctx = Map.put(ctx, :hidden, hidden)

    for class <- classes,
        do: %{class | methods: Enum.map(class.methods, &marked(&1, class.name, ctx))}
  end

  defp marked(%{control_flow: %{"nodes" => _} = flow} = method, class, ctx) do
    flow =
      for key <- ["nodes", "edges", "static_writes", "thrown"],
          is_map_key(flow, key),
          reduce: flow do
        flow -> %{flow | key => for(at <- flow[key], do: uses(at, class, ctx))}
      end

    %{method | control_flow: flow}
  end

  defp marked(method, _class, _ctx), do: method

  # A node, an edge, or a store or `throw`, with its values.
  defp uses(at, class, ctx) do
    for key <- ["on", "of", "from", "value", "same_as", "throws_if", "when"],
        is_map_key(at, key),
        reduce: at do
      at -> %{at | key => value(at[key], class, ctx)}
    end
  end

  defp value(%{"field" => name, "of" => of, "in" => named} = value, class, ctx) do
    declarer = declarer(named, name, ctx)
    value = if of == %{"this" => true}, do: value, else: %{value | "of" => value(of, class, ctx)}

    if MapSet.member?(ctx.hidden, {declarer, name}) and
         (of != %{"this" => true} or declarer(class, name, ctx) != declarer),
       do: %{value | "in" => declarer},
       else: Map.delete(value, "in")
  end

  # Those of one field that the code names by several classes are the same.
  defp value(%{"one_of" => values} = value, class, ctx) do
    case values |> value(class, ctx) |> Enum.uniq() do
      [one] -> one
      several -> %{value | "one_of" => several}
    end
  end

  defp value(%{"tests" => tested} = asked, class, ctx),
    do: %{asked | "tests" => value(tested, class, ctx)}

  defp value(%{"computed" => values} = value, class, ctx),
    do: %{value | "computed" => value(values, class, ctx)}

  defp value(values, class, ctx) when is_list(values),
    do: Enum.map(values, &value(&1, class, ctx))

  defp value(value, _class, _ctx), do: value

  # The nearest class, from `class` up, that declares the field.
  defp declarer(class, name, ctx, depth \\ 0)
  defp declarer(_class, _name, _ctx, depth) when depth > 64, do: nil

  defp declarer(class, name, ctx, depth) do
    cond do
      MapSet.member?(ctx.fields, {class, name}) -> class
      super = ctx.supers[class] -> declarer(super, name, ctx, depth + 1)
      true -> nil
    end
  end
end
