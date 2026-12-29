# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Texts do
  @moduledoc """
  What a reference to a named function is in the language of the module
  (`text` of a node, see `control_flow` in the specification), so that
  viewers need not know Erlang or Elixir: as the function is captured,
  `&Repo.save/1`, in Erlang `fun repo:save/1`. The text of what a return
  returns is `SdmapBeam.ControlFlow`'s.
  """

  @typedoc "The language of a module."
  @type language :: :elixir | :erlang

  @doc "The nodes of the control flow of a function, with their texts."
  @spec put([map()], language()) :: [map()]
  def put(nodes, language) do
    Enum.map(nodes, fn node ->
      case node_text(node, language) do
        nil -> node
        text -> Map.put(node, "text", text)
      end
    end)
  end

  defp node_text(%{"lambda" => true, "method" => key}, language) do
    case {String.split(key, "#", parts: 2), language} do
      {[_module, "-" <> _generated], _} -> nil
      {[mod, function], :erlang} -> "fun " <> mod <> ":" <> function
      {[mod, function], :elixir} -> "&" <> last(mod) <> "." <> function
      _ -> nil
    end
  end

  defp node_text(_node, _language), do: nil

  defp last(module), do: module |> String.split(".") |> List.last()
end
