# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.Callbacks do
  @moduledoc """
  The lifecycle callbacks of JPA entities as cross-cutting behaviour
  (see the specification's "Cross-cutting behaviour"): code that the
  persistence provider runs at an event in the life of an entity's
  objects, recorded as `intercepts` links with `mechanism: callback` from
  the code to the entity class.

  For each concrete entity, with its super classes that are entities or
  `@MappedSuperclass` (its lineage):

    * the callback methods of the entity and of its lineage
      (`@PrePersist`, `@PostPersist`, `@PreUpdate`, `@PostUpdate`,
      `@PreRemove`, `@PostRemove`, `@PostLoad`), unless a class nearer the
      entity overrides them: `binding: annotation`;
    * the callback methods of the listener classes that `@EntityListeners`
      names on the entity or its lineage, unless `@ExcludeSuperclassListeners`
      on a class nearer the entity excludes them: `binding: registration`;
    * the methods of the attribute converters of its fields (`SdmapJpa.Converters`):
      `convertToDatabaseColumn` at `persist` and `update`, `before`, after
      the other callbacks; `convertToEntityAttribute` at `load`,
      `after_returning`, before them: `binding: registration`;
    * Spring Data's `AuditingEntityListener` as a listener, where its class
      is not in the map: the component `aspect spring_data audit`, at
      `persist` and `update`, `before`;
    * Hibernate Envers' `@Audited` on the entity or its lineage: the
      component `aspect hibernate_envers audit`, at `persist`, `remove`
      and `update`, `after_returning`, `binding: annotation`.

  `event` is `persist`, `update`, `remove` or `load`, or a sorted list of
  them for code that runs at several; `phase` is `before` for a `Pre`
  callback and `after_returning` for a `Post` one, and `around` for a
  method that has both. `order` is the order that JPA fixes: the
  listeners, most general class first and each class's in the order it
  names them, then the callback methods, most general class first. Envers
  runs as a Hibernate event listener and has no `order`.

  The XML mapping files (`SdmapJpa.OrmXml`) add to this: their default
  listeners run for every entity before its other listeners, unless
  `@ExcludeDefaultListeners` (or `<exclude-default-listeners/>`) on the
  entity or its lineage excludes them, `binding: registration`; an
  `<entity-listeners>` of a class replaces its `@EntityListeners`;
  `<exclude-superclass-listeners/>` acts as the annotation; and callback
  methods named there count as if annotated (only named there:
  `binding: registration`).

  A listener that is neither a class of the artifact nor known gives the
  warning `listener_not_found` and no link.
  """

  alias SdmapJpa.{Converters, OrmXml}
  alias SdmapSdk.{Aspect, Diagnostic, Element, Link}

  @packages ["jakarta.persistence.", "javax.persistence."]

  @callbacks %{
    "PrePersist" => {"persist", "before"},
    "PostPersist" => {"persist", "after_returning"},
    "PreUpdate" => {"update", "before"},
    "PostUpdate" => {"update", "after_returning"},
    "PreRemove" => {"remove", "before"},
    "PostRemove" => {"remove", "after_returning"},
    "PostLoad" => {"load", "after_returning"}
  }

  @converts %{
    "convertToDatabaseColumn" => {["persist", "update"], "before"},
    "convertToEntityAttribute" => {"load", "after_returning"}
  }

  @auditing "org.springframework.data.jpa.domain.support.AuditingEntityListener"
  @audited "org.hibernate.envers.Audited"

  @frameworks %{
    spring_data: %{
      framework: "spring_data",
      concern: "audit",
      name: "Spring Data auditing",
      mechanism: "callback",
      events: ~w(persist update),
      phase: "before"
    },
    envers: %{
      framework: "hibernate_envers",
      concern: "audit",
      name: "Hibernate Envers",
      mechanism: "callback",
      events: ~w(persist remove update),
      phase: "after_returning"
    }
  }

  @typedoc "What the callbacks of an artifact contribute."
  @type result :: %{elements: [Element.t()], links: [Link.t()], diagnostics: [Diagnostic.t()]}

  @doc """
  The callbacks of the concrete entities of `artifact`. `lineages` holds
  each concrete entity with its lineage, nearest first (the entity
  itself first); `classes` the artifact's own classes by key; `elements`
  the map so far; `orm` what the XML mapping files say.
  """
  @spec analyze(
          Element.t(),
          [{Element.t(), [Element.t()]}],
          %{String.t() => Element.t()},
          [Element.t()],
          OrmXml.t()
        ) :: result()
  def analyze(artifact, lineages, classes, elements, orm \\ OrmXml.empty()) do
    methods = methods_by_class(elements, classes)

    ctx = %{
      artifact: artifact,
      classes: classes,
      methods: methods,
      orm: orm,
      automatic: Converters.automatic(classes)
    }

    {links, used, diagnostics} =
      lineages
      |> Enum.sort_by(fn {entity, _} -> entity.key end)
      |> Enum.map(&entity_callbacks(&1, ctx))
      |> Enum.reduce({[], [], []}, fn {l, u, d}, {ls, us, ds} -> {l ++ ls, u ++ us, d ++ ds} end)

    by_id = Map.new(elements, &{&1.id, &1})

    interceptors =
      for key <- used |> Enum.uniq() |> Enum.sort() do
        Map.take(@frameworks[key], [:framework, :concern, :name, :mechanism])
      end

    %{
      elements: Aspect.framework_interceptors(artifact, interceptors, by_id),
      links: links |> Enum.uniq_by(&Link.sort_key/1) |> Enum.sort_by(&Link.sort_key/1),
      diagnostics:
        diagnostics
        |> Enum.uniq()
        |> Enum.sort_by(&{&1.location["element"], &1.message})
    }
  end

  defp entity_callbacks({entity, lineage}, ctx) do
    %{artifact: artifact, methods: methods} = ctx
    top_down = Enum.reverse(lineage)

    defaults =
      if Enum.any?(lineage, &excludes_defaults?(&1, ctx.orm)),
        do: [],
        else: Enum.map(ctx.orm.defaults, &{entity, &1})

    declared =
      Enum.reduce(top_down, [], fn class, acc ->
        acc = if excludes_superclass?(class, ctx.orm), do: [], else: acc
        acc ++ Enum.map(listener_classes(class, ctx.orm), &{class, &1})
      end)

    {listeners, diagnostics} =
      (defaults ++ declared)
      |> Enum.uniq_by(fn {_, l} -> l.class end)
      |> Enum.map(&listener(&1, ctx))
      |> Enum.reduce({[], []}, fn
        {:ok, item}, {items, ds} -> {[item | items], ds}
        {:error, d}, {items, ds} -> {items, [d | ds]}
      end)

    own =
      for {class, nearer} <- with_nearer(top_down),
          m <- Map.get(methods, class.id, []),
          not overridden?(m, nearer, methods),
          callback = callback(m, xml_callbacks(ctx.orm.classes[class.key])),
          do: {:method, m, callback, if(callback(m, []), do: "annotation", else: "registration")}

    converters =
      for key <- Converters.of(lineage, ctx.automatic, ctx.classes),
          %Element{id: id} <- [ctx.classes[key]],
          m <- Map.get(methods, id, []),
          "bridge" not in List.wrap(m.attributes["access"]),
          converted = @converts[method_name(m)],
          do: {:method, m, converted, "registration"}

    {loading, storing} =
      Enum.split_with(converters, fn {_, _, {events, _}, _} -> events == "load" end)

    ordered = loading ++ (listeners |> Enum.reverse() |> List.flatten()) ++ own ++ storing

    links =
      ordered
      |> Enum.with_index()
      |> Enum.map(fn {item, order} -> link(item, entity, artifact, order) end)

    {envers_links, envers_used} =
      if Enum.any?(lineage, &annotated?(&1, @audited)),
        do: {[link({:framework, :envers, "annotation"}, entity, artifact, nil)], [:envers]},
        else: {[], []}

    used = for {:framework, key, _} <- ordered, do: key

    {links ++ envers_links, used ++ envers_used, diagnostics}
  end

  # Each class with the classes nearer the entity than it.
  defp with_nearer(top_down) do
    top_down
    |> Enum.with_index()
    |> Enum.map(fn {class, i} -> {class, Enum.drop(top_down, i + 1)} end)
  end

  defp listener({declarer, %{class: key} = spec}, ctx) do
    %{artifact: artifact, classes: classes, methods: methods} = ctx

    cond do
      Map.has_key?(classes, key) ->
        listener_class = classes[key]

        items =
          for m <- Map.get(methods, listener_class.id, []),
              callback = callback(m, spec.callbacks),
              do: {:method, m, callback, "registration"}

        {:ok, items}

      key == @auditing ->
        {:ok, [{:framework, :spring_data, "registration"}]}

      true ->
        {:error,
         Diagnostic.warning(
           :listener_not_found,
           "#{declarer.key}: the entity listener #{key} is not a class of the artifact",
           %{"source" => artifact.source, "item" => "artifact", "element" => declarer.id}
         )}
    end
  end

  defp link({:method, method, {events, phase}, binding}, entity, _artifact, order),
    do: callback_link(method.id, entity, phase, binding, events, order)

  defp link({:framework, key, binding}, entity, artifact, order) do
    f = @frameworks[key]
    from = Aspect.id(artifact, f.framework, f.concern)
    callback_link(from, entity, f.phase, binding, f.events, order)
  end

  defp callback_link(from, entity, phase, binding, events, order) do
    opts = [phase: phase, mechanism: "callback", binding: binding, event: events]
    Aspect.intercepts(from, entity.id, if(order, do: [{:order, order} | opts], else: opts))
  end

  # The events and the phase of a callback method, or nil: by its
  # annotations and by the callbacks that XML names for its name.
  defp callback(method, xml) do
    name = method_name(method)

    found =
      for(
        a <- List.wrap(method.attributes["annotations"]),
        {simple, callback} <- @callbacks,
        annotated_as?(a, simple),
        do: callback
      ) ++ for({^name, simple} <- xml, do: @callbacks[simple])

    case found do
      [] ->
        nil

      list ->
        phases = list |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
        phase = if match?([_], phases), do: hd(phases), else: "around"
        {list |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort(), phase}
    end
  end

  defp overridden?(method, nearer, methods) do
    signature = signature(method)

    Enum.any?(nearer, fn class ->
      Enum.any?(Map.get(methods, class.id, []), &(signature(&1) == signature))
    end)
  end

  defp signature(%Element{key: key}), do: key |> String.split("#", parts: 2) |> List.last()

  defp method_name(method), do: method |> signature() |> String.split("(", parts: 2) |> hd()

  defp xml_callbacks(nil), do: []
  defp xml_callbacks(info), do: info.callbacks

  defp excludes_defaults?(class, orm),
    do:
      annotation(class, "ExcludeDefaultListeners") != nil or
        match?(%{exclude_default: true}, orm.classes[class.key])

  defp excludes_superclass?(class, orm),
    do:
      annotation(class, "ExcludeSuperclassListeners") != nil or
        match?(%{exclude_superclass: true}, orm.classes[class.key])

  defp methods_by_class(elements, classes) do
    ids = for {_key, c} <- classes, into: %{}, do: {c.id, true}

    elements
    |> Enum.filter(&(&1.type == "function" and Map.has_key?(ids, &1.parent)))
    |> Enum.sort_by(& &1.key)
    |> Enum.group_by(& &1.parent)
  end

  # The listeners of a class: those its XML names, else those of
  # `@EntityListeners`.
  defp listener_classes(class, orm) do
    case orm.classes[class.key] do
      %{listeners: listeners} when is_list(listeners) -> listeners
      _ -> Enum.map(annotated_listeners(class), &%{class: &1, callbacks: []})
    end
  end

  defp annotated_listeners(class) do
    case annotation(class, "EntityListeners") do
      %{"values" => %{"value" => values}} when is_list(values) ->
        for %{"class" => key} when is_binary(key) <- values, do: key

      %{"values" => %{"value" => %{"class" => key}}} when is_binary(key) ->
        [key]

      _ ->
        []
    end
  end

  defp annotation(%Element{attributes: attributes}, simple),
    do: Enum.find(List.wrap(attributes["annotations"]), &annotated_as?(&1, simple))

  defp annotated?(%Element{attributes: attributes}, type),
    do: Enum.any?(List.wrap(attributes["annotations"]), &match?(%{"type" => ^type}, &1))

  defp annotated_as?(%{"type" => type}, simple) when is_binary(type),
    do: Enum.any?(@packages, &(type == &1 <> simple))

  defp annotated_as?(_annotation, _simple), do: false
end
