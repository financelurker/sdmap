# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Injected do
  @moduledoc """
  What Spring puts into fields and parameters of a library type
  (`SdmapJavaFlow.Injection.beyond/3`), for `SdmapJar.Kept`: to it, an injected
  field is one that the code sets.

      @Bean Runnable cleanUp(JdbcTemplate jdbc) { return () -> jdbc.update("…"); }
      @Autowired Runnable cleanUp;
      void go() { cleanUp.run(); }                          // calls the lambda

  The classes and methods get what arrives as `injected`, for what follows objects
  and texts later.
  """

  alias SdmapJavaFlow.{Injection, Stereotypes}
  alias SdmapSdk.Element

  @typedoc "What arrives at fields and parameters, the beans by name, and those in maps."
  @type t :: %{
          fields: %{{String.t(), String.t()} => [Injection.source()]},
          parameters: %{{String.t(), non_neg_integer()} => [Injection.source()]},
          named: %{String.t() => [Injection.source()]},
          keyed: %{{String.t(), String.t()} => [{String.t(), Injection.source()}]}
        }

  @doc """
  What arrives where in the `classes`, of which `elements` are the elements by name.
  `declared` gives that of a method. Only classes with annotations, and those above
  them, are looked at.
  """
  @spec read([map()], %{String.t() => Element.t()}, (map(), map() -> Element.t())) :: t()
  def read(classes, elements, declared) do
    by_name = Map.new(classes, &{&1.name, &1})
    asked = for class <- classes, annotated?(class), do: class

    java = %{
      types: elements,
      classes: elements,
      others: [],
      xml_beans: %{},
      xml_ids: %{},
      absent: MapSet.new()
    }

    # The methods of an annotation class only say with which values it stands for another.
    none = Map.merge(java, SdmapJavaFlow.Classes.index_methods([]))
    bean? = &(Stereotypes.of(none, &1) != [])

    # Without a bean nothing is injected, whatever annotations the classes have.
    asked = if Enum.any?(asked, &bean?.(elements[&1.name])), do: asked, else: []
    read = asked |> Enum.reduce(%{}, &with_above(&1.name, &2, by_name)) |> Map.values()

    methods = for class <- read, m <- class.methods, do: declared.(class, m)

    java = Map.merge(java, SdmapJavaFlow.Classes.index_methods(methods))
    Injection.beyond(java, Enum.map(asked, &elements[&1.name]), bean?)
  end

  defp annotated?(class) do
    class.annotations != [] or Enum.any?(class.fields, &(&1.annotations != [])) or
      Enum.any?(class.methods, &(&1.annotations != []))
  end

  defp with_above(name, read, by_name)
       when is_map_key(by_name, name) and not is_map_key(read, name),
       do: with_above(by_name[name].super, Map.put(read, name, by_name[name]), by_name)

  defp with_above(_name, read, _by_name), do: read

  @doc "The element of a class with what arrives in its fields."
  @spec put_fields(Element.t(), t()) :: Element.t()
  def put_fields(%Element{attributes: %{"fields" => fields}} = class, %{fields: injected})
      when map_size(injected) > 0 do
    fields =
      Enum.map(fields, fn field ->
        case injected[{class.key, field["name"]}] do
          nil -> field
          sources -> Map.put(field, "injected", keys(sources))
        end
      end)

    %{class | attributes: %{class.attributes | "fields" => fields}}
  end

  def put_fields(class, _injected), do: class

  @doc "What arrives at the parameters of the method with the key, by parameter, or nil."
  @spec parameters(t(), String.t(), non_neg_integer()) :: [map()] | nil
  def parameters(%{parameters: injected}, key, count) when count > 0 and map_size(injected) > 0 do
    case for i <- 0..(count - 1), sources = injected[{key, i}], do: {i, sources} do
      [] -> nil
      all -> for {i, sources} <- all, do: %{"parameter" => i, "beans" => keys(sources)}
    end
  end

  def parameters(_injected, _key, _count), do: nil

  defp keys(sources), do: for({key, _how} <- sources, uniq: true, do: key)
end
