# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Value do
  @moduledoc """
  What a value in the code of a function stands for (the specification's "Data
  flow of calls"), as far as stored data is concerned.
  """

  alias SdmapLifecycle.{Answer, Model, State, Table}

  @typedoc """
    * `{:constant, …}` and `{:static, …}`: a constant,
    * `{:param, i}`: what the function gets as its parameter,
    * `{:obj, object}`: an object that is there,
    * `{:found, row, there}`: the object of a record, or none if there is no such
      record, by what was known of that when it was read,
    * `{:field, object, field, tag}`: what a field held when `tag` was its last
      change; the object is nil if it is not known,
    * `{:answer, entries}`: one of some, by what others are (`SdmapLifecycle.Answer`),
    * `:unknown`.
  """
  @type t ::
          Table.constant()
          | {:param, non_neg_integer()}
          | {:obj, State.object() | :made}
          | {:found, State.row(), Table.t()}
          | {:field, State.object() | nil, Model.field(), term()}
          | {:answer, [Answer.entry()]}
          | :cut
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
      nil -> Answer.held(class, name, {:obj, :this}, model)
      field -> {:field, :this, field, 0}
    end
  end

  def read(%{"field" => name, "of" => %{"static" => constant}}, _values, _class, model),
    do: Answer.held(Model.class_of(constant), name, {:static, constant}, model)

  def read(_value, _values, _class, _model), do: :unknown

  @doc "The field that a `read` or `write` node is about, as nothing has changed it yet."
  @spec field(map(), %{non_neg_integer() => t()}, String.t(), Model.t()) :: t()
  def field(%{"class" => owner, "field" => name} = node, values, class, model) do
    case model.fields[{owner, name}] do
      nil -> Answer.held(owner, name, read(node["of"], values, class, model), model)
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

  @doc "What a call of code outside the map gives on a constant, such as its name."
  @spec named(map(), t(), Model.t()) :: t()
  def named(%{"method" => key}, {:static, constant} = on, model) do
    [_, method] = String.split(key, "#", parts: 2)
    name = method |> String.split(")", parts: 2) |> hd()
    Answer.held(Model.class_of(constant), name <> ")", on, model)
  end

  def named(_node, _on, _model), do: :unknown

  @doc "What a field may hold once it is set to a value."
  @spec stored(t(), Model.field(), Model.t()) :: [Table.value()]
  def stored({kind, _} = constant, field, model) when kind in [:static, :constant],
    do: [canonical(constant, field, model)]

  def stored({:param, _} = parameter, _field, _model), do: [parameter]

  def stored({:answer, entries}, field, model),
    do: for({value, _} <- entries, to <- stored(value, field, model), uniq: true, do: to)

  def stored(_value, _field, _model), do: [:unknown]

  # Of constants that a column stores the same way, one stands for all, and for the number
  # or text that they stand for. Such a field holds no other constants.
  defp canonical(constant, field, %{stored: stored}) do
    case stored do
      %{^field => %{^constant => first}} -> {:static, first}
      %{^field => %{plain: true}} when elem(constant, 0) == :static -> :unknown
      _ -> constant
    end
  end

  @doc "What a test asks of a field, with the constants as the field holds them, or nil."
  @spec asked(Table.test(), Model.field(), Model.t()) :: Table.test() | nil
  def asked({how, constants}, field, model) do
    {unknown, held} =
      constants
      |> Enum.map(&canonical(&1, field, model))
      |> Enum.uniq()
      |> Enum.split_with(&(&1 == :unknown))

    if held != [] and (how == :not_in or unknown == []), do: {how, held}
  end

  @doc "What a called function returns, for the caller, where nothing else is known of its run."
  @spec returned(t() | nil, t(), (non_neg_integer() -> t())) :: t()
  def returned({kind, _} = constant, _on, _argument) when kind in [:static, :constant],
    do: constant

  def returned({:param, i}, _on, argument), do: argument.(i)
  def returned(:cut, _on, _argument), do: :cut

  def returned({:answer, entries}, on, argument),
    do: Answer.new(entries, &returned(&1, on, argument))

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
