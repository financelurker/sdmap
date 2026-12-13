# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Java do
  @moduledoc """
  An index over the Java elements of one artifact, as the `jar` analyzer
  found them, with helpers to read their annotations.

  Annotations are matched by their class name. An annotation class of the
  artifact itself that is annotated with a Spring annotation counts as that
  annotation too (a meta-annotation, such as a custom `@Service`-like
  stereotype), through any number of levels.

  Spring itself is not analyzed, so the meta-annotations of Spring's own
  composed annotations that matter for Spring's view of a class come from a
  fixed table (`spring_meta_annotations/0`): `@AutoConfiguration` and
  `@SpringBootConfiguration` are configurations; JSR-330 `@Named`,
  JSR-250 `@ManagedBean`, `@JsonComponent`, `@JacksonComponent` and
  `@TestComponent` are components.
  """

  alias SdmSdk.Element

  @configuration %{
    "type" => "org.springframework.context.annotation.Configuration",
    "values" => %{}
  }
  @component %{"type" => "org.springframework.stereotype.Component", "values" => %{}}

  @spring_meta %{
    "org.springframework.boot.autoconfigure.AutoConfiguration" => [@configuration],
    "org.springframework.boot.SpringBootConfiguration" => [@configuration],
    "org.springframework.boot.test.context.TestConfiguration" => [@configuration],
    "jakarta.inject.Named" => [@component],
    "javax.inject.Named" => [@component],
    "jakarta.annotation.ManagedBean" => [@component],
    "javax.annotation.ManagedBean" => [@component],
    "org.springframework.boot.jackson.JsonComponent" => [@component],
    "org.springframework.boot.jackson.JacksonComponent" => [@component],
    "org.springframework.boot.test.context.TestComponent" => [@component]
  }

  @enforce_keys [:artifact, :classes, :methods_of, :by_id]
  defstruct [:artifact, :classes, :methods_of, :by_id]

  @type t :: %__MODULE__{
          artifact: Element.t(),
          classes: %{String.t() => Element.t()},
          methods_of: %{SdmSpec.Id.t() => [Element.t()]},
          by_id: %{SdmSpec.Id.t() => Element.t()}
        }

  @doc "Indexes the elements below `artifact`, from the elements of the map."
  @spec index(Element.t(), [Element.t()]) :: t()
  def index(artifact, elements) do
    own = for e <- elements, e.source == artifact.source, do: e
    classes = for e <- own, e.type == "class", into: %{}, do: {e.key, e}

    methods_of =
      own
      |> Enum.filter(&(&1.type == "method"))
      |> Enum.group_by(& &1.parent)
      |> Map.new(fn {parent, methods} -> {parent, Enum.sort_by(methods, & &1.key)} end)

    %__MODULE__{
      artifact: artifact,
      classes: classes,
      methods_of: methods_of,
      by_id: Map.new(own, &{&1.id, &1})
    }
  end

  @doc """
  The table of Spring's own composed annotations and the annotations they
  carry, by class name.
  """
  @spec spring_meta_annotations() :: %{String.t() => [map()]}
  def spring_meta_annotations, do: @spring_meta

  @doc "The classes, sorted by name."
  @spec classes(t()) :: [Element.t()]
  def classes(java), do: java.classes |> Map.values() |> Enum.sort_by(& &1.key)

  @doc """
  The class and its super types that belong to the artifact, each once:
  the class, then its interfaces (each followed by its own super types),
  then its super class (followed by its own). Types outside the artifact
  are left out, and so are their super types.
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
      |> Enum.map(&java.classes[&1])
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce({[class | acc], Map.put(seen, class.key, true)}, &visit(java, &1, &2))
    end
  end

  @doc "The class and its super classes that belong to the artifact, nearest first."
  @spec super_classes(t(), Element.t()) :: [Element.t()]
  def super_classes(java, class), do: super_classes(java, class, %{})

  defp super_classes(java, class, seen) do
    if Map.has_key?(seen, class.key) do
      []
    else
      case java.classes[class.attributes["super"]] do
        nil -> [class]
        parent -> [class | super_classes(java, parent, Map.put(seen, class.key, true))]
      end
    end
  end

  @doc "The method's name and descriptor, which identify it within its class hierarchy."
  @spec signature(Element.t()) :: String.t()
  def signature(method), do: method.key |> String.split("#", parts: 2) |> List.last()

  @doc "The methods of a class, sorted by key."
  @spec methods(t(), Element.t()) :: [Element.t()]
  def methods(java, class), do: Map.get(java.methods_of, class.id, [])

  @doc "The method's name, from its key `Class#name(descriptor)`."
  @spec method_name(Element.t()) :: String.t()
  def method_name(method) do
    [_class, rest] = String.split(method.key, "#", parts: 2)
    rest |> String.split("(", parts: 2) |> hd()
  end

  @doc "The annotations of an element (class, method), as recorded by the `jar` analyzer."
  @spec annotations(Element.t()) :: [map()]
  def annotations(element), do: Map.get(element.attributes, "annotations", [])

  @doc """
  The annotations on `element` whose type is `type`, directly or through
  meta-annotations of the artifact's own annotation classes and of Spring's
  composed annotations. Each is returned as found on the element (for a
  meta-annotation: the annotation as declared on the annotation class, or,
  for Spring's own, without values).
  """
  @spec find(t(), [map()], String.t()) :: [map()]
  def find(java, annotations, type), do: find(java, annotations, type, %{})

  defp find(java, annotations, type, seen) do
    Enum.flat_map(annotations, fn a ->
      cond do
        a["type"] == type ->
          [a]

        Map.has_key?(seen, a["type"]) ->
          []

        class = java.classes[a["type"]] ->
          find(java, annotations(class), type, Map.put(seen, a["type"], true))

        meta = @spring_meta[a["type"]] ->
          find(java, meta, type, Map.put(seen, a["type"], true))

        true ->
          []
      end
    end)
  end

  @doc "Whether `annotations` include `type`, directly or as a meta-annotation."
  @spec has?(t(), [map()], String.t()) :: boolean()
  def has?(java, annotations, type), do: find(java, annotations, type) != []

  @doc """
  The values of an annotation attribute as a list: arrays as they are, a
  single value as a one-element list, a missing attribute as `[]`.
  """
  @spec values(map(), String.t()) :: [term()]
  def values(annotation, name) do
    case get_in(annotation, ["values", name]) do
      nil -> []
      list when is_list(list) -> list
      value -> [value]
    end
  end

  @doc "The first value of an annotation attribute that is a non-empty string, or `nil`."
  @spec string(map(), String.t()) :: String.t() | nil
  def string(annotation, name) do
    Enum.find(values(annotation, name), &(is_binary(&1) and &1 != ""))
  end
end
