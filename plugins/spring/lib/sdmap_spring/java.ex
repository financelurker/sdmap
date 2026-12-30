# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Java do
  @moduledoc """
  An index over the Java elements of one artifact, or of an application with the
  JARs that only it bundles, as the `jar` analyzer found them, with helpers to
  read their annotations.

  Classes that the `sdmap` analyzer bundled from the maps of the
  artifact's modules, and the classes of the other `jar` sources of the
  map, serve as super types, annotation classes and injected types, so
  that a controller can inherit mappings from an interface in a module;
  endpoints and components still come from the artifact's own classes.

  Annotations are matched by their class name. An annotation class of the
  artifact itself (or of a bundled module) that is annotated with a Spring
  annotation counts as that annotation too (a meta-annotation, such as a custom `@Service`-like
  stereotype), through any number of levels.

  Spring itself is not analyzed, so the meta-annotations of Spring's own
  composed annotations that matter for Spring's view of a class come from a
  fixed table: `@AutoConfiguration` and
  `@SpringBootConfiguration` are configurations; JSR-330 `@Named`,
  JSR-250 `@ManagedBean`, `@JsonComponent`, `@JacksonComponent` and
  `@TestComponent` are components; the `@GrpcService` annotations of Spring
  gRPC and grpc-spring (`net.devh`) and LogNet's `@GRpcService` are
  services.
  """

  alias SdmapJavaFlow.{CallPlaces, Classes, Constraints, Types}
  alias SdmapSdk.Element

  @configuration %{
    "type" => "org.springframework.context.annotation.Configuration",
    "values" => %{}
  }
  @component %{"type" => "org.springframework.stereotype.Component", "values" => %{}}
  @service %{"type" => "org.springframework.stereotype.Service", "values" => %{}}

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
    "org.springframework.boot.test.context.TestComponent" => [@component],
    "org.springframework.grpc.server.service.GrpcService" => [@service],
    "net.devh.boot.grpc.server.service.GrpcService" => [@service],
    "org.lognet.springboot.grpc.GRpcService" => [@service]
  }

  @enforce_keys [:artifact, :classes, :types, :methods_of, :by_id]
  defstruct [
    :artifact,
    :classes,
    :types,
    :methods_of,
    :by_id,
    artifacts: %{},
    method_by_key: %{},
    others: [],
    xml_beans: %{},
    xml_ids: %{},
    xml_aop: [],
    prefix: "",
    switches: %{},
    constraints: nil,
    described: nil,
    callers: %{},
    all: %{},
    recoveries: %{},
    conditional: MapSet.new(),
    absent: MapSet.new()
  ]

  @typedoc """
  * `artifact`: the artifact, or the application of several `artifacts` (by source)
  * `classes`: the artifact's own classes, by name, of several with one name the
    first on the classpath
  * `types`: those, the classes bundled from referenced maps of its
    modules and the classes of the other `jar` sources of the map (own
    classes win on equal names, then bundled ones, then the first source
    by id), by name, for looking up super types, annotation classes and
    injected types
  * `others`: the classes of the other `jar` sources among them, sorted
    by name
  * `methods_of`: the methods of all of them, by class id, and
    `method_by_key`: each by class id and key
  * `by_id`: the artifact's own elements
  * `xml_beans`: beans declared in Spring XML files (`SdmapSpring.War`), by
    class name, and `xml_ids`: their classes by bean id and name; those of
    the artifact and, behind them, those of the other `jar` sources
  * `xml_aop`: the elements about AOP in the artifact's own Spring XML
    files, for `SdmapSpring.Aop`
  * `prefix`: the servlet path that `web.xml` maps Spring MVC to, or `""`
  * `switches`: what the applications that bundle the artifact switch on
    (see `SdmapSpring.Aspects.switches/3`)
  * `constraints`: the validation rules of its types, for
    `SdmapSpring.Aspects` and `SdmapSpring.WebAspects`
  * `described`: what `SdmapJavaFlow.Types` tells of its types
    (`described/1`), or `nil`
  * `all`: the elements of the whole map by id, for what follows callers
    into other artifacts
  * `callers`: the ids of the methods that call each method, by its id
  * `recoveries`: the `@Recover` methods of its types, by class
  * `conditional`: the names of the classes that are beans only under a
    condition (`SdmapSpring.Proxied`)
  * `absent`: the names of the classes in bundled JARs that the application does not
    surely find (`SdmapSpring.Scans`)
  """
  @type t :: %__MODULE__{
          artifact: Element.t(),
          artifacts: %{String.t() => Element.t()},
          classes: %{String.t() => Element.t()},
          types: %{String.t() => Element.t()},
          others: [Element.t()],
          methods_of: %{SdmapSpec.Id.t() => [Element.t()]},
          method_by_key: %{{SdmapSpec.Id.t(), String.t()} => Element.t()},
          by_id: %{SdmapSpec.Id.t() => Element.t()},
          xml_beans: %{String.t() => [SdmapSpring.War.bean()]},
          xml_ids: %{String.t() => String.t()},
          xml_aop: [SdmapSpring.XmlAop.found()],
          prefix: String.t(),
          switches: %{atom() => SdmapSpring.Aspects.reach() | nil},
          constraints: Constraints.t() | nil,
          described: Types.t() | nil,
          all: %{SdmapSpec.Id.t() => Element.t()},
          callers: %{SdmapSpec.Id.t() => [SdmapSpec.Id.t()]},
          recoveries: SdmapSpring.Recovery.index(),
          conditional: MapSet.t(String.t()),
          absent: MapSet.t(String.t())
        }

  @typedoc "Classes with one name that differ, by the name (`versions/1`)."
  @type versions :: %{String.t() => [Element.t()]}

  @typedoc """
  What the indexes of all artifacts have in common (`base/2`): the elements by
  source and by parent, the classes of the `jar` sources sorted by name (of
  several with one name the first), the names that several of them have
  (`copied`), and the index without an artifact.
  """
  @type base :: %{
          by_source: %{String.t() => [Element.t()]},
          children: %{(SdmapSpec.Id.t() | nil) => [Element.t()]},
          sources: MapSet.t(String.t()),
          sorted: [Element.t()],
          copied: MapSet.t(String.t()),
          java: t()
        }

  @doc """
  What `of/2` needs of the elements of the map, once for all artifacts: so
  indexing them takes time by the size of the map, not by that times their
  number. `sources` are the ids of its `jar` sources.
  """
  @spec base([Element.t()], [String.t()]) :: base()
  def base(elements, sources \\ []) do
    by_source = Enum.group_by(elements, & &1.source)

    # The elements of the `jar` sources, first source by id first.
    all = for id <- Enum.sort(sources), e <- Map.get(by_source, id, []), do: e
    {external, read} = all |> Enum.filter(&(&1.type == "unit")) |> Enum.split_with(&external?/1)
    {types, copied} = Enum.reduce(read, {%{}, MapSet.new()}, &type/2)
    types = Enum.reduce(external, types, &Map.put_new(&2, &1.key, &1))
    none = %__MODULE__{artifact: nil, classes: %{}, types: types, methods_of: %{}, by_id: %{}}
    java = with_methods(none, all)

    %{
      by_source: by_source,
      children: Enum.group_by(elements, & &1.parent),
      sources: MapSet.new(sources),
      sorted: types |> Map.values() |> Enum.sort_by(& &1.key),
      copied: copied,
      java: %{java | recoveries: SdmapSpring.Recovery.index(java)}
    }
  end

  # A class of a library that the `jar` analyzer only knows by its name. Another JAR
  # of the map may be that library.
  defp external?(class), do: not is_map_key(class.attributes, "major_version")

  defp type(%{key: key}, {types, copied}) when is_map_key(types, key),
    do: {types, MapSet.put(copied, key)}

  defp type(e, {types, copied}), do: {Map.put(types, e.key, e), copied}

  defp with_methods(java, elements) do
    methods =
      elements |> Enum.filter(&(&1.type == "function")) |> SdmapJavaFlow.Classes.index_methods()

    %{
      java
      | methods_of: Map.merge(java.methods_of, methods.methods_of),
        method_by_key: Map.merge(java.method_by_key, methods.method_by_key)
    }
  end

  @doc """
  The rules and the descriptions of the types of a `base/2`, which every artifact
  shares that sees the same types.
  """
  @spec described(base()) :: base()
  def described(base), do: %{base | java: describe(base.java)}

  @doc """
  The index of an artifact, or of several as one, the first on the classpath first: its own
  elements, those that the `sdmap` analyzer bundled below its libraries from the
  maps of its modules, and those of the other `jar` sources. An artifact that
  shares no class name with another source sees the types as all do; for another
  one, what depends on them is made again.
  """
  @spec of(base(), Element.t() | [Element.t(), ...]) :: t()
  def of(base, artifact) do
    {java, known, other?} = seen(base, artifact)
    java = %{java | others: Enum.reject(base.sorted, &is_map_key(known, &1.key))}
    if other?, do: again(java), else: java
  end

  @doc "The index of `of/2` with nothing but the types and their methods, for the cost of the own ones."
  @spec view(base(), Element.t() | [Element.t(), ...]) :: t()
  def view(base, artifact), do: base |> seen(artifact) |> elem(0)

  # The types and methods for an artifact, its own classes with the bundled ones, and
  # whether it sees other types than those of `base/2`.
  defp seen(base, artifact) do
    artifacts = List.wrap(artifact)
    mine = Enum.map(artifacts, & &1.source)
    own = Enum.flat_map(mine, &Map.get(base.by_source, &1, []))

    bundled =
      for one <- artifacts,
          e <- descendants(one.id, base.children, []),
          e.source not in mine and Map.has_key?(e.attributes, "origin"),
          do: e

    classes =
      for e <- Enum.reverse(own),
          e.type == "unit",
          not external?(e) or base.java.types[e.key] in [nil, e],
          into: %{},
          do: {e.key, e}

    bundled_classes = for e <- bundled, e.type == "unit", into: %{}, do: {e.key, e}
    known = Map.merge(bundled_classes, classes)

    java = %{
      base.java
      | artifact: hd(artifacts),
        artifacts: Map.new(artifacts, &{&1.source, &1}),
        classes: classes,
        by_id: Map.new(own, &{&1.id, &1})
    }

    if bundled == [] and Enum.all?(mine, &(&1 in base.sources)) and
         not Enum.any?(classes, fn {key, _} -> key in base.copied end) do
      {java, known, false}
    else
      java = %{java | types: Map.merge(java.types, known)}
      {with_methods(java, own ++ bundled), known, true}
    end
  end

  # The index with what depends on its types, which are other than those of `base/2`.
  defp again(java) do
    java = %{java | recoveries: SdmapSpring.Recovery.index(java)}
    if java.described, do: describe(java), else: java
  end

  defp describe(java) do
    types = Types.new(java)
    %{java | described: types, constraints: Constraints.index(java, types)}
  end

  @doc "What `SdmapJavaFlow.Types` tells of the types, which `described/1` makes once."
  @spec described_types(t()) :: Types.t()
  def described_types(java), do: java.described || Types.new(java)

  @doc """
  The applications, each with the artifacts that only it bundles, in groups for `of/2`:
  one of all those whose classes, also the bundled ones, any other artifact has with
  the same content if it has them, and each other one alone, as of several classes
  with one name each application runs its own.
  """
  @spec together([[Element.t(), ...]], [Element.t()]) :: [[Element.t(), ...]]
  def together(applications, elements) do
    children = Enum.group_by(elements, & &1.parent)
    applications = Enum.sort_by(applications, &hd(&1).source)

    copies =
      for(
        application <- applications,
        a <- application,
        %{type: "unit"} = class <- descendants(a.id, children, []),
        do: {class.key, hd(application), class}
      )
      |> Enum.group_by(&elem(&1, 0))

    alone =
      for {_, [_, _ | _] = copies} <- copies,
          [_, _ | _] <- [Enum.uniq_by(copies, &content(elem(&1, 2), children))],
          {_, a, _} <- copies,
          into: MapSet.new(),
          do: a.id

    {alone, apart} = Enum.split_with(applications, &(hd(&1).id in alone))
    if(apart == [], do: [], else: [Enum.concat(apart)]) ++ alone
  end

  @doc """
  The classes of the `jar` sources of which several have different ones with the name,
  by name, sorted by source.
  """
  @spec versions(base()) :: versions()
  def versions(base) do
    for(
      id <- Enum.sort(base.sources),
      %{type: "unit"} = class <- Map.get(base.by_source, id, []),
      class.key in base.copied,
      do: class
    )
    |> Enum.group_by(& &1.key)
    |> Map.filter(fn {_, all} ->
      match?([_, _ | _], Enum.uniq_by(all, &content(&1, base.children)))
    end)
  end

  defp content(class, children) do
    members = for e <- Map.get(children, class.id, []), do: {e.type, e.key, e.attributes}
    {class.attributes, Enum.sort(members)}
  end

  defp descendants(id, children, acc) do
    Enum.reduce(Map.get(children, id, []), acc, &descendants(&1.id, children, [&1 | &2]))
  end

  @doc "The classes, sorted by name."
  @spec classes(t()) :: [Element.t()]
  def classes(java), do: java.classes |> Map.values() |> Enum.sort_by(& &1.key)

  @doc "See `SdmapJavaFlow.Classes.hierarchy/2`."
  @spec hierarchy(t(), Element.t()) :: [Element.t()]
  defdelegate hierarchy(java, class), to: Classes

  @doc "See `SdmapJavaFlow.Classes.methods/2`."
  @spec methods(t(), Element.t()) :: [Element.t()]
  defdelegate methods(java, class), to: Classes

  @doc "See `SdmapJavaFlow.Classes.inherited/2`."
  @spec inherited(t(), Element.t()) :: [Element.t()]
  defdelegate inherited(java, class), to: Classes

  @doc "See `SdmapJavaFlow.Classes.method/2`."
  @spec method(t(), String.t()) :: Element.t() | nil
  defdelegate method(java, key), to: Classes

  @doc "See `SdmapJavaFlow.Classes.signature/1`."
  @spec signature(Element.t()) :: String.t()
  defdelegate signature(method), to: Classes

  @doc "See `SdmapJavaFlow.Classes.method_name/1`."
  @spec method_name(Element.t()) :: String.t()
  defdelegate method_name(method), to: Classes

  @doc "See `SdmapJavaFlow.Classes.annotations/1`."
  @spec annotations(Element.t()) :: [map()]
  defdelegate annotations(element), to: Classes

  @doc "See `SdmapJavaFlow.Classes.values/2`."
  @spec values(map(), String.t()) :: [term()]
  defdelegate values(annotation, name), to: Classes

  @doc "See `SdmapJavaFlow.Classes.string/2`."
  @spec string(map(), String.t()) :: String.t() | nil
  defdelegate string(annotation, name), to: Classes

  @doc """
  The class or interface that declares a method, also one of another
  source, as `hierarchy/2` finds it.
  """
  @spec owner(t(), Element.t()) :: Element.t()
  def owner(java, method), do: java.types[method.key |> String.split("#", parts: 2) |> hd()]

  @doc "The class and its super classes that belong to the artifact, nearest first."
  @spec super_classes(t(), Element.t()) :: [Element.t()]
  def super_classes(java, class), do: super_classes(java, class, %{})

  defp super_classes(java, class, seen) do
    if Map.has_key?(seen, class.key) do
      []
    else
      case java.types[class.attributes["super"]] do
        nil -> [class]
        parent -> [class | super_classes(java, parent, Map.put(seen, class.key, true))]
      end
    end
  end

  @doc "See `SdmapJavaFlow.Classes.lineage/2`."
  @spec lineage(t(), String.t()) :: [{Element.t(), %{String.t() => String.t() | nil}}]
  defdelegate lineage(java, key), to: Classes

  @doc """
  The instance fields of a class and of its super classes that the index
  knows, by name (a subclass's field hides one of its super class), as
  the `jar` analyzer recorded them (`name`, `type`, `generic_type` …).
  """
  @spec fields(t(), Element.t()) :: %{String.t() => map()}
  def fields(java, class) do
    java
    |> super_classes(class)
    |> Enum.reverse()
    |> Enum.flat_map(&(&1.attributes["fields"] || []))
    |> Enum.reject(&("static" in (&1["access"] || [])))
    |> Map.new(&{&1["name"], &1})
  end

  @doc """
  The class a field refers to: its type, or for a generic type its last
  type argument (the element of a collection, the value of a map),
  without its own type arguments.

      iex> SdmapSpring.Java.element_type(%{"type" => "java.util.Map", "generic_type" => "java.util.Map<java.lang.String, com.x.Item<?>>"})
      "com.x.Item"

      iex> SdmapSpring.Java.element_type(%{"type" => "com.x.Customer"})
      "com.x.Customer"
  """
  @spec element_type(map()) :: String.t() | nil
  def element_type(field) do
    case field["generic_type"] do
      generic when is_binary(generic) ->
        case type_arguments(generic) do
          {raw, []} ->
            raw

          {_raw, args} ->
            args
            |> List.last()
            |> String.replace_prefix("? extends ", "")
            |> type_arguments()
            |> elem(0)
        end

      _ ->
        field["type"]
    end
  end

  @doc "See `SdmapJavaFlow.Classes.type_arguments/1`."
  @spec type_arguments(String.t()) :: {String.t(), [String.t()]}
  defdelegate type_arguments(type), to: Classes

  @doc """
  The source line of a call site (`SdmapJavaArchive.ClassFile.call_sites/2`)
  in the method: the line of the matching `call` node of the method's
  `control_flow`, as recorded by the `jar` analyzer, or `nil` if the
  method has no control flow, it was cut short, or it holds no line.
  """
  @spec call_line(
          Element.t(),
          SdmapJavaArchive.ClassFile.call_site() | SdmapJavaArchive.ClassFile.argument()
        ) :: pos_integer() | nil
  def call_line(method, site), do: method |> call_place(site) |> elem(0)

  @doc "The place of a call site, or an argument, in the method (see `call_node/2`)."
  @spec call_place(
          Element.t(),
          SdmapJavaArchive.ClassFile.call_site()
          | SdmapJavaArchive.ClassFile.argument()
          | SdmapJavaArchive.Addresses.site()
        ) :: SdmapSdk.Link.place()
  def call_place(method, site), do: method |> CallPlaces.read() |> CallPlaces.place(site)

  @doc """
  The `call` node of the method's `control_flow` that stands for a call
  site, or an argument of `t:SdmapJavaArchive.ClassFile.argument/0`, or
  `nil` (see `call_line/2`), with its number among the nodes as `at`.
  """
  @spec call_node(
          Element.t(),
          SdmapJavaArchive.ClassFile.call_site() | SdmapJavaArchive.ClassFile.argument()
        ) :: map() | nil
  def call_node(method, site) do
    with {at, node} <- method |> CallPlaces.read() |> CallPlaces.node(site),
         do: Map.put(node, "at", at)
  end

  @doc """
  The places of the calls of a method (class and name, with or without
  descriptor, as the bytecode names it) in the code of `method`.
  """
  @spec call_places(Element.t(), {String.t(), String.t()} | {String.t(), String.t(), String.t()}) ::
          [SdmapSdk.Link.place()]
  def call_places(method, call), do: method |> CallPlaces.read() |> CallPlaces.all(call)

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

        class = java.types[a["type"]] ->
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
  The `@Value` expressions of a class's fields and of its methods'
  parameters (such as a constructor's), without duplicates, in the
  order of the class.
  """
  @spec value_expressions(t(), SdmapSdk.Element.t()) :: [String.t()]
  def value_expressions(java, class) do
    value = "org.springframework.beans.factory.annotation.Value"
    fields = for f <- Map.get(class.attributes, "fields", []), do: f["annotations"] || []

    params =
      for m <- methods(java, class),
          annotations <- Map.get(m.attributes, "parameter_annotations", []),
          do: annotations

    for annotations <- fields ++ params,
        a <- find(java, annotations, value),
        text = string(a, "value"),
        text != nil,
        uniq: true,
        do: text
  end

  @doc "The settings of an aspect that are given, with their lists sorted and without doubles."
  @spec settings(map()) :: map()
  def settings(map) do
    for {k, v} <- map, v != nil, v != [], into: %{} do
      {k, if(is_list(v), do: v |> Enum.uniq() |> Enum.sort(), else: v)}
    end
  end
end
