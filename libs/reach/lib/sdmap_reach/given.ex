# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Given do
  @moduledoc """
  What a method does for the constants that a caller gives it:

      export(false);
      void export(boolean full) { if (full) deleteAll(); else insert(); }

  This call only inserts, though `export` may delete everything for another caller.

  The edges out of a decision say for which constants of a parameter, or of a field of
  `this`, the code goes each way (`given` and `when` of a `control_flow`). A call gives a
  constant itself, hands on what its own caller gave, or is made on an object whose
  constructor got it (`new Export(false).run()`), if nothing else writes the field. A link
  says for which constants its method does it (`given` of its `choices`), such as the table
  that a statement names (`new Writer("orders").save()`).

  `find/2` looks for the methods that decide by what they are given, and follows from each
  call the constants on into the methods behind it. For each set of constants that decides
  something, the method gets a variant: the same method without the ways that it does not go
  for them. `apart/3` puts the variants into the elements and links in place of the method, at
  the calls that give these constants. All that follows calls then finds for each caller what
  runs for it, without a rule of its own.

  A method has at most eight variants. A call beyond that leads to the method itself, with all
  that it may do. So the work grows with the calls and the size of the methods.
  """

  alias SdmapReach.{Dispatch, EveryWay, Surely}
  alias SdmapSdk.{ControlFlow, Element, Link}

  @max 8
  @this %{"this" => true}

  # A contract starts the method itself.
  @entry_links ~w(exposes listens handles)

  @typedoc "What a method is given: a parameter, or a field of its object by its class."
  @type slot :: {:parameter, non_neg_integer()} | {:field, String.t(), String.t()}

  @typedoc "Constants, as a `control_flow` has them, by what gets them."
  @type constants :: %{slot() => map()}

  @typedoc """
  A variant of a method by its id: the method, the numbers of the edges of its `control_flow`
  that are left, and the variants that its calls lead to, by the ids of the called methods,
  each with the numbers of the nodes that call it. The calls of the methods themselves stand
  under the ids of these.
  """
  @type t :: %{
          variants: %{String.t() => {String.t(), [non_neg_integer()], constants()}},
          calls: %{String.t() => %{String.t() => [{String.t(), [non_neg_integer()]}]}}
        }

  @doc "The variants of the methods of a map, by its index, with its links."
  @spec find(Dispatch.t(), [Link.t()]) :: t()
  def find(index, links) do
    chosen =
      for %{attributes: %{"choices" => choices}} = l <- links,
          %{"given" => given} <- choices,
          do: {l.from, given["tests"]}

    chosen = Enum.group_by(chosen, &elem(&1, 0), &elem(&1, 1))

    methods =
      for {_key, %{attributes: %{"control_flow" => %{"nodes" => [_ | _]} = flow}} = m} <-
            index.functions,
          flow["truncated"] != true,
          into: %{},
          do: {m.id, m}

    asked =
      for {id, m} <- methods,
          slots = tested(m, Map.get(chosen, id, []), index),
          slots != [],
          do: {id, slots}

    if asked == [] do
      %{variants: %{}, calls: %{}}
    else
      calls = Map.new(methods, fn {id, m} -> {id, calls(m, methods, index)} end)

      callers =
        for(
          {from, sites} <- calls,
          {_i, _named, {to, _, _} = call} <- sites,
          do: {to, {from, call}}
        )
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

      ctx = %{
        index: index,
        methods: methods,
        calls: calls,
        callers: callers,
        fields: fields(asked, index),
        nodes: Map.new(methods, fn {id, m} -> {id, List.to_tuple(nodes(m))} end)
      }

      ctx = Map.put(ctx, :asked, handed_on(asked, ctx, %{}))

      for({id, _} <- Enum.sort_by(methods, &elem(&1, 0)), do: {id, id, %{}})
      |> followed([], ctx, %{variants: %{}, calls: %{}, count: %{}})
    end
  end

  # ---- What a method is asked for ----

  # The slots that decisions of the method, and the choices of its links, test.
  defp tested(%{attributes: %{"control_flow" => flow}} = m, chosen, index) do
    decide = for edge <- flow["edges"] || [], test = test(edge), decides?(test), do: test["tests"]

    case decide ++ chosen do
      [] ->
        []

      tests ->
        nodes = List.to_tuple(flow["nodes"])
        for value <- tests, slot = slot(value, nodes, m, index), uniq: true, do: slot
    end
  end

  defp test(edge), do: edge["given"] || edge["when"]

  # What a constant holds, such as `PAID.code`, equals none for sure.
  defp decides?(test) do
    Enum.any?(test["in"] || test["not_in"], fn answer ->
      Enum.any?(["constant", "static", "class"], &is_map_key(answer, &1))
    end)
  end

  defp slot(%{"parameter" => i}, _nodes, _m, _index), do: {:parameter, i}

  defp slot(%{"node" => i}, nodes, m, index) do
    case elem(nodes, i) do
      %{"kind" => "read", "field" => _, "of" => @this} = read -> slot(read, nodes, m, index)
      _ -> nil
    end
  end

  defp slot(%{"field" => name, "of" => @this}, _nodes, m, index) do
    with %{"in" => class} <- Dispatch.field(index, Dispatch.owner_key(index, m), name),
         do: {:field, class, name}
  end

  defp slot(_value, _nodes, _m, _index), do: nil

  # ---- Calls ----

  # The calls that lead to one method alone: the number of the node, the called method, the one
  # that runs, the node, and the arguments; without the last three where several may run, or
  # where code outside the map calls it.
  defp calls(%{attributes: %{"control_flow" => flow}} = m, methods, index) do
    for {node, i} <- Enum.with_index(flow["nodes"]),
        node["kind"] in ["call", "create"],
        key <- [node["method"] | node["handed"] || []],
        %{id: named} = method <- [index.functions[key]] do
      case key == node["method"] && runs(node, method, m, index) do
        to when is_map_key(methods, to) -> {i, named, {to, node, arguments(node, methods[to])}}
        _ -> {i, named, nil}
      end
    end
  end

  defp runs(%{"dispatch" => true} = node, method, m, index) do
    case index.groups[index.places[{m.id, method.id, node}]] do
      [{_class, id}] -> id
      _ -> nil
    end
  end

  defp runs(_node, method, _m, _index), do: method.id

  # A lambda gets what it captures first, after `this`.
  defp arguments(%{"lambda" => true, "from" => from}, lambda) do
    static? = "static" in Map.get(lambda.attributes, "access", [])
    if static?, do: from, else: Enum.drop(from, 1)
  end

  defp arguments(node, _method), do: node["from"] || []

  # What a call gives a slot: `{:constant, value}`, `{:slot, slot}` for what its method was given,
  # or nil.
  defp gives({to, _node, arguments}, {:parameter, i}, m, ctx) when is_binary(to),
    do: arguments |> Enum.at(i) |> value(m, ctx)

  defp gives({_to, node, _arguments}, {:field, class, name} = slot, m, ctx) do
    case node do
      %{"on" => @this} -> {:slot, slot}
      %{"lambda" => true, "from" => [@this | _]} -> {:slot, slot}
      %{"on" => %{"node" => i}} -> made(elem(ctx.nodes[m.id], i), {class, name}, m, ctx)
      _ -> nil
    end
  end

  # What the constructor of a `new` puts into a field that only constructors write.
  defp made(%{"kind" => "create", "method" => constructor} = node, field, m, ctx) do
    case ctx.fields do
      %{^field => %{^constructor => %{"parameter" => i}}} ->
        node |> Map.get("from", []) |> Enum.at(i) |> value(m, ctx)

      %{^field => %{^constructor => value}} ->
        constant(value)

      _ ->
        nil
    end
  end

  defp made(_node, _field, _m, _ctx), do: nil

  defp value(value, m, ctx) do
    with nil <- constant(value),
         slot when slot != nil <- slot(value, ctx.nodes[m.id], m, ctx.index),
         do: {:slot, slot}
  end

  defp constant(%{"class" => _, "constant" => _} = value), do: {:constant, value}
  defp constant(%{"constant" => text} = value), do: if(not cut?(text), do: {:constant, value})
  defp constant(%{"static" => _} = value), do: {:constant, value}
  defp constant(_value), do: nil

  defp nodes(m), do: m.attributes["control_flow"]["nodes"]

  # The values that each constructor gives the tested fields that nothing else writes.
  defp fields(asked, index) do
    for {_id, slots} <- asked,
        {:field, class, name} <- slots,
        Dispatch.written_in_sight(index, class, name) != nil,
        writes = Map.get(index.written, {class, name}, []),
        Enum.all?(writes, fn {key, _} -> constructs?(index.functions[key], class) end),
        into: %{} do
      once =
        writes |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Enum.filter(&match?({_, [_]}, &1))

      {{class, name}, Map.new(once, fn {key, [value]} -> {key, value} end)}
    end
  end

  defp constructs?(%{key: key, attributes: %{"kind" => "constructor"}}, class),
    do: String.starts_with?(key, class <> "#")

  defp constructs?(_method, _class), do: false

  # ---- Following the constants ----

  # The slots of each method that it tests or hands on to one that does.
  defp handed_on([], _ctx, found), do: found

  defp handed_on([{id, slots} | rest], ctx, found) do
    case slots -- Map.get(found, id, []) do
      [] ->
        handed_on(rest, ctx, found)

      new ->
        up =
          for {from, call} <- Map.get(ctx.callers, id, []),
              slot <- new,
              {:slot, slot} <- [gives(call, slot, ctx.methods[from], ctx)],
              do: {from, [slot]}

        handed_on(up ++ rest, ctx, Map.update(found, id, new, &(new ++ &1)))
    end
  end

  # Each method, then the variants that calls lead to, in the order in which they come up.
  defp followed([], [], _ctx, found), do: Map.delete(found, :count)
  defp followed([], later, ctx, found), do: later |> Enum.reverse() |> followed([], ctx, found)

  defp followed([{node, id, constants} | rest], later, ctx, found) do
    m = ctx.methods[id]
    left = if constants == %{}, do: nil, else: left(m, constants, ctx)
    gone = if left, do: unreached(m, left), else: MapSet.new()

    calls =
      for {i, named, call} <- ctx.calls[id],
          i not in gone,
          do: {named, {given(call, m, constants, ctx), i}}

    {calls, {new, found}} =
      calls
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()
      |> Enum.flat_map_reduce({[], found}, &variants/2)

    found = if calls == [], do: found, else: put_in(found.calls[node], Map.new(calls))
    found = if left, do: put_in(found.variants[node], {id, left, constants}), else: found
    followed(rest, new ++ later, ctx, found)
  end

  # The variants that the calls of one method lead to, unless one of them leads to the method
  # as it is.
  defp variants({named, all}, {new, found}) do
    sites = Enum.group_by(all, &elem(&1, 0), &elem(&1, 1))
    all = all |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    known = &is_map_key(found.count, &1)
    fresh = for {to, constants} = one <- all, constants != %{}, not known.(one), do: {to, one}
    room? = fn {to, more} -> length(more) + Map.get(found.count, to, 0) <= @max end
    by_method = Enum.group_by(fresh, &elem(&1, 0), &elem(&1, 1))

    if Enum.any?(all, &match?({_, none} when none == %{}, &1)) or not Enum.all?(by_method, room?) do
      {[], {new, found}}
    else
      count =
        for {to, one} <- fresh, reduce: found.count do
          count -> count |> Map.put(one, true) |> Map.update(to, 1, &(&1 + 1))
        end

      started = for {to, {to, constants} = one} <- fresh, do: {name(one), to, constants}

      {[{named, for(one <- all, do: {name(one), sites[one]})}],
       {Enum.reverse(started) ++ new, %{found | count: count}}}
    end
  end

  defp name({id, constants}) do
    text =
      constants
      |> Enum.sort()
      |> Enum.map_join("\n", fn {slot, c} ->
        inspect({slot, Enum.sort(c)}, limit: :infinity, printable_limit: :infinity)
      end)

    :sha256 |> :crypto.hash([id, "\n", text]) |> Base.encode16(case: :lower)
  end

  # The called method with the constants that it gets for what it asks.
  defp given(nil, _m, _constants, _ctx), do: {nil, %{}}

  defp given({to, _node, _arguments} = call, m, constants, ctx) do
    given =
      for slot <- Map.get(ctx.asked, to, []),
          constant = constant_of(gives(call, slot, m, ctx), constants),
          into: %{},
          do: {slot, constant}

    {to, given}
  end

  defp constant_of({:constant, value}, _constants), do: value
  defp constant_of({:slot, slot}, constants), do: constants[slot]
  defp constant_of(nil, _constants), do: nil

  # ---- Which ways are left ----

  # The numbers of the edges that the method may go with these constants.
  defp left(m, constants, ctx) do
    nodes = ctx.nodes[m.id]

    for {edge, i} <- Enum.with_index(m.attributes["control_flow"]["edges"]),
        goes?(test(edge), constants, &slot(&1, nodes, m, ctx.index), ctx.index),
        do: i
  end

  defp goes?(nil, _constants, _slot, _index), do: true

  defp goes?(test, constants, slot, index) do
    case constants[slot.(test["tests"])] do
      nil ->
        true

      value ->
        same = for constant <- test["in"] || test["not_in"], do: same?(value, constant, index)
        if test["in"], do: Enum.any?(same, &(&1 != false)), else: true not in same
    end
  end

  # Whether two constants are the same value, nil if that is not known: a static field may hold
  # null, or what another one does. A constant of an enum does not.
  defp same?(value, value, _index), do: true
  defp same?(%{"class" => _}, %{"class" => _}, _index), do: false

  defp same?(%{"constant" => _}, %{"constant" => text}, _index),
    do: if(cut?(text), do: nil, else: false)

  defp same?(%{"static" => one}, %{"static" => other}, index),
    do: if(of_enum?(one, index) and of_enum?(other, index), do: false)

  defp same?(%{"static" => one}, %{"constant" => "null"}, index),
    do: if(of_enum?(one, index), do: false)

  defp same?(%{"constant" => "null"}, %{"static" => one}, index),
    do: if(of_enum?(one, index), do: false)

  defp same?(_one, _other, _index), do: nil

  # A constant that the map does not have, or only the start of a long text.
  defp cut?(text), do: String.ends_with?(text, ["…", "…\""])

  defp of_enum?(static, index) do
    with [name, field] <- String.split(static, "#"),
         %{attributes: %{"kind" => "enum", "fields" => fields}} <- index.classes[name] do
      Enum.any?(fields, &(&1["name"] == field and "enum" in &1["access"]))
    else
      _ -> false
    end
  end

  defp unreached(m, left), do: ControlFlow.unreached(cut(m.attributes["control_flow"], left))

  defp cut(flow, left) do
    edges = List.to_tuple(flow["edges"])
    %{flow | "edges" => for(i <- left, do: elem(edges, i))}
  end

  # ---- The map with the variants ----

  @doc """
  The elements and links with the variants, by the id of each that of its method, and which
  links of the variants code follows only under a condition
  (`SdmapReach.Surely.conditional_links/2`). A variant has a key of its own and the links that
  are left for it. The calls that lead to it no longer lead to the method: the links, and the
  nodes in the code of the caller.
  """
  @spec apart(t(), [Element.t()], [Link.t()]) ::
          {[Element.t()], [Link.t()], %{String.t() => String.t()}, Surely.links()}
  def apart(%{variants: none}, elements, links) when none == %{}, do: {elements, links, %{}, %{}}

  def apart(%{variants: variants, calls: calls}, elements, links) do
    of = Enum.group_by(variants, fn {_, {id, _, _}} -> id end, &elem(&1, 0))
    keys = for %{type: "function", id: id, key: key} <- elements, into: %{}, do: {id, key}

    more =
      for %{id: id, attributes: %{"control_flow" => %{"edges" => [_ | _]} = flow}} = e <- elements,
          name <- Enum.sort(Map.get(of, id, [])) do
        flow = cut(flow, elem(variants[name], 1))
        %{e | id: name, attributes: Map.put(e.attributes, "control_flow", flow)}
      end

    named = for m <- more, into: %{}, do: {m.id, elem(variants[m.id], 0)}
    of = Enum.group_by(named, &elem(&1, 1), &elem(&1, 0))
    from = Enum.group_by(links, & &1.from)
    own = for m <- more, l <- own(m, variants[m.id], from, keys), do: l
    conditional = Surely.conditional_links(more, own)
    several = for {id, called} <- calls, {_, [_, _ | _]} <- called, into: MapSet.new(), do: id
    first = first_calls(elements ++ more, several, links ++ own, keys)
    to_variants = &to_variants(&1, calls, named, first)

    round =
      for %{type: "intercepts", to: to} = l <- links,
          name <- Map.get(of, to, []),
          do: %{l | to: name}

    only_if =
      for l <- own, Surely.conditional?(conditional, l), one <- to_variants.(l), do: one

    links = Enum.flat_map(links, &(&1 |> naming(of) |> to_variants.()))
    links = links ++ Enum.flat_map(own, to_variants) ++ round
    elements = for e <- elements ++ more, do: e |> calling(calls, named, keys) |> with_key(named)
    {elements, links, named, Surely.links(only_if)}
  end

  defp with_key(%{id: id} = e, named) when is_map_key(named, id), do: %{e | key: key(e.key, id)}
  defp with_key(e, _named), do: e

  defp key(key, id), do: key <> " " <> id

  # The method with the keys of the variants that it calls in its code.
  defp calling(%{id: id} = e, calls, named, keys) when is_map_key(calls, id) do
    sites =
      for {_to, called} <- calls[id],
          apart?(called, named),
          {name, nodes} <- called,
          i <- nodes,
          into: %{},
          do: {i, key(keys[named[name]], name)}

    call = fn {node, i} ->
      case sites do
        %{^i => key} -> %{node | "method" => key}
        _ -> node
      end
    end

    if sites == %{},
      do: e,
      else:
        update_in(
          e.attributes["control_flow"]["nodes"],
          &(&1 |> Enum.with_index() |> Enum.map(call))
        )
  end

  defp calling(e, _calls, _named, _keys), do: e

  defp apart?(called, named), do: Enum.all?(called, &is_map_key(named, elem(&1, 0)))

  defp own(m, {id, _, constants}, from, keys) do
    links = from |> Map.get(id, []) |> Enum.reject(&(&1.type in @entry_links))
    places = Surely.places(m, links, keys)
    gone = ControlFlow.unreached(m.attributes["control_flow"])

    for l <- links,
        runs?(places[l], gone),
        %Link{} = l <- [chosen(l, m, constants)],
        do: %{l | from: m.id}
  end

  @doc """
  The link of an entry, where it says of the calls of a method what it does, also of those of
  its variants, and to them: `of` has the ids of the variants by those of their methods.
  """
  @spec naming(Link.t(), %{String.t() => [String.t()]}) :: Link.t()
  def naming(%{attributes: a} = link, of)
      when is_map_key(a, "calls") or is_map_key(a, "uses") do
    all = &[&1 | Map.get(of, &1, [])]

    of_all = fn named ->
      for {id, ids} <- named, name <- all.(id), into: %{}, do: {name, Enum.flat_map(ids, all)}
    end

    named =
      for {key, %{} = named} <- Map.take(a, ["calls", "uses"]),
          into: %{},
          do: {key, of_all.(named)}

    %{link | attributes: Map.merge(a, named)}
  end

  def naming(link, _of), do: link

  # A link whose place in the code is not known stays.
  defp runs?(nodes, _gone) when nodes in [nil, []], do: true
  defp runs?(nodes, gone), do: not Enum.all?(nodes, &(&1 in gone))

  # A link with what the constants choose at its places, nil if that is something else at each.
  defp chosen(%{attributes: %{"choices" => choices} = attributes} = l, m, constants) do
    by_node = Enum.group_by(choices, & &1["node"], &decided(&1, constants))

    places =
      for node <- attributes["nodes"],
          choices = Map.get(by_node, node, [true]),
          left = Enum.reject(choices, &(&1 == false)),
          left != [],
          do: {node, if(true in left, do: [], else: left)}

    cond do
      Enum.all?(by_node, fn {_, decided} -> Enum.all?(decided, &is_map/1) end) -> l
      places == [] -> nil
      true -> %{l | attributes: at(attributes, places, m)}
    end
  end

  defp chosen(link, _m, _constants), do: link

  # Whether the constants choose what the link does, or the choice as it is.
  defp decided(%{"given" => %{"tests" => %{"field" => name}} = given} = choice, constants) do
    case Enum.find(constants, &match?({{:field, _, ^name}, _}, &1)) do
      {_, %{"constant" => _} = value} -> value in given["in"]
      _ -> choice
    end
  end

  defp decided(choice, _constants), do: choice

  defp at(attributes, places, m) do
    nodes = List.to_tuple(nodes(m))
    choices = Enum.flat_map(places, &elem(&1, 1))
    lines = for {node, _} <- places, line = elem(nodes, node)["line"], uniq: true, do: line

    found =
      for {node, choices} <- places do
        if choices == [],
          do: %{"nodes" => [node]},
          else: %{"nodes" => [node], "choices" => choices}
      end

    attributes =
      attributes
      |> Map.drop(["choices", "lines"])
      |> Map.put("nodes", Enum.map(places, &elem(&1, 0)))
      |> then(&if(lines == [], do: &1, else: Map.put(&1, "lines", Enum.sort(lines))))
      |> then(&if(choices == [], do: &1, else: Map.put(&1, "choices", choices)))

    EveryWay.put_runs(attributes, found, m)
  end

  # The node at which a method first makes each call, of the methods that call one with several
  # sets of constants: these calls stand apart in the order of all.
  defp first_calls(elements, several, links, keys) do
    links = for %{type: "calls"} = l <- links, l.from in several, do: l
    links = Enum.group_by(links, & &1.from)

    for %{id: id} = m when is_map_key(links, id) <- elements,
        gone = ControlFlow.unreached(m.attributes["control_flow"]),
        {l, nodes} <- Surely.places(m, links[id], keys),
        nodes = Enum.reject(nodes, &(&1 in gone)),
        nodes != [],
        into: %{},
        do: {{id, l.to}, Enum.min(nodes)}
  end

  defp to_variants(%{type: "calls", from: from, to: to} = l, calls, named, first) do
    l = ordered(l, first[{from, to}])

    with %{^from => %{^to => called}} <- calls,
         true <- apart?(called, named) do
      l = %{l | attributes: Map.delete(l.attributes, "dispatch")}

      split? = match?([_, _ | _], called)
      for {name, [i | _]} <- called, do: ordered(%{l | to: name}, split? && i)
    else
      _ -> [l]
    end
  end

  defp to_variants(link, _calls, _named, _first), do: [link]

  defp ordered(link, none) when none in [nil, false], do: link
  defp ordered(link, i), do: %{link | attributes: Map.put(link.attributes, "order", i)}
end
