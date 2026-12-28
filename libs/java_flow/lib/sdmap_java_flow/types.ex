# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Types do
  @moduledoc """
  What Java code tells about each of its types: super types and sub-types,
  annotations with the inherited ones, and the methods declared; and the
  same about common types of the JDK (`SdmapJavaArchive.Jdk`).
  """

  alias SdmapJavaArchive.Jdk
  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @inherited "java.lang.annotation.Inherited"

  @typedoc """
  A type:

    * `supertypes`: the names of its super types, itself included, sorted
    * `complete`: whether these are all: none is of an unknown library
    * `subtypes`: the names of the types below it, sorted; `nil` for a type
      of the JDK, which others may extend
    * `annotations`: its own, and those of its super classes with
      `"inherited"`: `true`, or `"unknown"` where the code does not have the
      annotation type; none for a type of the JDK
    * `methods`: the methods it declares, by name and parameter types, or
      `nil`
  """
  @type type :: %{
          supertypes: [String.t()],
          complete: boolean(),
          subtypes: [String.t()] | nil,
          annotations: [map()],
          methods: [{String.t(), [String.t()]}] | nil,
          final: boolean(),
          interface: boolean()
        }

  @typedoc "The types of some Java code, by name."
  @opaque t :: %{String.t() => type()}

  @doc "Describes the types of the classes."
  @spec new(Classes.t()) :: t()
  def new(java) do
    above = Map.new(java.types, fn {name, class} -> {name, above(java, class)} end)

    below =
      for {name, {supertypes, _}} <- above, super <- supertypes, super != name, reduce: %{} do
        below -> Map.update(below, super, [name], &[name | &1])
      end

    Map.new(java.types, fn {name, class} ->
      {supertypes, complete} = above[name]
      access = class.attributes["access"] || []

      {name,
       %{
         supertypes: supertypes,
         complete: complete,
         subtypes: below |> Map.get(name, []) |> Enum.sort(),
         annotations: annotations(java, class, %{}),
         methods: methods(java, class),
         final: "final" in access,
         interface: class.attributes["kind"] in ["interface", "annotation"]
       }}
    end)
  end

  @doc "What is known about a type, or `nil`."
  @spec get(t(), String.t()) :: type() | nil
  def get(types, name) do
    with nil <- types[name], %{} = jdk <- Jdk.type(name) do
      Map.merge(jdk, %{complete: true, subtypes: nil, annotations: []})
    end
  end

  @doc "What is known about a type of the map; `nil` for another, also one of the JDK."
  @spec own(t(), String.t()) :: type() | nil
  def own(types, name), do: types[name]

  @doc """
  The methods with code that a call may run: the one it names by `key`
  (`Class#name(descriptor)`) and, if it is `virtual?`, those that classes
  below have instead.
  """
  @spec runs(t(), Classes.t(), String.t(), boolean()) :: [Element.t()]
  def runs(types, java, key, virtual?) do
    [class, signature] = String.split(key, "#", parts: 2)

    below =
      case virtual? && own(types, class) do
        %{subtypes: [_ | _] = names} -> names
        _ -> []
      end

    for name <- [class | below],
        %Element{attributes: %{"control_flow" => _}} = m <- [
          Classes.method(java, name <> "#" <> signature)
        ],
        do: m
  end

  defp above(java, class) do
    names =
      for c <- Classes.hierarchy(java, class),
          name <- [c.key, c.attributes["super"] | c.attributes["interfaces"] || []],
          is_binary(name),
          uniq: true,
          do: name

    outside = for name <- names, not is_map_key(java.types, name), do: Jdk.type(name)

    supertypes = names ++ for %{supertypes: supertypes} <- outside, name <- supertypes, do: name
    {supertypes |> Enum.uniq() |> Enum.sort(), nil not in outside}
  end

  # A class has the annotations of its super class whose type is
  # `@Inherited`, unless it has one of the same type.
  defp annotations(java, class, seen) do
    own = class.attributes["annotations"] || []
    super = java.types[class.attributes["super"]]

    if super == nil or is_map_key(seen, class.key) do
      own
    else
      types = MapSet.new(own, & &1["type"])

      inherited =
        for a <- annotations(java, super, Map.put(seen, class.key, true)),
            a["type"] not in types,
            a = inherited(java, a),
            a != nil,
            do: a

      own ++ inherited
    end
  end

  defp inherited(java, a) do
    case java.types[a["type"]] do
      nil ->
        Map.put_new(a, "inherited", "unknown")

      type ->
        if Enum.any?(type.attributes["annotations"] || [], &(&1["type"] == @inherited)),
          do: Map.put(a, "inherited", true)
    end
  end

  defp methods(java, %Element{} = class) do
    for m <- Classes.methods(java, class) do
      [name, _] = m |> Classes.signature() |> String.split("(", parts: 2)
      {name, m.attributes["parameters"] || []}
    end
  end
end
