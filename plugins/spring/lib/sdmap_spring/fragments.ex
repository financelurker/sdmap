# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Fragments do
  @moduledoc """
  The code of the fragments of Spring Data repositories. A repository
  interface that extends an interface of the application
  (`OwnerRepositoryCustom`) runs the methods of the class that Spring Data
  finds for it by name: the name of the fragment's interface and a postfix
  (`OwnerRepositoryCustomImpl`), in the fragment's package if several
  classes have that name, or, the older rule, the name of the repository
  and the postfix (`OwnerRepositoryImpl`) in the repository's package. The
  postfix is `Impl`, unless an
  `@EnableJpaRepositories(repositoryImplementationPostfix = …)` of the
  artifact sets another one for the repository's package
  (`SdmapSpring.RepositoryBase.packages/2`; the longest package wins).

  The repository's bean runs the code of each such class: its `represents`
  link to the interface names the classes in `runs`, so that a call on the
  bean reaches them. The bean also `represents` each class itself, unless
  the class is a bean of its own or several repositories use it, since an
  element is represented once. A fragment comes before what the
  repository inherits elsewhere: a method of the class with the name and
  descriptor of a method of another interface of the map that the
  repository extends `implements` that method, `via` the repositories for
  which it does.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{Daos, Java, RepositoryBase}

  @enable "org.springframework.data.jpa.repository.config.EnableJpaRepositories"

  @doc """
  The links from the `components` to their classes (`represents`), with
  `runs` for each repository with fragments, and the `represents` and
  `implements` links of the fragments, sorted by type and ends. `links` are
  those of the map so far.
  """
  @spec links(Java.t(), [Element.t()], [Link.t()], [Link.t()]) :: [Link.t()]
  def links(java, components, represents, links) do
    beans = MapSet.new(components, & &1.key)

    repositories =
      for %{attributes: %{"stereotypes" => stereotypes}} = bean <- components,
          "repository" in stereotypes,
          %{attributes: %{"kind" => "interface"}} = repository <- [java.classes[bean.key]],
          into: %{},
          do: {bean.id, repository}

    classes = classes(java, Map.values(repositories))

    uses =
      for {bean, repository} <- repositories,
          class <- classes[repository.key],
          do: {bean, repository, class}

    own =
      for {key, [{bean, _repository, class}]} <- Enum.group_by(uses, &elem(&1, 2).key),
          not MapSet.member?(beans, key),
          do: Link.new("represents", bean, class.id)

    (Enum.map(represents, &with_runs(&1, repositories, classes)) ++
       own ++ replaced(java, uses, links))
    |> Enum.sort_by(&{&1.type, &1.from, &1.to})
  end

  defp with_runs(link, repositories, classes) do
    with %Element{key: key} <- repositories[link.from],
         [_ | _] = found <- classes[key] do
      %{link | attributes: Map.put(link.attributes, "runs", Enum.map(found, & &1.key))}
    else
      _ -> link
    end
  end

  @doc """
  The classes with the code of the fragments of each of the `repositories`,
  sorted by key, by the key of the repository.
  """
  @spec classes(Java.t(), [Element.t()]) :: %{String.t() => [Element.t()]}
  def classes(java, repositories) do
    implementers = java |> Java.classes() |> Daos.implementers()
    postfixes = postfixes(java)

    Map.new(repositories, fn r ->
      {r.key, classes(java, r, implementers, postfix(postfixes, r.key))}
    end)
  end

  defp classes(java, repository, implementers, postfix) do
    named =
      for name <- repository.attributes["interfaces"] || [],
          %Element{} = fragment <- [java.classes[name]],
          found = Enum.filter(implementers[name] || [], &(simple(&1) == fragment.name <> postfix)),
          key <- Enum.take(Enum.sort_by(found, &{package(&1) != package(name), &1}), 1),
          do: key

    for key <- Enum.sort(Enum.uniq([repository.key <> postfix | named])),
        %Element{attributes: attributes} = class <- [java.classes[key]],
        attributes["kind"] != "interface",
        do: class
  end

  # The methods of the other interfaces of the map above the repositories
  # that the methods of their fragments' classes replace.
  defp replaced(java, uses, links) do
    known = for %{type: "implements"} = l <- links, into: MapSet.new(), do: {l.from, l.to}

    replaced =
      for {_bean, repository, class} <- uses,
          own = Map.new(Java.methods(java, class), &{Java.signature(&1), &1}),
          interface <- tl(Java.hierarchy(java, repository)),
          declared <- Java.methods(java, interface),
          %Element{} = method <- [own[Java.signature(declared)]],
          not MapSet.member?(known, {method.id, declared.id}),
          do: {{method.id, declared.id}, repository.key}

    for {{from, to}, via} <- Enum.group_by(replaced, &elem(&1, 0), &elem(&1, 1)),
        do: Link.new("implements", from, to, %{"via" => Enum.sort(via)})
  end

  # The postfixes that the artifact sets, each with a package it holds for.
  defp postfixes(java) do
    for class <- Java.classes(java),
        a <- Java.find(java, Java.annotations(class), @enable),
        postfix <- List.wrap(Java.string(a, "repositoryImplementationPostfix")),
        package <- RepositoryBase.packages(a, class),
        do: {package, postfix}
  end

  defp postfix(postfixes, repository) do
    postfixes
    |> Enum.filter(fn {p, _} -> p == "" or String.starts_with?(repository, p <> ".") end)
    |> Enum.max_by(fn {p, _} -> byte_size(p) end, fn -> {"", "Impl"} end)
    |> elem(1)
  end

  defp simple(key), do: key |> String.split(".") |> List.last()
  defp package(key), do: key |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
end
