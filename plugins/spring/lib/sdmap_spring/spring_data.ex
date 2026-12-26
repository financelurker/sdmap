# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.SpringData do
  @moduledoc """
  The super types and methods of Spring Data's interfaces for
  repositories, whose code the map does not hold, as of Spring Data 3.
  """

  @data "org.springframework.data."

  # Each interface with those above it and the methods it declares; nil
  # where these depend on the version.
  @interfaces %{
    "repository.Repository" => {[], []},
    "repository.CrudRepository" =>
      {~w(repository.Repository),
       ~w[save(Object) saveAll(Iterable) findById(Object) existsById(Object) findAll()
          findAllById(Iterable) count() deleteById(Object) delete(Object)
          deleteAllById(Iterable) deleteAll(Iterable) deleteAll()]},
    "repository.ListCrudRepository" =>
      {~w(repository.CrudRepository repository.Repository),
       ~w[saveAll(Iterable) findAll() findAllById(Iterable)]},
    "repository.PagingAndSortingRepository" =>
      {~w(repository.Repository), ~w[findAll(Sort) findAll(Pageable)]},
    "repository.ListPagingAndSortingRepository" =>
      {~w(repository.PagingAndSortingRepository repository.Repository), ~w[findAll(Sort)]},
    "repository.query.QueryByExampleExecutor" =>
      {[], ~w[findOne(Example) findAll(Example) findAll(Example,Sort) findAll(Example,Pageable)
          count(Example) exists(Example) findBy(Example,Function)]},
    "jpa.repository.JpaSpecificationExecutor" => {[], nil},
    "jpa.repository.JpaRepository" =>
      {~w(repository.CrudRepository repository.ListCrudRepository
          repository.ListPagingAndSortingRepository repository.PagingAndSortingRepository
          repository.Repository repository.query.QueryByExampleExecutor),
       ~w[flush() saveAndFlush(Object) saveAllAndFlush(Iterable) deleteInBatch(Iterable)
          deleteAllInBatch(Iterable) deleteAllByIdInBatch(Iterable) deleteAllInBatch()
          getOne(Object) getById(Object) getReferenceById(Object) findAll(Example)
          findAll(Example,Sort)]}
  }

  @parameters %{
    "Object" => "java.lang.Object",
    "Iterable" => "java.lang.Iterable",
    "Function" => "java.util.function.Function",
    "Sort" => "org.springframework.data.domain.Sort",
    "Pageable" => "org.springframework.data.domain.Pageable",
    "Example" => "org.springframework.data.domain.Example"
  }

  read = fn method ->
    [name, parameters] = method |> String.trim_trailing(")") |> String.split("(")

    {name, parameters |> String.split(",", trim: true) |> Enum.map(&Map.fetch!(@parameters, &1))}
  end

  @types Map.new(@interfaces, fn {name, {above, methods}} ->
           {@data <> name,
            %{
              supertypes: Enum.map([name | above], &(@data <> &1)),
              complete: true,
              subtypes: nil,
              annotations: [],
              methods: methods && Enum.map(methods, read),
              final: false,
              interface: true
            }}
         end)

  @doc """
  What is known about a type, as `known` tells it, with the super types that
  it has through these interfaces; and about these interfaces themselves.
  """
  @spec type(String.t(), (String.t() -> map() | nil)) :: map() | nil
  def type(name, known) do
    case known.(name) do
      nil -> @types[name]
      %{complete: false, supertypes: names} = type -> with_above(type, names, known)
      type -> type
    end
  end

  defp with_above(type, names, known) do
    above = for name <- names, %{supertypes: all} <- [@types[name]], above <- all, do: above

    %{
      type
      | supertypes: Enum.uniq(names ++ above),
        complete: Enum.all?(names, &(is_map_key(@types, &1) or known.(&1) != nil))
    }
  end
end
