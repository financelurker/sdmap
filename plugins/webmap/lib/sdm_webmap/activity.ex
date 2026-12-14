# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.Activity do
  @moduledoc """
  The activity of a bean's behaviour, as the page draws it: the method's
  `control_flow` (see the specification's data model) brought to the terms
  of the map.

    * A call of another bean's method, or of a behaviour of the bean, is an
      `action`: a call behaviour action that the page can jump from.
    * Calls of the bean's own helpers, of classes that are no beans, of
      libraries and of the JDK are folded into `internal` steps: a chain of
      them without a branch is one step. A step names what it calls and the
      beans and resources that the helpers among them reach.
    * A read or write of a field of an instance, also through a plain getter
      or setter, is data flow: an object node that is an input of the
      action after it (a read) or an output of the action before it (a
      write). Where there is no such action, it stays an `object` node.
    * A `return` is no node: its path leads to the final node.
    * A lambda is a `lambda` action; the page shows its body later.

  Names of classes that the output hides (see `root/1`) stay out: such a
  call or creation is an internal step named "…", such a field no node.

  The result is a JSON-compatible map:

    * `nodes`: `[kind, line, text, target, inputs, outputs, extra]` each,
      where `kind` is `initial`, `final`, `merge`, `decision`, `throw`,
      `action`, `lambda`, `create`, `internal` or `object`; `line` the
      source line or `nil`; `text` the condition of a decision (`nil` if
      computed), the label of an action, `create` or `object`; `target` the
      element number of an action's method; `inputs` and `outputs` the
      object nodes of the node; `extra` for an `internal` step
      `[calls, reaches]`, for a decision whether its condition is computed,
      for an `object` node `"in"` or `"out"`, otherwise `nil`
    * `edges`: `[from, to, guard]`, sorted
    * `regions`: `[nodes, handler, exception]`: the protected nodes, the
      node where the handler starts and the simple name of the exception
      caught (`any` for a `finally`)
    * `params`: the simple names of the parameter types
    * `result`: the simple name of the return type, `nil` for `void`
    * `truncated`: whether the analysis cut the method's flow
  """

  @type env :: %{
          by_key: %{String.t() => SdmSdk.Element.t()},
          by_id: %{String.t() => SdmSdk.Element.t()},
          numbers: %{String.t() => non_neg_integer()},
          ids: %{non_neg_integer() => String.t()},
          beans: %{non_neg_integer() => non_neg_integer()},
          behaviours: MapSet.t(String.t()),
          roots: MapSet.t(String.t()),
          calls: %{String.t() => list()},
          links: %{non_neg_integer() => list()}
        }

  # How deep the helpers of a bean are followed for what an internal step
  # reaches, as for the flows of its behaviours (FLOW_INLINE_DEPTH).
  @reach_depth 4
  # What stands for the name of something that the output hides.
  @hidden "…"
  # At most this many names of what an internal step calls and reaches.
  @max_names 8
  # Elements a helper reaches by a link: those of the map's areas.
  @resource_types ~w(operation config_property config_source dataset template trigger resource_file)

  @doc """
  The activity of `method`, a behaviour of the bean with element number
  `own` (or `nil`), or `nil` if the method has no control flow.
  """
  @spec build(SdmSdk.Element.t(), env(), non_neg_integer() | nil) :: map() | nil
  def build(%SdmSdk.Element{attributes: attributes}, env, own) do
    case Map.get(attributes, "control_flow") do
      %{"nodes" => [_ | _] = nodes, "edges" => edges} = flow when is_list(edges) ->
        activity(nodes, flow, attributes, env, own)

      _ ->
        nil
    end
  end

  defp activity(raw_nodes, flow, attributes, env, own) do
    nodes =
      raw_nodes
      |> Enum.with_index()
      |> Map.new(fn {n, i} -> {i, classify(n, env, own)} end)

    edges =
      for %{"from" => f, "to" => t} = e <- flow["edges"],
          Map.has_key?(nodes, f) and Map.has_key?(nodes, t),
          uniq: true,
          do: {f, t, guard(e)}

    graph = %{nodes: nodes, edges: edges, ins: %{}, outs: %{}, attached: %{}}
    original = graph
    graph = detach(graph)
    {graph, rep} = fold(graph)
    kept = graph.nodes |> Map.keys() |> Enum.sort()
    index = kept |> Enum.with_index() |> Map.new()
    at = fn i -> resolve(Map.get(graph.attached, i, i), original, rep, index) end

    %{
      "nodes" => Enum.map(kept, &node_json(&1, graph)),
      "edges" =>
        graph.edges
        |> Enum.map(fn {f, t, g} -> [index[f], index[t], g] end)
        |> Enum.sort_by(fn [f, t, g] -> {f, t, g || ""} end),
      "regions" => regions(Map.get(flow, "regions", []), at, env),
      "params" => attributes |> Map.get("parameters", []) |> params(),
      "result" => result(Map.get(attributes, "returns")),
      "truncated" => Map.get(flow, "truncated") == true
    }
  end

  defp guard(%{"guard" => g}) when is_binary(g), do: g
  defp guard(_edge), do: nil

  # ---- The nodes ----

  defp classify(%{"kind" => kind}, _env, _own) when kind in ["initial", "final", "merge"],
    do: {String.to_atom(kind)}

  defp classify(%{"kind" => "return"} = n, _env, _own), do: {:return, line(n)}
  defp classify(%{"kind" => "throw"} = n, _env, _own), do: {:throw, line(n)}

  defp classify(%{"kind" => "decision"} = n, _env, _own) do
    case n["condition"] do
      c when is_binary(c) -> {:decision, line(n), c}
      _ -> {:decision, line(n), nil}
    end
  end

  # Reading a field that holds a bean (an injected collaborator) only
  # names whom the next action calls: no data flow of its own.
  # So is a field of a class that the output hides.
  defp classify(%{"kind" => kind} = n, env, _own) when kind in ["read", "write"] do
    dir = if kind == "read", do: :in, else: :out
    {text, type} = field(n["class"], n["field"], env)

    if hidden?(text(n["class"]), env) or (dir == :in and bean_class?(type, env)),
      do: {:return, nil},
      else: {:object, dir, text}
  end

  defp classify(%{"kind" => "create"} = n, env, _own) do
    class = text(n["class"])
    shown = env.by_key[class]
    label = "new " <> simple(class)

    cond do
      shown && Map.has_key?(env.numbers, shown.id) -> {:create, line(n), label}
      hidden?(class, env) -> {:fold, line(n), [@hidden], []}
      true -> {:fold, line(n), [label <> "()"], []}
    end
  end

  defp classify(%{"kind" => "call", "lambda" => true} = n, _env, _own), do: {:lambda, line(n)}

  defp classify(%{"kind" => "call"} = n, env, own) do
    key = text(n["method"])
    target = env.by_key[key]

    case target && accessor(target, env) do
      {dir, field} -> {:object, dir, field}
      _ -> call(target, key, line(n), env, own)
    end
  end

  defp classify(n, _env, _own), do: {:fold, line(n), [], []}

  defp line(%{"line" => l}) when is_integer(l), do: l
  defp line(_node), do: nil

  defp text(s) when is_binary(s), do: s
  defp text(_other), do: ""

  # A plain getter or setter, as the field it reads or writes.
  defp accessor(%{type: "method", parent: parent, attributes: %{"property" => p}}, env)
       when is_binary(parent) do
    with %{"name" => field, "access" => access} when is_binary(field) <- p,
         dir when dir != nil <- %{"read" => :in, "write" => :out}[access] do
      class = env.by_id[parent]
      {text, _type} = field(class && class.key, field, env)
      {dir, text}
    else
      _ -> nil
    end
  end

  defp accessor(_element, _env), do: nil

  # "field : Type", with the type that the class declares, if known, and
  # that type.
  defp field(class_key, field, env) do
    field = text(field)
    class = env.by_key[text(class_key)]
    fields = (class && Map.get(class.attributes, "fields")) || []

    case Enum.find(fields, &(is_map(&1) and &1["name"] == field)) do
      %{"type" => type} when is_binary(type) -> {field <> " : " <> simple(type), type}
      _ -> {field, nil}
    end
  end

  defp bean_class?(type, env) do
    case type && env.by_key[type] do
      %{id: id} -> Map.has_key?(env.beans, env.numbers[id] || -1)
      _ -> false
    end
  end

  defp call(target, key, line, env, own) do
    case target && env.numbers[target.id] do
      nil -> {:fold, line, [call_label(key, target, env)], []}
      n -> shown_call(target, n, line, env, own)
    end
  end

  defp shown_call(target, n, line, env, own) do
    bean = bean_of(target, env)

    cond do
      bean != nil and bean != own -> {:action, line, name_of(bean, env) <> "." <> target.name, n}
      MapSet.member?(env.behaviours, target.id) -> {:action, line, target.name, n}
      bean != nil -> {:fold, line, [target.name], reached(target.id, env, own)}
      true -> {:fold, line, [call_label(target.key, target, env)], []}
    end
  end

  defp bean_of(%{type: "method", parent: parent}, env) when is_binary(parent) do
    case env.numbers[parent] do
      nil -> nil
      class -> env.beans[class]
    end
  end

  defp bean_of(_element, _env), do: nil

  defp name_of(number, env), do: env.by_id[env.ids[number]].name

  # "Class.method()" of a call of a method that the map does not show.
  defp call_label(key, target, env) do
    {class, method} =
      case String.split(key, "#", parts: 2) do
        [c, m] -> {c, m |> String.split("(", parts: 2) |> hd()}
        [c] -> {c, ""}
      end

    class = owner_key(target, env) || class
    if target == nil and hidden?(class, env), do: @hidden, else: method_label(class, method)
  end

  defp method_label(class, method) do
    case method do
      "<init>" -> "new " <> simple(class) <> "()"
      "" -> simple(class)
      m -> simple(class) <> "." <> m <> "()"
    end
  end

  defp owner_key(%{parent: parent}, env) when is_binary(parent) do
    case env.by_id[parent] do
      nil -> nil
      class -> class.key
    end
  end

  defp owner_key(_target, _env), do: nil

  # A class that the output does not show, although it lies in a package
  # of the map's own code (under the same first two names as one of its
  # packages), may be hidden for its visibility: its name stays out. Other
  # classes the map does not show are those of libraries and the JDK.
  defp hidden?(class, env) do
    class != "" and not Map.has_key?(env.by_key, class) and
      MapSet.member?(env.roots, root(class))
  end

  @doc false
  @spec root(String.t()) :: String.t()
  def root(key), do: key |> String.split(".") |> Enum.take(2) |> Enum.join(".")

  # The simple name of a class: "java.util.Map$Entry" is "Map.Entry".
  defp simple(name) do
    name
    |> text()
    |> String.split(".")
    |> List.last()
    |> String.replace("$", ".")
  end

  # The beans and resources that a helper of bean `own` reaches: the beans
  # other than `own` that it and the helpers it calls call, and the
  # resources they link to, by name.
  defp reached(id, env, own) do
    walk([id], env, own, @reach_depth, MapSet.new([id]), [])
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.take(@max_names)
  end

  defp walk([], _env, _own, _depth, _seen, acc), do: acc
  defp walk(_ids, _env, _own, 0, _seen, acc), do: acc

  defp walk(ids, env, own, depth, seen, acc) do
    found =
      for id <- ids, call <- Map.get(env.calls, id, []) do
        case call do
          [n, _class, bean] when is_integer(n) and bean != own -> {:name, name_of(bean, env)}
          [n, _class, ^own] when is_integer(n) -> {:next, env.ids[n]}
          _ -> nil
        end
      end

    resources =
      for id <- ids,
          n = env.numbers[id],
          n != nil,
          ["out", other, _type, _h] <- Map.get(env.links, n, []),
          e = env.by_id[env.ids[other]],
          e.type in @resource_types,
          do: e.name

    next =
      for {:next, id} <- found,
          not MapSet.member?(seen, id),
          not MapSet.member?(env.behaviours, id),
          uniq: true,
          do: id

    names = for({:name, name} <- found, do: name) ++ resources
    walk(next, env, own, depth - 1, MapSet.union(seen, MapSet.new(next)), acc ++ names)
  end

  # ---- Object nodes and returns ----

  # Takes object nodes and returns out of the control flow: an object node
  # becomes an input of the node after it or an output of the node before
  # it, if there is one, and a return passes its edge on to what follows.
  defp detach(graph) do
    removable =
      graph.nodes
      |> Enum.filter(fn {_i, n} -> elem(n, 0) in [:object, :return] end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    graph = Enum.reduce(removable, graph, &attach(&2, &1))
    Enum.reduce(removable, graph, &bypass(&2, &1))
  end

  defp attach(graph, i) do
    case graph.nodes[i] do
      {:object, :in, text} -> place(graph, i, :ins, text, along(graph, i, :succ))
      {:object, :out, text} -> place(graph, i, :outs, text, along(graph, i, :pred))
      _ -> graph
    end
  end

  # Attaches an object node to node `to`, or keeps it as a node of its own.
  defp place(graph, i, side, text, to) do
    if to == nil do
      graph
    else
      graph
      |> Map.update!(side, &Map.update(&1, to, [text], fn list -> list ++ [text] end))
      |> Map.update!(:nodes, &Map.put(&1, i, {:detached}))
      |> Map.update!(:attached, &Map.put(&1, i, to))
    end
  end

  # The node that an object node at `i` belongs to: the only one after (or
  # before) it, past other object nodes and returns, if it can take data.
  defp along(graph, i, dir), do: along(graph, i, dir, map_size(graph.nodes))

  defp along(_graph, _i, _dir, 0), do: nil

  defp along(graph, i, dir, steps) do
    case neighbours(graph, i, dir) do
      [j] -> step(graph, j, dir, steps)
      _ -> nil
    end
  end

  defp step(graph, j, dir, steps) do
    case graph.nodes[j] do
      {:object, _, _} -> along(graph, j, dir, steps - 1)
      {:detached} -> along(graph, j, dir, steps - 1)
      {:return, _} -> along(graph, j, dir, steps - 1)
      n -> if takes_data?(n, dir), do: j
    end
  end

  defp takes_data?(n, :succ), do: elem(n, 0) not in [:initial, :final, :merge]
  defp takes_data?(n, :pred), do: elem(n, 0) not in [:initial, :final, :merge, :decision]

  defp neighbours(graph, i, :succ), do: for({^i, t, _} <- graph.edges, uniq: true, do: t)
  defp neighbours(graph, i, :pred), do: for({f, ^i, _} <- graph.edges, uniq: true, do: f)

  # Removes node `i` unless it is still an object node of its own, and
  # links its predecessors to its successors, keeping their guards.
  defp bypass(graph, i) do
    case graph.nodes[i] do
      {:object, _dir, _text} ->
        graph

      _ ->
        ins = for {f, ^i, g} <- graph.edges, f != i, do: {f, g}
        outs = for {^i, t, _} <- graph.edges, t != i, do: t
        rest = for {f, t, _} = e <- graph.edges, f != i and t != i, do: e
        added = for {f, g} <- ins, t <- outs, f != t, do: {f, t, g}
        %{graph | nodes: Map.delete(graph.nodes, i), edges: Enum.uniq(rest ++ added)}
    end
  end

  # ---- Folding internal steps ----

  # Joins each chain of internal steps without a branch into its first
  # step. Returns the graph and, for each joined step, the step it is in.
  defp fold(graph) do
    preds = Enum.frequencies_by(graph.edges, &elem(&1, 1))
    succs = Enum.group_by(graph.edges, &elem(&1, 0), &elem(&1, 1))

    rep =
      graph.nodes
      |> Map.keys()
      |> Enum.sort()
      |> Enum.reduce(%{}, fn u, rep ->
        case {graph.nodes[u], Enum.uniq(Map.get(succs, u, []))} do
          {{:fold, _, _, _}, [v]} when v != u -> link(rep, u, v, graph.nodes[v], preds[v])
          _ -> rep
        end
      end)

    root = fn i -> root(rep, i, map_size(rep)) end

    nodes =
      rep
      |> Map.keys()
      |> Enum.group_by(root)
      |> Enum.sort()
      |> Enum.reduce(graph.nodes, fn {r, members}, nodes -> join(nodes, r, Enum.sort(members)) end)

    move = fn side ->
      side
      |> Enum.sort()
      |> Enum.reduce(%{}, fn {i, list}, acc -> Map.update(acc, root.(i), list, &(&1 ++ list)) end)
    end

    edges =
      for {f, t, g} <- graph.edges, root.(f) != root.(t), uniq: true, do: {root.(f), root.(t), g}

    {%{graph | nodes: nodes, edges: edges, ins: move.(graph.ins), outs: move.(graph.outs)}, root}
  end

  # Step `v` (with `preds` predecessors) joins the chain of step `u` before
  # it if it is an internal step that only `u` leads to.
  defp link(rep, u, v, {:fold, _, _, _}, 1) do
    if Map.has_key?(rep, v), do: rep, else: Map.put(rep, v, Map.get(rep, u, u))
  end

  defp link(rep, _u, _v, _node, _preds), do: rep

  # Joins the internal steps `members` into step `r`.
  defp join(nodes, r, members) do
    Enum.reduce(members, nodes, fn v, nodes ->
      {:fold, line, calls, reaches} = nodes[r]
      {:fold, _, more_calls, more_reaches} = nodes[v]

      nodes
      |> Map.put(r, {:fold, line, calls ++ more_calls, reaches ++ more_reaches})
      |> Map.delete(v)
    end)
  end

  defp root(_rep, i, 0), do: i

  defp root(rep, i, steps) do
    case Map.fetch(rep, i) do
      {:ok, r} -> root(rep, r, steps - 1)
      :error -> i
    end
  end

  # The node of the result that stands for node `i` of the method's flow
  # (or for the node an object node belongs to): itself, the step it was
  # folded into, or the first node after a return.
  defp resolve(i, original, rep, index),
    do: resolve(i, original, rep, index, map_size(original.nodes))

  defp resolve(_i, _original, _rep, _index, 0), do: nil

  defp resolve(i, original, rep, index, steps) do
    case index[rep.(i)] do
      nil ->
        case neighbours(original, i, :succ) do
          [j | _] -> resolve(j, original, rep, index, steps - 1)
          [] -> nil
        end

      n ->
        n
    end
  end

  defp regions(regions, at, env) when is_list(regions) do
    for %{"nodes" => nodes, "handler" => handler} = r <- regions,
        is_list(nodes),
        h = at.(handler),
        h != nil,
        inside =
          nodes
          |> Enum.map(at)
          |> Enum.reject(&(&1 == nil or &1 == h))
          |> Enum.uniq()
          |> Enum.sort(),
        inside != [],
        uniq: true do
      [inside, h, exception(r["exception"], env)]
    end
  end

  defp regions(_regions, _at, _env), do: []

  defp exception("any", _env), do: "any"

  defp exception(c, env) when is_binary(c),
    do: if(hidden?(c, env), do: @hidden, else: simple(c))

  defp exception(_other, _env), do: "any"

  defp params(list) when is_list(list), do: for(p <- list, is_binary(p), do: simple(p))
  defp params(_other), do: []

  defp result(r) when is_binary(r) and r != "void", do: simple(r)
  defp result(_other), do: nil

  defp node_json(i, graph) do
    ins = graph.ins |> Map.get(i, []) |> Enum.uniq()
    outs = graph.outs |> Map.get(i, []) |> Enum.uniq()

    case graph.nodes[i] do
      {kind} ->
        [Atom.to_string(kind), nil, nil, nil, ins, outs, nil]

      {:decision, line, c} ->
        ["decision", line, c, nil, ins, outs, c == nil]

      {:throw, line} ->
        ["throw", line, nil, nil, ins, outs, nil]

      {:lambda, line} ->
        ["lambda", line, nil, nil, ins, outs, nil]

      {:create, line, label} ->
        ["create", line, label, nil, ins, outs, nil]

      {:action, line, label, n} ->
        ["action", line, label, n, ins, outs, nil]

      {:object, dir, text} ->
        ["object", nil, text, nil, ins, outs, Atom.to_string(dir)]

      {:fold, line, calls, reaches} ->
        ["internal", line, nil, nil, ins, outs, internal(calls, reaches)]
    end
  end

  defp internal(calls, reaches) do
    [
      calls |> Enum.uniq() |> Enum.take(@max_names),
      reaches |> Enum.uniq() |> Enum.sort() |> Enum.take(@max_names)
    ]
  end
end
