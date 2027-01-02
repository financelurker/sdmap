# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Source.ErlangType do
  @moduledoc """
  Parameters, specifications and types in the forms that Erlang's grammar
  makes of the tokens of `SdmapBeam.Source.ErlangTokens`.

  Types are written as in the source, with the type of a variable that
  `when` declares in its place.
  """

  alias SdmapBeam.Source

  @typedoc "A specification, as `SdmapBeam.Source.ElixirType` has it."
  @type spec :: Source.ElixirType.spec()

  @doc """
  The name of a parameter whose tokens are given: that of a variable, alone
  or beside a pattern (`#order{} = Order`), or `nil`. Where a macro keeps the
  grammar from reading the pattern, a variable before or after it counts.
  """
  @spec name([tuple()]) :: String.t() | nil
  def name(tokens) do
    case :erl_parse.parse_exprs(tokens ++ [{:dot, 1}]) do
      {:ok, [pattern]} -> pattern_name(pattern)
      _ -> beside(tokens)
    end
  catch
    _, _ -> beside(tokens)
  end

  defp beside([{:var, _, name}, {:=, _} | _]) when is_binary(name), do: name

  defp beside(tokens) do
    case Enum.take(tokens, -2) do
      [{:=, _}, {:var, _, name}] when is_binary(name) -> name
      _ -> nil
    end
  end

  defp pattern_name({:var, _, name}) when is_binary(name), do: name
  defp pattern_name({:match, _, left, right}), do: pattern_name(right) || pattern_name(left)
  defp pattern_name(_pattern), do: nil

  @doc "One clause of a specification, without the function's name."
  @spec spec(tuple()) :: spec() | nil
  def spec({:type, _, :bounded_fun, [fun, constraints]}) do
    variables =
      for {:type, _, :constraint, [_, [{:var, _, name}, type]]} <- constraints,
          into: %{},
          do: {name, type}

    spec(fun, Source.variables(variables, &type/2))
  end

  def spec(fun), do: spec(fun, %{})

  defp spec({:type, _, :fun, [{:type, _, :product, parameters}, returns]}, variables) do
    {names, types} = parameters |> Enum.map(&parameter(&1, variables)) |> Enum.unzip()
    %{name: "", names: names, parameters: types, returns: type(returns, variables)}
  end

  defp spec(_other, _variables), do: nil

  defp parameter({:ann_type, _, [{:var, _, name}, type]}, variables) when is_binary(name),
    do: {name, type(type, variables)}

  defp parameter({:var, _, name} = type, variables) when is_map_key(variables, name),
    do: {name, type(type, variables)}

  defp parameter(type, variables), do: {nil, type(type, variables)}

  @doc "A field of a record."
  @spec field(tuple()) :: Source.field()
  def field({:typed_record_field, field, type}), do: %{field(field) | type: type(type, %{})}
  def field({:record_field, _, {:atom, _, name}}), do: field_named(name)
  def field({:record_field, _, {:atom, _, name}, _default}), do: field_named(name)

  defp field_named(name), do: %{name: to_string(name), type: nil, required: false}

  @doc "A type as text, given the types of the variables."
  @spec type(tuple(), Source.variables()) :: String.t()
  def type(type, variables), do: Source.in_full(&text(type, &1), variables)

  defp text({:ann_type, _, [{:var, _, name}, type]}, variables),
    do: ["#{name} :: ", text(type, variables)]

  defp text({:paren_type, _, [type]}, variables), do: ["(", text(type, variables), ")"]

  defp text({:var, _, name}, variables) do
    variables.(name) || to_string(name)
  end

  defp text({:atom, _, name}, _variables), do: atom(name)
  defp text({:integer, _, value}, _variables), do: Integer.to_string(value)
  defp text({:char, _, _}, _variables), do: "$…"
  defp text({:op, _, op, value}, variables), do: ["#{op}", text(value, variables)]

  defp text({:op, _, op, left, right}, variables),
    do: [text(left, variables), " #{op} ", text(right, variables)]

  defp text({:remote_type, _, [module, {:atom, _, name}, args]}, variables),
    do: [text(module, variables), ":", call(name, args, variables)]

  defp text({:user_type, _, name, args}, variables), do: call(name, args, variables)

  defp text({:type, _, :union, types}, variables),
    do: types |> Enum.map(&text(&1, variables)) |> Enum.intersperse(" | ")

  defp text({:type, _, nil, []}, _variables), do: "[]"
  defp text({:type, _, :list, [type]}, variables), do: ["[", text(type, variables), "]"]

  defp text({:type, _, :nonempty_list, [type]}, variables),
    do: ["[", text(type, variables), ", ...]"]

  defp text({:type, _, :tuple, types}, variables) when is_list(types),
    do: ["{", list(types, variables), "}"]

  defp text({:type, _, :map, fields}, variables) when is_list(fields),
    do: ["\#{", list(fields, variables), "}"]

  defp text({:type, _, :map_field_assoc, [key, value]}, variables),
    do: [text(key, variables), " => ", text(value, variables)]

  defp text({:type, _, :map_field_exact, [key, value]}, variables),
    do: [text(key, variables), " := ", text(value, variables)]

  defp text({:type, _, :record, [{:atom, _, name} | fields]}, variables),
    do: ["##{atom(name)}{", list(fields, variables), "}"]

  defp text({:type, _, :field_type, [{:atom, _, name}, type]}, variables),
    do: [atom(name), " :: ", text(type, variables)]

  defp text({:type, _, :range, [first, last]}, variables),
    do: [text(first, variables), "..", text(last, variables)]

  defp text({:type, _, :fun, []}, _variables), do: "fun()"

  defp text({:type, _, :fun, [{:type, _, :any}, result]}, variables),
    do: ["fun((...) -> ", text(result, variables), ")"]

  defp text({:type, _, :fun, [{:type, _, :product, args}, result]}, variables),
    do: ["fun((", list(args, variables), ") -> ", text(result, variables), ")"]

  defp text({:type, _, :binary, [size, unit]}, _variables) do
    parts =
      for {text, {:integer, _, n}} <- [{"_:", size}, {"_:_*", unit}], n > 0, do: [text, "#{n}"]

    ["<<", Enum.intersperse(parts, ", "), ">>"]
  end

  defp text({:type, _, name, args}, variables), do: call(name, args, variables)
  defp text(_other, _variables), do: "…"

  defp call(name, args, variables) when is_list(args),
    do: [atom(name), "(", list(args, variables), ")"]

  defp call(name, _any, _variables), do: [atom(name), "()"]

  defp list(types, variables),
    do: types |> Enum.map(&text(&1, variables)) |> Enum.intersperse(", ")

  defp atom(name) do
    name = to_string(name)

    if name =~ ~r/\A(?:\?{1,2}[\p{L}_]|\p{Ll})[\p{L}\p{N}_@]*\z/u,
      do: name,
      else: "'" <> String.replace(name, "'", "\\'") <> "'"
  end
end
