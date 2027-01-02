# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Source.ElixirType do
  @moduledoc """
  Specifications, types and names of modules in the syntax tree of an
  Elixir file, as `SdmapBeam.Source.ElixirFile` parses it.

  Types are written as in the source, but with the names of modules in full
  (`Shop.Order.t()` for `Order.t()` after `alias Shop.Order`) and with the
  type of a variable that `when` declares in its place.
  """

  alias SdmapBeam.Source

  @typedoc "Where a type is: the module around it and the aliases that hold there."
  @type env :: %{
          :module => String.t() | nil,
          :aliases => %{String.t() => String.t()},
          optional(atom()) => term()
        }

  @typedoc "A specification: the names it gives parameters, their types and the result."
  @type spec :: %{
          name: String.t(),
          names: [String.t() | nil],
          parameters: [String.t()],
          returns: String.t()
        }

  @doc "The name and the parameters of a function's head, or `nil` if only a macro knows its name."
  @spec head(term()) :: {String.t(), [term()]} | nil
  def head({:when, _, [head | _guards]}), do: head(head)
  def head({{:atom, "unquote"}, _, [_]}), do: nil
  def head({{:atom, name}, _, args}) when is_atom(args), do: {name, []}

  # No function has more than 255 parameters.
  def head({{:atom, name}, _, args}) when is_list(args),
    do: if(Enum.count_until(args, 256) < 256, do: {name, args})

  # An operator, such as `def a + b`.
  def head({name, _, args}) when is_atom(name) and is_list(args) and length(args) in 1..3,
    do: {Atom.to_string(name), args}

  def head(_head), do: nil

  @doc "A specification as `@spec` and `@callback` hold it, or `nil`."
  @spec spec(term(), env()) :: spec() | nil
  def spec({:when, _, [spec, variables]}, env) when is_list(variables) do
    # `a: var` says only that `a` is a variable.
    variables =
      for {{:atom, name}, type} <- variables, into: %{} do
        {name,
         if(match?({{:atom, "var"}, _, context} when is_atom(context), type), do: nil, else: type)}
      end

    texts = Source.variables(variables, &type(&1, Map.put(env, :variables, &2)))
    spec(spec, Map.put(env, :variables, texts))
  end

  def spec({:"::", _, [head, returns]}, env) do
    with {name, args} <- head(head) do
      {names, parameters} = args |> Enum.map(&parameter(&1, env)) |> Enum.unzip()
      %{name: name, names: names, parameters: parameters, returns: type(returns, env)}
    end
  end

  def spec(_value, _env), do: nil

  defp parameter({:"::", _, [{{:atom, name}, _, context}, type]}, env) when is_atom(context),
    do: {name, type(type, env)}

  defp parameter({{:atom, name}, _, context} = type, env) when is_atom(context),
    do: {if(is_map_key(variables(env), name), do: name), type(type, env)}

  defp parameter(type, env), do: {nil, type(type, env)}

  defp variables(env), do: Map.get(env, :variables, %{})

  @doc """
  The types of the fields, if a type is that of the module's struct
  (`t :: %__MODULE__{…}`).
  """
  @spec struct_fields(term(), env()) :: %{String.t() => String.t()}
  def struct_fields({:"::", _, [_name, {:%, _, [module, {:%{}, _, fields}]}]}, env) do
    if env.module != nil and module(module, env) == env.module,
      do: for({{:atom, name}, type} <- fields, into: %{}, do: {name, type(type, env)}),
      else: %{}
  end

  def struct_fields(_type, _env), do: %{}

  ## Modules

  @doc "The full name of a module as a file names it, or `nil` if only a macro knows it."
  @spec module(term(), env()) :: String.t() | nil
  def module({{:atom, "__MODULE__"}, _, _}, env), do: env.module
  def module({:atom, "Elixir." <> name}, _env), do: name
  def module({:atom, name}, _env), do: erlang(name)

  def module({:__aliases__, _, [first | rest]}, env) do
    first =
      case first do
        {:atom, "Elixir"} -> ""
        {:atom, name} -> Map.get(env.aliases, name, name)
        _ -> module(first, env)
      end

    rest = for {:atom, name} <- rest, do: name
    if first, do: [first | rest] |> Enum.reject(&(&1 == "")) |> Enum.join(".") |> short_enough()
  end

  def module(_name, _env), do: nil

  @doc false
  # An atom has at most 255 characters, of at most 4 bytes each. Modules in
  # modules and aliases of aliases could make longer names.
  @spec short_enough(String.t()) :: String.t() | nil
  def short_enough(name), do: if(byte_size(name) <= 4 * 255, do: name)

  defp erlang(<<first::utf8, _::binary>> = name) when first in ?A..?Z, do: ":" <> name
  defp erlang(name), do: name

  @doc "The aliases after an `alias` with these arguments."
  @spec aliases([term()], env()) :: %{String.t() => String.t()}
  def aliases([{{:., _, [base, :{}]}, _, names} | _], env) do
    base = module(base, env)

    for {:__aliases__, _, parts} <- names,
        names = for({:atom, name} <- parts, do: name),
        base != nil and names != [],
        into: env.aliases,
        do: {List.last(names), Enum.join([base | names], ".")}
  end

  def aliases([name | options], env) do
    as =
      with [options] when is_list(options) <- options,
           {_, {:__aliases__, _, [{:atom, as}]}} <- List.keyfind(options, {:atom, "as"}, 0),
           do: as,
           else: (_ -> nil)

    case module(name, env) do
      nil -> env.aliases
      full -> Map.put(env.aliases, as || full |> String.split(".") |> List.last(), full)
    end
  end

  def aliases(_args, env), do: env.aliases

  ## Types

  @doc "A type as text."
  @spec type(term(), env()) :: String.t()
  def type(type, env),
    do: Source.in_full(&text(type, Map.put(env, :variable, &1)), variables(env))

  defp text({:"::", _, [{{:atom, name}, _, context}, type]}, env) when is_atom(context),
    do: [name, " :: ", text(type, env)]

  defp text({:|, _, [left, right]}, env), do: [text(left, env), " | ", text(right, env)]
  defp text({:.., _, [first, last]}, env), do: [text(first, env), "..", text(last, env)]
  defp text({:-, _, [number]}, env), do: ["-", text(number, env)]
  defp text({:..., _, _}, _env), do: "..."

  defp text([{:->, _, [args, result]}], env),
    do: ["(", list(args, env, &text/2), " -> ", text(result, env), ")"]

  defp text(items, env) when is_list(items), do: ["[", list(items, env, &item/2), "]"]
  defp text({:{}, _, items}, env), do: ["{", list(items, env, &text/2), "}"]
  defp text({:%{}, _, fields}, env), do: ["%{", list(fields, env, &entry/2), "}"]

  defp text({:%, _, [module, {:%{}, _, fields}]}, env),
    do: ["%", module(module, env) || "…", "{", list(fields, env, &entry/2), "}"]

  defp text({:<<>>, _, parts}, env), do: ["<<", list(parts, env, &segment/2), ">>"]
  defp text({:@, _, [{{:atom, name}, _, _}]}, _env), do: ["@", name]

  defp text({{:., _, [module, {:atom, name}]}, _, args}, env),
    do: [module(module, env) || "…", ".", name, "(", list(args, env, &text/2), ")"]

  defp text({{:atom, "__MODULE__"}, _, _}, env), do: env.module || "__MODULE__"

  # A variable of `when`, without which its own type names it.
  defp text({{:atom, name}, _, context}, env) when is_atom(context) do
    env.variable.(name) || [name, "()"]
  end

  defp text({{:atom, name}, _, args}, env) when is_list(args),
    do: [name, "(", list(args, env, &text/2), ")"]

  defp text({:__aliases__, _, _} = name, env), do: module(name, env) || "…"
  defp text({:atom, name}, _env), do: [":", quoted(name)]
  defp text({left, right}, env), do: ["{", text(left, env), ", ", text(right, env), "}"]
  defp text(value, _env) when is_integer(value) or is_atom(value), do: inspect(value)
  defp text(_other, _env), do: "…"

  defp list(items, env, text), do: items |> Enum.map(&text.(&1, env)) |> Enum.intersperse(", ")

  # An item of a list and a field of a map. Only in a map is a pair
  # without a name a key with its value.
  defp item({{:atom, name}, type}, env), do: [quoted(name), ": ", text(type, env)]
  defp item(type, env), do: text(type, env)

  defp entry({{:atom, name}, type}, env), do: [quoted(name), ": ", text(type, env)]
  defp entry({key, type}, env), do: [text(key, env), " => ", text(type, env)]
  defp entry(type, env), do: text(type, env)

  # A part of a binary, such as `_::8` and `_::_*8`.
  defp segment({:"::", _, [_, size]}, _env), do: "_::" <> size(size)
  defp segment(_part, _env), do: "…"

  defp size({:*, _, [_, unit]}) when is_integer(unit), do: "_*#{unit}"
  defp size(size) when is_integer(size), do: Integer.to_string(size)
  defp size(_size), do: "…"

  defp quoted(name),
    do: if(name =~ ~r/\A[\p{L}_][\p{L}\p{N}_@]*[?!]?\z/u, do: name, else: inspect(name))
end
