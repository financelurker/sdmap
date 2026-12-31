# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Proxied do
  @moduledoc """
  The beans whose methods Spring's proxies may wrap, and the code that runs
  behind each of these methods:

    * the classes with a Spring stereotype or in an `@Import`, and those
      that Spring XML declares;
    * what a `@Bean` method, or the `getObject()` of a `FactoryBean`,
      returns, as `SdmapJavaFlow.Injection` reads it: the class that it
      creates, also behind an interface, or the lambda. If it may be one of
      several, each is possible; so is each class of the declared type if
      the code does not tell. A bean whose class or interface the map does
      not hold (an `Executor`) is a `library` bean;
    * the repositories of Spring Data, known only by their interface. A
      method of a fragment runs the class that `SdmapSpring.Fragments`
      finds, which Spring makes a bean, too.
  """

  alias SdmapJavaFlow.{Conditions, Injection, Stereotypes}
  alias SdmapSdk.Element
  alias SdmapSpring.{Beans, Data, Fragments, Java}

  @import "org.springframework.context.annotation.Import"

  @typedoc """
  A bean: its class, or the interface it is known by (`kind`); its `names`,
  each with whether it is sure that this is the bean of that name; and its
  `methods`, each as the code that runs with the method that declares it.
  They differ only for an interface, where the code is elsewhere (a lambda,
  a fragment).
  """
  @type bean :: %{
          class: Element.t(),
          kind: :class | :interface,
          names: [{String.t(), boolean()}],
          methods: [{Element.t(), Element.t()}]
        }

  @typedoc """
  A `@Bean` method whose bean the map does not hold, with the class that has the method:
  the `type` it makes, the class or a lambda, the one it `declared`, and whether it has no
  condition.
  """
  @type library :: %{
          name: String.t(),
          type: String.t(),
          declared: String.t(),
          sure?: boolean(),
          class: Element.t()
        }

  @typedoc """
  The beans of an artifact; `conditional`: the keys of the classes that are
  beans only under a condition (`SdmapJavaFlow.Conditions`), however they are
  declared.
  """
  @type t :: %{beans: [bean()], library: [library()], conditional: MapSet.t(String.t())}

  @typedoc """
  The beans that run each code, by its id: the keys of those that have it
  as a method of their own class or a type above it (`own`), and of those
  that only lead to it (`behind`).
  """
  @type running :: %{String.t() => %{own: [String.t()], behind: [String.t()]}}

  @doc "The classes among `classes` that surely are beans."
  @spec classes(t()) :: [Element.t()]
  def classes(%{beans: beans}), do: for(%{kind: :class} = b <- beans, sure?(b), do: b.class)

  @doc "Whether the class surely is a bean."
  @spec sure?(%{:names => [{String.t(), boolean()}], optional(atom()) => term()}) :: boolean()
  def sure?(%{names: names}), do: Enum.any?(names, &elem(&1, 1))

  @doc "Finds the beans among the artifact's `classes`."
  @spec find(Java.t(), [Element.t()]) :: t()
  def find(java, classes) do
    known = Map.new(classes, &{&1.key, &1})
    repositories = Enum.filter(classes, &Data.repository?(java, &1))
    fragments = Fragments.classes(java, repositories)
    made = Injection.made(java, classes, &(Beans.stereotypes(java, &1) != []))
    below = if Enum.any?(made, &(&1.classes == nil)), do: below(java, classes), else: %{}
    made = Enum.map(made, &{&1, objects(java, {known, below}, &1)})

    {lambdas, named} =
      made |> Enum.flat_map(&elem(&1, 1)) |> Enum.split_with(&match?({:lambda, _, _}, &1))

    imports = imports(java, classes)
    own = declared_classes(java, classes, imports)
    declared = own ++ (fragments |> Map.values() |> Enum.concat())
    declared = for class <- declared, do: {class.key, {Stereotypes.bean_name(java, class), true}}

    %{
      beans:
        of_classes(java, classes, declared ++ named) ++
          Enum.map(repositories, &of_repository(java, &1, fragments[&1.key])) ++
          of_lambdas(lambdas),
      library: library(made),
      conditional: conditional(java, own, imports, made)
    }
  end

  # The classes that no declaration makes a bean without a condition.
  defp conditional(java, own, imports, made) do
    by_class =
      for class <- own, reasons <- declarations(java, class, imports), do: {class.key, reasons}

    by_method =
      for {%{conditions: conditions}, objects} <- made,
          {key, _name} when is_binary(key) <- objects,
          do: {key, conditions}

    (by_class ++ by_method)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.filter(fn {_key, declared} -> [] not in declared end)
    |> MapSet.new(&elem(&1, 0))
  end

  # The conditions of the class, for each place that makes it a bean: its
  # stereotype, or else each `@Import`.
  defp declarations(java, class, imports) do
    own = Conditions.of(java, class)

    if is_map_key(java.xml_beans, class.key),
      do: [[]],
      else:
        if(stereotype?(java, class), do: [own], else: Enum.map(imports[class.key], &(&1 ++ own)))
  end

  # The classes that are beans by their stereotype or an `@Import`.
  defp declared_classes(java, classes, imports) do
    for %{attributes: %{"kind" => "class"}} = class <- classes,
        is_map_key(imports, class.key) or stereotype?(java, class),
        do: class
  end

  defp stereotype?(java, class), do: Beans.stereotypes(java, class) -- ["xml_bean"] != []

  defp of_classes(java, classes, named) do
    names = named |> Enum.uniq() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for %{key: key} = class <- classes, is_map_key(names, key) do
      methods = Java.methods(java, class) ++ Java.inherited(java, class)
      %{class: class, kind: :class, names: names[key], methods: Enum.map(methods, &{&1, &1})}
    end
  end

  @doc """
  The beans, where some are known to be proxies for an object of a class
  (`wrapped`, by name): such a bean may be of that class, and of no other
  that its declared type allows.
  """
  @spec refined(t(), Java.t(), %{String.t() => Element.t()}) :: t()
  def refined(proxied, _java, wrapped) when wrapped == %{}, do: proxied

  def refined(proxied, java, wrapped) do
    names = Enum.group_by(wrapped, fn {_, class} -> class.key end, &elem(&1, 0))

    beans =
      for bean <- proxied.beans,
          kept = Enum.reject(bean.names, fn {n, _} -> is_map_key(wrapped, n) end),
          own = if(bean.kind == :class, do: possibly(names[bean.class.key]), else: []),
          kept ++ own != [],
          do: %{bean | names: kept ++ own}

    known = for %{kind: :class} = b <- beans, into: MapSet.new(), do: b.class.key

    others =
      for {key, names} <- Enum.sort(names), key not in known do
        %{object(java, java.types[key]) | names: possibly(names)}
      end

    %{proxied | beans: beans ++ others}
  end

  defp possibly(names), do: for(name <- names || [], do: {name, false})

  @doc "An object of a class that a proxy made by hand wraps, as a bean without a name."
  @spec object(Java.t(), Element.t()) :: bean()
  def object(java, class),
    do: java |> of_classes([class], [{class.key, {nil, true}}]) |> hd()

  defp of_repository(java, repository, fragments) do
    %{
      class: repository,
      kind: :interface,
      names: [{Stereotypes.bean_name(java, repository), true}],
      methods: repository_methods(java, repository, fragments)
    }
  end

  defp of_lambdas(lambdas) do
    for {:lambda, {interface, method}, name} <- lambdas,
        do: %{class: interface, kind: :interface, names: [name], methods: [method]}
  end

  defp library(made) do
    for {%{class: %Element{} = class} = bean, []} <- made,
        do: %{
          name: hd(bean.names),
          type: hd(bean.classes || [bean.type]),
          declared: bean.type,
          sure?: bean.conditions == [],
          class: class
        }
  end

  # The classes in an `@Import`, each with the conditions of the classes
  # that import it.
  defp imports(java, classes) do
    for(
      class <- classes,
      a <- Java.find(java, Java.annotations(class), @import),
      %{"class" => name} <- Java.values(a, "value"),
      do: {name, Conditions.of(java, class)}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # What a bean may be, each with its name and whether that is sure; nothing
  # if the map does not hold it.
  defp objects(_java, {known, below}, %{classes: nil, type: type, names: [name | _]}) do
    case {known[type], below[type] || []} do
      {%Element{attributes: %{"kind" => "class"} = a}, below} ->
        if below == [] or "abstract" not in (a["access"] || []),
          do: [{type, {name, true}}],
          else: possible(below, name)

      {_, below} ->
        possible(below, name)
    end
  end

  defp objects(java, {known, _below}, %{classes: classes, type: type, names: [name | _]}) do
    for key <- classes, object = object(java, known, key, type), object != nil do
      sure? = match?([_], classes)

      case object do
        {_interface, _method} = lambda -> {:lambda, lambda, {name, sure?}}
        key -> {key, {name, sure?}}
      end
    end
  end

  defp object(java, known, key, type) do
    cond do
      is_map_key(known, key) -> key
      String.contains?(key, "#") -> lambda(java, key, java.types[type])
      true -> nil
    end
  end

  # The interface of a lambda with its only abstract method and the code.
  defp lambda(java, key, %Element{attributes: %{"kind" => "interface"}} = interface) do
    with %Element{} = code <- Java.method(java, key),
         [method] <- Enum.filter(declared(java, interface), &abstract?/1),
         do: {interface, {code, method}},
         else: (_ -> nil)
  end

  defp lambda(_java, _key, _type), do: nil

  defp possible(classes, name), do: for(key <- classes, do: {key, {name, false}})

  # The keys of the classes at or below each type that may have objects,
  # sorted, by the name of the type.
  defp below(java, classes) do
    for %{key: key, attributes: %{"kind" => "class"} = a} = class <- classes,
        "abstract" not in (a["access"] || []),
        name <- above(java, class),
        name != "java.lang.Object" do
      {name, key}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp above(java, class) do
    for %{key: key, attributes: a} <- Java.hierarchy(java, class),
        name <- [key, a["super"] | a["interfaces"] || []],
        is_binary(name),
        uniq: true,
        do: name
  end

  # The methods of a repository, each with the code of the fragment that
  # runs it, if one does.
  defp repository_methods(java, repository, fragments) do
    code =
      for class <- Enum.reverse(fragments),
          m <- Java.methods(java, class) ++ Java.inherited(java, class),
          into: %{},
          do: {Java.signature(m), m}

    for m <- declared(java, repository), do: {Map.get(code, Java.signature(m), m), m}
  end

  # The methods of an interface and those above it, each once.
  defp declared(java, interface) do
    for(i <- Java.hierarchy(java, interface), m <- Java.methods(java, i), do: m)
    |> Enum.uniq_by(&Java.signature/1)
    |> Enum.reject(fn m -> Enum.any?(~w(private static), &(&1 in access(m))) end)
  end

  defp abstract?(m), do: "abstract" in access(m)
  defp access(m), do: m.attributes["access"] || []

  @doc "Which beans run each code (see `t:running/0`)."
  @spec running([bean()]) :: running()
  def running(beans) do
    for(b <- beans, {code, _} = m <- b.methods, do: {code.id, {place(b, m), b.class.key}})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, keys} ->
      {id, %{own: for({:own, k} <- keys, do: k), behind: for({:behind, k} <- keys, do: k)}}
    end)
  end

  defp place(%{kind: :class}, _method), do: :own
  defp place(_bean, {%{id: id}, %{id: id}}), do: :own
  defp place(_bean, _method), do: :behind

  @doc """
  Whether code runs surely for the beans it is `chosen` for (their keys,
  each with whether that is sure), and the keys of their classes if a link
  must name them, since other beans run the same code (`scope.objects`).
  Behind a bean that is known by its interface, the object that runs the
  code is not the bean: then a link names none, and is sure if it is for
  all these beans, or for all that have the code themselves.
  """
  @spec for_beans(running(), String.t(), [{String.t(), boolean()}]) ::
          {boolean(), [String.t()] | nil}
  def for_beans(running, id, chosen) do
    %{own: own, behind: behind} = running[id]
    chosen = Map.new(Enum.sort(chosen))

    if behind == [] do
      keys = chosen |> Map.keys() |> Enum.sort()
      {Enum.all?(Map.values(chosen)), if(own -- keys != [], do: keys)}
    else
      all? = fn keys -> keys != [] and Enum.all?(keys, &(chosen[&1] == true)) end
      {all?.(behind) or all?.(own), nil}
    end
  end
end
