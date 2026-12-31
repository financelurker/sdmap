# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.CodePaths do
  @moduledoc """
  The paths of fields from an entity that code builds for a query, instead of
  writing them in its text, for `SdmapSpring.Joins.along/4`:

    * Criteria: `get`, `join` and `fetch` on a root, a join or another path, with
      a constant name or a field of the metamodel (`Order_.customer`). A path
      starts at the entity of `from(Order.class)`, or of the type of a parameter
      (`Root<Order>`, `Join<Order, Customer>`). For the lambda of a `Specification`
      that is the entity of what the method around it returns (`Specification<Order>`),
      or else of the only repository to whose methods it passes one. `join` and
      `fetch` read what they end at, and so does a path that is selected.
    * Sorting: the constant names of a `Sort` that a method of a repository is
      given, also in a `PageRequest` (`Sort.by("customer.name").descending()`).

  A name that is known only when the code runs is left out, and so is a path
  whose start is not known.
  """

  alias SdmapJavaArchive.{Addresses, TextFlow}
  alias SdmapSdk.Element
  alias SdmapSpring.Java

  @criteria ~w(jakarta.persistence.criteria. javax.persistence.criteria.)
  @roots for p <- @criteria, c <- ~w(Root From), do: p <> c
  @joining ~w(join joinCollection joinList joinMap joinSet fetch)
  @selecting ~w(select multiselect)
  @data "org.springframework.data."
  @sorting for c <- ~w(Sort Sort$Order Sort$TypedSort PageRequest Pageable),
               do: @data <> "domain." <> c

  # Byte patterns of the names above, to skip classes without them.
  @markers ~w(persistence/criteria/ org/springframework/data/domain/Sort)

  @typedoc """
  A path of fields from an entity (a class name), whether it reads what it
  ends at, and the call that makes it.
  """
  @type path :: {String.t(), [String.t()], boolean(), map()}

  @doc "Whether the bytes of a class may build such paths."
  @spec candidate?(binary()) :: boolean()
  def candidate?(bytes), do: :binary.match(bytes, @markers) != :nomatch

  @doc """
  Whether what a call gives is kept with the object it is called on
  (`t:SdmapJavaFlow.Texts.gives/0`), as the paths need it.
  """
  @spec keeps?(Addresses.member()) :: boolean()
  def keeps?({class, name, _descriptor}),
    do: class in @sorting or (criteria?(class) and name in ["from", "get" | @joining])

  @doc """
  The entity of each lambda of a class that is a `Specification`, by the key of
  its method, from the parsed methods, their elements by key, and the entities of the
  repositories by their class.
  """
  @spec specifications([map()], (map() -> Element.t() | nil), (String.t() -> String.t() | nil)) ::
          %{String.t() => String.t()}
  def specifications(parsed, element, entity) do
    for m <- parsed,
        [_ | _] = made <- [for({target, {_, "toPredicate", _}} <- m.lambdas, do: target)],
        [root] <- [specified(element.(m), m, entity)],
        {class, name, descriptor} <- made,
        into: %{},
        do: {"#{class}##{name}#{descriptor}", root}
  end

  defp specified(nil, _m, _entity), do: []

  defp specified(element, m, entity) do
    case Java.type_arguments(element.attributes["generic_returns"] || "") do
      {@data <> _, [root]} ->
        [root]

      _ ->
        for {:call, {owner, _, descriptor}} <- m.sequence,
            descriptor =~ "Specification;",
            root = entity.(owner),
            uniq: true,
            do: root
    end
  end

  @doc """
  The paths of Criteria that the calls of a method (`SdmapJavaFlow.Texts.made_calls/2`)
  make. `root` is the entity of a `Root` whose type does not say it.
  """
  @spec criteria([map()], Element.t(), String.t() | nil) :: [path()]
  def criteria(calls, method, root) do
    for %{call: {class, name, _}} = call <- calls,
        criteria?(class),
        {value, whole?} <- made(call, name),
        {entity, [_ | _] = fields} <- paths(value, {method, root}),
        uniq: true,
        do: {entity, Enum.reverse(fields), whole?, call}
  end

  defp made(call, name) when name == "get" or name in @joining,
    do: [{[{:of, call.receiver, {:result, call.call, call.arguments}}], name != "get"}]

  defp made(call, name) when name in @selecting,
    do: for(value <- call.arguments, value != nil, part <- parts(value), do: {part, true})

  defp made(_call, _name), do: []

  defp parts([{:list, values}]), do: values
  defp parts(value), do: [value]

  # The entity and the fields, last first, that a value stands for.
  defp paths([{:one_of, values}], at), do: Enum.flat_map(values, &paths(&1, at))

  defp paths([{:of, _query, {:result, {_, "from", _}, [[{:class, entity}] | _]}}], _at),
    do: [{entity, []}]

  defp paths([{:of, value, {:result, {_, name, _}, [argument | _]}}], at) when name != "from" do
    for field <- List.wrap(field(argument)),
        {entity, fields} <- paths(value, at),
        do: {entity, [field | fields]}
  end

  defp paths([{:parameter, i}], {method, root}) do
    declared = Enum.at(method.attributes["parameters"] || [], i)
    generic = Enum.at(method.attributes["generic_parameters"] || [], i)

    cond do
      not criteria?(declared || "") -> []
      generic not in [nil, declared] -> [{Java.element_type(%{"generic_type" => generic}), []}]
      declared in @roots and root != nil -> [{root, []}]
      true -> []
    end
  end

  defp paths(_value, _at), do: []

  defp field([{:text, name}]), do: name

  defp field([{:field, {class, name, _descriptor}}]),
    do: if(String.ends_with?(class, "_"), do: name)

  defp field(_value), do: nil

  defp criteria?(class), do: String.starts_with?(class, @criteria)

  @doc """
  The paths that methods of repositories are given to sort by. `entity` gives
  the entity of a repository by its class.
  """
  @spec sorted([map()], (String.t() -> String.t() | nil)) :: [path()]
  def sorted(calls, entity) do
    for %{call: {owner, _, descriptor}} = call <- calls,
        descriptor =~ "org/springframework/data/domain/",
        root = entity.(owner),
        text <- names(call.arguments),
        uniq: true,
        do: {root, String.split(text, "."), false, call}
  end

  # The names in what the calls of `Sort` are given.
  @spec names([TextFlow.value() | nil]) :: [String.t()]
  defp names(values) do
    Enum.flat_map(values, fn
      [{:one_of, values}] ->
        names(values)

      [{:list, values}] ->
        names(values)

      [{:of, value, made}] ->
        names([value, [made]])

      [{:result, {class, _, _}, arguments}] when class in @sorting ->
        names(arguments) ++ for [{:text, text}] <- texts(arguments), do: text

      _ ->
        []
    end)
  end

  defp texts(arguments), do: Enum.flat_map(arguments, &if(&1, do: parts(&1), else: []))
end
