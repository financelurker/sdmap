# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Dispatch do
  @moduledoc """
  What a dispatched call (a `call` node with `dispatch: true`) may run:
  for each class of the map that the object may be of, the method that
  runs for it. Activities and sequences take the branches of a call from
  here, so that they show the same ones.

  The object of a call is of the call's `receiver` (or, without one, of
  the class of the method it resolves to) or of a class below it. Each
  such class that may have objects (no interface, not abstract) runs the
  nearest method with code that it declares or inherits among the method
  and those that override or implement it (see
  `SdmapUml.Sequence.implementations/2`). A lambda or method reference that
  implements the method is a target of its own, with no class.

  Two facts of the call's code narrow the classes, where the call is made
  on a field of the caller's class (read on the call's line, whose type is
  the receiver or has it as a type argument, as in `Map<String, Strategy>`):

    * **Beans.** If the class gets that type injected (an `injects` link,
      such as the `spring` analyzer writes), the field holds beans: only
      classes that a `component` represents, and no lambdas.
    * **Type arguments.** If the field's generic type gives the receiver
      type arguments (`Converter<String, Integer>`), a class that
      implements or extends the receiver with other ones is left out.
      Type variables and wildcards narrow nothing.

  In the body of a lambda, a call on no field of its own is narrowed by
  the field read on the line that creates the lambda, before it
  (`strategies.get(key)` in `Optional.ofNullable(strategies.get(key)).map(s -> s.run(in))`):
  the lambda's parameter usually comes from there.

  A call on no field and no known receiver, in a method that creates
  lambdas that implement the called method itself, is made on one of
  them: its targets are those lambdas alone.

  A call on `this` (a call node with `this: true`) is made on an object
  of the caller's class, or of the class given as `this` when the caller
  runs for an object of that class (see `variants/1`): no lambda.

  Everything is a pure function of the elements and links; targets are
  sorted by the key of their class (a lambda's: where it is), then
  of their method.
  """

  alias SdmapSdk.Element

  @typedoc "The index of a map that `targets/4` needs."
  @type t :: %{
          by_id: %{String.t() => Element.t()},
          classes: %{String.t() => Element.t()},
          children: %{String.t() => [String.t()]},
          beans: MapSet.t(String.t()),
          injects: MapSet.t({String.t(), String.t()}),
          implementations: %{String.t() => [Element.t()]},
          created: %{String.t() => {Element.t(), non_neg_integer()}}
        }

  @typedoc "A target: the class of the object (nil for a lambda) and the method that runs."
  @type target :: {Element.t() | nil, Element.t()}

  @object "java.lang.Object"

  # Nodes that end the evaluation of the call's receiver, walking back.
  @boundaries ["decision", "merge", "return", "throw", "initial"]

  @doc """
  The index of the elements and links, with the implementations of
  `SdmapUml.Sequence.implementations/2`.
  """
  @spec index([Element.t()], [SdmapSdk.Link.t()], %{String.t() => [Element.t()]}) :: t()
  def index(elements, links, implementations) do
    by_id = Map.new(elements, &{&1.id, &1})
    classes = for %Element{type: "unit"} = c <- elements, into: %{}, do: {c.key, c}

    children = children(classes, by_id, links)

    beans =
      for l <- links,
          l.type == "represents",
          match?(%Element{type: "component"}, by_id[l.from]),
          match?(%Element{type: "unit"}, by_id[l.to]),
          into: MapSet.new(),
          do: l.to

    injects = for l <- links, l.type == "injects", into: MapSet.new(), do: {l.from, l.to}

    %{
      by_id: by_id,
      classes: classes,
      children: children,
      beans: beans,
      injects: injects,
      implementations: implementations,
      created: created(elements)
    }
  end

  # Where each lambda body is created: the method first by key, and the
  # position of the lambda node in its flow.
  defp created(elements) do
    for %Element{type: "function"} = m <- Enum.sort_by(elements, & &1.key),
        {%{"kind" => "call", "lambda" => true, "method" => key}, i} <-
          Enum.with_index(flow_nodes(m.attributes)),
        is_binary(key) and String.contains?(key, "#lambda$"),
        reduce: %{} do
      acc -> Map.put_new(acc, key, {m, i})
    end
  end

  @doc """
  The targets of a dispatched call `node` of method `target`, made in the
  control flow of `caller` at `position` among its nodes (the first node
  equal to `node` if nil), for an object of class `this` if given (see
  the module documentation); empty if the map knows none.
  """
  @spec targets(
          t(),
          Element.t(),
          map(),
          Element.t() | nil,
          non_neg_integer() | nil,
          Element.t() | nil
        ) :: [target()]
  def targets(index, %Element{} = target, node, caller, position \\ nil, this \\ nil) do
    impls = Map.get(index.implementations, target.id, [target])
    {lambdas, methods} = Enum.split_with(impls, &lambda?/1)

    case this_class(index, node, caller, this) do
      nil -> by_receiver(index, target, node, caller, position, lambdas, methods)
      key -> found(index, node, key, [], methods, {false, nil})
    end
  end

  defp by_receiver(index, target, node, caller, position, lambdas, methods) do
    receiver = node["receiver"] || owner_key(index, target)
    narrowing = narrowing(index, {node, position}, caller, receiver)
    local = if narrowing == :none, do: local_lambdas(lambdas, node, caller), else: []

    cond do
      local != [] -> for m <- Enum.sort_by(local, & &1.key), do: {nil, m}
      narrowing == :none -> found(index, node, receiver, lambdas, methods, {false, nil})
      true -> found(index, node, receiver, lambdas, methods, narrowing)
    end
  end

  # The class of the object of a call on `this`: `this`, else the
  # caller's class.
  defp this_class(_index, %{"this" => true}, _caller, %Element{key: key}), do: key

  defp this_class(index, %{"this" => true}, %Element{} = caller, nil) do
    case index.by_id[caller.parent] do
      %Element{type: "unit", key: key} -> key
      _ -> nil
    end
  end

  defp this_class(_index, _node, _caller, _this), do: nil

  @doc """
  For each method with code whose control flow makes a dispatched call
  on `this`: the classes below its own that run it (inherit it) and for
  which such a call has other targets than for the method's own class,
  sorted by key. Outputs show what the method runs for an object of each.
  """
  @spec variants(t()) :: %{String.t() => [Element.t()]}
  def variants(index) do
    methods =
      for {_, %Element{type: "function"} = m} <- index.by_id, into: %{}, do: {m.key, m}

    for {_, %Element{type: "function"} = m} <- index.by_id,
        calls = this_calls(m, methods),
        calls != [],
        classes = variant_classes(index, m, calls),
        classes != [],
        into: %{},
        do: {m.id, classes}
  end

  defp this_calls(m, methods) do
    for {%{"kind" => "call", "dispatch" => true, "this" => true} = n, i} <-
          Enum.with_index(flow_nodes(m.attributes)),
        target = methods[n["method"]],
        target != nil,
        do: {target, n, i}
  end

  defp variant_classes(index, m, calls) do
    own = owner_key(index, m)
    impls = Map.get(index.implementations, m.id, [m])
    owners = for x <- impls, code?(x), into: %{}, do: {owner_key(index, x), x}

    for key <- index |> descendants(own) |> Enum.sort(),
        class = index.classes[key],
        instantiable?(class),
        nearest(index, key, owners) == m,
        Enum.any?(calls, fn {target, n, i} ->
          targets(index, target, n, m, i, class) != targets(index, target, n, m, i)
        end),
        do: class
  end

  defp found(index, node, receiver, lambdas, methods, {beans?, args}) do
    owners = for m <- methods, code?(m), into: %{}, do: {owner_key(index, m), m}

    found =
      for key <- Enum.uniq([receiver | descendants(index, receiver)]),
          class = index.classes[key],
          possible?(index, class, beans?, receiver, args),
          m = nearest(index, class.key, owners),
          m != nil,
          do: {class, m}

    lambda_targets =
      if beans? or node["receiver"] != nil, do: [], else: for(m <- lambdas, do: {nil, m})

    Enum.sort_by(found ++ lambda_targets, fn {c, m} ->
      {if(c, do: c.key, else: owner_key(index, m)), m.key}
    end)
  end

  @doc """
  The name of a class as code outside it writes it: its own name after
  those of the classes it is nested in, such as `Outer.Inner`, or `Op.ADD`
  for the class body of an enum constant.
  """
  @spec class_name(t(), Element.t()) :: String.t()
  def class_name(index, %Element{} = class), do: class_name(index, class, 0)

  defp class_name(index, class, depth) do
    case index.by_id[class.parent] do
      %Element{type: "unit"} = outer when depth < 32 ->
        class_name(index, outer, depth + 1) <> "." <> class.name

      _ ->
        class.name
    end
  end

  # ---- Classes ----

  # The classes directly below each class, sorted.
  defp children(classes, by_id, links) do
    declared = for {key, class} <- classes, super <- supers(class), do: {super, key}

    # A method that implements or overrides another one makes its class a
    # subtype of the other's, also where the class does not name it.
    linked =
      for l <- links,
          l.type in ["implements", "overrides"],
          sub = class_of(by_id, by_id[l.from]),
          super = class_of(by_id, by_id[l.to]),
          sub != nil and super != nil and sub != super,
          do: {super, sub}

    for {super, sub} <- Enum.sort(Enum.uniq(declared ++ linked)),
        Map.has_key?(classes, super) and Map.has_key?(classes, sub),
        reduce: %{} do
      acc -> Map.update(acc, super, [sub], &(&1 ++ [sub]))
    end
  end

  defp class_of(by_id, %Element{type: "function", parent: parent}) do
    case by_id[parent] do
      %Element{type: "unit", key: key} -> key
      _ -> nil
    end
  end

  defp class_of(_by_id, _element), do: nil

  defp supers(%Element{attributes: a}) do
    [Map.get(a, "super") | Map.get(a, "interfaces", [])]
    |> Enum.filter(&(is_binary(&1) and &1 != @object))
  end

  # The classes below a class, transitively, in the order found.
  defp descendants(index, key), do: descendants(index, [key], MapSet.new([key]), [])

  defp descendants(_index, [], _seen, acc), do: Enum.reverse(acc)

  defp descendants(index, [key | rest], seen, acc) do
    new = index.children |> Map.get(key, []) |> Enum.reject(&MapSet.member?(seen, &1))
    descendants(index, rest ++ new, Enum.into(new, seen), Enum.reverse(new, acc))
  end

  # Whether the object may be of the class: one that may have objects,
  # a bean if the field holds beans, with the field's type arguments.
  defp possible?(_index, nil, _beans?, _receiver, _args), do: false

  defp possible?(index, class, beans?, receiver, args) do
    instantiable?(class) and (not beans? or MapSet.member?(index.beans, class.id)) and
      (args == nil or arguments_match?(index, class, receiver, args))
  end

  # Whether objects of the class may exist: no interface, annotation or
  # abstract class.
  defp instantiable?(%Element{attributes: a}) do
    Map.get(a, "kind", "class") in ["class", "enum", "record"] and
      "abstract" not in Map.get(a, "access", [])
  end

  # The method among `owners` (by the key of their class) that objects of
  # the class run: the class's own, else that of the nearest class above
  # it, super classes before interfaces.
  defp nearest(index, key, owners), do: nearest(index, [key], owners, %{}, 0)

  defp nearest(_index, [], _owners, _seen, _depth), do: nil
  defp nearest(_index, _keys, _owners, _seen, depth) when depth > 64, do: nil

  defp nearest(index, [key | rest], owners, seen, depth) do
    cond do
      Map.has_key?(owners, key) ->
        owners[key]

      Map.has_key?(seen, key) ->
        nearest(index, rest, owners, seen, depth + 1)

      true ->
        ups =
          case index.classes[key],
            do: (
              nil -> []
              c -> supers(c)
            )

        nearest(index, rest ++ ups, owners, Map.put(seen, key, true), depth + 1)
    end
  end

  # ---- The call's field ----

  # The lambdas among `lambdas` that the caller creates itself (a lambda
  # node in its flow), where the call is not made on a field or a known
  # receiver: the object is one of them.
  defp local_lambdas(_lambdas, %{"receiver" => r}, _caller) when is_binary(r), do: []
  defp local_lambdas(_lambdas, _node, nil), do: []

  defp local_lambdas(lambdas, _node, %Element{attributes: a}) do
    created =
      for %{"kind" => "call", "lambda" => true, "method" => key} <- flow_nodes(a),
          into: MapSet.new(),
          do: key

    Enum.filter(lambdas, &MapSet.member?(created, &1.key))
  end

  defp flow_nodes(attributes) do
    case Map.get(attributes, "control_flow") do
      %{"nodes" => nodes} when is_list(nodes) -> nodes
      _ -> []
    end
  end

  # Whether the call's field holds beans, and the type arguments it gives
  # the receiver (nil if none or no field).
  defp narrowing(index, at, caller, receiver) do
    case feeding_field(index, at, caller, receiver) || creation_field(index, caller, receiver) do
      nil -> :none
      field -> {injected?(index, caller, field, receiver), type_arguments(field, receiver)}
    end
  end

  # The field of the caller's class that the call is made on: read on the
  # call's line before it, of the receiver type or with it as a type
  # argument; the nearest such read. As %{class:, type:, generic:}.
  defp feeding_field(_index, _at, nil, _receiver), do: nil

  defp feeding_field(index, {node, position}, %Element{attributes: a}, receiver) do
    nodes = flow_nodes(a)

    with i when is_integer(i) <- position(nodes, node, position),
         line when is_integer(line) <- node["line"] do
      nodes
      |> Enum.take(i)
      |> Enum.reverse()
      |> Enum.take_while(&(&1["line"] == line and &1["kind"] not in @boundaries))
      |> Enum.find_value(&field_of(index, &1, receiver))
    else
      _ -> nil
    end
  end

  # In a lambda's body, the field read where the lambda is created.
  defp creation_field(_index, nil, _receiver), do: nil

  defp creation_field(index, %Element{key: key}, receiver) do
    case index.created[key] do
      {creator, i} ->
        node = Enum.at(flow_nodes(creator.attributes), i)
        feeding_field(index, {node, i}, creator, receiver)

      nil ->
        nil
    end
  end

  defp position(nodes, node, nil), do: Enum.find_index(nodes, &(&1 == node))
  defp position(nodes, node, i), do: if(Enum.at(nodes, i) == node, do: i)

  defp field_of(index, %{"kind" => "read", "class" => class, "field" => name}, receiver) do
    fields =
      case index.classes[class] do
        %Element{attributes: a} -> Map.get(a, "fields", [])
        nil -> []
      end

    with %{"type" => type} = f <- Enum.find(fields, &(is_map(&1) and &1["name"] == name)),
         generic = f["generic_type"] || type,
         true <- type == receiver or receiver in Enum.map(arguments(generic), &erased/1) do
      %{class: class, type: type, generic: generic}
    else
      _ -> nil
    end
  end

  defp field_of(_index, _node, _receiver), do: nil

  # Whether the caller's class gets the field's type, or the receiver,
  # injected.
  defp injected?(index, %Element{parent: parent}, field, receiver) do
    Enum.any?([field.type, receiver], fn key ->
      case index.classes[key] do
        %Element{id: id} -> MapSet.member?(index.injects, {parent, id})
        nil -> false
      end
    end)
  end

  # The type arguments the field gives the receiver, if it is of that
  # type with arguments; nil otherwise.
  defp type_arguments(%{type: type, generic: generic}, receiver) do
    case arguments(generic) do
      [_ | _] = args when type == receiver -> args
      _ -> nil
    end
  end

  # Whether the nearest generic super type of the class with the
  # receiver's name gives it the same type arguments (or ones that do not
  # tell: type variables, wildcards, or none known).
  defp arguments_match?(index, class, receiver, args) do
    case generic_super(index, class, receiver, 0) do
      nil ->
        true

      theirs ->
        theirs = arguments(theirs)

        length(theirs) != length(args) or
          Enum.zip(theirs, args) |> Enum.all?(fn {a, b} -> open?(a) or open?(b) or a == b end)
    end
  end

  defp generic_super(_index, _class, _receiver, depth) when depth > 64, do: nil

  defp generic_super(index, %Element{attributes: a} = class, receiver, depth) do
    generics = [Map.get(a, "generic_super") | Map.get(a, "generic_interfaces") || []]

    case Enum.find(generics, &(is_binary(&1) and erased(&1) == receiver)) do
      nil ->
        for(s <- supers(class), up = index.classes[s], up != nil, do: up)
        |> Enum.find_value(&generic_super(index, &1, receiver, depth + 1))

      found ->
        found
    end
  end

  # A type variable (a name without a package) or a wildcard.
  defp open?(type), do: String.starts_with?(type, "?") or not String.contains?(type, ".")

  # The top-level type arguments of "a.B<C, d.E<F>>": ["C", "d.E<F>"].
  defp arguments(type) do
    case String.split(type, "<", parts: 2) do
      [_base, rest] -> rest |> String.replace_suffix(">", "") |> split_top()
      _ -> []
    end
  end

  defp split_top(s) do
    {parts, current, _} =
      s
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn
        ",", {parts, current, 0} -> {[current | parts], "", 0}
        "<" = c, {parts, current, d} -> {parts, current <> c, d + 1}
        ">" = c, {parts, current, d} -> {parts, current <> c, d - 1}
        c, {parts, current, d} -> {parts, current <> c, d}
      end)

    Enum.reverse([current | parts]) |> Enum.map(&String.trim/1)
  end

  defp erased(type), do: type |> String.split("<", parts: 2) |> hd()

  # ---- Methods ----

  defp owner_key(index, %Element{parent: parent, key: key}) do
    case index.by_id[parent] do
      %Element{type: "unit", key: class} -> class
      _ -> key |> String.split("#", parts: 2) |> hd()
    end
  end

  defp code?(%Element{attributes: a}),
    do: "abstract" not in Map.get(a, "access", []) and not Map.has_key?(a, "inherited")

  defp lambda?(%Element{key: key, attributes: a}),
    do: String.contains?(key, "#lambda$") or "synthetic" in Map.get(a, "access", [])
end
