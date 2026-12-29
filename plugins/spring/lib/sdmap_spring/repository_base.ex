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

  Only an annotation of the artifact's own classes counts, with a base
  class that the artifact holds.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapSdk.Element
  alias SdmapSpring.{EntityManager, Java}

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

  @typedoc """
  A base class: the package prefixes of the repositories it serves, and
  the access types of its methods by name, each sorted.
  """
  @type t :: %{packages: [String.t()], methods: %{String.t() => [String.t()]}}

  @doc """
  The base classes that the artifact's `@EnableJpaRepositories`
  annotations name, sorted by the class that declares them. `read`
  returns a class's bytes.
  """
  @spec bases(Java.t(), (Element.t() -> {:ok, binary()} | {:error, term()})) :: [t()]
  def bases(java, read) do
    for class <- Java.classes(java),
        a <- Java.find(java, Java.annotations(class), @enable),
        %{"class" => name} <- Java.values(a, "repositoryBaseClass"),
        base = java.classes[name],
        base != nil,
        do: %{packages: packages(a, class), methods: methods(base, read)}
  end

  @doc """
  The access types of the base class that serves `repository` (a class
  name) for a method name, or nil if none serves it or the base class
  has no such method. With several, the longest package wins.
  """
  @spec types([t()], String.t(), String.t()) :: [String.t()] | nil
  def types(bases, repository, name) do
    bases
    |> Enum.flat_map(fn b -> for p <- b.packages, serves?(p, repository), do: {p, b} end)
    |> Enum.max_by(fn {p, _} -> byte_size(p) end, fn -> nil end)
    |> case do
      nil -> nil
      {_, base} -> base.methods[name]
    end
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
  # or static initializers), overloads together: what each uses directly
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
      names = own |> Enum.map(& &1.name) |> Enum.uniq()
      direct = group(own, &direct_types(&1, base.key))
      calls = group(own, &own_calls(&1, base.key, names))

      for name <- names,
          types = method_types(name, direct, calls),
          types != [],
          into: %{},
          do: {name, types}
    else
      _ -> %{}
    end
  end

  defp method_types(name, direct, calls) do
    through = Enum.flat_map(calls[name], &Map.get(direct, &1, []))

    case Enum.uniq(direct[name] ++ through) do
      [] -> List.wrap(kind(name))
      types -> Enum.sort(types)
    end
  end

  defp group(methods, fun) do
    methods
    |> Enum.group_by(& &1.name, fun)
    |> Map.new(fn {name, lists} -> {name, lists |> Enum.concat() |> Enum.uniq()} end)
  end

  defp direct_types(m, key) do
    uses =
      for {use, _call} <- EntityManager.uses(m),
          type = use_type(use),
          type != nil,
          do: type

    inherited =
      for {:call, {owner, name, _}} <- m.sequence,
          owner == key or String.starts_with?(owner, "org.springframework.data."),
          type = @repository_methods[name],
          type != nil,
          do: type

    Enum.uniq(uses ++ inherited)
  end

  defp own_calls(m, key, names),
    do: for({:call, {^key, name, _}} <- m.sequence, name in names, uniq: true, do: name)

  defp use_type({:entity, type, _classes, _heuristic}), do: type

  # A statement counts where it is created: here, only the names of methods are followed.
  defp use_type({:statement, value}) do
    case EntityManager.statement(value) do
      {:query, text, _native?} ->
        text |> SdmapJavaArchive.Addresses.render(fn _ -> nil end) |> statement_type()

      {:entity, _class, _call} ->
        "writes"

      _ ->
        nil
    end
  end

  defp statement_type(text) do
    case SdmapSql.tokens(text) do
      [{:word, w} | _] ->
        keyword = String.upcase(w)

        cond do
          keyword in @read_statements -> "reads"
          keyword in @write_statements -> "writes"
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
