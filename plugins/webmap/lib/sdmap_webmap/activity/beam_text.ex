# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.BeamText do
  @moduledoc """
  A value of the data flow of an Erlang or Elixir function (`value` of a
  return, see `control_flow` in the specification) as the function's
  language writes it, in the notation of the conditions that the `beam`
  analyzer writes: the function's argument as it came in (`arg1`, Erlang
  `Arg1`), a constant (`:ok`, `42`, `…` for a literal that may hold a
  secret), a field (`arg1.name`, Erlang `maps:get(name, Arg1)`), a tuple
  (`{:ok, …}`, with `…` for a value without text), or the
  result of a call, without its arguments: `read(…)` for a function of
  the same module, `Path.expand(…)` for one of another (the last part of
  an alias), `:lists.reverse(…)` for an Erlang module, and in Erlang
  `lists:reverse(…)`. Any other value has no text.
  """

  @typedoc "The language of a function."
  @type language :: :elixir | :erlang

  @doc "The language of a function element, or nil if it is neither Erlang nor Elixir."
  @spec language(SdmapSdk.Element.t() | nil) :: language() | nil
  def language(%SdmapSdk.Element{layers: layers}) do
    cond do
      "elixir" in layers -> :elixir
      "erlang" in layers -> :erlang
      true -> nil
    end
  end

  def language(_element), do: nil

  @doc """
  The text of `value` in a function of `module` written in `language`;
  `nodes` are the nodes of its control flow by number.
  """
  @spec text(map() | nil, tuple(), language(), String.t()) :: String.t() | nil
  def text(%{"parameter" => p}, _nodes, :erlang, _module) when is_integer(p), do: "Arg#{p + 1}"
  def text(%{"parameter" => p}, _nodes, _language, _module) when is_integer(p), do: "arg#{p + 1}"
  def text(%{"constant" => c}, _nodes, _language, _module) when is_binary(c), do: c

  def text(%{"field" => f, "of" => of}, nodes, language, module) when is_binary(f) do
    case {text(of, nodes, language, module), language} do
      {nil, _} -> nil
      {of, :erlang} -> "maps:get(#{f}, #{of})"
      {of, :elixir} -> of <> "." <> f
    end
  end

  def text(%{"tuple" => values}, nodes, language, module) when is_list(values),
    do: "{" <> Enum.map_join(values, ", ", &(text(&1, nodes, language, module) || "…")) <> "}"

  def text(%{"node" => n}, nodes, language, module)
      when is_integer(n) and n >= 0 and n < tuple_size(nodes) do
    case elem(nodes, n) do
      %{"kind" => "call", "method" => key} = node when is_binary(key) ->
        if Map.has_key?(node, "lambda") or Map.has_key?(node, "dynamic"),
          do: nil,
          else: call(key, language, module)

      _ ->
        nil
    end
  end

  def text(_value, _nodes, _language, _module), do: nil

  @doc "The module of a function's key (`SdmapCore.Config` of `SdmapCore.Config#load/1`)."
  @spec module(String.t()) :: String.t()
  def module(key), do: key |> String.split("#", parts: 2) |> hd()

  defp call(key, language, module) do
    with [mod, function] <- String.split(key, "#", parts: 2),
         [_, name, arity] <- Regex.run(~r{\A(.+)/(\d+)\z}, function),
         true <- name =~ ~r/\A[a-z_][a-zA-Z0-9_@]*[?!]?\z/ do
      args = if arity == "0", do: "()", else: "(…)"

      cond do
        mod == module -> name <> args
        language == :erlang -> mod <> ":" <> name <> args
        mod =~ ~r/\A[A-Z]/ -> (mod |> String.split(".") |> List.last()) <> "." <> name <> args
        true -> ":" <> mod <> "." <> name <> args
      end
    else
      _ -> nil
    end
  end
end
