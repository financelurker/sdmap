# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Injection do
  @moduledoc """
  What Spring injects where: the beans an artifact declares, the injection
  points of its classes, and which beans arrive at each point.

  ## Beans

  A bean is declared by

    * a class with a stereotype (`SdmapJavaFlow.Stereotypes`) that
      may have objects, or an interface with one (a proxy, such as a
      Spring Data repository), named by its stereotype annotation or else
      like the class with a small first letter;
    * a bean of a Spring XML file, with its id and names;
    * a `@Bean` method of a class with a stereotype, named by the
      annotation or else like the method. Its type is the type the method
      returns. Its class is what the method returns according to its
      `control_flow`: the class it creates, or the function of a lambda or
      method reference. A bean whose class the code does not show (the
      result of a call, a parameter, a flow that was cut short) has no
      known class;
    * a `FactoryBean` among these: the bean is what its own `getObject()`
      returns, read in the same way.

  `@Profile` and conditions are not evaluated (`SdmapJavaFlow.Conditions`):
  every declared bean counts.

  ## Injection points

  A point of a class is a field annotated `@Autowired`, `@Inject` or
  `@Resource`, a parameter of its constructor (the only one, or those
  annotated `@Autowired` or `@Inject`), a parameter of a method annotated
  like a field, or a `@Lookup` method; fields and methods of its super
  classes count too. Points annotated `@Value` are configuration, not
  beans. A parameter belongs to the field that the constructor or setter
  stores it in (`stores`, `property`), also one of a super class that
  `super(…)` hands it to. Of a generic super class, a point has the type
  that the class gives its type parameter: `Handler<T> handler` of
  `Base<T>` is a `Handler<Order>` in `Shop extends Base<Order>`.

  ## Which beans arrive

  Spring injects beans of the point's type; for a collection, map, array,
  `Optional` or provider (`List<Strategy>`, `Map<String, Strategy>`,
  `ObjectProvider<Strategy>`) those of its element type. A bean has the
  types of its class and of the type it is declared with, with their
  super types in the map and the types those name; one that gives the
  point's type other type arguments than the point (`Handler<Order>`) is
  left out where others fit. Among the beans of the type (`choose/3`):

    1. `@Qualifier`, `@Named` or `@Resource(name = …)` at the point: the
       beans of that name or qualifier;
    2. a collection, map, array or `ObjectProvider`: all of them;
    3. the only one;
    4. the only one annotated `@Primary` (for `@Resource`, after 5);
    5. the one named like the field or parameter;
    6. otherwise all of them: the code does not tell which.

  A bean is not injected into itself where others fit.

  If the bean that arrives by these rules has a condition, so do those that
  arrive without it: chosen by the same rules among the beans that do not
  depend on the same condition, too.
  """

  alias SdmapJavaArchive.Jdk
  alias SdmapJavaFlow.{Classes, Conditions, Stereotypes}
  alias SdmapSdk.{Element, Link}

  @autowired "org.springframework.beans.factory.annotation.Autowired"
  @inject ["jakarta.inject.Inject", "javax.inject.Inject"]
  @resource ["jakarta.annotation.Resource", "javax.annotation.Resource"]
  @named ["jakarta.inject.Named", "javax.inject.Named"]
  @value "org.springframework.beans.factory.annotation.Value"
  @qualifier "org.springframework.beans.factory.annotation.Qualifier"
  @primary "org.springframework.context.annotation.Primary"
  @lookup "org.springframework.beans.factory.annotation.Lookup"
  @bean "org.springframework.context.annotation.Bean"
  @executor "java.util.concurrent.Executor"
  @task_executor "org.springframework.core.task.TaskExecutor"
  @async_executor "org.springframework.core.task.AsyncTaskExecutor"
  @object "java.lang.Object"
  @map "java.util.Map"

  @factories ~w(org.springframework.beans.factory.FactoryBean
                org.springframework.beans.factory.SmartFactoryBean
                org.springframework.beans.factory.config.AbstractFactoryBean)

  @all ~w(java.util.List java.util.Set java.util.Collection java.util.Map
          org.springframework.beans.factory.ObjectProvider)
  @one ~w(java.util.Optional javax.inject.Provider jakarta.inject.Provider
          org.springframework.beans.factory.ObjectFactory)

  @typedoc """
  An injection point, shaped like a field of the map: `name` (of the field
  or parameter, if known), `type`, `generic_type` and `annotations`, and
  the `field` it fills or the `method` (key) that is one (`@Lookup`). A field has
  the class that declares it (`in`), a parameter the key of its method and its number
  (`parameter`).
  """
  @type point :: %{String.t() => term()}

  @typedoc """
  The classes by name, own ones (`classes`) and all (`types`), with those of other sources (`others`), the beans that Spring XML
  files declare by class (`xml_beans`), the classes of these by bean name
  (`xml_ids`), and the names of the classes that the application does not surely
  find (`absent`).
  """
  @type java :: %{
          :classes => %{String.t() => Element.t()},
          :types => %{String.t() => Element.t()},
          :methods_of => %{String.t() => [Element.t()]},
          :method_by_key => %{{String.t(), String.t()} => Element.t()},
          :others => [Element.t()],
          :xml_beans => %{String.t() => [map()]},
          :xml_ids => %{String.t() => String.t()},
          :absent => MapSet.t(String.t()),
          optional(atom()) => term()
        }

  @typedoc "Whether Spring makes a bean of a class, by its annotations or otherwise."
  @type bean? :: (Element.t() -> boolean())

  @doc """
  What the links of `injects/3` put into the fields of a class and of those
  below it, whose fields its own methods read.
  """
  @spec in_fields(java(), [Link.t()]) :: Classes.in_fields()
  def in_fields(java, injects) do
    by_id = Map.new(java.classes, fn {_key, c} -> {c.id, c} end)

    for(
      %Link{attributes: %{"points" => points}} = l <- injects,
      class = by_id[l.from],
      class != nil,
      %{"field" => field} = point <- points,
      holder <- [class.key | Enum.map(Classes.lineage(java, class.key), fn {c, _} -> c.key end)],
      do: {{holder, field}, point["beans"]}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {field, beans} ->
      known = beans |> Enum.reject(&(&1 in [nil, []])) |> Enum.concat() |> Enum.uniq()
      {field, {known, Enum.all?(beans, &(&1 not in [nil, []]))}}
    end)
  end

  @doc """
  The `injects` links of the classes: from a class to each class of the
  map whose beans it gets injected, with the attribute `points` where the
  class holds them in a field or gets them from a method: `field` or
  `method`, and `beans`, the sorted keys of the classes of the beans that
  arrive there, left out where they are not known. A class without a
  stereotype has the points that are annotated; a bean also the
  parameters of its only constructor and of its `@Bean` methods, and the
  beans its Spring XML definitions refer to.
  """
  @spec injects(java(), [Element.t()], bean?()) :: [Link.t()]
  def injects(java, classes, bean?) do
    beans = Enum.filter(classes, bean?)
    bean_ids = MapSet.new(beans, & &1.id)

    injected =
      for class <- classes,
          {points, others} = places(java, class, MapSet.member?(bean_ids, class.id)),
          points != [] or others != [],
          do: {class, points, others}

    # The beans of the other sources are looked at only where a class of
    # this one gets something injected.
    index =
      if injected == [],
        do: %{},
        else: index(java, beans ++ Enum.filter(java.others, bean?))

    for {class, points, others} <- injected,
        {type, points} <- injected(index, class, points, others),
        target = java.types[type],
        target != nil and (target.id != class.id or points != []),
        attributes = if(points == [], do: %{}, else: %{"points" => points}),
        do: Link.new("injects", class.id, target.id, attributes)
  end

  @typedoc """
  A bean by what makes it: the key of the `@Bean` method, or of the `getObject()`,
  that returns it, or of its class; and whether a place gets it `:itself` or in a
  collection or a provider (`:element`).
  """
  @type source :: {String.t(), :itself | :element}

  @doc """
  The beans that Spring puts into fields and parameters whose type is one of a
  library, such as `Runnable` or `BlockingQueue<Order>`, which no `injects` link
  tells of: by class and field, and by the key of a method and the number of its
  parameter; and the beans by name, for code that asks for them. `keyed` has the
  beans in the maps in fields (`Map<String, Handler>`) by their names there, also
  those of a type of the source.

      @Bean Runnable cleanUp(JdbcTemplate jdbc) { return () -> jdbc.update("…"); }
      @Autowired Runnable cleanUp;                          // Config#cleanUp

  The work grows with the beans and the places. Where every bean of a type arrives,
  it grows with what arrives.
  """
  @spec beyond(java(), [Element.t()], bean?()) :: %{
          fields: %{{String.t(), String.t()} => [source()]},
          parameters: %{{String.t(), non_neg_integer()} => [source()]},
          named: %{String.t() => [source()]},
          keyed: %{{String.t(), String.t()} => [{String.t(), source()}]}
        }
  def beyond(java, classes, bean?) do
    beans = Enum.filter(classes, bean?)
    index = index(java, beans)
    keyed = if index == %{}, do: %{}, else: keyed(java, classes, bean?, index)

    if Enum.any?(index, fn {type, _} -> library?(java, type) end) do
      bean_ids = MapSet.new(beans, & &1.id)

      placed =
        for class <- classes,
            point <- filled(java, class, class.id in bean_ids),
            not is_map_key(point, "method"),
            {generic, mode} = wanted(generic(point)),
            {type, arguments} = Classes.type_arguments(generic),
            library?(java, type),
            bean <- picked(index[type], class, {type, arguments}, point, mode),
            do: {place(point), {bean.from, how(generic == generic(point))}}

      {parameters, fields} = Enum.split_with(placed, &match?({{_, n}, _} when is_integer(n), &1))

      named =
        for {_, %{all: all}} <- index, b <- all, name <- b.names, do: {name, {b.from, :itself}}

      %{
        fields: grouped(fields),
        parameters: grouped(parameters),
        named: grouped(named),
        keyed: keyed
      }
    else
      %{fields: %{}, parameters: %{}, named: %{}, keyed: keyed}
    end
  end

  # Spring fills a map of beans with all that fit, by their names.
  defp keyed(java, classes, bean?, index) do
    for class <- classes,
        Enum.any?(class.attributes["fields"] || [], &(&1["type"] == @map)),
        %{"field" => field} = point when is_binary(field) <- filled(java, class, bean?.(class)),
        point["type"] == @map,
        {@map, ["java.lang.String", _]} <- [Classes.type_arguments(generic(point))],
        {generic, :all} <- [wanted(generic(point))],
        {type, arguments} = Classes.type_arguments(generic),
        %{names: [name | _]} = bean <- picked(index[type], class, {type, arguments}, point, :all) do
      {{point["in"] || class.key, field}, {name, {bean.from, :itself}}}
    end
    |> grouped()
  end

  defp filled(java, class, true), do: points(java, class, true) ++ made_with(java, class)
  defp filled(java, class, false), do: points(java, class, false)

  defp how(true), do: :itself
  defp how(false), do: :element

  # A type that the map knows at most by its name.
  defp library?(java, type) do
    case java.types[type] do
      nil -> true
      class -> not is_map_key(class.attributes, "major_version")
    end
  end

  defp place(%{"parameter" => parameter}), do: parameter
  defp place(%{"in" => class, "field" => field}), do: {class, field}

  defp grouped(pairs) do
    pairs |> Enum.uniq() |> Enum.sort() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The parameters of the `@Bean` methods of a class.
  defp made_with(java, class) do
    for m <- Classes.methods(java, class),
        Stereotypes.has?(java, Classes.annotations(m), @bean),
        {point, i} <- Enum.with_index(parameters(m)),
        not Stereotypes.has?(java, point["annotations"], @value),
        do: Map.put(point, "parameter", {m.key, i})
  end

  # Where a class gets beans injected: its points, and for a bean the
  # types it gets without holding them in a field.
  defp places(java, class, true), do: {points(java, class, true), other_types(java, class)}
  defp places(java, class, false), do: {points(java, class, false), []}

  # The types a class gets injected at its points and otherwise, sorted,
  # each with the points of the link.
  defp injected(index, class, points, others) do
    at_points =
      for point <- points,
          {generic, mode} = wanted(generic(point)),
          {type, arguments} = Classes.type_arguments(generic),
          chosen = picked(index[type], class, {type, arguments}, point, mode),
          do: {type, entry(point, arriving(chosen))}

    others = for type <- others, do: {type, nil}

    (at_points ++ others)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {type, entries} -> {type, merge(entries)} end)
  end

  # The types of the parameters of `@Bean` methods and of the beans that
  # the class's XML definitions refer to: injected, but held in no field.
  defp other_types(java, class) do
    params =
      for point <- made_with(java, class),
          do: point |> generic() |> wanted() |> elem(0) |> erased()

    xml =
      for bean <- Map.get(java.xml_beans, class.key, []),
          ref <- bean.refs,
          type = java.xml_ids[ref],
          type != nil,
          do: type

    params ++ xml
  end

  defp entry(%{"field" => field}, beans) when is_binary(field), do: {{"field", field}, beans}
  defp entry(%{"method" => key}, beans) when is_binary(key), do: {{"method", key}, beans}
  defp entry(_point, _beans), do: nil

  # One entry per field or method, sorted; its beans are known only if
  # they are for every point that fills it.
  defp merge(entries) do
    entries
    |> Enum.reject(&is_nil/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {{kind, name}, beans} ->
      if Enum.all?(beans, &is_list/1),
        do: %{kind => name, "beans" => beans |> Enum.concat() |> Enum.uniq() |> Enum.sort()},
        else: %{kind => name}
    end)
  end

  # The beans of a type that arrive at a point of a class. Where the name or the
  # qualifier of the point, or a primary bean, decides and that bean has no condition,
  # the others of the type are not looked at: many beans may have the same type.
  defp picked(nil, _class, _type, _point, _mode), do: []

  defp picked(typed, class, type, point, mode) do
    case decided(typed, &fits?(&1, class, type), point, mode) do
      [_ | _] = beans ->
        if Enum.all?(beans, &(conditions(&1) == [])),
          do: beans,
          else: choose(fitting(typed, class, type), point, mode)

      [] ->
        choose(fitting(typed, class, type), point, mode)
    end
  end

  defp decided(typed, fits?, point, mode) do
    annotations = point["annotations"] || []
    labelled = fn labels, label -> labels |> Map.get(label, []) |> Enum.filter(fits?) end

    case qualifier(annotations) do
      nil when mode == :all ->
        []

      nil ->
        named = labelled.(typed.names, point["name"])
        preferred(named, Enum.filter(typed.primary, fits?), by_name?(annotations))

      name ->
        labelled.(typed.labels, name)
    end
  end

  # The beans of a type that fit a point of a class: not the class's own
  # bean where others fit, and none whose generic types give the type
  # other arguments than the point (`Handler<Order>`), unless none fits.
  # Type variables and wildcards fit anything.
  defp fitting(typed, class, {_name, arguments} = type) do
    likely =
      if arguments == [] or Enum.any?(arguments, &open?/1),
        do: typed.all,
        else: Map.get(typed.closed, arguments, []) ++ typed.open

    case Enum.filter(likely, &fits?(&1, class, type)) do
      [] ->
        others = typed.all |> Enum.reject(&own?(&1, class)) |> unless_none(typed.all)
        others |> Enum.filter(&same_type?(&1, type)) |> unless_none(others)

      fitting ->
        fitting
    end
  end

  defp unless_none([], all), do: all
  defp unless_none(some, _all), do: some

  defp fits?(bean, class, type), do: not own?(bean, class) and same_type?(bean, type)

  defp same_type?(bean, {type, arguments}),
    do: Enum.all?(Map.get(bean.generics, type, []), &same?(&1, arguments))

  defp own?(bean, class), do: bean.classes == [class.key]

  defp same?(theirs, arguments) when length(theirs) == length(arguments) do
    theirs
    |> Enum.zip(arguments)
    |> Enum.all?(fn {a, b} -> open?(a) or open?(b) or a == b end)
  end

  defp same?(_theirs, _arguments), do: true

  defp open?(type), do: String.contains?(type, "?") or not String.contains?(type, ".")

  # The keys of the classes of the beans that arrive at a point, sorted,
  # or nil where none is chosen or a chosen one has no known class.
  defp arriving([]), do: nil

  defp arriving(chosen) do
    if Enum.all?(chosen, &is_list(&1.classes)),
      do: chosen |> Enum.flat_map(& &1.classes) |> Enum.uniq() |> Enum.sort()
  end

  @doc """
  The beans among `typed` (those of the point's type, as maps with
  `names` and, where known, `primary`, `qualifiers` and `conditions`) that
  Spring puts into the `point` (`name`, `annotations`), by the rules of the module
  documentation; `mode` is `:all` for a point that takes every bean of
  its type.
  """
  @spec choose([map()], point(), :one | :all) :: [map()]
  def choose(typed, point, mode \\ :one) do
    chosen = chosen(typed, point, mode)

    if chosen == [] or length(chosen) == length(typed),
      do: chosen,
      else: chosen ++ choose(without(typed, chosen), point, mode)
  end

  # The beans that may be there where the conditions of the chosen ones do
  # not hold.
  defp without(typed, chosen) do
    missing = chosen |> Enum.map(&conditions/1) |> Enum.uniq()

    Enum.reject(typed, fn bean ->
      Enum.any?(missing, &Conditions.implied?(conditions(bean), &1))
    end)
  end

  defp conditions(bean), do: Map.get(bean, :conditions, [])

  defp chosen(typed, point, mode) do
    annotations = point["annotations"] || []

    case qualifier(annotations) do
      nil when mode == :all -> typed
      nil -> one(typed, point["name"], by_name?(annotations))
      name -> Enum.filter(typed, &(name in &1.names or name in Map.get(&1, :qualifiers, [])))
    end
  end

  defp one([_only] = typed, _name, _by_name?), do: typed

  defp one(typed, name, by_name?) do
    primary = Enum.filter(typed, &Map.get(&1, :primary, false))

    typed
    |> Enum.filter(&(name in &1.names))
    |> preferred(primary, by_name?)
    |> unless_none(typed)
  end

  defp preferred([_ | _] = named, _primary, true), do: named
  defp preferred(_named, [_] = primary, _by_name?), do: primary
  defp preferred(named, _primary, _by_name?), do: named

  # The bean name that the annotations of a point or a bean ask for.
  @doc "Whether a class or `@Bean` method is the primary one of its type."
  @spec primary?(java(), Element.t()) :: boolean()
  def primary?(java, element), do: Stereotypes.has?(java, Classes.annotations(element), @primary)

  @doc "The name that the annotations of a point ask for, or nil."
  @spec qualifier([map()] | nil) :: String.t() | nil
  def qualifier(annotations) do
    Enum.find_value(annotations || [], fn a ->
      cond do
        a["type"] == @qualifier or a["type"] in @named -> Classes.string(a, "value")
        a["type"] in @resource -> Classes.string(a, "name")
        true -> nil
      end
    end)
  end

  defp by_name?(annotations), do: Enum.any?(annotations, &(&1["type"] in @resource))

  # The (generic) type of the beans that a point of a (generic) type
  # takes, and whether it takes all of them.
  defp wanted(type) do
    if String.ends_with?(type, "[]") do
      {String.trim_trailing(type, "[]"), :all}
    else
      case Classes.type_arguments(type) do
        {raw, [_ | _] = args} when raw in @all -> {element(args), :all}
        {raw, [_ | _] = args} when raw in @one -> {element(args), :one}
        _ -> {type, :one}
      end
    end
  end

  defp element(arguments),
    do: arguments |> List.last() |> String.replace_prefix("? extends ", "")

  defp erased(type), do: type |> Classes.type_arguments() |> elem(0)

  ## Beans

  # The beans that the classes with a stereotype and the Spring XML files
  # declare, by each type they can be injected as. A bean is a map of its
  # `names`, its declared `type`, all `types` it can be injected as and
  # the arguments of the generic ones among them (`generics`), its `classes` (the keys of
  # the classes its objects may be of, or of the function of a lambda;
  # nil if unknown), whether it is `primary`, and its `qualifiers`.
  defp index(java, beans) do
    for candidate <- Enum.flat_map(beans, &declared(java, &1)) ++ xml(java),
        candidate <- product(java, candidate),
        type <- candidate.types,
        reduce: %{} do
      acc -> Map.update(acc, type, [candidate], &[candidate | &1])
    end
    |> Map.new(fn {type, beans} -> {type, typed(type, beans)} end)
  end

  # The beans of a type: all, by name, by name or qualifier, the primary ones, and by the
  # type arguments they give the type (`closed`), beside those that may fit any (`open`).
  defp typed(type, beans) do
    by_arguments = Enum.group_by(beans, &closed(&1, type))

    %{
      all: beans,
      names: by_label(beans, &Enum.uniq(&1.names)),
      labels: by_label(beans, &Enum.uniq(&1.names ++ Map.get(&1, :qualifiers, []))),
      primary: Enum.filter(beans, &Map.get(&1, :primary, false)),
      closed: Map.delete(by_arguments, nil),
      open: Map.get(by_arguments, nil, [])
    }
  end

  defp by_label(beans, labels) do
    for(bean <- beans, label <- labels.(bean), do: {label, bean})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp closed(bean, type) do
    with [arguments] <- Map.get(bean.generics, type, []),
         false <- arguments == [] or Enum.any?(arguments, &open?/1),
         do: arguments,
         else: (_ -> nil)
  end

  defp declared(java, class), do: itself(java, class) ++ by_methods(java, class)

  defp itself(java, class) do
    if bean_class?(class) and not Map.has_key?(java.xml_beans, class.key),
      do: [
        java
        |> candidate([Stereotypes.bean_name(java, class)], class.key, [class.key], class)
        |> Map.merge(%{conditions: Conditions.of(java, class), from: class.key})
      ],
      else: []
  end

  defp by_methods(java, class) do
    for m <- Classes.methods(java, class),
        [bean | _] <- [Stereotypes.find(java, Classes.annotations(m), @bean)],
        do:
          java
          |> candidate(method_names(bean, m), m.attributes["returns"], returned(m), m)
          |> Map.merge(%{conditions: Conditions.of_bean(java, class, m), from: m.key})
  end

  @doc """
  The beans that `@Bean` methods of the classes, Spring XML files and the
  FactoryBeans among them make, each with its `names`, its declared `type`,
  the keys of the `classes` its objects may be of, or of the function of a
  lambda (nil if unknown), its `conditions`, and the `class` whose `@Bean`
  method makes it, if one does.
  """
  @spec made(java(), [Element.t()], bean?()) :: [
          %{
            names: [String.t()],
            type: String.t(),
            classes: [String.t()] | nil,
            conditions: Conditions.t(),
            class: Element.t() | nil
          }
        ]
  def made(java, classes, bean?) do
    by_methods =
      for class <- classes, bean <- by_methods(java, class), do: Map.put(bean, :class, class)

    factories =
      for class <- classes,
          bean?.(class),
          bean <- itself(java, class),
          factory?(bean),
          do: Map.put(bean, :class, nil)

    for bean <- by_methods ++ factories ++ Enum.map(xml(java), &Map.put(&1, :class, nil)),
        made <- product(java, bean),
        do: Map.take(made, [:names, :type, :classes, :conditions, :class])
  end

  defp xml(java) do
    for {key, beans} <- java.xml_beans,
        class = java.types[key],
        class != nil,
        bean <- beans,
        names = Enum.filter([bean.id | bean.names], &is_binary/1),
        names = if(names == [], do: [key <> "#0"], else: names),
        do: java |> candidate(names, key, [key], class) |> Map.put(:from, key)
  end

  defp candidate(java, names, type, classes, element) do
    annotations = Classes.annotations(element)

    typed(java, type, element.attributes["generic_returns"], classes, %{
      names: names,
      conditions: [],
      primary: Stereotypes.has?(java, annotations, @primary),
      qualifiers: annotations |> qualifier() |> List.wrap()
    })
  end

  # The types above an executor of Spring, which the map knows by its name alone.
  defp executor("org.springframework." <> name) do
    [name | _] = name |> String.split(".") |> Enum.reverse()

    cond do
      name in ["TaskExecutor", "SyncTaskExecutor"] ->
        [@executor, @task_executor]

      name =~ ~r/\w(TaskExecutor|PoolTaskScheduler)$/ ->
        [@executor, @task_executor, @async_executor]

      true ->
        []
    end
  end

  defp executor(_name), do: []

  # The candidate with its declared type and classes: all types it can be
  # injected as (those, their super types in the map and the types those
  # name; `Object` tells nothing), and the generic types among them.
  defp typed(java, type, generic, classes, candidate) do
    keys = Enum.filter([type | classes || []], &is_binary/1)

    line =
      for key <- keys,
          class = java.types[key],
          class != nil,
          c <- Classes.hierarchy(java, class),
          do: c

    named =
      for %Element{key: key, attributes: a} <- line,
          name <- [key, a["super"] | Map.get(a, "interfaces", [])],
          is_binary(name),
          do: name

    jdk = for name <- keys ++ named, %{supertypes: above} <- [Jdk.type(name)], up <- above, do: up

    executor = Enum.flat_map(keys ++ named, &executor/1)

    generics =
      for key <- keys,
          class = java.types[key],
          class != nil,
          bounds = bounds(java, class),
          %Element{key: at, attributes: a} <- Classes.hierarchy(java, class),
          name <- [a["generic_super"] | Map.get(a, "generic_interfaces") || []],
          is_binary(name),
          do: bind(name, bounds[at])

    Map.merge(candidate, %{
      type: type,
      types: Enum.uniq(keys ++ named ++ jdk ++ executor) -- [@object],
      generics:
        (List.wrap(generic) ++ generics)
        |> Enum.map(&Classes.type_arguments/1)
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)),
      classes: classes
    })
  end

  # What a FactoryBean makes instead of itself; a FactoryBean without a
  # `getObject()` of its own is no candidate.
  defp product(java, candidate) do
    if factory?(candidate) do
      factory = java.types[List.first(candidate.classes || []) || candidate.type]

      case factory && get_object(java, factory) do
        %Element{attributes: a} = m ->
          candidate = %{candidate | from: m.key}
          [typed(java, a["returns"], a["generic_returns"], returned(m), candidate)]

        _ ->
          []
      end
    else
      [candidate]
    end
  end

  defp factory?(candidate), do: Enum.any?(@factories, &(&1 in candidate.types))

  defp get_object(java, factory) do
    java
    |> Classes.super_classes(factory)
    |> Enum.find_value(fn class ->
      Enum.find(Classes.methods(java, class), fn m ->
        Classes.method_name(m) == "getObject" and m.attributes["parameters"] == [] and
          "bridge" not in Map.get(m.attributes, "access", [])
      end)
    end)
  end

  # Objects of the class may exist, or a proxy of the interface.
  defp bean_class?(%Element{attributes: a}) do
    kind = Map.get(a, "kind", "class")
    kind == "interface" or (kind != "annotation" and "abstract" not in Map.get(a, "access", []))
  end

  defp method_names(bean, method) do
    case Enum.filter(Classes.values(bean, "name") ++ Classes.values(bean, "value"), &is_binary/1) do
      [] -> [Classes.method_name(method)]
      names -> names
    end
  end

  # The keys of what a method returns, sorted: for each `return` of its
  # control flow the class it creates, or the function of the lambda or
  # method reference; nil if a return gives something else or the flow
  # is not whole.
  defp returned(%Element{attributes: %{"control_flow" => %{"nodes" => nodes} = flow}})
       when is_list(nodes) do
    made = for %{"kind" => "return"} = n <- nodes, key <- created(n["value"], nodes, 0), do: key

    if flow["truncated"] != true and made != [] and :unknown not in made,
      do: made |> Enum.uniq() |> Enum.sort()
  end

  defp returned(_method), do: nil

  defp created(%{"node" => i}, nodes, _depth) when is_integer(i) do
    case Enum.at(nodes, i) do
      %{"kind" => "create", "class" => class} when is_binary(class) -> [class]
      %{"kind" => "call", "lambda" => true, "method" => key} when is_binary(key) -> [key]
      _ -> [:unknown]
    end
  end

  defp created(%{"one_of" => values}, nodes, depth) when is_list(values) and depth < 8,
    do: Enum.flat_map(values, &created(&1, nodes, depth + 1))

  defp created(_value, _nodes, _depth), do: [:unknown]

  ## Injection points

  @doc """
  The injection points of a class (see the module documentation), those
  of its super classes included. With `bean?` false, the class is no
  bean of its own: only what is annotated counts, not its only
  constructor.
  """
  @spec points(java(), Element.t(), boolean()) :: [point()]
  def points(java, class, bean? \\ true) do
    line = Classes.super_classes(java, class)
    bounds = bounds(java, class)

    fields =
      for c <- line,
          f <- Map.get(c.attributes, "fields", []),
          "static" not in Map.get(f, "access", []),
          point?(java, f["annotations"] || [], true),
          do: f |> Map.merge(%{"field" => f["name"], "in" => c.key}) |> bound(bounds[c.key])

    methods = for c <- line, p <- method_points(java, c), do: bound(p, bounds[c.key])
    Enum.uniq_by(fields, & &1["name"]) ++ constructor_points(java, class, bean?) ++ methods
  end

  # What each super class's type parameters stand for in a class, by key.
  defp bounds(java, class),
    do: Map.new(Classes.lineage(java, class.key), fn {base, bound} -> {base.key, bound} end)

  # A point of a super class with its type parameters replaced; one that
  # stands for nothing known leaves the type that the compiler kept.
  defp bound(point, bound) do
    case bind(point["generic_type"], bound) do
      "?" -> Map.delete(point, "generic_type")
      type -> Map.put(point, "generic_type", type)
    end
  end

  defp bind(type, bound) when type == nil or bound == nil or bound == %{}, do: type

  defp bind(type, bound) do
    Regex.replace(~r/(?<![\w.$])[A-Za-z_$][\w$]*(?![\w.$])/, type, fn name ->
      Map.get(bound, name, name) || "?"
    end)
  end

  defp point?(java, annotations, resource?) do
    names = if resource?, do: [@autowired | @inject] ++ @resource, else: [@autowired | @inject]

    Enum.any?(names, &Stereotypes.has?(java, annotations, &1)) and
      not Stereotypes.has?(java, annotations, @value)
  end

  defp constructor_points(java, class, bean?) do
    constructors =
      Enum.filter(Classes.methods(java, class), &(Classes.method_name(&1) == "<init>"))

    injecting =
      case constructors do
        [only] when bean? -> [only]
        many -> Enum.filter(many, &point?(java, Classes.annotations(&1), false))
      end

    for m <- injecting,
        {point, i} <- Enum.with_index(parameters(m)),
        not Stereotypes.has?(java, point["annotations"], @value),
        field <- with([] <- Classes.stored(java, m, i), do: [nil]),
        do: Map.merge(point, %{"field" => field, "parameter" => {m.key, i}})
  end

  # The points among the methods a class declares: the parameters of
  # annotated methods (of a setter with its field) and `@Lookup` methods.
  defp method_points(java, class) do
    for m <- Classes.methods(java, class),
        Classes.method_name(m) != "<init>",
        annotations = Classes.annotations(m),
        point <- method_point(java, m, annotations),
        do: point
  end

  defp method_point(java, m, annotations) do
    cond do
      Stereotypes.has?(java, annotations, @lookup) ->
        name =
          Enum.find_value(
            Stereotypes.find(java, annotations, @lookup),
            &Classes.string(&1, "value")
          )

        named = if name, do: [%{"type" => @qualifier, "values" => %{"value" => name}}], else: []

        [
          %{
            "name" => nil,
            "type" => m.attributes["returns"],
            "generic_type" => m.attributes["generic_returns"],
            "annotations" => named,
            "method" => m.key
          }
        ]

      point?(java, annotations, true) ->
        field =
          case m.attributes["property"] do
            %{"access" => "write", "name" => name} -> name
            _ -> nil
          end

        for {point, i} <- Enum.with_index(parameters(m)),
            not Stereotypes.has?(java, point["annotations"], @value) do
          point
          |> Map.put("parameter", {m.key, i})
          |> Map.put("annotations", point["annotations"] ++ annotations)
          |> Map.put("field", field)
          |> Map.update!("name", &(&1 || field))
        end

      true ->
        []
    end
  end

  # The parameters of a method, shaped like fields.
  defp parameters(%Element{attributes: a}) do
    types = Map.get(a, "parameters", [])
    generic = Map.get(a, "generic_parameters") || []
    names = Map.get(a, "parameter_names") || []
    annotations = Map.get(a, "parameter_annotations") || []

    for {type, i} <- Enum.with_index(types) do
      %{
        "name" => Enum.at(names, i),
        "type" => type,
        "generic_type" => Enum.at(generic, i),
        "annotations" => Enum.at(annotations, i) || []
      }
    end
  end

  defp generic(point), do: point["generic_type"] || point["type"]
end
