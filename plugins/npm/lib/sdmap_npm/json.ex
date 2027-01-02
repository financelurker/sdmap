# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Json do
  @moduledoc """
  Reads the JSON files of a project. `angular.json` and `tsconfig.json` may
  have comments and commas at the end of lists, which JSON does not know,
  so those are read as the JavaScript that they are. Nothing is executed.
  """

  alias SdmapJs.Node

  @doc """
  The object in a file.

      iex> SdmapNpm.Json.object(~s({"a": [1, true]}))
      {:ok, %{"a" => [1, true]}}
      iex> SdmapNpm.Json.object("{\\"a\\": null, /* b */ \\"c\\": [\\"d\\",],} // e")
      {:ok, %{"a" => nil, "c" => ["d"]}}
      iex> SdmapNpm.Json.object("[]")
      {:error, :invalid}
      iex> SdmapNpm.Json.object("{\\"a\\": f()}")
      {:error, :invalid}
  """
  @spec object(binary()) :: {:ok, map()} | {:error, :invalid}
  def object(content) do
    content = String.replace_prefix(content, "\uFEFF", "")

    with {:error, _} <- JSON.decode(content),
         {:error, _} <- relaxed(content) do
      {:error, :invalid}
    else
      {:ok, %{} = object} -> {:ok, object}
      _ -> {:error, :invalid}
    end
  end

  @doc "The value, if it is an object, or else an empty one."
  @spec map(term()) :: map()
  def map(%{} = map), do: map
  def map(_), do: %{}

  @doc "The value, if it is a text."
  @spec text(term()) :: String.t() | nil
  def text(text) when is_binary(text), do: text
  def text(_), do: nil

  defp relaxed(content) do
    limits = [max_bytes: byte_size(content), max_tokens: byte_size(content)]

    with {:ok, node} <- SdmapJs.parse_expression(content, limits) do
      try do
        {:ok, value(node)}
      catch
        :invalid -> {:error, :invalid}
      end
    end
  end

  defp value(%Node{kind: :string, value: text}), do: text
  defp value(%Node{kind: :boolean, value: value}), do: value
  defp value(%Node{kind: :null}), do: nil
  defp value(%Node{kind: :array, children: list}), do: Enum.map(list, &value/1)
  defp value(%Node{kind: :object, children: properties}), do: Map.new(properties, &property/1)

  defp value(%Node{kind: :number, value: text}) do
    case JSON.decode(text) do
      {:ok, number} -> number
      _ -> throw(:invalid)
    end
  end

  defp value(%Node{kind: :unary, value: "-", children: [%Node{kind: :number} = number]}),
    do: -value(number)

  defp value(_), do: throw(:invalid)

  defp property(%Node{
         kind: :property,
         value: :init,
         children: [%Node{kind: :string, value: key}, value]
       }),
       do: {key, value(value)}

  defp property(_), do: throw(:invalid)
end
