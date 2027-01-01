# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Order do
  @moduledoc """
  Where a step of a method stands in its code, read from the method's
  `control_flow` attribute, as the specification's "The order within a
  method" says, for every reader that lists what a method does: the
  core's query and the diagrams.

  Everything here is a pure function of the graph and the steps.
  """

  alias SdmapSdk.Link

  @doc """
  The nodes of `control_flow` that call the method with key `key`,
  in the order of the code. The body of a lambda (a node with
  `lambda: true`) counts where the lambda is used, not where it is
  written: at the node it names as `runs`, or else at the first node that
  is called on it or is given it as an argument, if there is one. A node that hands the method to code outside
  the map (as one of its `handed`) counts as a call of it.
  """
  @spec calls_to(map() | nil, String.t()) :: [non_neg_integer()]
  def calls_to(flow, key), do: flow |> calls() |> Map.get(key, [])

  @doc """
  The nodes that call each method, by its key, as `calls_to/2` gives them
  for one: for a reader that asks for many methods of the same flow.
  """
  @spec calls(map() | nil) :: %{String.t() => [non_neg_integer()]}
  def calls(%{"nodes" => nodes}) when is_list(nodes) do
    calls =
      for {%{"kind" => "call", "method" => _} = node, i} <- Enum.with_index(nodes), do: {node, i}

    used = used(nodes, calls)
    called = for {node, i} <- calls, do: {node["method"], at(node, i, used)}

    (called ++ for({at, key, _line} <- handed(nodes), do: {key, at}))
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  def calls(_flow), do: %{}

  @typedoc "What `uses/2` needs of a `control_flow`."
  @opaque lines :: %{
            calls: %{integer() => [non_neg_integer()]},
            returns: %{integer() => [non_neg_integer()]}
          }

  @doc "The nodes of `control_flow` for `uses/2`."
  @spec lines(map() | nil) :: lines()
  def lines(%{"nodes" => nodes}) when is_list(nodes) do
    on_line =
      for {%{"kind" => kind, "line" => line}, i} when kind in ["call", "return"] <-
            Enum.with_index(nodes),
          do: {kind, line, i}

    {calls, returns} = Enum.split_with(on_line, &(elem(&1, 0) == "call"))
    by_line = fn nodes -> Enum.group_by(nodes, &elem(&1, 1), &elem(&1, 2)) end
    %{calls: by_line.(calls), returns: by_line.(returns)}
  end

  def lines(_flow), do: %{calls: %{}, returns: %{}}

  @doc """
  The nodes that a use of a contract stands for, in the order of the code: each of its
  `nodes` by itself, or else the calls on each of its `lines`, or the `return`s there
  for what the framework does once the method has returned (`phase`).
  """
  @spec uses(lines(), Link.t()) :: [[non_neg_integer()]]
  def uses(_lines, %{attributes: %{"nodes" => nodes}}), do: Enum.map(nodes, &[&1])

  def uses(lines, link) do
    case after_method(link) do
      nil -> stated(lines.calls, link)
      "after_returning" -> stated(lines.returns, link)
      _failed -> []
    end
  end

  defp stated(by_line, %{attributes: %{"lines" => lines}}) when is_list(lines),
    do: Enum.map(lines, &Map.get(by_line, &1, []))

  defp stated(_by_line, _link), do: []

  @doc """
  The `phase` of a request or message that the framework sends once the method is over,
  nil for what the method itself does.
  """
  @spec after_method(Link.t()) :: String.t() | nil
  def after_method(%{type: type, attributes: %{"phase" => phase}})
      when type in ["requests", "publishes"],
      do: phase

  def after_method(_link), do: nil

  @doc "As `calls/1`, with the nodes that create an object as calls of its constructor."
  @spec calls_and_creates(map() | nil) :: %{String.t() => [non_neg_integer()]}
  def calls_and_creates(%{"nodes" => nodes} = flow) when is_list(nodes) do
    created =
      for {%{"kind" => "create", "method" => key}, i} <- Enum.with_index(nodes), do: {key, i}

    created
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.merge(calls(flow), fn _key, a, b -> a ++ b end)
  end

  def calls_and_creates(_flow), do: %{}

  @doc """
  The first place (as `calls_to/2` counts) of each method that
  `control_flow` names, by its key, and whether the node `:call`s it, or
  runs it there as `:code` that it gets: the body of a lambda, or a method
  it hands over.
  """
  @spec places(map() | nil) :: %{String.t() => {non_neg_integer(), :call | :code}}
  def places(flow) do
    for {key, place} <- all_places(flow),
        reduce: %{},
        do: (places -> Map.update(places, key, place, &min(&1, place)))
  end

  @doc "Every place of each method, as `places/1` gives the first."
  @spec all_places(map() | nil) :: [{String.t(), {non_neg_integer(), :call | :code}}]
  def all_places(%{"nodes" => nodes}) when is_list(nodes) do
    calls =
      for {%{"kind" => "call", "method" => _} = node, i} <- Enum.with_index(nodes), do: {node, i}

    used = used(nodes, calls)

    called =
      for {node, i} <- calls,
          do: {node["method"], {at(node, i, used), if(node["lambda"], do: :code, else: :call)}}

    called ++ for({at, key, _line} <- handed(nodes), do: {key, {at, :code}})
  end

  def all_places(_flow), do: []

  @doc """
  Where in the code what node `i` of `control_flow` stands for runs: at
  the node itself, or for the body of a lambda where it is used, as
  `calls_to/2` counts.
  """
  @spec place(map(), non_neg_integer()) :: non_neg_integer()
  def place(%{"nodes" => nodes} = flow, i) do
    case Enum.at(nodes, i) do
      %{"lambda" => true} -> runs(flow)[i]
      _ -> i
    end
  end

  @doc "The place (`place/2`) of each node that stands for the body of a lambda."
  @spec runs(map()) :: %{non_neg_integer() => non_neg_integer()}
  def runs(%{"nodes" => nodes}) do
    lambdas = for {%{"lambda" => true} = node, i} <- Enum.with_index(nodes), do: {node, i}
    used = used(nodes, lambdas)
    Map.new(lambdas, fn {node, i} -> {i, at(node, i, used)} end)
  end

  @doc """
  The place (`place/2`) where a method goes on to what it intercepts: that
  of the first of its steps `proceed`, or `nil` if it has none.
  """
  @spec proceeds(map()) :: non_neg_integer() | nil
  def proceeds(%{"steps" => steps, "control_flow" => flow}) do
    case for(%{"kind" => "proceed", "nodes" => [i | _]} <- steps, do: i) do
      [] -> nil
      nodes -> place(flow, Enum.min(nodes))
    end
  end

  def proceeds(_attributes), do: nil

  @doc """
  The keys of the methods that `control_flow` calls behind the last place
  (`place/2`) where a method goes on to what it intercepts, each once, in
  the order of the code. Empty for a method that does not go on.
  """
  @spec behind(map()) :: [String.t()]
  def behind(%{"steps" => steps, "control_flow" => %{"nodes" => nodes} = flow}) do
    case for(%{"kind" => "proceed", "nodes" => on} <- steps, i <- on, do: i) do
      [] ->
        []

      on ->
        last = place(flow, Enum.max(on))
        calls = for {%{"kind" => "call"} = node, i} <- Enum.with_index(nodes), do: {node, i}
        used = used(nodes, calls)

        for({node, i} <- calls, do: {at(node, i, used), node["method"]})
        |> Enum.filter(fn {at, method} -> at > last and method != nil end)
        |> Enum.sort()
        |> Enum.uniq_by(&elem(&1, 1))
        |> Enum.map(&elem(&1, 1))
    end
  end

  def behind(_attributes), do: []

  # The node at which the result of each node is first used: the first
  # call made on it or given it as an argument. Read only for a lambda
  # among `calls`, so empty without one.
  defp used(nodes, calls) do
    if Enum.any?(calls, &match?({%{"lambda" => true}, _i}, &1)) do
      for {node, j} <- Enum.with_index(nodes),
          value <- [node["on"] | List.wrap(node["from"])],
          %{"node" => i} <- one_of(value),
          reduce: %{} do
        used -> Map.put_new(used, i, j)
      end
    else
      %{}
    end
  end

  # The methods that nodes hand to code outside the map, as calls.
  defp handed(nodes) do
    for {%{"handed" => keys} = node, i} <- Enum.with_index(nodes),
        key <- keys,
        do: {i, key, node["line"]}
  end

  defp one_of(%{"one_of" => values}) when is_list(values), do: values
  defp one_of(value), do: [value]

  defp at(%{"lambda" => true, "runs" => at}, _i, _used), do: at
  defp at(%{"lambda" => true}, i, used), do: Map.get(used, i, i)
  defp at(_node, i, _used), do: i

  @doc """
  The steps out of a method in the order of its code, so that every
  reader lists them alike. A step is a tuple that starts with its link;
  `key` gives the key of an element by its id.

    * A call stands at the first node that makes it (as `calls_to/2`
      counts them). A call that no node makes stands at its `lines`, as
      a view gives them to a call made through a function it hides, or
      else stays behind the call before it.
    * `{:node, i}` in the place of a link stands behind what runs at the
      node `i`.
    * An `intercepts` link with `at` stands right before the node with this
      number, or behind it for a `phase` after it.
    * A link with `nodes` stands at the first of them (as `calls_to/2`
      counts), of those that the compiler repeats at the last.
    * Any other link stands at its `lines`; one without stands at the
      end, such as a message sent with the value the method returns.
    * A step at its `lines` stands at the first place they give. On a
      line, that is the first call node that is no step of its own: the
      call that does it, not one in its arguments. A call is not placed
      before the call before it where the line has a later such node. If
      each node of the line is a step of its own, it is the first. A node
      that a `{:node, i}` names does nothing else and is no place.
    * Code that the compiler repeats on several ways out, such as the
      body of a `finally`, stands at its last copy, where the source has
      it: the last node on the same line that calls the same method.

  Steps at the same place keep their order, but for the data of a call: what it reads
  comes before what it reads through associations (`via`), and that before what it
  writes. So it is for all steps of a method whose `control_flow` has no nodes.
  """
  @spec in_order([step], map() | nil, (String.t() -> String.t() | nil)) :: [step]
        when step: tuple()
  def in_order([_, _ | _] = steps, %{"nodes" => nodes}, key) when is_list(nodes) do
    calls = for {%{"kind" => "call"} = node, i} <- Enum.with_index(nodes), do: {node, i}
    used = used(nodes, calls)

    numbered =
      for {node, i} <- calls, do: {at(node, i, used), i, {node["line"], node["method"]}}

    created = created(nodes)
    placed = fn {at, _i, {line, method}} -> {at, method, line} end
    calls = numbered |> Enum.map(placed) |> Enum.sort_by(&elem(&1, 0))

    # What a node hands over runs behind what the node does itself.
    handed = for {at, method, line} <- handed(nodes), do: {at + 0.5, method, line}

    by_method =
      Enum.reduce(calls ++ handed ++ Enum.map(created, placed), %{}, fn {at, method, line},
                                                                        places ->
        placed(places, method, line, at)
      end)

    links = Enum.map(steps, &elem(&1, 0))

    uses = uses(numbered ++ created, calls, links, key)

    steps
    |> Enum.map_reduce(-1, fn
      {{:node, i}} = step, last ->
        {{i + 0.75, step}, last}

      step, last ->
        case {elem(step, 0), place(elem(step, 0), by_method, uses, key, last)} do
          {%{type: "calls"}, nil} -> {{last, step}, last}
          {%{type: "calls"}, at} -> {{at, step}, at}
          {_link, at} -> {{at || :end, step}, last}
        end
    end)
    |> elem(0)
    |> Enum.sort_by(fn {at, step} -> {at, turn(elem(step, 0))} end)
    |> Enum.map(&elem(&1, 1))
  end

  def in_order(steps, _flow, _key), do: Enum.sort_by(steps, &turn(elem(&1, 0)))

  # What one call reads and writes, it reads first: the rows that it removes, then what
  # belongs to them.
  defp turn(%{type: "reads", attributes: %{"via" => _}}), do: 1
  defp turn(%{type: "writes"}), do: 2
  defp turn(_step), do: 0

  # The nodes that create an object, as the calls are numbered.
  defp created(nodes) do
    for {%{"kind" => "create"} = node, i} <- Enum.with_index(nodes),
        do: {i, i, {node["line"], node["method"]}}
  end

  # The place of each such node with what marks its copies, and the calls of
  # each line: each only if one of the links needs it.
  defp uses(numbered, calls, links, key) do
    given? = fn name -> Enum.any?(links, &match?(%{attributes: %{^name => [_ | _]}}, &1)) end

    by_node =
      if given?.("nodes"),
        do: for({at, i, copy} <- numbered, into: %{}, do: {i, {at, copy}}),
        else: %{}

    by_line =
      if given?.("lines"),
        do:
          calls |> Enum.reject(fn {at, _, _} -> {:node, at} in links end) |> on_lines(links, key),
        else: %{}

    {by_node, by_line}
  end

  @doc """
  What runs round the calls of a method, by the key of the method they call,
  from what intercepts the nodes of its `control_flow`
  (`SdmapSdk.Aspect.Index.at_steps/2`): the links that all calls of that
  method have. A constructor is called where an object is created.
  """
  @spec round_calls(map() | nil, %{non_neg_integer() => [Link.t()]}) :: %{
          String.t() => [Link.t()]
        }
  def round_calls(_flow, at_steps) when at_steps == %{}, do: %{}

  def round_calls(flow, at_steps) do
    flow
    |> calls_and_creates()
    |> Map.new(fn {key, [first | others]} ->
      links = Map.get(at_steps, first, [])

      {key,
       Enum.reduce(others, links, &Enum.filter(&2, fn l -> l in Map.get(at_steps, &1, []) end))}
    end)
    |> Map.reject(fn {_key, links} -> links == [] end)
  end

  @doc """
  What intercepts the nodes of a `control_flow` where no step that a
  reader follows is: for all but the links that `round_calls/2` gives for
  a method with a key among `followed`, the node and its links.
  """
  @spec apart(map() | nil, %{non_neg_integer() => [Link.t()]}, MapSet.t(String.t())) :: [
          {non_neg_integer(), [Link.t()]}
        ]
  def apart(_flow, at_steps, _followed) when at_steps == %{}, do: []

  def apart(%{"nodes" => nodes} = flow, at_steps, followed) do
    round = flow |> round_calls(at_steps) |> Map.take(MapSet.to_list(followed))
    nodes = List.to_tuple(nodes)

    for {i, links} <- Enum.sort(at_steps),
        i < tuple_size(nodes),
        [_ | _] = links <- [links -- Map.get(round, elem(nodes, i)["method"], [])],
        do: {i, links}
  end

  def apart(_flow, _at_steps, _followed), do: []

  # The first node of `key` with what marks its copies, moved to a later
  # copy.
  defp placed(places, nil, _mark, _at), do: places

  defp placed(places, key, mark, at) do
    case places do
      %{^key => {^mark, _first}} when mark != nil -> %{places | key => {mark, at}}
      %{^key => _} -> places
      _ -> Map.put(places, key, {mark, at})
    end
  end

  # The call nodes of each line in the order of the code, each with
  # whether it is a step of its own (the node of a call among `links`); a
  # call that a line repeats counts at its last copy.
  defp on_lines(calls, links, key) do
    own = for %{type: "calls", to: to} <- links, into: MapSet.new(), do: key.(to)
    copies = for {at, method, line} <- calls, into: %{}, do: {{line, method}, at}

    calls
    |> Enum.map(fn {_at, method, line} -> {line, method} end)
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), fn {_line, method} = copy ->
      {copies[copy], MapSet.member?(own, method)}
    end)
  end

  defp place(%{type: "calls", to: to} = link, by_method, uses, key, last),
    do: node_of(by_method[key.(to)]) || at_calls(link, uses, last)

  defp place(%{type: "intercepts", attributes: %{"at" => i} = a}, _by_method, _lines, _key, _),
    do: if((a["phase"] || "around") in ["before", "around"], do: i - 0.2, else: i + 0.78)

  # What the framework does once the method is over stands behind all of it.
  defp place(link, _by_method, uses, _key, _last),
    do: if(after_method(link), do: nil, else: at_calls(link, uses, -1))

  # At the first of the nodes that a link names, or else of its lines.
  defp at_calls(%{attributes: %{"nodes" => [_ | _] = nodes}} = link, {by_node, by_line}, from) do
    case for(i <- nodes, place = by_node[i], do: place) do
      [] ->
        at_lines(link, by_line, from)

      places ->
        # Of what the compiler repeats, the last copy.
        places
        |> Enum.sort()
        |> Map.new(fn {at, copy} -> {copy, at} end)
        |> Map.values()
        |> Enum.min()
    end
  end

  defp at_calls(link, {_by_node, by_line}, from), do: at_lines(link, by_line, from)

  defp at_lines(%{attributes: %{"lines" => lines}}, by_line, from) when is_list(lines) do
    lines
    |> Enum.flat_map(&List.wrap(on_line(Map.get(by_line, &1, []), from)))
    |> Enum.min(fn -> nil end)
  end

  defp at_lines(_link, _by_line, _from), do: nil

  # Where a step stands on a line: at the first call node that is no step
  # of its own, not before `from` if the line has such a node later, or
  # else at its first call node.
  defp on_line([], _from), do: nil

  defp on_line([{first, _own?} | _] = nodes, from) do
    free = for {at, false} <- nodes, do: at
    Enum.find(free, &(&1 >= from)) || List.first(free) || first
  end

  defp node_of({_mark, at}), do: at
  defp node_of(nil), do: nil
end
