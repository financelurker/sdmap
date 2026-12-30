# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.FragmentsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{Fragments, Java}

  @enable "org.springframework.data.jpa.repository.config.EnableJpaRepositories"

  defp artifact, do: %Element{id: "artifact", type: "artifact", key: "a", name: "a", source: "s"}

  defp class(key, kind, interfaces \\ [], annotations \\ []) do
    %Element{
      id: "class " <> key,
      type: "unit",
      key: key,
      name: key |> String.split(".") |> List.last(),
      source: "s",
      parent: "artifact",
      attributes: %{"kind" => kind, "interfaces" => interfaces, "annotations" => annotations}
    }
  end

  defp method(class, signature) do
    %Element{
      id: "method #{class}##{signature}",
      type: "function",
      key: "#{class}##{signature}",
      name: signature,
      source: "s",
      parent: "class " <> class
    }
  end

  defp bean(key, stereotypes \\ ["repository"]) do
    %Element{
      id: "bean " <> key,
      type: "component",
      key: key,
      name: key,
      source: "s",
      attributes: %{"stereotypes" => stereotypes}
    }
  end

  # PetRepository extends the application's PetStore, a fragment that
  # replaces delete() (its class named after the fragment) and a fragment
  # with a method of its own (its class named after the repository).
  defp world(extra \\ []) do
    repository =
      ~w(a.PetStore org.springframework.data.repository.Repository a.PetStoreOverride a.PetQueries)

    [
      artifact(),
      class("a.PetStore", "interface"),
      method("a.PetStore", "delete(La/Pet;)V"),
      method("a.PetStore", "find(I)La/Pet;"),
      class("a.PetStoreOverride", "interface"),
      method("a.PetStoreOverride", "delete(La/Pet;)V"),
      class("a.PetQueries", "interface"),
      method("a.PetQueries", "popular()Ljava/util/List;"),
      class("a.PetRepository", "interface", repository),
      class("a.PetStoreOverrideImpl", "class", ["a.PetStoreOverride"]),
      method("a.PetStoreOverrideImpl", "delete(La/Pet;)V"),
      class("a.PetRepositoryImpl", "class", ["a.PetQueries"]),
      method("a.PetRepositoryImpl", "popular()Ljava/util/List;")
    ] ++ extra
  end

  # The links of the jar analyzer: each class implements its interface.
  defp implemented do
    [
      Link.new(
        "implements",
        "method a.PetStoreOverrideImpl#delete(La/Pet;)V",
        "method a.PetStoreOverride#delete(La/Pet;)V"
      ),
      Link.new(
        "implements",
        "method a.PetRepositoryImpl#popular()Ljava/util/List;",
        "method a.PetQueries#popular()Ljava/util/List;"
      )
    ]
  end

  defp links(elements, beans \\ [bean("a.PetRepository")]) do
    java = Java.of(Java.base(elements), artifact())
    represents = for b <- beans, do: Link.new("represents", b.id, "class " <> b.key)

    for l <- Fragments.links(java, beans, represents, implemented()) do
      {l.type, l.from, l.to, l.attributes}
    end
  end

  # The link of a bean to its class.
  defp own(key, runs \\ []) do
    attributes = if runs == [], do: %{}, else: %{"runs" => runs}
    {"represents", "bean " <> key, "class " <> key, attributes}
  end

  @fragments ["a.PetRepositoryImpl", "a.PetStoreOverrideImpl"]

  @replaced {"implements", "method a.PetStoreOverrideImpl#delete(La/Pet;)V",
             "method a.PetStore#delete(La/Pet;)V", %{"via" => ["a.PetRepository"]}}

  test "a repository's bean represents the classes of its fragments, by either name" do
    assert links(world()) == [
             @replaced,
             own("a.PetRepository", @fragments),
             {"represents", "bean a.PetRepository", "class a.PetRepositoryImpl", %{}},
             {"represents", "bean a.PetRepository", "class a.PetStoreOverrideImpl", %{}}
           ]
  end

  test "a class that is a bean itself, or of several repositories, is represented once" do
    # Each repository runs it all the same.
    assert links(world(), [bean("a.PetRepository"), bean("a.PetStoreOverrideImpl", ["component"])]) ==
             [
               @replaced,
               own("a.PetRepository", @fragments),
               {"represents", "bean a.PetRepository", "class a.PetRepositoryImpl", %{}},
               own("a.PetStoreOverrideImpl")
             ]

    other = class("a.CatRepository", "interface", ["a.PetStore", "a.PetStoreOverride"])
    {type, from, to, _} = @replaced

    assert links(world([other]), [bean("a.PetRepository"), bean("a.CatRepository")]) ==
             [
               {type, from, to, %{"via" => ["a.CatRepository", "a.PetRepository"]}},
               own("a.CatRepository", ["a.PetStoreOverrideImpl"]),
               own("a.PetRepository", @fragments),
               {"represents", "bean a.PetRepository", "class a.PetRepositoryImpl", %{}}
             ]
  end

  test "of classes with the fragment's name, the one in its package counts" do
    elsewhere = class("b.PetStoreOverrideImpl", "class", ["a.PetStoreOverride"])
    assert links(world([elsewhere])) == links(world())

    # No fragment: an interface, a class of another name, a class that does
    # not implement the fragment.
    named = ["a.PetStoreOverrideImpl", "a.PetRepositoryImpl"]
    rest = Enum.reject(world(), &(&1.type == "unit" and &1.key in named))

    others = [
      class("a.PetRepositoryImpl", "interface"),
      class("a.PetStoreOverrideCode", "class", ["a.PetStoreOverride"]),
      class("b.PetStoreOverrideImpl", "class")
    ]

    assert links(rest ++ others) == [own("a.PetRepository")]
  end

  test "@EnableJpaRepositories sets the postfix for its packages" do
    enable = fn values -> [%{"type" => @enable, "values" => values}] end
    postfix = %{"repositoryImplementationPostfix" => "Code"}
    code = class("a.PetRepositoryCode", "class", ["a.PetQueries"])

    represents = [
      own("a.PetRepository", ["a.PetRepositoryCode"]),
      {"represents", "bean a.PetRepository", "class a.PetRepositoryCode", %{}}
    ]

    assert links(world([code, class("a.Config", "class", [], enable.(postfix))])) == represents

    # For other packages, the postfix stays; the longest package wins.
    apart = Map.put(postfix, "basePackages", ["b"])
    assert links(world([code, class("a.Config", "class", [], enable.(apart))])) == links(world())

    configs = [
      class("Root", "class", [], enable.(%{"repositoryImplementationPostfix" => "X"})),
      class("b.Config", "class", [], enable.(Map.put(postfix, "basePackages", ["a"])))
    ]

    assert links(world([code | configs])) == represents
  end

  property "the links do not depend on the order of the elements" do
    elements = world()
    beans = [bean("a.PetRepository"), bean("a.Other", ["service"])]
    expected = links(elements, beans)

    check all(seed <- StreamData.integer(), max_runs: 30) do
      :rand.seed(:exsss, seed)
      assert links(Enum.shuffle(elements), Enum.shuffle(beans)) == expected
    end
  end
end
