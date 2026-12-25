# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Classes do
  @moduledoc """
  The classes of Java code and their methods, as the `jar` analyzer found
  them, with their super types.
  """

  alias SdmapSdk.Element

  @typedoc """
  The classes by name (`types`) and their methods, sorted by key, by the
  id of their class (`methods_of`). An analyzer's own index with these two
  keys will do.
  """
  @type t :: %{
          :types => %{String.t() => Element.t()},
          :methods_of => %{SdmapSpec.Id.t() => [Element.t()]},
          optional(atom()) => term()
        }

  @doc """
  The class and its super types that `types` has, each once: the class, then its interfaces (each followed
  by its own super types), then its super class (followed by its own).
  Other types are left out, and so are their super types.
  """
  @spec hierarchy(t(), Element.t()) :: [Element.t()]
  def hierarchy(java, class) do
    {list, _seen} = visit(java, class, {[], %{}})
    Enum.reverse(list)
  end

  defp visit(java, class, {acc, seen}) do
    if Map.has_key?(seen, class.key) do
      {acc, seen}
    else
      parents =
        Map.get(class.attributes, "interfaces", []) ++ List.wrap(class.attributes["super"])

      parents
      |> Enum.map(&java.types[&1])
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce({[class | acc], Map.put(seen, class.key, true)}, &visit(java, &1, &2))
    end
  end

  @doc "The method's name and descriptor, which identify it within its class hierarchy."
  @spec signature(Element.t()) :: String.t()
  def signature(method), do: method.key |> String.split("#", parts: 2) |> List.last()

  @doc "The methods of a class, sorted by key."
  @spec methods(t(), Element.t()) :: [Element.t()]
  def methods(java, class), do: Map.get(java.methods_of, class.id, [])

  @doc "The method with the key `Class#name(descriptor)`, or `nil` if the map has none."
  @spec method(t(), String.t()) :: Element.t() | nil
  def method(java, key) do
    with [class_key, _] <- String.split(key, "#", parts: 2),
         %Element{} = class <- java.types[class_key] do
      Enum.find(methods(java, class), &(&1.key == key))
    else
      _ -> nil
    end
  end
end
