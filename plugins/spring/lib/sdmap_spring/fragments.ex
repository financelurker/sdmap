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

  The repository's bean `represents` each such class besides the
  interface, so that a call on the bean reaches the class's code; not a
  class that is a bean itself or that several repositories use, since an
  element is represented once. A fragment comes before what the
  repository inherits elsewhere: a method of the class with the name and
  descriptor of a method of another interface of the map that the
  repository extends `implements` that method, `via` the repository.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{Daos, Java, RepositoryBase}

  @enable "org.springframework.data.jpa.repository.config.EnableJpaRepositories"

  @doc """
  The `represents` and `implements` links of the fragments of the
  repositories among `components`, sorted by the keys of the repository
  and the class. `links` are those of the map so far.
  """
  @spec links(Java.t(), [Element.t()], [Link.t()]) :: [Link.t()]
  def links(java, components, links) do
    beans = MapSet.new(components, & &1.key)
    known = for %{type: "implements"} = l <- links, into: MapSet.new(), do: {l.from, l.to}

    repositories =
      for %{attributes: %{"stereotypes" => stereotypes}} = bean <-
            Enum.sort_by(components, & &1.key),
          "repository" in stereotypes,
          %{attributes: %{"kind" => "interface"}} = repository <- [java.classes[bean.key]],
          do: {bean, repository}

    classes = classes(java, Enum.map(repositories, &elem(&1, 1)))

    for(
      {bean, repository} <- repositories,
      class <- classes[repository.key],
      not MapSet.member?(beans, class.key),
      do: {bean, repository, class}
    )
    |> Enum.group_by(fn {_bean, _repository, class} -> class.key end)
    |> Enum.flat_map(fn
      {_key, [{bean, repository, class}]} ->
        [Link.new("represents", bean.id, class.id) | replaced(java, repository, class, known)]

      _shared ->
        []
    end)
    |> Enum.sort_by(&{&1.type, &1.from, &1.to})
  end

  @doc """
  The classes with the code of the fragments of each of the `repositories`,
  sorted by key, by the key of the repository.
  """
  @spec classes(Java.t(), [Element.t()]) :: %{String.t() => [Element.t()]}
  def classes(java, repositories) do
    implementers = Daos.implementers(java)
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

  # The methods of the other interfaces of the map above the repository
  # that the methods of a fragment's class replace.
  defp replaced(java, repository, class, known) do
    own = Map.new(Java.methods(java, class), &{Java.signature(&1), &1})

    for interface <- tl(Java.hierarchy(java, repository)),
        declared <- Java.methods(java, interface),
        %Element{} = method <- [own[Java.signature(declared)]],
        not MapSet.member?(known, {method.id, declared.id}),
        do: Link.new("implements", method.id, declared.id, %{"via" => [repository.key]})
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
