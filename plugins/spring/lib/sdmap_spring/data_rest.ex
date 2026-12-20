# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.DataRest do
  @moduledoc """
  Spring Data REST: the HTTP endpoints of the Spring Data repositories it
  exports.

  It applies if the artifact bundles Spring Data REST (a library
  `spring-data-rest-*` or `spring-boot-starter-data-rest`) or one of its
  classes carries `@RepositoryRestResource`. As with Spring Data REST's
  default detection, each public repository interface is exported unless
  `@RepositoryRestResource(exported = false)` or `@RestResource(exported
  = false)` is on it, under the path of the annotation, else of its
  entity: the simple class name, uncapitalized and in the plural
  (`PurchaseOrder` as `purchaseOrders`), with English rules as Spring's
  Evo Inflector applies them for common words. The configured base path
  (`spring.data.rest.base-path`) comes first.

  A repository that extends `CrudRepository`, `ListCrudRepository` or
  `JpaRepository` serves `GET` and `POST` on its path and `GET`, `PUT`,
  `PATCH` and `DELETE` on `{path}/{id}`; one that extends
  `PagingAndSortingRepository` serves `GET` on its path; their handler is
  the repository. Each query method it declares serves `GET`
  `{path}/search/{name}`, with the `path` of its `@RestResource`, unless
  that says `exported = false`; its handler is the method.
  """

  alias SdmapSpring.{Data, Java}

  @rest "org.springframework.data.rest.core.annotation."
  @repository_rest_resource @rest <> "RepositoryRestResource"
  @rest_resource @rest <> "RestResource"

  @crud ~r/\.(Crud|ListCrud|Jpa)Repository\z/
  @paging ~r/\.(ListPagingAndSorting|PagingAndSorting)Repository\z/

  @doc """
  Whether Spring Data REST applies to the artifact: it bundles one of its
  `libraries` or one of the `classes` carries `@RepositoryRestResource`.
  """
  @spec applies?(Java.t(), [SdmapSdk.Element.t()], [SdmapSdk.Element.t()]) :: boolean()
  def applies?(java, classes, libraries) do
    Enum.any?(libraries, &rest_library?/1) or
      Enum.any?(
        classes,
        &(Java.find(java, Java.annotations(&1), @repository_rest_resource) != [])
      )
  end

  defp rest_library?(library) do
    name = library.attributes["artifact"] || Path.basename(library.attributes["path"] || "")
    String.starts_with?(name, "spring-data-rest") or name == "spring-boot-starter-data-rest"
  end

  @doc """
  The endpoints of the exported repositories among `classes`, below
  `base` (the base path), sorted by path and method: `{http_method, path,
  handler}`.
  """
  @spec endpoints(Java.t(), [SdmapSdk.Element.t()], String.t()) ::
          [{String.t(), String.t(), SdmapSdk.Element.t()}]
  def endpoints(java, classes, base) do
    for class <- classes,
        Data.repository?(java, class),
        exported?(java, class),
        {data, entity} = Data.repository_type(java, class),
        entity != nil,
        path = join(base, resource_path(java, class, entity)),
        endpoint <- crud(class, data, path) ++ searches(java, class, path) do
      endpoint
    end
    |> Enum.sort_by(fn {http, path, handler} -> {path, http, handler.id} end)
  end

  defp exported?(java, class),
    do: "public" in List.wrap(class.attributes["access"]) and annotated_export?(java, class)

  defp annotated_export?(java, element) do
    java
    |> Java.find(Java.annotations(element), @repository_rest_resource)
    |> Kernel.++(Java.find(java, Java.annotations(element), @rest_resource))
    |> Enum.all?(&(Java.values(&1, "exported") != [false]))
  end

  defp resource_path(java, class, entity) do
    found =
      Java.find(java, Java.annotations(class), @repository_rest_resource) ++
        Java.find(java, Java.annotations(class), @rest_resource)

    Enum.find_value(found, &Java.string(&1, "path")) || entity |> simple() |> plural()
  end

  defp crud(class, data, path) do
    cond do
      data != nil and data =~ @crud ->
        for {http, p} <- [
              {"GET", path},
              {"POST", path},
              {"GET", path <> "/{id}"},
              {"PUT", path <> "/{id}"},
              {"PATCH", path <> "/{id}"},
              {"DELETE", path <> "/{id}"}
            ],
            do: {http, p, class}

      data != nil and data =~ @paging ->
        [{"GET", path, class}]

      true ->
        []
    end
  end

  # The query methods the repository declares: abstract, not static.
  defp searches(java, class, path) do
    for m <- Java.methods(java, class),
        access = List.wrap(m.attributes["access"]),
        "abstract" in access and "static" not in access,
        annotated_export?(java, m) do
      name =
        java
        |> Java.find(Java.annotations(m), @rest_resource)
        |> Enum.find_value(&Java.string(&1, "path")) || Java.method_name(m)

      {"GET", path <> "/search/" <> String.trim(name, "/"), m}
    end
  end

  defp join(base, path) do
    base = base |> String.trim() |> String.trim_trailing("/")
    base = if base == "" or String.starts_with?(base, "/"), do: base, else: "/" <> base
    base <> "/" <> String.trim(path, "/")
  end

  defp simple(name), do: name |> String.split([".", "$"]) |> List.last()

  # The plural of an uncapitalized class name, by the last word.
  defp plural(name) do
    word = uncapitalize(name)

    cond do
      Regex.match?(~r/[^aeiou]y\z/, word) -> String.slice(word, 0..-2//1) <> "ies"
      Regex.match?(~r/(s|x|z|ch|sh)\z/, word) -> word <> "es"
      true -> word <> "s"
    end
  end

  defp uncapitalize(<<first::utf8, rest::binary>>), do: String.downcase(<<first::utf8>>) <> rest
  defp uncapitalize(""), do: ""
end
