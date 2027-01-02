# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.RepositoryBase do
  @moduledoc """
  A custom base class of Spring Data JPA repositories:
  `@EnableJpaRepositories(repositoryBaseClass = ShopRepositoryImpl.class)`
  makes a class of the artifact, typically a subclass of
  `SimpleJpaRepository<T, ID>`, the implementation of every repository in
  the annotation's packages (`basePackages`, `value`,
  `basePackageClasses`, else the package of the annotated class). Its
  methods, such as `refresh(entity)` or `softDelete(id)`, are declared in a
  `@NoRepositoryBean` interface that the repositories extend.

  The base class's code does not know its entity, so what a method of it
  does is read from its code as access types only: `reads` and `writes`
  of what it uses through the EntityManager, a Hibernate Session or a
  HibernateTemplate (`SdmapSpring.EntityManager`: an entity by its type, a
  query by its statement, such as `update … set` for a query whose entity
  the code assembles), and of the methods it calls of itself and of
  Spring Data, by their names like derived queries. `SdmapSpring.Data`
  applies them to the tables of each repository's entity.

  A factory of the application may set the base class instead
  (`repositoryFactoryBeanClass`): then it is the one that the code of the
  factory gives to `setRepositoryBaseClass` or returns from
  `getRepositoryBaseClass`, if that is one class.

  Only an annotation of the artifact's own classes counts, with a base
  class that the map holds.
  """

  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapSdk.Element
  alias SdmapSpring.{EntityManager, Java, Lifecycle}

  @enable "org.springframework.data.jpa.repository.config.EnableJpaRepositories"

  @reads ~w(find read get query search stream exists count refresh)
  @writes ~w(delete remove save persist merge update insert)
  # The methods of Spring Data's JPA repositories that a base class calls
  # of its super class, by their access type.
  @repository_methods Map.merge(
                        Map.new(
                          ~w(findAll findById findAllById findOne findBy existsById exists count
                             getById getReferenceById getOne),
                          &{&1, "reads"}
                        ),
                        Map.new(
                          ~w(save saveAll saveAndFlush saveAllAndFlush delete deleteById deleteAll
                             deleteAllById deleteInBatch deleteAllInBatch deleteAllByIdInBatch),
                          &{&1, "writes"}
                        )
                      )
  @read_statements ~w(SELECT FROM WITH)
  @write_statements ~w(UPDATE DELETE INSERT MERGE)

  @typedoc "The access types of a method, each with the events of the entity (`SdmapSpring.Lifecycle`)."
  @type types :: %{String.t() => [String.t()]}

  @typedoc """
  A base class: the package prefixes of the repositories it serves, the types
  `above` it, and the access types of its methods.
  """
  @type t :: %{
          packages: [String.t()],
          above: MapSet.t(String.t()),
          methods: %{method() => types()}
        }

  @typedoc "A method by its name and its number of parameters."
  @type method :: {String.t(), non_neg_integer()}

  @doc """
  The base classes that the artifact's `@EnableJpaRepositories`
  annotations name, sorted by the class that declares them. `read`
  returns a class's bytes.
  """
  @spec bases(Java.t(), (Element.t() -> {:ok, binary()} | {:error, term()})) :: [t()]
  def bases(java, read) do
    for class <- Java.classes(java),
        a <- Java.find(java, Java.annotations(class), @enable),
        name <- named(java, a, read),
        base = java.types[name],
        base != nil,
        do: %{
          packages: packages(a, class),
          above: MapSet.new(Java.hierarchy(java, base), & &1.key),
          methods: methods(base, read)
        }
  end

  defp named(java, annotation, read) do
    case {Java.values(annotation, "repositoryBaseClass"),
          Java.values(annotation, "repositoryFactoryBeanClass")} do
      {[%{"class" => name}], _} -> [name]
      {[], [%{"class" => factory}]} -> given_by(java, [factory], %{}, read)
      _ -> []
    end
  end

  # The base class that the code of a factory names: it, a class above it or one that they
  # create sets it or returns it. None if they name several, as the code decides then.
  defp given_by(java, [name | rest], found, read) when is_map_key(found, name),
    do: given_by(java, rest, found, read)

  defp given_by(java, [name | rest], found, read) do
    methods =
      with %Element{} = class <- java.types[name],
           {:ok, bytes} <- read.(class),
           {:ok, parsed} <- ClassFile.parse(bytes) do
        parsed.methods
      else
        _ -> []
      end

    created = for m <- methods, {:call, {class, "<init>", _}} <- m.sequence, do: class
    given_by(java, created ++ rest, Map.put(found, name, Enum.flat_map(methods, &gives/1)), read)
  end

  defp given_by(_java, [], found, _read) do
    case found |> Map.values() |> Enum.concat() |> Enum.uniq() do
      [name] -> [name]
      _ -> []
    end
  end

  defp gives(%{name: "getRepositoryBaseClass", sequence: sequence}),
    do: for({:class, name} <- sequence, do: name)

  defp gives(%{sequence: sequence}) do
    for {{:class, name}, {:call, {_, "setRepositoryBaseClass", _}}} <-
          Enum.zip(sequence, Enum.drop(sequence, 1)),
        do: name
  end

  @doc """
  The access types of a method of the base class that serves
  `repository` (a class name), or nil if none serves it or the base class
  has no such method. With several, the longest package wins.
  """
  @spec types([t()], String.t(), method()) :: types() | nil
  def types(bases, repository, method) do
    bases
    |> Enum.flat_map(fn b -> for p <- b.packages, serves?(p, repository), do: {p, b} end)
    |> Enum.max_by(fn {p, _} -> byte_size(p) end, fn -> nil end)
    |> case do
      nil -> nil
      {_, base} -> base.methods[method]
    end
  end

  @doc "A method by its name and its number of parameters."
  @spec method(String.t(), String.t()) :: method()
  def method(name, descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {parameters, _}} -> {name, length(parameters)}
      :error -> {name, 0}
    end
  end

  @doc """
  The access types of a method that the `interface` declares and a base class implements,
  sorted.
  """
  @spec implemented([t()], String.t(), method()) :: [String.t()]
  def implemented(bases, interface, method) do
    for(b <- bases, interface in b.above, {type, _} <- b.methods[method] || %{}, do: type)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp serves?("", _repository), do: true
  defp serves?(package, repository), do: String.starts_with?(repository, package <> ".")

  @doc """
  The package prefixes that an `@EnableJpaRepositories` annotation on
  `class` holds for, sorted: those it names, else the package of the class.
  """
  @spec packages(map(), Element.t()) :: [String.t()]
  def packages(annotation, class) do
    named =
      Enum.filter(
        Java.values(annotation, "basePackages") ++ Java.values(annotation, "value"),
        &is_binary/1
      )

    classes = for %{"class" => c} <- Java.values(annotation, "basePackageClasses"), do: package(c)

    case named ++ classes do
      [] -> [package(class.key)]
      found -> found |> Enum.uniq() |> Enum.sort()
    end
  end

  defp package(name) do
    case String.split(name, ".") |> Enum.drop(-1) do
      [] -> ""
      parts -> Enum.join(parts, ".")
    end
  end

  # The access types of the base class's own methods (not constructors
  # or static initializers), by name and number of parameters: what each uses directly
  # and what the methods of the class that it calls use; else, if its code
  # shows none, what its name says.
  defp methods(base, read) do
    with {:ok, bytes} <- read.(base),
         {:ok, parsed} <-
           ClassFile.parse(bytes,
             arguments: EntityManager.argument_targets(),
             addresses: EntityManager.query_targets()
           ) do
      own = for m <- parsed.methods, not String.starts_with?(m.name, "<"), do: m
      direct = group(own, &direct_types(&1, base.key))
      calls = group(own, &own_calls(&1, base.key))

      for {method, _} <- direct,
          types = method_types(method, direct, calls),
          types != %{},
          into: %{},
          do: {method, types}
    else
      _ -> %{}
    end
  end

  defp method_types({name, _} = method, direct, calls) do
    case direct[method] ++ Enum.flat_map(calls[method], &Map.get(direct, &1, [])) do
      [] -> by_name(name, kind(name))
      found -> found |> Enum.reduce(%{}, &put_type/2) |> loads(name)
    end
  end

  # What reads in the place of a finder of Spring Data loads entities, also by a query whose
  # code does not show it. A deletion may be another statement (`update … set deleted`).
  defp loads(%{"reads" => []} = types, name) when is_map_key(@repository_methods, name),
    do: %{types | "reads" => Lifecycle.repository_events(name)}

  defp loads(types, _name), do: types

  # Of a method that replaces one of Spring Data, the name also tells what it does to the entity.
  defp by_name(_name, nil), do: %{}

  defp by_name(name, type) when is_map_key(@repository_methods, name),
    do: %{type => Lifecycle.repository_events(name)}

  defp by_name(_name, type), do: %{type => []}

  defp put_type({type, events}, types),
    do: Map.update(types, type, events, &Enum.uniq(&1 ++ events))

  defp group(methods, fun) do
    methods
    |> Enum.group_by(&method(&1.name, &1.descriptor), fun)
    |> Map.new(fn {method, lists} -> {method, lists |> Enum.concat() |> Enum.uniq()} end)
  end

  defp direct_types(m, key) do
    uses = for {use, call} <- EntityManager.uses(m), type = use_type(use, call), do: type

    inherited =
      for {:call, {owner, name, _}} <- m.sequence,
          owner == key or String.starts_with?(owner, "org.springframework.data."),
          type = @repository_methods[name],
          type != nil,
          do: {type, Lifecycle.repository_events(name)}

    Enum.uniq(uses ++ inherited)
  end

  defp own_calls(m, key) do
    for {:call, {^key, name, descriptor}} <- m.sequence,
        uniq: true,
        do: method(name, descriptor)
  end

  defp use_type({:entity, type, _classes, _heuristic}, call), do: {type, entity_events(call)}

  # A statement counts where it is created: here, only the names of methods are followed.
  defp use_type({:statement, value}, _call) do
    case EntityManager.statement(value) do
      {:query, text, _native?} ->
        text |> SdmapJavaArchive.Addresses.render(fn _ -> nil end) |> statement_type()

      {:entity, _class, _call} ->
        {"writes", []}

      _ ->
        nil
    end
  end

  defp entity_events(%{call: {owner, name, _}}), do: Lifecycle.call_events(owner, name)

  defp statement_type(text) do
    case SdmapSql.tokens(text) do
      [{:word, w} | _] ->
        keyword = String.upcase(w)

        cond do
          keyword in @read_statements -> {"reads", []}
          keyword in @write_statements -> {"writes", []}
          true -> nil
        end

      _ ->
        nil
    end
  end

  defp kind(name) do
    cond do
      Enum.any?(@writes, &String.starts_with?(name, &1)) -> "writes"
      Enum.any?(@reads, &String.starts_with?(name, &1)) -> "reads"
      true -> nil
    end
  end
end
