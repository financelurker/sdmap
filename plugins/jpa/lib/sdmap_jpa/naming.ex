# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.Naming do
  @moduledoc """
  Hibernate's physical naming strategies: how a logical name (a table or
  column name as written in an annotation, or the name of an entity or
  field without one) becomes the name in the database.

    * `:snake` is Spring Boot's default (`CamelCaseToUnderscoresNamingStrategy`,
      formerly `SpringPhysicalNamingStrategy`): an underscore goes between a
      lower-case letter and an upper-case letter followed by a lower-case
      one, dots become underscores, and the result is in lower case.
    * `:standard` is Hibernate's own default
      (`PhysicalNamingStrategyStandardImpl`): the name as written.

  A name in quotes or backticks is used as written by both.
  """

  @typedoc "A physical naming strategy."
  @type strategy :: :snake | :standard

  @strategies %{
    "org.hibernate.boot.model.naming.CamelCaseToUnderscoresNamingStrategy" => :snake,
    "org.springframework.boot.orm.jpa.hibernate.SpringPhysicalNamingStrategy" => :snake,
    "org.hibernate.boot.model.naming.PhysicalNamingStrategyStandardImpl" => :standard
  }

  @doc """
  The strategy for a class name, as configured in
  `spring.jpa.hibernate.naming.physical-strategy`, or `:error` for a class
  SDMap does not know (a custom strategy).
  """
  @spec from_class(String.t()) :: {:ok, strategy()} | :error
  def from_class(class), do: Map.fetch(@strategies, String.trim(class))

  @doc ~S"""
  Applies a strategy to a name.

      iex> SdmapJpa.Naming.apply(:snake, "OrderAudit")
      "order_audit"

      iex> SdmapJpa.Naming.apply(:snake, "customerName")
      "customer_name"

      iex> SdmapJpa.Naming.apply(:snake, "HTTPRequest")
      "httprequest"

      iex> SdmapJpa.Naming.apply(:standard, "OrderAudit")
      "OrderAudit"

      iex> SdmapJpa.Naming.apply(:snake, "`Mixed`")
      "Mixed"
  """
  @spec apply(strategy(), String.t()) :: String.t()
  def apply(strategy, name) do
    case quoted(name) do
      {:ok, inner} -> inner
      :error -> physical(strategy, name)
    end
  end

  defp quoted(name) do
    cond do
      String.length(name) >= 2 and String.starts_with?(name, "`") and String.ends_with?(name, "`") ->
        {:ok, String.slice(name, 1..-2//1)}

      String.length(name) >= 2 and String.starts_with?(name, "\"") and
          String.ends_with?(name, "\"") ->
        {:ok, String.slice(name, 1..-2//1)}

      true ->
        :error
    end
  end

  defp physical(:standard, name), do: name

  defp physical(:snake, name) do
    chars = name |> String.replace(".", "_") |> String.graphemes()

    chars
    |> Enum.with_index()
    |> Enum.map_join(fn {c, i} ->
      before = if i > 0, do: Enum.at(chars, i - 1)
      after_ = Enum.at(chars, i + 1)
      if underscore?(before, c, after_), do: "_" <> c, else: c
    end)
    |> String.downcase()
  end

  defp underscore?(before, current, after_),
    do: lower?(before) and upper?(current) and lower?(after_)

  defp lower?(nil), do: false
  defp lower?(c), do: c != String.upcase(c) and c == String.downcase(c)

  defp upper?(c), do: c != String.downcase(c) and c == String.upcase(c)
end
