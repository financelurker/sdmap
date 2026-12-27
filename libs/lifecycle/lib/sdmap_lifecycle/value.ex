# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Value do
  @moduledoc """
  What a value in the code of a function stands for (the specification's "Data
  flow of calls"), as far as stored data is concerned.
  """

  alias SdmapLifecycle.{Model, State, Table}

  @typedoc """
    * `{:constant, …}` and `{:static, …}`: a constant,
    * `{:param, i}`: what the function gets as its parameter,
    * `{:obj, object}`: an object that is there,
    * `{:found, row, there}`: the object of a record, or none if there is no such
      record, by what was known of that when it was read,
    * `{:field, object, field, tag}`: what a field held when `tag` was its last
      change; the object is nil if it is not known,
    * `:unknown`.
  """
  @type t ::
          Table.constant()
          | {:param, non_neg_integer()}
          | {:obj, State.object() | :made}
          | {:found, State.row(), Table.t()}
          | {:field, State.object() | nil, Model.field(), term()}
          | :unknown

  @doc "The value that a value of the map stands for; `values` are those of the nodes."
  @spec read(map() | nil, %{non_neg_integer() => t()}, String.t(), Model.t()) :: t()
  def read(%{"node" => i}, values, _class, _model), do: Map.get(values, i, :unknown)
  def read(%{"parameter" => i}, _values, _class, _model), do: {:param, i}
  def read(%{"this" => true}, _values, _class, _model), do: {:obj, :this}
  def read(%{"constant" => "…"}, _values, _class, _model), do: :unknown
  def read(%{"constant" => constant}, _values, _class, _model), do: {:constant, constant}
  def read(%{"static" => constant}, _values, _class, _model), do: {:static, constant}

  # The field of the object that runs the code; it may have changed since.
  def read(%{"field" => name, "of" => %{"this" => true}} = value, _values, class, model) do
    case model.fields[{value["in"] || class, name}] do
      nil -> :unknown
      field -> {:field, :this, field, 0}
    end
  end

  def read(_value, _values, _class, _model), do: :unknown

  @doc "The field that a `read` or `write` node is about, as nothing has changed it yet."
  @spec field(map(), %{non_neg_integer() => t()}, String.t(), Model.t()) :: t()
  def field(%{"class" => owner, "field" => name} = node, values, class, model) do
    case model.fields[{owner, name}] do
      nil -> :unknown
      field -> {:field, node["of"] |> read(values, class, model) |> object(), field, 0}
    end
  end

  def field(_node, _values, _class, _model), do: :unknown

  @doc "The object that a value is, if it is one, or nil."
  @spec object(t()) :: State.object() | nil
  def object({:obj, object}), do: object
  def object({:param, _} = parameter), do: parameter
  def object({:found, row, _}), do: row
  def object(_value), do: nil

  @doc "What a node hands over, by the number of the parameter."
  @spec arguments(map(), %{non_neg_integer() => t()}, String.t(), Model.t()) ::
          (non_neg_integer() -> t())
  def arguments(node, values, class, model) do
    given = (node["from"] || []) |> Enum.map(&read(&1, values, class, model)) |> List.to_tuple()
    fn i -> if i < tuple_size(given), do: elem(given, i), else: :unknown end
  end

  @doc "What a field may hold once it is set to a value."
  @spec stored(t(), Model.field(), Model.t()) :: [Table.value()]
  def stored({kind, _} = constant, field, model) when kind in [:static, :constant],
    do: [canonical(constant, field, model)]

  def stored({:param, _} = parameter, _field, _model), do: [parameter]
  def stored(_value, _field, _model), do: [:unknown]

  # Of constants that a column stores the same way, one stands for all.
  defp canonical({:static, name}, field, %{stored: stored}),
    do: {:static, get_in(stored, [field, name]) || name}

  defp canonical(constant, _field, _model), do: constant

  @doc "The constants of a test, as a field holds them."
  @spec constants([map() | nil], Model.field() | nil, Model.t()) :: [Table.constant()]
  def constants(tested, field, model) do
    for value <- tested,
        {kind, _} = constant when kind in [:static, :constant] <- [read(value, %{}, "", model)],
        do: canonical(constant, field, model)
  end

  @doc "What a called function returns, for the caller, where nothing else is known of its run."
  @spec returned(t() | nil, t(), (non_neg_integer() -> t())) :: t()
  def returned({kind, _} = constant, _on, _argument) when kind in [:static, :constant],
    do: constant

  def returned({:param, i}, _on, argument), do: argument.(i)
  def returned({:obj, :this}, on, _argument), do: on
  def returned({:obj, {:param, i}}, _on, argument), do: argument.(i)

  def returned({:field, of, field, _}, on, argument),
    do: {:field, of |> owner(on, argument) |> object(), field, 0}

  # An object that the function has made or read.
  def returned({:obj, _}, _on, _argument), do: {:obj, :made}
  def returned({:found, _, _}, _on, _argument), do: {:obj, :made}
  def returned(_value, _on, _argument), do: :unknown

  defp owner(:this, on, _argument), do: on
  defp owner({:param, i}, _on, argument), do: argument.(i)
  defp owner(_object, _on, _argument), do: :unknown
end
