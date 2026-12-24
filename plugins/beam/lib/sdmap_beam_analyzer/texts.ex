# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Texts do
  @moduledoc """
  What a node of a control flow is in the language of the module
  (`text` of a node, see `control_flow` in the specification), so that
  viewers need not know Erlang or Elixir.

  A return has the text of its value, in the notation of the conditions
  that `SdmapBeam.ControlFlow` writes: the function's argument as it came
  in (`arg1`, Erlang `Arg1`), a constant as the language writes it
  (`:ok`, `42`, `"always"`), a field (`arg1.name`, Erlang
  `maps:get(name, Arg1)`), a tuple (`{:ok, …}`, with `…` for a value
  without text), or the result of a call, without its arguments: `read(…)`
  for a function of the same module, `Path.expand(…)` for one of another
  (the last part of an alias), `:lists.reverse(…)` for an Erlang module,
  and in Erlang `lists:reverse(…)`. Any other value keeps the text that
  `SdmapBeam.ControlFlow` gives it (`arg1.color == "always"`), if any.

  A reference to a named function has it as the function is captured:
  `&Repo.save/1`, in Erlang `fun repo:save/1`.
  """

  @typedoc "The language of a module."
  @type language :: :elixir | :erlang

  @doc "The nodes of the control flow of a function of `module`, with their texts."
  @spec put([map()], language(), String.t()) :: [map()]
  def put(nodes, language, module) do
    numbered = List.to_tuple(nodes)

    Enum.map(nodes, fn node ->
      case node_text(node, numbered, language, module) do
        nil -> node
        text -> Map.put(node, "text", text)
      end
    end)
  end

  defp node_text(%{"kind" => "return"} = node, nodes, language, module),
    do: text(node["value"], nodes, language, module)

  defp node_text(%{"lambda" => true, "method" => key}, _nodes, language, _module) do
    case {String.split(key, "#", parts: 2), language} do
      {[_module, "-" <> _generated], _} -> nil
      {[mod, function], :erlang} -> "fun " <> mod <> ":" <> function
      {[mod, function], :elixir} -> "&" <> last(mod) <> "." <> function
      _ -> nil
    end
  end

  defp node_text(_node, _nodes, _language, _module), do: nil

  defp text(%{"parameter" => p}, _nodes, :erlang, _module) when is_integer(p), do: "Arg#{p + 1}"
  defp text(%{"parameter" => p}, _nodes, _language, _module) when is_integer(p), do: "arg#{p + 1}"
  defp text(%{"constant" => c}, _nodes, _language, _module) when is_binary(c), do: c

  defp text(%{"field" => f, "of" => of}, nodes, language, module) when is_binary(f) do
    case {text(of, nodes, language, module), language} do
      {nil, _} -> nil
      {of, :erlang} -> "maps:get(#{f}, #{of})"
      {of, :elixir} -> of <> "." <> f
    end
  end

  defp text(%{"tuple" => values}, nodes, language, module) when is_list(values),
    do: "{" <> Enum.map_join(values, ", ", &(text(&1, nodes, language, module) || "…")) <> "}"

  defp text(%{"node" => n}, nodes, language, module)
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

  defp text(_value, _nodes, _language, _module), do: nil

  defp call(key, language, module) do
    with [mod, function] <- String.split(key, "#", parts: 2),
         [_, name, arity] <- Regex.run(~r{\A(.+)/(\d+)\z}, function),
         true <- name =~ ~r/\A[a-z_][a-zA-Z0-9_@]*[?!]?\z/ do
      args = if arity == "0", do: "()", else: "(…)"

      cond do
        mod == module -> name <> args
        language == :erlang -> mod <> ":" <> name <> args
        mod =~ ~r/\A[A-Z]/ -> last(mod) <> "." <> name <> args
        true -> ":" <> mod <> "." <> name <> args
      end
    else
      _ -> nil
    end
  end

  defp last(module), do: module |> String.split(".") |> List.last()
end
