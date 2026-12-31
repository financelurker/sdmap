# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.Converters do
  @moduledoc """
  Which attribute converters the persistence provider runs for the objects of an entity.

  A converter is a class that implements `AttributeConverter`. It converts a field that
  names it with `@Convert`, or, with `@Converter(autoApply = true)`, each field of its
  type, also within embedded objects. `disableConversion` and the fields that JPA maps in
  its own way (`@Id`, `@Version`, `@Enumerated`, `@Temporal`, associations) are left out;
  so are the elements of an `@ElementCollection`, which are loaded and stored on their own.
  """

  alias SdmapSdk.Element

  @packages ["jakarta.persistence.", "javax.persistence."]
  @own ~w(Id EmbeddedId Version Enumerated Temporal Transient ElementCollection
          OneToOne OneToMany ManyToOne ManyToMany)
  @boxes %{
    "boolean" => "java.lang.Boolean",
    "byte" => "java.lang.Byte",
    "char" => "java.lang.Character",
    "double" => "java.lang.Double",
    "float" => "java.lang.Float",
    "int" => "java.lang.Integer",
    "long" => "java.lang.Long",
    "short" => "java.lang.Short"
  }

  @typedoc "The converters that apply by themselves, by the type of the fields."
  @type automatic :: %{String.t() => String.t()}

  @doc "The converters among `classes` that apply by themselves."
  @spec automatic(%{String.t() => Element.t()}) :: automatic()
  def automatic(classes) do
    for {key, class} <- classes,
        %{"values" => %{"autoApply" => true}} <- [
          annotation(class.attributes["annotations"], "Converter")
        ],
        interface <- List.wrap(class.attributes["generic_interfaces"]),
        [_, type] <- [
          Regex.run(~r/^[\w.]+\.AttributeConverter<([^<>,]+(?:<.*>)?), [^,]+>$/, interface)
        ],
        into: %{},
        do: {type, key}
  end

  @doc "The converters of the fields of `lineage`, sorted by their class."
  @spec of([Element.t()], automatic(), %{String.t() => Element.t()}) :: [String.t()]
  def of(lineage, automatic, classes) do
    lineage
    |> fields(classes, %{})
    |> Enum.flat_map(&converter(&1, automatic))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The fields of the classes and of the embeddables in them, each class once.
  defp fields([], _classes, _seen), do: []

  defp fields([class | rest], classes, seen) do
    own = if is_map_key(seen, class.key), do: [], else: List.wrap(class.attributes["fields"])

    embedded =
      for %{"type" => type} <- own,
          %Element{} = held <- [classes[type]],
          annotation(held.attributes["annotations"], "Embeddable") != nil,
          do: held

    own ++ fields(embedded ++ rest, classes, Map.put(seen, class.key, true))
  end

  defp converter(field, automatic) do
    case plain?(field) && annotation(field["annotations"], "Convert") do
      false -> []
      %{"values" => %{"disableConversion" => true}} -> []
      %{"values" => %{"converter" => %{"class" => key}}} -> [key]
      _ -> List.wrap(automatic[type(field)])
    end
  end

  defp plain?(field),
    do:
      not Enum.any?(["static", "transient"], &(&1 in List.wrap(field["access"]))) and
        not Enum.any?(@own, &annotation(field["annotations"], &1))

  defp type(field), do: field["generic_type"] || @boxes[field["type"]] || field["type"]

  defp annotation(annotations, simple) do
    Enum.find(List.wrap(annotations), fn
      %{"type" => type} when is_binary(type) -> Enum.any?(@packages, &(type == &1 <> simple))
      _ -> false
    end)
  end
end
