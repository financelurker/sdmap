# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity do
  import Bitwise

  @moduledoc """
  The activity of a bean's behaviour, as the page draws it: the method's
  `control_flow` (see the specification's data model) brought to the terms
  of the map.

    * A call of another bean's method, or of a behaviour of the bean, is an
      `action`: a call behaviour action that the page can jump from.
    * Calls of the bean's own helpers, of classes that are no beans, of
      libraries and of the JDK are folded into `internal` steps: a chain of
      them without a branch is one step. A step names what it calls and the
      beans and resources that the helpers among them reach, and lists its
      calls in order, each with where its activity is if it opens (see
      below).
    * A read or write of a field of an instance, also through a plain getter
      or setter, is data flow: an object node that is an input of the
      action after it (a read) or an output of the action before it (a
      write). Where there is no such action, it stays an `object` node.
    * A call that may be dispatched (`dispatch: true`, see the
      specification) to an extension point, an abstract method or one that
      other methods override, is a `decision` on the call, with one branch
      per method with code that it may reach (see
      `SdmapReach.Dispatch.implementations/2`), guarded by the simple name of
      its class, each a call of that method as above, joined by a `merge`.
      Where it may reach only one method, the call is a call of that
      method, with no decision. The branch of a lambda that implements
      the method (see the `implements` links with `lambda: true`) is a
      `lambda` action, labelled with its class and line (see
      `SdmapUml.Sequence.alternative/2`), also if it is the only one. An
      abstract method that nothing in the map implements (such as a
      query method of a Spring Data repository, whose code the framework
      makes at run time) is a call like any other: an action with its
      effects, or a step where the map ends with `no code`.
    * A call in Erlang or Elixir on a module known only at run time
      (`dynamic`) is the call of the callback that the analyzer pairs it
      with by name, which adds "(heuristic)", or `?.run/1()` if none.
    * A call that only prepares a message (a call of its builder, see
      `SdmapUml.Prepare`, with the classes in `builders`) is an internal
      step that joins the chain of internal steps around it as any other;
      a step with such calls is a `prepare` step instead, labelled
      "Prepare <message>", with what it results in (the message, or its
      builder if no call builds it) as outputs.
    * Where the control flow creates an object (see `SdmapUml.Creation`:
      a builder, setters on a new object, a copy), the nodes that do it
      are one `creation` node "Create <type>", with the type as its output and its
      parts: a step per attribute with its value and the calls that
      compute it (each as the node it is anywhere else, a plain getter
      too), calls that feed several steps, and conditions. The setters
      of a fluent builder are those with `fluent` (see the
      specification), the setters of a message's builder those of
      `builders`.
    * A call that makes a request or publishes (see `SdmapUml.Requests`)
      is an action of its own, never part of an internal or prepare step:
      "contract → handler" (a gRPC method without its package), which
      targets the handler's method, so that it opens there, with the
      contracts and the messages they carry as effects; a gRPC call
      shows only its messages, not its contract. Where several
      methods may handle it, it is a decision with a branch for each;
      where the map has none, the action says "no provider in the map".
      A call of its fluent chain is part of it, and a field read on the
      same line whose type is the class of the call (the stub, the
      `RestTemplate`) is its input. Links found by a heuristic add
      "(heuristic)".
    * The messages of an action's or lambda's effects are drawn from the
      call's side: what it sends goes in, what it receives comes out. The
      activity's own effects and `messages` keep the method's side.
    * gRPC messages show only at a gRPC call's own action and in the
      activity of the handler that offers the contract (`messages`).
      Every other node and the activity's own effects show the contract
      alone.
    * A `return` is an end of its own (`return`), with the value it
      returns as its text where the data flow proves it (see
      `return_text/3`); its path ends there, and the final node goes
      when no path reaches it. An `update` (a branch that only changes
      local variables) is a step that names them.
    * A lambda is a `lambda` action, with the key of its body's activity
      if that is a method of the bean. A lambda body always has its
      activity, also when it leaves the application by a contract (the
      node then also names the contracts). A method reference
      (`this::check`, `repo::save`, `String::trim`) is no lambda body: it
      stands for a call of the method it names, so it is a node like
      that call, also where it is handed to a call or a pipeline; a
      dispatched one that reaches several methods names them and what
      they cause together.
    * A constructor of the application whose code causes something is a
      call that opens it.
    * Behind a call that hands an object to code outside the map (its
      node names the methods as `handed`) stands a step for each of
      them, `Task::run (possible)`, that opens the method.

  A call opens, down to the code, wherever the method it calls has a
  control flow and is no boundary: a helper (a method of the bean's class
  that is no behaviour) from the bean's own file, a method of a class that
  no bean represents from that class's file (see `class_file/2`), a method
  of another bean from that bean's file (`files`), which also holds the
  methods of the bean that are no behaviours but that code outside the
  bean calls.
  `bean/3` adds the activities of the helpers that the behaviours reach,
  under their keys (see `key/2`), and names the methods of such classes
  they reach; `classes/2` makes the files of those classes, with what they
  reach in turn. So code of a class that is no bean opens, and its calls
  of beans are actions again, as in a bean's activity.

  A method through which the application leaves itself by a contract and
  that calls no further code of the application (`calling`) is a
  boundary: it has effects of its own (see `effects/3`) and no activity
  to open. One that calls further code opens like any other; its own
  effects stay on its node. A node that calls something names its effects: those of the
  method it calls itself, and those that method reaches further in.

  Names of classes that the output hides (see `root/1`) stay out: such a
  call or creation is an internal step named "…", such a field no node.

  Where a call of code of the application (a class in one of the map's
  own packages) opens nothing and is no boundary, the map ends there, and
  the call says why: `unresolved` (the method's code is not in the map,
  such as one declared in a library type, also where the map has it as
  inherited, attribute `inherited`), `no code` (it has no control flow,
  such as an abstract or native method) or `not opened` (the page has no
  activity for it). So does a lambda whose body does not open, and the
  branch of a dispatched call that nothing in the map implements. Calls
  of libraries and the JDK end the map as expected and say nothing, but
  for a call by reflection (`Method.invoke`), which runs a method that
  the map cannot tell: `reflection`.

  The result is a JSON-compatible map:

    * `nodes`: `[kind, line, text, target, inputs, outputs, extra]` each,
      where `kind` is `initial`, `final`, `return`, `update`, `merge`,
      `decision`, `throw`, `receive`, `send`,
      `action`, `lambda`, `create`, `internal`, `prepare` or `object`;
      `line` the source line or `nil`; `text` the condition of a decision
      (`nil` if computed), the value a `return` returns (`nil` if not
      known), the variables of an `update`, the error a `throw` raises
      where the compiler adds it (`nil` otherwise), the label of an action,
      `create`, `prepare` or
      `object`; `target` the element number of an action's method;
      `inputs` and `outputs` the object nodes of the node; `extra` for an
      `internal` or `prepare` step `[calls, reaches, steps, effects]` (for
      a `prepare` step, `calls` names only those that prepare no message)
      with `steps` its calls in order as `[label, ref, effects]`, with
      why the map ends there as a fourth field if it does, and
      `effects` those of all of them, for
      an `action` `[file, effects]` with the file (`uml/f/<file>.js`) that
      holds the activity of its method or `nil`, for a `lambda`
      `[ref, effects]`, with why the map ends there as a third field if
      it does, for a decision whether its condition is computed,
      for an `object` node `"in"` or `"out"`, otherwise `nil`; a `ref`
      names the activity a call opens: its key in the same file, `[file,
      key]` in the file of a class (`uml/c/…`), or `nil`; `effects` are
      `[name, technology, shape, direction, deep]` each (see `effect()`),
      with the key of the message's structure as a sixth field if the map
      knows it (see `SdmapWebmap.Uml.structure_json/4`), `deep` 1 for those further in, the direct ones first, then each
      sorted; at most six, then the number of all if there are more. A
      table that a query only joins counts as a join of the effect of its
      root's table where that is among them: that effect has the number of
      tables it joins as an eighth field (after the element's number, or
      `nil`)
    * `edges`: `[from, to, guard]`, sorted
    * `regions`: `[nodes, handler, exception]`: the protected nodes, the
      node where the handler starts and the simple names of the exceptions
      caught there, sorted and joined by ` | ` (`any` for a `finally`); one
      region for each handler and set of nodes
    * `params`: the simple names of the parameter types
    * `result`: the simple name of the return type, `nil` for `void`
    * `truncated`: whether the analysis cut the method's flow
    * `effects`: the effects of the method's own code (as above), if any
    * `aspects`: the frames of cross-cutting behaviour, if any (see
      `SdmapWebmap.Activity.Aspects`): `own` around the whole activity, and
      `nodes` as `[node, frames]` around calls, each list outermost first
    * `messages`: the messages that the contracts the method offers
      (`exposes` or `listens` on) carry, as effects (see `offered/2`), if
      any: the request coming in, the response going out
  """

  alias SdmapWebmap.Activity.{Aspects, BeamText, Closure, Pipeline}

  @type env :: %{
          optional(:files) => %{String.t() => String.t()},
          optional(:effects) => effects(),
          optional(:classes) => %{String.t() => String.t()},
          optional(:in_classes) => boolean(),
          optional(:implementations) => %{String.t() => [SdmapSdk.Element.t()]},
          optional(:dispatch) => SdmapReach.Dispatch.t(),
          optional(:caller) => SdmapSdk.Element.t(),
          optional(:variants) => %{String.t() => [SdmapSdk.Element.t()]},
          optional(:this) => SdmapSdk.Element.t(),
          optional(:calling) => MapSet.t(String.t()),
          optional(:builders) => SdmapUml.Prepare.builders(),
          optional(:offered) => %{String.t() => [effect()]},
          optional(:aspects) => Aspects.t(),
          optional(:requests) => SdmapUml.Requests.t(),
          optional(:anonymous) => %{String.t() => [SdmapSdk.Element.t()]},
          by_key: %{String.t() => SdmapSdk.Element.t()},
          by_id: %{String.t() => SdmapSdk.Element.t()},
          numbers: %{String.t() => non_neg_integer()},
          ids: %{non_neg_integer() => String.t()},
          beans: %{non_neg_integer() => non_neg_integer()},
          behaviours: MapSet.t(String.t()),
          roots: MapSet.t(String.t()),
          calls: %{String.t() => list()},
          links: %{non_neg_integer() => list()}
        }

  @typedoc """
  An effect outside the application: the contract's name (or that of a
  message it carries), its technology (or `nil`), the shape that draws it
  (`table`, `records`, `file`, `folder`, `call`, `channel`, `message` or
  `other`), whether the code takes from it (`in`) or gives to it
  (`out`), for a message whose structure the map knows, the key of
  its `data_type` element, else `nil`, and the id of the element (`nil`
  for one the output does not show).
  """
  @type effect ::
          {String.t(), String.t() | nil, String.t(), String.t(), String.t() | nil,
           String.t() | nil}

  @typedoc """
  A table that a query reaches only through joins (a `reads` link with
  `via` and without `named`): its effect and the tables of the root
  entities of the joins, sorted.
  """
  @type joined :: {:joined, effect(), [String.t()]}

  @typedoc """
  The effects of the methods (see `effects/3`): all effects, sorted, as
  a tuple, and for each method with any, its direct ones and all it
  reaches as bit sets over that tuple, and for each contract that code
  requests or publishes to, the bit set of its effect and the messages it
  carries (`by_contract`). `joined` is the bit set of the
  joined tables (see `t:joined/0`), `roots` the bits of the effects of
  each one's root tables, in order.
  """
  @type effects :: %{
          all: tuple(),
          by_method: %{String.t() => {non_neg_integer(), pos_integer()}},
          by_contract: %{String.t() => pos_integer()},
          joined: non_neg_integer(),
          roots: %{non_neg_integer() => [pos_integer()]}
        }

  # How deep the helpers of a bean are followed for what an internal step
  # reaches, as for the flows of its behaviours (FLOW_INLINE_DEPTH).
  @reach_depth 4
  # What stands for the name of something that the output hides.
  @hidden "…"

  # At most this many names of what an internal step calls and reaches.
  @max_names 8
  # At most this many effects of a call, then their number.
  @max_effects 6
  # The number of bits set in each byte.
  @bits List.to_tuple(for b <- 0..255, do: Enum.sum(for <<(x::1 <- <<b>>)>>, do: x))
  # Elements a helper reaches by a link: those of the map's areas.
  @resource_types ~w(operation config_property config_source dataset template trigger resource_file)

  @doc """
  The activity of `method`, a behaviour of the bean with element number
  `own` (or `nil`), or `nil` if the method has no control flow.
  """
  @spec build(SdmapSdk.Element.t(), env(), non_neg_integer() | nil) :: map() | nil
  def build(method, env, own) do
    case with_helpers(method, env, own) do
      {activity, _helpers} -> activity
      nil -> nil
    end
  end

  @doc """
  The activities of the behaviours `methods` of the bean with element
  number `own` and of the helpers they reach, directly or through other
  helpers, by `key/2`.
  """
  @spec bean([SdmapSdk.Element.t()], env(), non_neg_integer() | nil) ::
          {%{String.t() => map()}, [SdmapSdk.Element.t()]}
  def bean(methods, env, own) do
    {acc, outside} = reach(methods, env, own, {%{}, []}, %{}, in_turn(env))
    {acc, outside |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)}
  end

  @typedoc """
  Maps a function over a list, in order, calling it with each item and
  the `env` that `classes/3` got (or the same term, read from elsewhere).
  """
  @type mapper :: ([SdmapSdk.Element.t()], (SdmapSdk.Element.t(), env() -> term()) -> [term()])

  @doc "`classes/3`, building one method after another."
  @spec classes([SdmapSdk.Element.t()], env()) :: %{String.t() => %{String.t() => map()}}
  def classes(methods, env), do: classes(methods, env, in_turn(env))

  @doc """
  The activities of the methods `methods` of classes that are no beans
  (see `class_file/2`) and of those that they reach in such classes,
  directly or through others: by the file of each class, by `key/2`.
  The methods found in each round are built by `map`, which may spread
  them over schedulers.
  """
  @spec classes([SdmapSdk.Element.t()], env(), mapper()) ::
          %{String.t() => %{String.t() => map()}}
  def classes(methods, env, map) do
    {acc, []} = reach(methods, Map.put(env, :in_classes, true), nil, {%{}, []}, %{}, map)

    Enum.reduce(acc, %{}, fn {{file, key}, activity}, files ->
      Map.update(files, file, %{key => activity}, &Map.put(&1, key, activity))
    end)
  end

  defp in_turn(env), do: fn list, fun -> Enum.map(list, &fun.(&1, env)) end

  defp reach([], _env, _own, acc, _seen, _map), do: acc

  defp reach(methods, env, own, {acc, outside}, seen, map) do
    seen = Enum.reduce(methods, seen, &Map.put(&2, &1.id, true))
    in_classes? = env[:in_classes] == true

    {acc, next, outside} =
      methods
      |> map.(fn m, env ->
        built(m, if(in_classes?, do: Map.put(env, :in_classes, true), else: env), own)
      end)
      |> Enum.reduce({acc, [], outside}, fn
        nil, state ->
          state

        {placed, refs}, {acc, next, outside} ->
          acc =
            Enum.reduce(placed, acc, fn {place, activity}, acc ->
              Map.put(acc, place, activity)
            end)

          # Methods of other beans are built in their bean's file.
          refs = Enum.reject(refs, &match?({:bean, _, _}, &1))

          {inside, more} =
            Enum.split_with(refs, &(in_classes? or not match?({:class, _, _}, &1)))

          {acc, next ++ Enum.map(inside, &target/1), outside ++ Enum.map(more, &target/1)}
      end)

    next =
      next
      |> Enum.reject(&Map.has_key?(seen, &1.id))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.id)

    reach(next, env, own, {acc, outside}, seen, map)
  end

  # The activities of `m` where they go, its own first, and what they
  # reach; `nil` if it has no control flow.
  defp built(m, env, own) do
    case with_helpers(m, env, own) do
      nil ->
        nil

      {activity, refs} ->
        {placed, refs} = variants(m, env, own, refs)
        {[{place(m, env), activity} | placed], refs}
    end
  end

  # The activities of `m` for objects of the classes below its own that
  # run it with other targets (see `SdmapReach.Dispatch.variants/1`), under
  # its key and that of the class (see `variant/3`), in order.
  defp variants(m, env, own, refs) do
    {placed, refs} =
      for class <- env |> Map.get(:variants, %{}) |> Map.get(m.id, []),
          key = variant(m, class, env),
          key != nil,
          {activity, more} <- [with_helpers(m, Map.put(env, :this, class), own)],
          reduce: {[], refs} do
        {placed, refs} -> {[{place(m, env, key), activity} | placed], refs ++ more}
      end

    {Enum.reverse(placed), refs}
  end

  # The key of the activity of `m` for objects of `class`, if it has one:
  # its own and the class's number, such as "12@40".
  defp variant(m, class, env) do
    with [_ | _] = classes <- env |> Map.get(:variants, %{}) |> Map.get(m.id),
         true <- Enum.any?(classes, &(&1.id == class.id)),
         n when n != nil <- env.numbers[class.id] do
      key(m, env) <> "@" <> Integer.to_string(n)
    else
      _ -> nil
    end
  end

  # Where an activity goes: under its key in the bean's file, or in the
  # file of its class.
  defp place(m, env, key \\ nil) do
    key = key || key(m, env)
    if env[:in_classes] == true, do: {class_file(m, env), key}, else: key
  end

  defp target({:class, _file, element}), do: element
  defp target({:bean, _file, element}), do: element
  defp target(%SdmapSdk.Element{} = element), do: element

  @doc """
  The methods that each anonymous class (`Outer$1`) declares, by the key
  of the class, from `by_key`: those an activity opens where the code
  creates the class. Constructors and synthetic methods are left out.
  """
  @spec anonymous_classes(%{String.t() => SdmapSdk.Element.t()}) ::
          %{String.t() => [SdmapSdk.Element.t()]}
  def anonymous_classes(by_key) do
    for {key, %SdmapSdk.Element{type: "function"} = m} <- by_key,
        [class, _] = String.split(key, "#", parts: 2),
        class =~ ~r/\$\d+$/,
        not String.contains?(key, "#<init>("),
        not synthetic?(m),
        reduce: %{} do
      acc -> Map.update(acc, class, [m], &[m | &1])
    end
  end

  @doc """
  The file (`c-` and a digest) that holds the activities of the methods
  of the class of `method`, if that class is no bean, otherwise `nil`.
  """
  @spec class_file(SdmapSdk.Element.t(), env()) :: String.t() | nil
  def class_file(%SdmapSdk.Element{parent: parent}, env) when is_binary(parent),
    do: env |> Map.get(:classes, %{}) |> Map.get(parent)

  def class_file(_method, _env), do: nil

  # Realization links by which code leaves the application: it calls,
  # sends, writes, or reads a dataset.
  @leaving ~w(requests publishes writes)

  @doc """
  The effects outside the application of each method, by its id: those
  of the contracts it `requests`, `publishes` to or `writes`, and of the
  datasets it `reads` (`direct`), with the messages that the contracts it
  requests or publishes to carry (`carries` links, see the
  specification): a request goes out with the call, a response comes in
  (shape `message`), except those of gRPC contracts, which only the call
  itself shows (`by_contract`); and those of all the methods it calls,
  directly or through others, also through dispatch, to the methods that
  the places of the call reach (`reached`, see
  `SdmapReach.Dispatch.reached/2`, so that a call has the effects its
  activity shows) or, where that is not known, to the methods in
  `implementations` (see `SdmapReach.Dispatch.implementations/2`), and through
  the callbacks of its accesses (see `SdmapUml.Aspects.callbacks/2`), with its
  direct ones (`all`); each sorted. Contracts that the output does not
  show are named "…"; the same gRPC method in several namespaces is one
  effect (see `SdmapUml.Build.same_operations/1`). Methods without any are
  left out.

  A table that a query reaches only through joins of associations is a
  joined effect (see `t:joined/0`): where the effect of its root's table
  is shown too, the page shows it as one of that effect's joins
  (`effects_json/2`).

  The calls form a graph that may have cycles: the effects are those of
  its strongly connected components, each computed once, in the order
  in which Tarjan's algorithm finds them, so that a component comes after
  the components it calls. That is linear in the calls.
  """
  @spec effects(
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          %{String.t() => [SdmapSdk.Element.t()]},
          %{{String.t(), String.t()} => [String.t()]}
        ) :: effects()
  def effects(links, by_id, implementations, reached \\ %{}) do
    carried = carried(links, by_id)
    served = served(links, by_id, carried)

    callbacks = SdmapUml.Aspects.callbacks(by_id, links)
    runs = runs_for(callbacks)
    entity_tables = entity_tables(links, by_id)
    same = SdmapUml.Build.same_operations(Map.values(by_id))
    canon = fn l -> %{l | to: Map.get(same, l.to, l.to)} end

    found =
      for l <- links,
          leaves?(l, by_id),
          e <- [
            joined(l, effect(canon.(l), by_id, served), entity_tables)
            | method_messages(l, carried)
          ],
          from <- accessing(l, runs),
          do: {from, e}

    request_messages =
      for l <- links, l.type in ["requests", "publishes"], e <- messages(l, carried), do: e

    all =
      (Enum.map(found, &elem(&1, 1)) ++ request_messages)
      |> Enum.uniq()
      |> Enum.sort_by(&effect_order/1)

    bit = all |> Enum.with_index() |> Map.new(fn {e, i} -> {e, 1 <<< i} end)

    direct =
      Enum.reduce(found, %{}, fn {from, e}, acc ->
        Map.update(acc, from, bit[e], &(&1 ||| bit[e]))
      end)

    reached =
      if direct == %{} do
        %{}
      else
        edges =
          for(
            %{type: "calls", from: f} = l <- links,
            to <- called(l, by_id, implementations, reached),
            do: {f, to}
          ) ++ callback_edges(callbacks)

        # Only the methods that reach one with effects matter.
        callers = Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))
        relevant = upward(Map.keys(direct), callers, MapSet.new(Map.keys(direct)))

        succ =
          for {f, t} <- edges,
              MapSet.member?(relevant, f) and MapSet.member?(relevant, t),
              reduce: %{} do
            acc -> Map.update(acc, f, [t], &[t | &1])
          end
          |> Map.new(fn {f, ts} -> {f, ts |> Enum.uniq() |> Enum.sort()} end)

        Closure.closure(succ, direct)
      end

    {joined, roots} = join_roots(all)

    by_contract =
      for l <- links,
          l.type in ["requests", "publishes"],
          e <- [effect(canon.(l), by_id, served) | messages(l, carried)],
          reduce: %{} do
        acc -> Map.update(acc, l.to, bit[e], &(&1 ||| bit[e]))
      end

    %{
      all: List.to_tuple(all),
      by_method: Map.new(reached, fn {id, mask} -> {id, {Map.get(direct, id, 0), mask}} end),
      by_contract: by_contract,
      joined: joined,
      roots: roots
    }
  end

  # Effects in the order of their names, a joined table after the same
  # table read directly.
  defp effect_order({:joined, effect, roots}), do: {effect, 1, roots}
  defp effect_order(effect), do: {effect, 0, []}

  # The tables that each entity class `maps` to, by the class's key.
  defp entity_tables(links, by_id) do
    for %{type: "maps", from: from, to: to} <- links,
        %SdmapSdk.Element{key: key} <- [by_id[from]],
        Map.has_key?(by_id, to),
        reduce: %{} do
      acc -> Map.update(acc, key, [to], &[to | &1])
    end
  end

  # A read of a table that only joins reach, as a joined effect with the
  # tables of the joins' root entities; any other effect as it is.
  defp joined(%{type: "reads", attributes: %{"via" => [_ | _] = via} = attrs}, effect, tables)
       when not is_map_key(attrs, "named") do
    roots =
      via
      |> Enum.flat_map(&Map.get(tables, &1["entity"], []))
      |> Enum.uniq()
      |> Enum.sort()

    if roots == [], do: effect, else: {:joined, effect, roots}
  end

  defp joined(_link, effect, _tables), do: effect

  # The bit set of the joined effects among `all`, and for each one's
  # index the bits of the effects of its root tables, in order.
  defp join_roots(all) do
    indexed = Enum.with_index(all)

    tables =
      for {{_, "sql", "table", _, _, id}, i} <- indexed, reduce: %{} do
        acc -> Map.update(acc, id, [1 <<< i], &(&1 ++ [1 <<< i]))
      end

    for {{:joined, _effect, roots}, i} <- indexed, reduce: {0, %{}} do
      {mask, acc} ->
        {mask ||| 1 <<< i, Map.put(acc, i, Enum.flat_map(roots, &Map.get(tables, &1, [])))}
    end
  end

  # A method that accesses data through the life of entity objects runs
  # the callback methods there, as if it called them.
  defp callback_edges(callbacks) do
    for {from, frames} <- callbacks,
        %{before: before, after: later} <- frames,
        %{link: %{from: callback}} <- before ++ later,
        uniq: true,
        do: {from, callback}
  end

  # For the code of each callback, the methods it runs for, each with the
  # entities of the access.
  defp runs_for(callbacks) do
    for {method, frames} <- callbacks,
        %{before: before, after: later, entities: entities} <- frames,
        %{link: %{from: code}} <- before ++ later,
        reduce: %{} do
      acc -> Map.update(acc, code, [{method, entities}], &[{method, entities} | &1])
    end
  end

  # Who accesses along a link: its code, or, for an access of a callback
  # for some entities alone (`entities`), the methods it runs for there.
  defp accessing(%{from: from, attributes: %{"entities" => scoped}}, runs) do
    for {method, entities} <- Map.get(runs, from, []),
        Enum.any?(scoped, &(&1 in entities)),
        uniq: true,
        do: method
  end

  defp accessing(%{from: from}, _runs), do: [from]

  # The methods that call those in `ids`, directly or through others,
  # with `seen`.
  defp upward([], _callers, seen), do: seen

  defp upward(ids, callers, seen) do
    next =
      for id <- ids,
          c <- Map.get(callers, id, []),
          not MapSet.member?(seen, c),
          uniq: true,
          do: c

    upward(next, callers, Enum.reduce(next, seen, &MapSet.put(&2, &1)))
  end

  # The method that serves each operation (the first by id of those that
  # expose it), for operations that carry no messages the map knows: a
  # call names the structure of that method's parameters (see
  # SdmapWebmap.Uml) as `method:` and its id.
  defp served(links, by_id, carried) do
    links
    |> Enum.filter(
      &(&1.type == "exposes" and not Map.has_key?(carried, &1.to) and
          match?(%SdmapSdk.Element{type: "function"}, by_id[&1.from]))
    )
    |> Enum.sort_by(&{&1.to, &1.from})
    |> Enum.reduce(%{}, fn l, acc -> Map.put_new(acc, l.to, l.from) end)
  end

  defp effect(%{type: type, to: to}, by_id, served) do
    dir = if type == "reads", do: "in", else: "out"

    case by_id[to] do
      nil ->
        {@hidden, nil, "other", dir, nil, nil}

      %SdmapSdk.Element{id: id, name: name, type: t} = element ->
        tech = technology(element)
        name = if tech == "file", do: file_name(element), else: name
        shape = shape(element, t, tech)
        {name, tech, shape, dir, effect_data(shape, id, served), id}
    end
  end

  # The structure an effect names (see SdmapWebmap.Uml): a table its data
  # model, by its id; a call the parameters of the method that serves it.
  defp effect_data("table", id, _served), do: "table:" <> id

  defp effect_data("call", id, served) do
    case served[id] do
      nil -> nil
      method -> "method:" <> method
    end
  end

  defp effect_data(_shape, _id, _served), do: nil

  @doc """
  What starts each method from outside, by the method's id: for each
  contract it `exposes` or `listens` on, the messages of the contract's
  `carries` links, as effects of shape `message`, with the contract's
  technology. The request comes in (`in`), the response goes out
  (`out`): the other way round than for the side that requests. For each
  file trigger it `handles` (a folder whose arriving files start it), the
  folder with the patterns of its files, as an effect of shape `trigger`
  that comes in: the page draws it as an accept event action. They are
  no effects of the method (see `effects/3`): offering a contract does
  not leave the application.
  """
  @spec offered([SdmapSdk.Link.t()], %{String.t() => SdmapSdk.Element.t()}) ::
          %{String.t() => [effect()]}
  def offered(links, by_id) do
    carried = carried(links, by_id)

    messages =
      for l <- links, l.type in ["exposes", "listens"], Map.has_key?(carried, l.to) do
        {l.from,
         for(
           {name, tech, shape, dir, data, id} <- carried[l.to],
           do: {name, tech, shape, opposite(dir), data, id}
         )}
      end

    triggers =
      for %{type: "handles", from: from, to: to} <- links,
          %SdmapSdk.Element{type: "trigger"} = t <- [by_id[to]],
          technology(t) == "file",
          do: {from, [{file_name(t), "file", "trigger", "in", nil, t.id}]}

    (messages ++ triggers)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, lists} -> {id, lists |> Enum.concat() |> Enum.uniq() |> Enum.sort()} end)
  end

  # A file, or a folder with the patterns of its files:
  # `/exchange/invoices/ *.xml`.
  defp file_name(%SdmapSdk.Element{name: name, attributes: attributes}) do
    case get_in(attributes, ["file", "patterns"]) do
      [_ | _] = patterns -> name <> " " <> Enum.join(patterns, ", ")
      _ -> name
    end
  end

  defp opposite("in"), do: "out"
  defp opposite("out"), do: "in"

  # The messages each contract carries, as effects with the contract's
  # technology: for each element id, those of its `carries` links, sorted.
  defp carried(links, by_id) do
    links
    |> Enum.filter(&(&1.type == "carries" and Map.has_key?(by_id, &1.to)))
    |> Enum.group_by(& &1.from, fn l ->
      tech = by_id |> Map.get(l.from) |> technology()
      message = by_id[l.to]
      data = if message.type == "data_type", do: message.key
      {message.name, tech, "message", message_direction(l.attributes), data, message.id}
    end)
    |> Map.new(fn {id, list} -> {id, list |> Enum.uniq() |> Enum.sort()} end)
  end

  defp message_direction(%{"role" => "response"}), do: "in"
  defp message_direction(_attributes), do: "out"

  # The messages that go out or come in with a request or publication.
  defp messages(%{type: type, to: to}, carried) when type in ["requests", "publishes"],
    do: Map.get(carried, to, [])

  defp messages(_link, _carried), do: []

  # As `messages/2`, but without gRPC messages: of a gRPC call, only the
  # request action itself and the handler's activity show them.
  defp method_messages(link, carried),
    do: link |> messages(carried) |> Enum.reject(&(elem(&1, 1) == "grpc"))

  defp technology(%SdmapSdk.Element{attributes: %{"contract" => %{"technology" => tech}}})
       when is_binary(tech),
       do: tech

  defp technology(_element), do: nil

  # A file of the technology `file` whose path ends in a slash is a folder.
  defp shape(element, "dataset", "file") do
    if folder?(element), do: "folder", else: "file"
  end

  defp shape(_element, type, tech), do: shape(type, tech)

  defp shape("dataset", tech) when tech in ["sql", "neo4j"], do: "table"
  defp shape("dataset", tech) when tech in ["folder", "directory"], do: "folder"
  defp shape("dataset", _tech), do: "records"
  defp shape("operation", _tech), do: "call"
  defp shape("channel", _tech), do: "channel"
  defp shape(_type, _tech), do: "other"

  defp folder?(%SdmapSdk.Element{attributes: attributes}) do
    path = get_in(attributes, ["file", "path"]) || get_in(attributes, ["contract", "address"])
    is_binary(path) and String.ends_with?(path, "/")
  end

  defp leaves?(%{type: type}, _by_id) when type in @leaving, do: true

  defp leaves?(%{type: "reads", to: to}, by_id) do
    case by_id[to] do
      %{type: "dataset"} -> true
      nil -> true
      _ -> false
    end
  end

  defp leaves?(_link, _by_id), do: false

  # Whether a method is a boundary: it has effects of its own and calls no
  # further code of the application.
  defp boundary?(nil, _env), do: false

  defp boundary?(%SdmapSdk.Element{id: id}, env) do
    case env |> Map.get(:effects, %{by_method: %{}}) |> Map.fetch!(:by_method) |> Map.get(id) do
      {direct, _all} when direct != 0 ->
        not MapSet.member?(Map.get(env, :calling, MapSet.new()), id)

      _ ->
        false
    end
  end

  # The effects of a call of `target`: its direct ones and all it
  # reaches, as bit sets (see `effects/3`).
  defp leaving(nil, _env), do: {0, 0}

  defp leaving(%SdmapSdk.Element{id: id}, env) do
    case env |> Map.get(:effects, %{by_method: %{}}) |> Map.fetch!(:by_method) |> Map.get(id) do
      nil -> {0, 0}
      masks -> masks
    end
  end

  # The effects of an action as JSON: as `effects_json/2`, but a message
  # from the action's side: what it sends goes in, what it receives comes
  # out.
  defp action_effects_json(effects, env) do
    for e <- effects_json(effects, env) do
      case e do
        [name, tech, "message", dir | rest] -> [name, tech, "message", opposite(dir) | rest]
        other -> other
      end
    end
  end

  # Effects as JSON: `[name, technology, shape, direction, deep]` each,
  # the direct ones first (`deep` 0), then the others (`deep` 1); at most
  # @max_effects, then the number of all of them if there are more. A
  # joined table whose root's table is among them is one of its joins.
  defp effects_json({0, 0}, _env), do: []

  defp effects_json({direct, all}, env) do
    table = env.effects.all
    {hidden, joins} = fold_joins(all, env.effects)
    ctx = {table, env.numbers, joins}
    own = lowest(direct &&& bnot(hidden), @max_effects, 0, ctx)
    more = lowest(all &&& bnot(direct ||| hidden), @max_effects - length(own), 1, ctx)
    items = own ++ more
    n = count(all &&& bnot(hidden))
    if n > length(items), do: items ++ [n], else: items
  end

  # The joined effects of a bit set that join a root table of the set (to
  # the first such root), and for each root's index the number of tables
  # it joins.
  defp fold_joins(set, effects) do
    joined = set &&& Map.get(effects, :joined, 0)

    {hidden, by_root} =
      for i <- bit_indexes(joined, 0),
          root = Enum.find(effects.roots[i], &((set &&& &1) != 0)),
          root != nil,
          reduce: {0, %{}} do
        {hidden, acc} ->
          {:joined, {_, _, _, _, _, id}, _} = elem(effects.all, i)
          r = bit_index(root, 0)
          {hidden ||| 1 <<< i, Map.update(acc, r, MapSet.new([id]), &MapSet.put(&1, id))}
      end

    {hidden, Map.new(by_root, fn {r, ids} -> {r, MapSet.size(ids)} end)}
  end

  defp bit_indexes(0, _i), do: []

  defp bit_indexes(set, i) do
    low = set &&& -set
    at = bit_index(low, i)
    [at | bit_indexes(bxor(set, low) >>> (at - i + 1), at + 1)]
  end

  # The effects of the `n` lowest bits of a bit set, as JSON.
  defp lowest(0, _n, _deep, _ctx), do: []
  defp lowest(_set, 0, _deep, _ctx), do: []

  defp lowest(set, n, deep, {all, numbers, joins} = ctx) do
    low = set &&& -set
    i = bit_index(low, 0)

    [
      effect_json(elem(all, i), deep, numbers, Map.get(joins, i, 0))
      | lowest(bxor(set, low), n - 1, deep, ctx)
    ]
  end

  defp bit_index(1, i), do: i
  defp bit_index(b, i) when (b &&& 0xFFFFFFFF) == 0, do: bit_index(b >>> 32, i + 32)
  defp bit_index(b, i), do: bit_index(b >>> 1, i + 1)

  # The number of bits set.
  defp count(set) do
    for <<byte <- :binary.encode_unsigned(set)>>, reduce: 0 do
      acc -> acc + elem(@bits, byte)
    end
  end

  # `[name, technology, shape, direction, deep]`, then the key of the
  # message's structure (or `nil`) and the element's number, if the
  # output shows the element, then the number of tables it joins, if any.
  defp effect_json(effect, deep, numbers, joins \\ 0)

  defp effect_json({:joined, effect, _roots}, deep, numbers, joins),
    do: effect_json(effect, deep, numbers, joins)

  defp effect_json({name, tech, shape, dir, data, id}, deep, numbers, 0) do
    case {data, id && numbers[id]} do
      {nil, nil} -> [name, tech, shape, dir, deep]
      {data, nil} -> [name, tech, shape, dir, deep, data]
      {data, n} -> [name, tech, shape, dir, deep, data, n]
    end
  end

  defp effect_json({name, tech, shape, dir, data, id}, deep, numbers, joins),
    do: [name, tech, shape, dir, deep, data, id && numbers[id], joins]

  # The methods a call leads to: those its places reach, where that is
  # known, else the called one and all that override or implement it.
  defp called(%{from: f, to: t} = link, by_id, implementations, reached) do
    case reached[{f, t}] do
      nil ->
        [t | Enum.map(Map.get(implementations, t, []), & &1.id)]

      ids ->
        code? = &match?(%{attributes: %{"control_flow" => %{}}}, by_id[&1])
        SdmapReach.Dispatch.followed(link, ids, [], code?)
    end
  end

  @doc """
  The key of a method's activity in the file of its bean: its element
  number, or for a helper that the output shows nowhere `~` and the start
  of its element id.
  """
  @spec key(SdmapSdk.Element.t(), env()) :: String.t()
  def key(%SdmapSdk.Element{id: id}, env) do
    case env.numbers[id] do
      nil -> "~" <> binary_part(id, 0, min(12, byte_size(id)))
      n -> Integer.to_string(n)
    end
  end

  defp with_helpers(%SdmapSdk.Element{attributes: attributes} = method, env, own) do
    case Map.get(attributes, "control_flow") do
      %{"nodes" => [_ | _] = nodes, "edges" => edges} = flow when is_list(edges) ->
        placement = placement(method, env)

        {activity, helpers, requests} =
          activity(nodes, flow, attributes, Map.put(env, :caller, method), own, placement)

        {direct, _all} = leaving(method, env)

        activity =
          if direct == 0,
            do: activity,
            else: Map.put(activity, "effects", effects_json({direct, direct}, env))

        activity = with_aspects(activity, method, env, requests)

        case env |> Map.get(:offered, %{}) |> Map.get(method.id, []) do
          [] ->
            {activity, helpers}

          list ->
            {Map.put(activity, "messages", Enum.map(list, &effect_json(&1, 0, env.numbers))),
             helpers}
        end

      _ ->
        nil
    end
  end

  # The frames of cross-cutting behaviour (see `SdmapWebmap.Activity.Aspects`):
  # `aspects` holds `own`, those around the whole activity, and `nodes`,
  # `[node, frames]` for each call with any, and, if any, `effects`,
  # `[node, effect, frames]` for each direct effect of a call that leaves
  # code with any, by its place in the node's effects (node -1 for those
  # of the activity). Left out where there are none.
  defp with_aspects(activity, method, env, requests) do
    case Map.get(env, :aspects) do
      %{methods: m, contracts: c} = index
      when map_size(m) > 0 or map_size(c) > 0 or map_size(index.leaving) > 0 ->
        own = Aspects.own(index, method.id)
        effects = leaving_frames(activity, method, index, env, requests)
        nodes = call_frames(activity, method, index, env, requests)

        aspects = %{"own" => own, "nodes" => nodes}
        aspects = if effects == [], do: aspects, else: Map.put(aspects, "effects", effects)

        if own == [] and nodes == [] and effects == [],
          do: activity,
          else: Map.put(activity, "aspects", aspects)

      _ ->
        activity
    end
  end

  # A call that makes a request (see `request/3`) is no call of its
  # handler's method: its frames are those of what it leaves by.
  defp call_frames(activity, method, index, env, requests) do
    for {[kind, _line, _text, target | _], i} <- Enum.with_index(activity["nodes"]),
        kind == "action" and is_integer(target) and not MapSet.member?(requests, i),
        callee = env.ids[target],
        callee != nil,
        frames = Aspects.call(index, callee, parent_of(callee, env), method.parent),
        frames != [],
        do: [i, frames]
  end

  # The frames of the direct effects of the activity and of its calls
  # that leave code (see `SdmapWebmap.Activity.Aspects.leaving/3`).
  defp leaving_frames(activity, method, index, env, requests) do
    own = effect_frames(-1, method.id, Map.get(activity, "effects", []), index, env)

    calls =
      for {[kind, _line, _text, target, _ins, _outs, [_file, effects] | _], i} <-
            Enum.with_index(activity["nodes"]),
          kind in ["action", "lambda"],
          callee = if(MapSet.member?(requests, i), do: method.id, else: env.ids[target]),
          callee != nil,
          frame <- effect_frames(i, callee, effects, index, env),
          do: frame

    own ++ calls
  end

  defp effect_frames(node, method_id, effects, index, env) do
    for {[_name, _tech, _shape, _dir, 0, _data, n | _], e} <- Enum.with_index(effects),
        is_integer(n),
        contract = env.ids[n],
        contract != nil,
        frames = Aspects.leaving(index, method_id, contract),
        frames != [],
        do: [node, e, frames]
  end

  defp parent_of(id, env) do
    case env.by_id[id] do
      %SdmapSdk.Element{parent: parent} -> parent
      _ -> nil
    end
  end

  defp activity(raw_nodes, flow, attributes, env, own, placement) do
    classified =
      raw_nodes
      |> Enum.with_index()
      |> Map.new(fn {n, i} -> {i, place_node(n, i, placement, env, own)} end)
      |> returned_values(raw_nodes, attributes, Map.get(env, :caller))

    {classified, ins} = used_fields(classified, raw_nodes, placement, env)

    {nodes, ins} =
      classified
      |> pipelines(raw_nodes, flow, env, own)
      |> callbacks(raw_nodes, flow, env, own)
      |> handed(raw_nodes, env, own)
      |> loops(raw_nodes, flow)
      |> creations(ins, raw_nodes, flow, attributes, env, own)

    edges =
      for %{"from" => f, "to" => t} = e <- flow["edges"],
          Map.has_key?(nodes, f) and Map.has_key?(nodes, t),
          uniq: true,
          do: {f, t, loop_guard(nodes[f], guard(e))}

    {nodes, edges} = own_ends(nodes, edges)
    {nodes, edges, flow} = branch(nodes, edges, flow)
    graph = %{nodes: nodes, edges: edges, ins: ins, outs: %{}, attached: %{}}
    original = graph
    graph = detach(graph)
    {graph, rep} = fold(graph)
    kept = graph.nodes |> Map.keys() |> Enum.sort()
    index = kept |> Enum.with_index() |> Map.new()
    at = fn i -> resolve(Map.get(graph.attached, i, i), original, rep, index) end

    activity = %{
      "nodes" => Enum.map(kept, &node_json(&1, graph, env)),
      "edges" =>
        graph.edges
        |> Enum.map(&edge_json(&1, index))
        |> Enum.sort_by(fn [f, t, g | _] -> {f, t, g || ""} end),
      "regions" => regions(Map.get(flow, "regions", []), at, env),
      "params" => attributes |> Map.get("parameters", []) |> params(),
      "result" => result(Map.get(attributes, "returns")),
      "truncated" => Map.get(flow, "truncated") == true
    }

    requests =
      for {i, j} <- index,
          match?({:request, _, _, _, _}, graph.nodes[i]),
          into: MapSet.new(),
          do: j

    {activity, helpers(kept, graph), requests}
  end

  # Where the method's requests and publications are made (see
  # `SdmapUml.Requests`).
  defp placement(method, env) do
    case Map.get(env, :requests) do
      nil -> %{calls: %{}, joined: %{}, unplaced: []}
      index -> SdmapUml.Requests.place(method, index)
    end
  end

  # ---- Returns ----

  # Each return is an end of its own, named by the value it returns where
  # the data flow proves it: a parameter, a call (`getName()`), a field, a
  # number or `this`; a text constant stands as `"…"`, since it may hold a
  # secret. Erlang and Elixir functions write it in their language
  # (`SdmapWebmap.Activity.BeamText`).
  defp returned_values(nodes, raw_nodes, attributes, method) do
    names = Map.get(attributes, "parameter_names", [])
    raw = List.to_tuple(raw_nodes)

    text =
      case BeamText.language(method) do
        nil -> &return_text(&1, raw, names)
        language -> &BeamText.text(&1, raw, language, BeamText.module(method.key))
      end

    Map.new(nodes, fn
      {i, {:end, line, nil}} -> {i, {:end, line, text.(elem(raw, i)["value"])}}
      other -> other
    end)
  end

  defp return_text(%{"parameter" => p}, _raw, names), do: Enum.at(names, p)
  defp return_text(%{"constant" => "…"}, _raw, _names), do: ~s("…")
  defp return_text(%{"constant" => c}, _raw, _names), do: c
  defp return_text(%{"this" => true}, _raw, _names), do: "this"
  defp return_text(%{"field" => f, "of" => %{"this" => true}}, _raw, _names), do: f

  defp return_text(%{"field" => f, "of" => of}, raw, names) do
    case return_text(of, raw, names) do
      nil -> nil
      text -> text <> "." <> f
    end
  end

  defp return_text(%{"static" => s}, _raw, _names) do
    [class | rest] = String.split(s, "#")
    Enum.join([simple(class) | rest], ".")
  end

  defp return_text(%{"node" => j}, raw, _names) when is_integer(j) and j < tuple_size(raw) do
    case elem(raw, j) do
      %{"kind" => "call", "method" => m} when is_binary(m) -> Pipeline.name(m) <> "()"
      %{"kind" => "create", "class" => c} when is_binary(c) -> "new " <> simple(c) <> "()"
      _ -> nil
    end
  end

  defp return_text(_value, _raw, _names), do: nil

  # A return ends its own path: its edge to the final node goes, and the
  # final node with it when nothing else reaches it.
  defp own_ends(nodes, edges) do
    edges = Enum.reject(edges, fn {f, _t, _g} -> match?({:end, _, _}, nodes[f]) end)
    reached = MapSet.new(edges, &elem(&1, 1))

    nodes =
      nodes
      |> Enum.reject(fn {i, n} -> n == {:final} and not MapSet.member?(reached, i) end)
      |> Map.new()

    {nodes, edges}
  end

  # A call that makes requests is a node of its own (see `request/3`); a
  # call of its fluent chain is part of it.
  defp place_node(n, i, placement, env, own) do
    cond do
      links = placement.calls[i] -> request(line(n), links, env)
      Map.has_key?(placement.joined, i) -> {:skip}
      true -> classify(n, env, own)
    end
  end

  # A field read that a later call on the same line is made on (a stub, a
  # `RestTemplate`): an input of that call, not of the node after it.
  defp used_fields(nodes, raw_nodes, placement, env) do
    raw = Enum.with_index(raw_nodes)

    for {%{"kind" => "read"} = n, i} <- raw,
        {:object, :in, text} <- [nodes[i]],
        {_text, type} = field(n["class"], n["field"], env),
        type != nil,
        j = user(raw, i, line(n), type),
        j = Map.get(placement.joined, j, j),
        reduce: {nodes, %{}} do
      {nodes, ins} ->
        {Map.put(nodes, i, {:skip}), Map.update(ins, j, [text], &(&1 ++ [text]))}
    end
  end

  defp user(_raw, _i, nil, _type), do: nil

  defp user(raw, i, line, type) do
    Enum.find_value(raw, fn
      {%{"kind" => "call", "method" => m, "line" => ^line}, j} when j > i and is_binary(m) ->
        if m |> String.split("#", parts: 2) |> hd() == type, do: j

      _ ->
        nil
    end)
  end

  # A call that makes requests or publishes (`links`, see
  # `SdmapUml.Requests`): an action "contract → handler" that targets the
  # handler's method, with the contracts and their messages as effects; a
  # decision with a branch for each where several may handle it; "no
  # provider in the map" where nothing in the map does.
  defp request(line, links, env) do
    contract = contract_label(links, env)
    effects = Enum.reduce(links, 0, &(Map.get(env.effects.by_contract, &1.to, 0) ||| &2))
    effects = {effects, effects}

    mark =
      if Enum.all?(links, &(&1.attributes["heuristic"] == true)), do: " (heuristic)", else: ""

    request = fn h ->
      {:request, line, contract <> " → " <> handler_label(h, env) <> mark, env.numbers[h.id],
       effects}
    end

    case SdmapUml.Requests.handlers(links, env.requests) do
      [] ->
        {:request, line, contract <> " → no provider in the map" <> mark, nil, effects}

      [{h, _}] ->
        request.(h)

      handlers ->
        {:dispatch, line, contract <> mark,
         for({h, _} <- handlers, do: {class_label(h, env), request.(h)})}
    end
  end

  # The contracts' names (see `SdmapUml.Requests.contract_name/1`).
  defp contract_label(links, env) do
    links
    |> Enum.map(fn l ->
      case env.by_id[l.to] do
        nil -> @hidden
        contract -> SdmapUml.Requests.contract_name(contract)
      end
    end)
    |> Enum.uniq()
    |> Enum.join(" | ")
  end

  defp handler_label(h, env) do
    owner =
      case bean_of(h, env) do
        nil -> simple(owner_key(h, env) || h.key |> String.split("#") |> hd())
        bean -> name_of(bean, env)
      end

    args = if Map.get(h.attributes, "parameters", []) == [], do: "()", else: "(…)"
    owner <> "." <> (h.name |> String.split("(", parts: 2) |> hd()) <> args
  end

  defp edge_json({f, t, g}, index), do: [index[f], index[t], g]

  # The helpers and methods of classes that are no beans that the kept
  # nodes call, sorted.
  defp helpers(kept, graph) do
    kept
    |> Enum.flat_map(&called(graph.nodes[&1]))
    |> Enum.uniq_by(&target(&1).id)
    |> Enum.sort_by(&target(&1).id)
  end

  defp called({:fold, _, _, _, steps, _prepared}),
    do: for({_label, h, _effects, _end} <- steps, h != nil, do: h)

  defp called({:lambda, _, h, _effects, _end}) when h != nil, do: [h]
  defp called({:action, _, _, _, _, {:variant, nil, _key}}), do: []
  defp called({:action, _, _, _, _, {:variant, h, _key}}), do: [h]
  defp called({:action, _, _, _, _, h}), do: [h]

  defp called({:pipeline, _, _, _, steps}),
    do: for(%{helper: h} <- steps, h != nil, do: h)

  defp called({:creation, _, _, _, parts}), do: Enum.flat_map(creation_children(parts), &called/1)

  defp called(_node), do: []

  defp guard(%{"guard" => g}) when is_binary(g), do: g
  defp guard(_edge), do: nil

  # ---- The nodes ----

  defp classify(%{"kind" => kind}, _env, _own) when kind in ["initial", "final", "merge"],
    do: {String.to_atom(kind)}

  defp classify(%{"kind" => "return"} = n, _env, _own), do: {:end, line(n), nil}

  defp classify(%{"kind" => "update", "variables" => [_ | _] = vs} = n, _env, _own),
    do: {:update, line(n), Enum.join(vs, ", ")}

  defp classify(%{"kind" => "throw"} = n, _env, _own), do: {:throw, line(n), n["error"]}

  defp classify(%{"kind" => "receive"} = n, _env, _own), do: {:receive, line(n), nil}
  defp classify(%{"kind" => "send"} = n, _env, _own), do: {:send, line(n), nil}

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
      do: {:skip},
      else: {:object, dir, text}
  end

  defp classify(%{"kind" => "create"} = n, env, own) do
    class = text(n["class"])
    shown = env.by_key[class]
    label = "new " <> simple(class)

    cond do
      (methods = anonymous_methods(class, env, own)) != [] ->
        anonymous(line(n), shown, methods)

      (call = constructor(n, label, env, own)) != nil ->
        call

      shown && Map.has_key?(env.numbers, shown.id) ->
        {:create, line(n), label}

      hidden?(class, env) ->
        fold(line(n), @hidden)

      true ->
        fold(line(n), label <> "()")
    end
  end

  defp classify(%{"kind" => "call", "dynamic" => call} = n, env, own) when is_binary(call) do
    if is_binary(n["method"]),
      do: n |> Map.delete("dynamic") |> classify(env, own) |> heuristic(),
      else: fold(line(n), "?." <> call <> "()")
  end

  defp classify(%{"kind" => "call", "lambda" => true} = n, env, own) do
    key = text(n["method"])
    body = env.by_key[key]

    if lambda_body?(key, body),
      do: lambda(line(n), body, env, own),
      else: called(n, key, body, env, own)
  end

  defp classify(%{"kind" => "call"} = n, env, own) do
    key = text(n["method"])
    called(n, key, env.by_key[key], env, own)
  end

  defp classify(n, _env, _own), do: {:fold, line(n), [], [], [], []}

  defp called(n, key, target, env, own) do
    case SdmapUml.Prepare.step(key, Map.get(env, :builders, %{})) do
      nil -> plain_call(n, key, target, env, own)
      prepared -> prepare(line(n), call_label(key, target, env), prepared)
    end
  end

  # A constructor of the application whose code causes something: a call
  # that opens it, as of any other method.
  defp constructor(%{"method" => key} = n, label, env, own) when is_binary(key) do
    with %SdmapSdk.Element{} = target <- env.by_key[key],
         effects when effects != {0, 0} <- leaving(target, env) do
      helper = helper(target, env, own)
      fold(line(n), label <> "()", [], helper, effects, ending(target, key, helper, env))
    else
      _ -> nil
    end
  end

  defp constructor(_node, _label, _env, _own), do: nil

  # The methods that an anonymous class of the application declares, as
  # chips (see `chip/3`): `new Runnable() { run() }` opens `run()` like a
  # lambda. They come from `anonymous_classes/1`, made once per output.
  defp anonymous_methods(class, env, own) do
    if own_code?(class, env) do
      for m <- env |> Map.get(:anonymous, %{}) |> Map.get(class, []),
          helper = helper(m, env, own),
          do: {Pipeline.name(m.key) <> "()", helper, leaving(m, env), nil}
    else
      []
    end
    |> Enum.sort()
  end

  defp anonymous(line, class, methods) do
    attributes = (class && class.attributes) || %{}
    base = List.first(Map.get(attributes, "interfaces", [])) || Map.get(attributes, "super")
    names = Enum.map_join(methods, ", ", &elem(&1, 0))
    label = "new " <> simple(base || "Object") <> " { " <> names <> " }"
    {:fold, line, [label], [], callback_steps({label, nil, {0, 0}, nil}, methods), []}
  end

  defp plain_call(n, key, target, env, own) do
    case target && accessor(target, env) do
      {dir, field} -> {:object, dir, field}
      _ -> dispatch(n["dispatch"] == true, n, target, key, env, own)
    end
  end

  # A lambda's body is a synthetic method, named `lambda$…` by javac; a
  # method reference names any other method.
  defp lambda_body?(key, body) do
    String.contains?(key, "#lambda$") or (body != nil and synthetic?(body))
  end

  defp lambda(line, body, env, own) do
    helper = lambda_body(body, env, own)
    ends = if helper == nil, do: lambda_end(body)
    {:lambda, line, helper, leaving(body, env), ends}
  end

  # Why a lambda body of the application does not open.
  defp lambda_end(nil), do: "unresolved"

  defp lambda_end(%SdmapSdk.Element{attributes: attributes}),
    do: if(is_map(Map.get(attributes, "control_flow")), do: "not opened", else: "no code")

  # The body of a lambda in a class of bean `own` or in a class that is
  # no bean, if it has a control flow: it opens even where it leaves the
  # application by a contract.
  defp lambda_body(%SdmapSdk.Element{attributes: attributes} = body, env, own) do
    cond do
      not is_map(Map.get(attributes, "control_flow")) -> nil
      own != nil and bean_of(body, env) == own -> body
      file = class_file(body, env) -> {:class, file, body}
      true -> nil
    end
  end

  defp lambda_body(_body, _env, _own), do: nil

  # The request a lambda's body makes, as "contract → handler", or nil.
  defp lambda_request(helper, env) do
    body =
      case helper do
        %SdmapSdk.Element{} = b -> b
        {:class, _file, b} -> b
        _ -> nil
      end

    with %SdmapSdk.Element{} <- body,
         %{} = requests <- Map.get(env, :requests),
         [{_i, links} | _] <-
           body |> SdmapUml.Requests.place(requests) |> Map.get(:calls) |> Enum.sort() do
      case request(nil, links, env) do
        {:request, _, label, _, _} -> label
        {:dispatch, _, label, _} -> label
      end
    else
      _ -> nil
    end
  end

  defp synthetic?(%SdmapSdk.Element{attributes: attributes}),
    do: "synthetic" in Map.get(attributes, "access", [])

  # An internal step of one call, with why the map ends there, if it does
  # (see `ending/4`).
  defp fold(line, label, reaches \\ [], helper \\ nil, effects \\ {0, 0}, ends \\ nil),
    do: {:fold, line, [label], reaches, [{label, helper, effects, ends}], []}

  defp heuristic({:fold, line, names, reaches, steps, prepared}) do
    names = Enum.map(names, &(&1 <> " (heuristic)"))
    steps = Enum.map(steps, fn {label, h, e, x} -> {label <> " (heuristic)", h, e, x} end)
    {:fold, line, names, reaches, steps, prepared}
  end

  defp heuristic(classified), do: classified

  # An internal step of one call that prepares a message: its label is
  # among the step's calls, not among its names.
  defp prepare(line, label, prepared),
    do: {:fold, line, [], [], [{label, nil, {0, 0}, nil}], [prepared]}

  # What a call of `target` opens, if it has a control flow and is no
  # boundary: a helper of bean `own` (a method of its class that is no
  # behaviour) as itself, a method of a class that is no bean as
  # `{:class, file, method}` (see `class_file/2`), a method of another
  # bean as `{:bean, file, method}` with the file of that bean. Any code of
  # the application opens this way, down to where it leaves by a contract.
  defp helper(%SdmapSdk.Element{type: "function", attributes: attributes} = target, env, own) do
    cond do
      not is_map(Map.get(attributes, "control_flow")) or boundary?(target, env) -> nil
      own != nil and bean_of(target, env) == own -> helper_of_bean(target, env)
      file = class_file(target, env) -> {:class, file, target}
      file = env |> Map.get(:files, %{}) |> Map.get(target.id) -> {:bean, file, target}
      true -> nil
    end
  end

  defp helper(_target, _env, _own), do: nil

  defp helper_of_bean(target, env),
    do: if(not MapSet.member?(env.behaviours, target.id), do: target)

  # The calls of the JDK that run a method chosen at run time.
  @reflection [
    "java.lang.reflect.Method#invoke(",
    "java.lang.reflect.Constructor#newInstance(",
    "java.lang.reflect.Proxy#newProxyInstance(",
    "java.lang.invoke.MethodHandle#invoke"
  ]

  # Why the map ends at a call of code of the application (a class in one
  # of the map's own packages, see `root/1`) that opens nothing and is no
  # boundary: `unresolved` if the method's code is not in the map (such as
  # one declared in a library type, also an inherited one), `no code` if it has no control flow (an
  # abstract or native method), `not opened` if the page has no activity
  # for it, and at a call by reflection, whose target only the run tells:
  # `reflection`. Nil where the call opens, where it is a boundary, and
  # for other calls of libraries and the JDK, where the map ends as
  # expected.
  defp ending(target, key, helper, env) do
    class = owner_key(target, env) || key |> String.split("#", parts: 2) |> hd()

    cond do
      String.starts_with?(key, @reflection) -> "reflection"
      helper != nil or not own_code?(class, env) -> nil
      true -> ending(target, env)
    end
  end

  defp ending(target, env) do
    cond do
      target == nil or Map.has_key?(target.attributes, "inherited") -> "unresolved"
      boundary?(target, env) -> nil
      not is_map(Map.get(target.attributes, "control_flow")) -> "no code"
      true -> "not opened"
    end
  end

  # Whether a class lies in one of the map's own packages, by the root of
  # its package (so also for a package of one name).
  defp own_code?(class, env) do
    package = class |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
    package != "" and MapSet.member?(env.roots, root(package))
  end

  defp line(%{"line" => l}) when is_integer(l), do: l
  defp line(_node), do: nil

  defp text(s) when is_binary(s), do: s
  defp text(_other), do: ""

  # A plain getter or setter, as the field it reads or writes.
  defp accessor(%{type: "function", parent: parent, attributes: %{"property" => p}}, env)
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
      nil ->
        helper = helper(target, env, own)

        fold(
          line,
          call_label(key, target, env),
          [],
          helper,
          leaving(target, env),
          ending(target, key, helper, env)
        )

      n ->
        shown_call(target, n, line, env, own)
    end
  end

  # A call of `target` on an object of `class` (a target of dispatch, see
  # `SdmapReach.Dispatch`): as any call, named after the object's bean or
  # class, so that a branch says on what it runs. On another bean it is
  # an action of that bean, also where the bean inherits the method from
  # a class that is no bean: that action opens the method's activity in
  # the class's file.
  defp call(target, key, line, env, own, class) do
    bean = class_bean(class, env)
    n = env.numbers[target.id]

    cond do
      bean == nil or bean == own or n == nil ->
        named_call(target, key, line, env, own, class)

      match?({:class, _, _}, helper = helper(target, env, own)) ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env),
         with_variant(helper, target, class, env)}

      variant = with_variant(nil, target, class, env) ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env),
         variant}

      true ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env)}
    end
  end

  # An action of a method on an object of a class that runs it with other
  # targets opens the method's activity for that class.
  defp with_variant(helper, target, class, env) do
    case variant(target, class, env) do
      nil -> helper
      key -> {:variant, helper, key}
    end
  end

  defp named_call(target, key, line, env, own, class) do
    name =
      case class_bean(class, env) do
        nil -> SdmapReach.Dispatch.class_name(env.dispatch, class)
        bean -> name_of(bean, env)
      end

    case call(target, key, line, env, own) do
      {:action, l, _label, n, effects} ->
        {:action, l, name <> "." <> target.name, n, effects}

      {:fold, l, [_label], reaches, [{_, helper, effects, ends}], prepared} ->
        label = name <> "." <> (target.name |> String.split("(", parts: 2) |> hd()) <> "()"
        {:fold, l, [label], reaches, [{label, helper, effects, ends}], prepared}

      other ->
        other
    end
  end

  defp class_bean(%SdmapSdk.Element{id: id}, env) do
    case env.numbers[id] do
      nil -> nil
      n -> env.beans[n]
    end
  end

  # A dispatched call: a decision on the call with a branch for each
  # class of object it may be made on, calling the method that runs for
  # that class, and one for each lambda (see `SdmapReach.Dispatch.targets/5`).
  # A single target is called directly, named after its class, unless it
  # is the body of a lambda, which keeps its branch to say where it is. A
  # call that the map knows no target of is called like any other method,
  # with its effects and where it ends.
  defp dispatch(true, n, %SdmapSdk.Element{} = target, key, env, own) do
    line = line(n)

    case targets(target, n, env) do
      [] ->
        call(target, key, line, env, own)

      [{class, m}] when class != nil ->
        if class.id == m.parent,
          do: call(m, m.key, line, env, own),
          else: call(m, m.key, line, env, own, class)

      targets ->
        branches =
          for {class, m} <- targets,
              do: {branch_label(class, m, env), branch_node(class, m, line, env, own)}

        {:dispatch, line, call_label(key, target, env), branches}
    end
  end

  defp dispatch(_dispatch?, n, target, key, env, own),
    do: call(target, key, line(n), env, own)

  defp targets(target, n, env) do
    case Map.get(env, :dispatch) do
      nil ->
        []

      index ->
        SdmapReach.Dispatch.targets(
          index,
          target,
          n,
          Map.get(env, :caller),
          Map.get(env, :this)
        )
    end
  end

  # A branch of a dispatched call: a call of the method on an object of
  # the class, or the body of a lambda that implements the called method,
  # as a lambda.
  defp branch_node(nil, method, line, env, own), do: lambda(line, method, env, own)

  defp branch_node(class, method, line, env, own),
    do: call(method, method.key, line, env, own, class)

  defp branch_label(nil, method, env), do: class_label(method, env)

  defp branch_label(class, _method, env),
    do: SdmapReach.Dispatch.class_name(env.dispatch, class)

  # The name of a method's class, as `SdmapReach.Dispatch.class_name/2` gives
  # it, for a lambda body with where it is.
  defp class_label(method, env) do
    class =
      case {Map.get(env, :dispatch), env.by_id[method.parent]} do
        {%{} = index, %SdmapSdk.Element{type: "unit"} = c} ->
          SdmapReach.Dispatch.class_name(index, c)

        _ ->
          simple(owner_key(method, env) || method.key)
      end

    SdmapUml.Sequence.alternative(method, class)
  end

  defp shown_call(target, n, line, env, own) do
    bean = bean_of(target, env)

    cond do
      bean != nil and bean != own ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env)}

      MapSet.member?(env.behaviours, target.id) ->
        {:action, line, target.name, n, leaving(target, env)}

      bean != nil ->
        helper = helper(target, env, own)

        fold(
          line,
          target.name,
          reached(target.id, env, own),
          helper,
          leaving(target, env),
          ending(target, target.key, helper, env)
        )

      true ->
        helper = helper(target, env, own)

        fold(
          line,
          call_label(target.key, target, env),
          [],
          helper,
          leaving(target, env),
          ending(target, target.key, helper, env)
        )
    end
  end

  defp bean_of(%{type: "function", parent: parent}, env) when is_binary(parent) do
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
  # packages), was not analyzed into the map: its name stays out. Other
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

  # ---- Pipelines ----

  # Replaces each pipeline in the flow (see `Pipeline.chains/3`) by one
  # node at its first member; the other members become returns, which
  # `detach/1` takes out of the flow.
  defp pipelines(nodes, raw_nodes, flow, env, own) do
    raw = List.to_tuple(raw_nodes)

    keep? = fn
      {:receiver, i} ->
        bound_receiver?(raw, i)

      i ->
        elem(raw, i)["lambda"] == true or elem(nodes[i], 0) not in [:action, :dispatch, :request]
    end

    for chain <- Pipeline.chains(raw, Map.get(flow, "edges", []), keep?), reduce: nodes do
      nodes ->
        [first | rest] = chain.members
        node = pipeline_node(chain, raw, env, own)
        Enum.reduce(rest, Map.put(nodes, first, node), &Map.put(&2, &1, {:skip}))
    end
  end

  # ---- Creating objects ----

  # Replaces each part of the flow that creates an object (see
  # `SdmapUml.Creation`) by one `creation` node at its first node: a step per
  # attribute, holding the calls that compute its value as the nodes they
  # are anywhere else, so that they open the same way. The other nodes
  # become returns, and their inputs those of the block. The objects are
  # those of the JVM: an Erlang or Elixir function has no such blocks.
  defp creations(nodes, ins, raw_nodes, flow, attributes, env, own) do
    if BeamText.language(Map.get(env, :caller)),
      do: {nodes, ins},
      else: object_creations(nodes, ins, raw_nodes, flow, attributes, env, own)
  end

  defp object_creations(nodes, ins, raw_nodes, flow, attributes, env, own) do
    skip = for {i, {:skip}} <- nodes, into: MapSet.new(), do: i
    names = Map.get(attributes, "parameter_names", [])
    role = &creation_role(&1, env)

    raw_nodes
    |> SdmapUml.Creation.blocks(Map.get(flow, "edges", []), role, skip)
    |> Enum.reduce({nodes, ins}, fn block, {nodes, ins} ->
      case creation_node(block, nodes, raw_nodes, names, env, own) do
        nil -> {nodes, ins}
        node -> put_creation(node, block.nodes, nodes, ins)
      end
    end)
  end

  # The block at its first node, the others returns, their inputs its.
  defp put_creation(node, [first | rest] = all, nodes, ins) do
    moved = Enum.flat_map(all, &Map.get(ins, &1, []))
    nodes = Enum.reduce(rest, Map.put(nodes, first, node), &Map.put(&2, &1, {:skip}))
    ins = Map.drop(ins, all)
    {nodes, if(moved == [], do: ins, else: Map.put(ins, first, moved))}
  end

  # What a node does to an object (see `SdmapUml.Creation`): a fluent or
  # plain setter, one that adds an element, a setter of a message's
  # builder, the call that builds, a `with` copy, a routine that sets
  # attributes of an object it is given, or a creation whose constructor stores its
  # arguments.
  defp creation_role(%{"kind" => "create", "method" => key, "from" => [_ | _] = from}, env)
       when is_binary(key) do
    case stored(key, length(from), env) do
      nil -> nil
      names -> {:fields, names}
    end
  end

  defp creation_role(%{"kind" => "call", "method" => key} = node, env) when is_binary(key) do
    case creation_role_of(key, env) do
      nil -> routine_role(node, key, env)
      role -> role
    end
  end

  defp creation_role(_node, _env), do: nil

  # The fields a constructor stores its `count` arguments in, by position,
  # if it stores each one in one field of its own.
  defp stored(key, count, env) do
    stores = (env.by_key[key] || %{attributes: %{}}).attributes["stores"] || []

    names =
      for k <- 0..(count - 1)//1, do: for(%{"parameter" => ^k, "name" => n} <- stores, do: n)

    if Enum.all?(names, &match?([n] when is_binary(n), &1)) and
         not Enum.any?(names, &String.contains?(hd(&1), "$")),
       do: Enum.map(names, &hd/1)
  end

  # A call's role by the called method alone.
  defp creation_role_of(key, env) do
    attributes = (env.by_key[key] || %{attributes: %{}}).attributes
    method = Pipeline.name(key)

    cond do
      match?(%{"name" => f, "adds" => true} when is_binary(f), attributes["fluent"]) ->
        {:add, attributes["fluent"]["name"]}

      match?(%{"name" => f} when is_binary(f), attributes["fluent"]) ->
        {:set, attributes["fluent"]["name"]}

      match?(%{"access" => "write", "name" => f} when is_binary(f), attributes["property"]) ->
        {:set, attributes["property"]["name"]}

      method in ["build", "buildPartial"] ->
        :build

      SdmapUml.Prepare.step(key, Map.get(env, :builders, %{})) != nil ->
        message_field(method)

      true ->
        nil
    end
  end

  # A role that the called method's own control flow proves: a copy with
  # one attribute changed, or a routine that sets attributes of an object
  # it is given.
  defp routine_role(node, key, env) do
    case env.by_key[key] do
      %{attributes: %{"control_flow" => %{"nodes" => nodes, "truncated" => false}} = a} ->
        with_role(key, a, nodes, env) || part_role(node, nodes, env)

      _ ->
        nil
    end
  end

  # `withX(value)`: returns `this` or a new object of its own class whose
  # constructor gets each field of `this` as it is, but `value` for one.
  defp with_role(key, attributes, nodes, env) do
    class = key |> String.split("#") |> hd()
    raw = List.to_tuple(nodes)

    with [_] <- attributes["parameters"],
         [_ | _] = values <- for(%{"kind" => "return"} = n <- nodes, do: n["value"]),
         creates = values |> Enum.flat_map(&returned/1) |> Enum.uniq(),
         false <- :error in creates,
         [c] <- creates,
         %{"kind" => "create", "class" => ^class, "method" => init, "from" => from} <-
           elem(raw, c),
         names when names != nil <- stored(init, length(from), env),
         [name] <- changed(from, names) do
      {:with, name}
    else
      _ -> nil
    end
  end

  defp returned(%{"this" => true}), do: []
  defp returned(%{"node" => c}), do: [c]
  defp returned(%{"one_of" => vs}), do: Enum.flat_map(vs, &returned/1)
  defp returned(_value), do: [:error]

  # The attribute a constructor's arguments change: each is the field of
  # `this` it is stored in, but one, the parameter.
  defp changed(from, names) do
    Enum.zip(from, names)
    |> Enum.reduce_while([], fn
      {%{"field" => n, "of" => %{"this" => true}}, n}, acc -> {:cont, acc}
      {%{"parameter" => 0}, n}, acc -> {:cont, [n | acc]}
      _, _ -> {:halt, :error}
    end)
  end

  # A routine whose control flow uses a parameter only to call setters on
  # it (or on what they return): the attributes it sets of the object the
  # call gives it there.
  defp part_role(node, nodes, env) do
    raw = List.to_tuple(nodes)
    count = node |> Map.get("from") |> List.wrap() |> length()

    Enum.find_value(0..(count - 1)//1, fn p ->
      case set_by(raw, p, env) do
        [_ | _] = roles -> {:part, p, roles |> Enum.map(&elem(&1, 1)) |> Enum.uniq()}
        _ -> nil
      end
    end)
  end

  # The roles of the calls a routine makes on its parameter `p`, if it
  # uses it for nothing else.
  defp set_by(raw, p, env) do
    nodes = Tuple.to_list(raw)

    Enum.reduce_while(nodes, [], fn n, acc ->
      on? = of_parameter?(n["on"], p, raw, env, 0)
      role = if n["kind"] == "call" and on?, do: creation_role_of(n["method"], env)

      cond do
        Enum.any?(n |> Map.get("from") |> List.wrap(), &of_parameter?(&1, p, raw, env, 0)) ->
          {:halt, :error}

        on? and match?({kind, _} when kind in [:set, :add], role) ->
          {:cont, acc ++ [role]}

        on? ->
          {:halt, :error}

        true ->
          {:cont, acc}
      end
    end)
  end

  defp of_parameter?(_value, _p, _raw, _env, depth) when depth > 64, do: false
  defp of_parameter?(%{"parameter" => p}, p, _raw, _env, _depth), do: true

  defp of_parameter?(%{"node" => j}, p, raw, env, depth) when is_integer(j) do
    n = elem(raw, j)

    n["kind"] == "call" and is_binary(n["method"]) and
      match?({kind, _} when kind in [:set, :add], creation_role_of(n["method"], env)) and
      of_parameter?(n["on"], p, raw, env, depth + 1)
  end

  defp of_parameter?(%{"one_of" => vs}, p, raw, env, depth),
    do: Enum.any?(vs, &of_parameter?(&1, p, raw, env, depth + 1))

  defp of_parameter?(%{"computed" => vs}, p, raw, env, depth),
    do: Enum.any?(vs, &of_parameter?(&1, p, raw, env, depth + 1))

  defp of_parameter?(_value, _p, _raw, _env, _depth), do: false

  # How a step gives its attribute a value: "+=" if it only adds elements.
  defp creation_op(n, env) do
    case creation_role(n, env) do
      {:add, _} -> "+="
      {:part, p, _} -> if adds_only?(n, p, env), do: "+=", else: "←"
      _ -> "←"
    end
  end

  defp adds_only?(%{"method" => key}, p, env) do
    nodes = env.by_key[key].attributes["control_flow"]["nodes"]
    nodes |> List.to_tuple() |> set_by(p, env) |> Enum.all?(&match?({:add, _}, &1))
  end

  # The field a method of a message's builder sets: `setName` sets `name`.
  defp message_field(method) do
    case Regex.run(~r/^(?:set|add|put|addAll|putAll)([A-Z]\w*)$/, method) do
      [_, name] -> {:set, String.downcase(String.first(name)) <> String.slice(name, 1..-1//1)}
      _ -> nil
    end
  end

  defp creation_node(block, nodes, raw_nodes, names, env, own) do
    raw = List.to_tuple(raw_nodes)
    ctx = %{nodes: nodes, raw: raw, names: names, env: env, own: own, shared: shared(block.parts)}
    parts = creation_parts(block.parts, ctx)
    heads = for {:loop, d, _, _, _} <- block.parts, do: d

    taken? =
      Enum.any?(block.nodes -- heads, &(elem(nodes[&1], 0) in [:pipeline, :request, :loop]))

    if not taken? and Enum.all?(creation_children(parts), &(&1 != nil)) do
      line = Enum.find_value(block.nodes, &line(elem(raw, &1)))

      {:creation, line, {block.type && simple(block.type), block.result && simple(block.result)},
       block.copy, parts}
    end
  end

  defp shared(parts), do: for({:call, i} <- parts, do: i) |> Enum.with_index() |> Map.new()

  defp creation_parts(parts, ctx) do
    Enum.map(parts, fn
      {:step, i, nil, name, calls, tail} ->
        {:step, {name, creation_op(elem(ctx.raw, i), ctx.env)}, nil,
         Enum.map(calls, &creation_child(&1, ctx)), tail, creation_uses(calls, ctx)}

      {:step, i, k, name, calls, tail} ->
        value = elem(ctx.raw, i) |> Map.get("from", []) |> List.wrap() |> Enum.at(k)

        {:step, {name, creation_op(elem(ctx.raw, i), ctx.env)}, creation_value(value, calls, ctx),
         Enum.map(calls, &creation_child(&1, ctx)), tail,
         creation_uses(calls, ctx) ++ creation_computed(value, ctx)}

      {:call, i} ->
        {:call, creation_child(i, ctx)}

      {:loop, d, i, name, items} ->
        {:loop, {name, creation_op(elem(ctx.raw, i), ctx.env)},
         loop_header(elem(ctx.raw, d)["for_each"]),
         Enum.map(items, fn
           {:call, c} -> {:call, creation_child(c, ctx)}
           {:test, t, on, back} -> {:test, elem(ctx.raw, t)["condition"], on, back}
         end) ++ adder(i, ctx)}

      {:guard, d, branches} ->
        {:guard, elem(ctx.raw, d)["condition"],
         for({g, ps} <- branches, do: {g, creation_parts(ps, ctx)})}
    end)
  end

  # The call that adds the element, last in the body of a loop, where it
  # has an activity to open.
  defp adder(i, ctx) do
    case creation_child(i, ctx) do
      nil -> []
      child -> [{:call, child}]
    end
  end

  defp creation_children(parts) do
    Enum.flat_map(parts, fn
      {:step, _, _, calls, _, _} -> calls
      {:call, child} -> [child]
      {:loop, _, _, items} -> for {:call, child} <- items, do: child
      {:guard, _, branches} -> Enum.flat_map(branches, &creation_children(elem(&1, 1)))
    end)
  end

  # A call in a block, as it is anywhere else; a plain getter too, which
  # elsewhere is data flow. Nil for what a block cannot show.
  defp creation_child(i, ctx) do
    n = elem(ctx.raw, i)

    node =
      case ctx.nodes[i] do
        {:object, _, _} ->
          dispatch(
            n["dispatch"] == true,
            n,
            ctx.env.by_key[n["method"]],
            n["method"],
            ctx.env,
            ctx.own
          )

        node ->
          node
      end

    if elem(node, 0) in [:action, :fold, :create, :lambda], do: node
  end

  # Where a step's value comes from, where no call of the step computes
  # it all: a parameter, a constant, a field, an earlier call that feeds
  # several steps (by its number among them), computed or unknown.
  defp creation_value(%{"node" => j}, calls, ctx),
    do: if(j in calls, do: nil, else: creation_shared(j, ctx))

  defp creation_value(%{"one_of" => vs}, calls, ctx),
    do: vs |> Enum.map(&creation_value(&1, calls, ctx)) |> Enum.uniq() |> creation_one_of()

  defp creation_value(value, _calls, ctx), do: creation_text(value, ctx)

  defp creation_text(%{"parameter" => p}, ctx), do: Enum.at(ctx.names, p) || "parameter #{p + 1}"
  defp creation_text(%{"constant" => "…"}, _ctx), do: ~s("…")
  defp creation_text(%{"constant" => c}, _ctx), do: c
  defp creation_text(%{"this" => true}, _ctx), do: "this"
  defp creation_text(%{"field" => f, "of" => %{"this" => true}}, _ctx), do: f
  defp creation_text(%{"field" => f}, _ctx), do: "…." <> f
  defp creation_text(%{"computed" => _}, _ctx), do: "computed"

  defp creation_text(%{"static" => s}, _ctx) do
    [class | rest] = String.split(s, "#")
    Enum.join([simple(class) | rest], ".")
  end

  defp creation_text(_value, _ctx), do: "unknown"

  # Which calls of a step take the result of a call that feeds several
  # steps: `[position, k]`, -1 for the step itself.
  defp creation_uses(calls, ctx) do
    for {c, pos} <- Enum.with_index(calls),
        n = elem(ctx.raw, c),
        %{"node" => j} <- [n["on"] | List.wrap(n["from"])],
        k = ctx.shared[j],
        k != nil,
        uniq: true,
        do: [pos, k]
  end

  # The calls feeding several steps that a computed value of a step
  # takes: `[-1, k]`.
  defp creation_computed(%{"node" => _}, _ctx), do: []

  defp creation_computed(value, ctx) do
    for j <- SdmapUml.Creation.refs(value), k = ctx.shared[j], k != nil, uniq: true, do: [-1, k]
  end

  defp creation_shared(j, ctx) do
    case Map.fetch(ctx.shared, j) do
      {:ok, k} -> [k]
      :error -> "unknown"
    end
  end

  defp creation_one_of([v]), do: v

  defp creation_one_of(vs),
    do: if(Enum.all?(vs, &is_binary/1), do: Enum.join(vs, " | "), else: "unknown")

  # ---- Loops over elements ----

  @walk_calls ~w(hasNext hasMoreElements next nextElement)

  # The head of a loop over elements (a decision with `for_each`, see the
  # specification) is one `loop` node, "↻ for each Item i in items": the
  # calls that walk the elements (`iterator()` before the loop,
  # `hasNext()` and `next()` in it) and the merge before it leave the flow.
  # Its edges say "done" where the loop ends and nothing into the body.
  defp loops(nodes, raw_nodes, flow) do
    raw = List.to_tuple(raw_nodes)
    edges = Map.get(flow, "edges", [])
    succ = Enum.group_by(edges, & &1["from"], & &1["to"])
    pred = Enum.group_by(edges, & &1["to"], & &1["from"])

    for i <- 0..(tuple_size(raw) - 1)//1,
        %{"kind" => "decision", "for_each" => each} = d <- [elem(raw, i)],
        is_map(each),
        reduce: nodes do
      nodes ->
        walk = walking(i, raw, succ, pred)

        nodes
        |> Map.put(i, {:loop, line(d), loop_header(each)})
        |> then(&Enum.reduce(walk, &1, fn j, acc -> Map.put(acc, j, {:skip}) end))
    end
  end

  # The nodes around a loop's head `i` that only walk the elements: the
  # `hasNext()` before it, the merge before that and the `iterator()`
  # before the merge, and the `next()` first in the body.
  defp walking(i, raw, succ, pred) do
    before = only(pred, i)
    has_next = if walk_call?(raw, before), do: before
    merge = merge_at(raw, if(has_next, do: only(pred, has_next), else: before))
    iterators = for j <- Map.get(pred, merge, []), iterator_call?(elem(raw, j)), do: j
    next = Enum.find_value(Map.get(succ, i, []), &first_call(&1, raw, succ))
    next = if walk_call?(raw, next), do: next
    Enum.reject([has_next, merge, next | iterators], &is_nil/1)
  end

  defp only(map, k) do
    case Enum.uniq(Map.get(map, k, [])) do
      [j] -> j
      _ -> nil
    end
  end

  defp merge_at(_raw, nil), do: nil
  defp merge_at(raw, j), do: if(elem(raw, j)["kind"] == "merge", do: j)

  # The first call from node `j` on, past reads of fields.
  defp first_call(nil, _raw, _succ), do: nil

  defp first_call(j, raw, succ) do
    case elem(raw, j) do
      %{"kind" => "read"} -> first_call(only(succ, j), raw, succ)
      %{"kind" => "call"} -> j
      _ -> nil
    end
  end

  defp walk_call?(_raw, nil), do: false

  defp walk_call?(raw, j) do
    case elem(raw, j) do
      %{"kind" => "call", "method" => m} when is_binary(m) -> Pipeline.name(m) in @walk_calls
      _ -> false
    end
  end

  defp iterator_call?(%{"kind" => "call", "method" => m}) when is_binary(m) do
    String.ends_with?(m, ")Ljava/util/Iterator;") or
      String.ends_with?(m, ")Ljava/util/ListIterator;") or
      String.ends_with?(m, ")Ljava/util/Enumeration;")
  end

  defp iterator_call?(_node), do: false

  # "↻ for each Item i in items", leaving out what the code does not name.
  defp loop_header(each) do
    element = if each["element"], do: each["element"] |> simple_type() |> String.replace("$", ".")

    ["↻ for each", element || "element", each["variable"], each["over"] && "in " <> each["over"]]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp loop_guard({:loop, _, _}, "true"), do: nil
  defp loop_guard({:loop, _, _}, "false"), do: "done"
  defp loop_guard(_node, guard), do: guard

  # Whether node `i` reads the object of a method reference
  # (`prices::reprice`): javac checks it for null, then makes the
  # reference.
  defp bound_receiver?(raw, i) do
    i + 2 < tuple_size(raw) and
      match?(
        %{"kind" => "call", "method" => "java.util.Objects#requireNonNull" <> _},
        elem(raw, i + 1)
      ) and
      elem(raw, i + 2)["lambda"] == true
  end

  # ---- Callbacks ----

  # A lambda or method reference passed to a call the map does not show
  # (`tx.execute(λ)`, `retry(λ)`, `future.thenApply(repo::save)`, see
  # `SdmapUml.Lambdas.receivers/1`) becomes a chip on that call, so that
  # it stands where it runs, not before: the call's internal step opens
  # the lambda's body or the method a reference names, as a step of its
  # own after the call where the call opens something itself or gets
  # several. The lambda node and javac's null check before a reference
  # become returns, which `detach/1` takes out of the flow. A lambda whose
  # body makes a request stays a node, named after the request, and so
  # does a dispatched reference with several targets.
  defp callbacks(nodes, raw_nodes, flow, env, own) do
    raw = List.to_tuple(raw_nodes)

    {attach, stay} =
      flow
      |> SdmapUml.Lambdas.receivers()
      |> Enum.split_with(fn {i, _j} -> attachable?(nodes[i], env) end)

    attach
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.sort()
    |> Enum.reduce(nodes, fn {j, lambdas}, nodes -> attach(nodes, j, lambdas, raw, env, own) end)
    |> after_receivers(stay)
  end

  defp attach(nodes, j, lambdas, raw, env, own) do
    case nodes[j] do
      {:fold, line, _calls, reaches, [{label, helper, effects, ends}], []} ->
        chips = for i <- Enum.sort(lambdas), do: chip(elem(raw, i), env, own)
        label = callback_label(label, Enum.map(chips, &elem(&1, 0)))
        steps = callback_steps({label, helper, effects, ends}, chips)

        lambdas
        |> Enum.flat_map(&[&1 | null_check(raw, &1)])
        |> Enum.reduce(nodes, &Map.put(&2, &1, {:skip}))
        |> Map.put(j, {:fold, line, [label], reaches, steps, []})

      _ ->
        nodes
    end
  end

  # The methods of an object that a call hands to code outside the map
  # (the node's `handed`, see the specification): that code may run them,
  # so each is a step of its own behind the call, marked as possible,
  # that opens the method like the method a reference names.
  defp handed(nodes, raw_nodes, env, own) do
    for {%{"handed" => [_ | _] = keys}, j} <- Enum.with_index(raw_nodes),
        {:fold, line, names, reaches, steps, prepared} <- [nodes[j]],
        reduce: nodes do
      nodes ->
        chips =
          for key <- keys, target = env.by_key[key], target != nil do
            {text, helper, effects, ends} = chip(%{"method" => key}, env, own)
            {text <> " (possible)", helper, effects, ends}
          end

        Map.put(nodes, j, {:fold, line, names, reaches, steps ++ chips, prepared})
    end
  end

  # A lambda that stays a node (its body makes a request) moves behind
  # the call that gets it, when it is the only one: the two swap places
  # on their straight path.
  defp after_receivers(nodes, stay) do
    stay
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.sort()
    |> Enum.reduce(nodes, fn
      {j, [i]}, nodes ->
        if receiver?(nodes[j]), do: %{nodes | i => nodes[j], j => nodes[i]}, else: nodes

      _, nodes ->
        nodes
    end)
  end

  defp receiver?(node), do: is_tuple(node) and elem(node, 0) in [:fold, :action]

  defp attachable?({:lambda, _, helper, _, _}, env), do: lambda_request(helper, env) == nil
  defp attachable?(node, _env), do: elem(node, 0) in [:action, :fold]

  # javac's null check of the object of a method reference, right before it.
  defp null_check(raw, i) do
    case i > 0 && elem(raw, i - 1) do
      %{"kind" => "call", "method" => "java.util.Objects#requireNonNull" <> _} -> [i - 1]
      _ -> []
    end
  end

  # A lambda as `{"λ:12", body, effects, ends}`, a method reference as
  # `{"ItemRepository::save", method, effects, ends}`, each with what
  # opens and why the map ends there, if it does.
  defp chip(%{"method" => key} = n, env, own) do
    target = env.by_key[key]

    if lambda_body?(key, target) do
      {:lambda, line, helper, effects, ends} = lambda(line(n), target, env, own)
      {"λ" <> if(line, do: ":#{line}", else: ""), helper, effects, ends}
    else
      %{helper: helper, effects: effects, ends: ends} = reference(n, key, target, env, own)
      [class, _] = String.split(key, "#", parts: 2)
      {simple(class) <> "::" <> Pipeline.name(key), helper, effects, ends}
    end
  end

  # One step where the call opens nothing itself and gets one lambda,
  # else the call and then a step for each lambda.
  defp callback_steps({label, nil, {fd, fa}, nil}, [{_text, helper, {d, a}, ends}]),
    do: [{label, helper, {fd ||| d, fa ||| a}, ends}]

  defp callback_steps(step, chips),
    do: [step | for({text, helper, effects, ends} <- chips, do: {text, helper, effects, ends})]

  # "TransactionTemplate.execute()" with the lambda of line 59 is
  # "TransactionTemplate.execute(λ:59)".
  defp callback_label(label, chips) do
    chip = Enum.join(chips, ", ")

    case Regex.run(~r/^([^(]*)\([^)]*\)(.*)$/s, label) do
      [_, name, rest] -> name <> "(" <> chip <> ")" <> rest
      nil -> label <> "(" <> chip <> ")"
    end
  end

  defp pipeline_node(chain, raw, env, own) do
    family = chain.family
    steps = Enum.map(chain.steps, &pipeline_step(&1, raw, family, env, own))
    {intype, steps} = pipeline_types(steps, family)
    line = chain.members |> Enum.map(&line(elem(raw, &1))) |> Enum.find(&(&1 != nil))
    {:pipeline, line, family, intype, steps}
  end

  defp pipeline_step({op_i, args}, raw, family, env, own) do
    op = Pipeline.name(text(elem(raw, op_i)["method"]))
    nodes = Enum.map(args, &elem(raw, &1))

    names =
      for %{"kind" => "call", "method" => k} = n <- nodes,
          n["lambda"] != true,
          do: Pipeline.name(k)

    error? = "error" in names
    parts = Enum.map(nodes, &pipeline_arg(&1, error?, env, own))
    fun = Enum.find(parts, &(&1[:in] != nil or &1[:out] != nil)) || %{}
    lambda = Enum.find(parts, &(&1[:helper] != nil or &1[:ends] != nil)) || %{}
    arguments = Map.get(elem(raw, op_i), "arguments", [])

    {label, constants} =
      Pipeline.with_constants(step_label(op, family, names, error?), op, family, arguments)

    %{
      op: op,
      label: label || op,
      chips: for(c <- constants, do: {"const", c}) ++ for(%{chip: c} <- parts, c != nil, do: c),
      note: parts |> Enum.map(& &1[:note]) |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join("; "),
      style: step_style(op, label, error?),
      helper: lambda[:helper],
      ends: lambda[:ends],
      effects: step_effects(parts),
      fun_in: fun[:in],
      fun_out: fun[:out],
      inner: fun[:inner],
      receive: receive(label, fun[:waits]),
      collector: names,
      out: nil
    }
  end

  # What a step that calls and waits receives: "receive Price" from a
  # Mono<Price>, "receive Item [*]" from a Flux<Item>.
  defp receive("call and wait" <> _, waits) when is_binary(waits) do
    case {generic_arg(waits), waits =~ ~r/(^|\.)Flux</} do
      {nil, _} -> nil
      {t, true} -> "receive " <> simple_type(t) <> " [*]"
      {t, false} -> "receive " <> simple_type(t)
    end
  end

  defp receive(_label, _waits), do: nil

  defp step_label("switchIfEmpty", _family, _names, true), do: "if none, fail with"
  defp step_label(op, family, names, _error?), do: Pipeline.label(op, family, names)

  defp step_style(op, label, error?) do
    cond do
      error? or Pipeline.error_step?(op) -> "err"
      label == nil -> "code"
      true -> nil
    end
  end

  defp step_effects(parts) do
    Enum.reduce(parts, {0, 0}, fn p, {ds, as} ->
      {d, a} = Map.get(p, :effects, {0, 0})
      {ds ||| d, as ||| a}
    end)
  end

  # What an argument of a step shows: a lambda its line and what its body
  # calls, a method reference the method, a creation the class.
  defp pipeline_arg(%{"kind" => "call", "lambda" => true} = n, _error?, env, own) do
    key = text(n["method"])
    body = env.by_key[key]
    {params, ret} = Pipeline.types(key)

    if lambda_body?(key, body) do
      {:lambda, line, helper, effects, ends} = lambda(line(n), body, env, own)

      %{
        chip: {"lam", "λ" <> if(line, do: ":#{line}", else: "")},
        note: body_calls(body, env),
        helper: helper,
        ends: ends,
        effects: effects,
        in: List.last(params),
        out: ret,
        inner: generic_arg(inner_type(body, env)),
        waits: inner_type(body, env)
      }
    else
      {fin, fout} = if params == [], do: {Pipeline.owner(n), ret}, else: {List.last(params), ret}

      Map.merge(reference(n, key, body, env, own), %{
        chip: {"ref", Pipeline.name(key) <> "()"},
        in: fin,
        out: fout,
        inner: generic_arg(body && body.attributes["generic_returns"]),
        waits: body && body.attributes["generic_returns"]
      })
    end
  end

  defp pipeline_arg(%{"kind" => "create", "class" => class}, error?, _env, _own),
    do: %{chip: {if(error?, do: "err", else: "ref"), simple(class)}}

  defp pipeline_arg(_node, _error?, _env, _own), do: %{}

  # What a reference to a method opens and causes. A dispatched one stands
  # for the methods that may run (see `targets/3`): a single one opens,
  # several are named and give their effects together.
  defp reference(n, key, body, env, own) do
    case n["dispatch"] == true and body != nil and targets(body, n, env) do
      [{_class, m}] ->
        reference(%{}, m.key, m, env, own)

      [_, _ | _] = targets ->
        effects = for {_class, m} <- targets, do: %{effects: leaving(m, env)}
        names = Enum.map_join(targets, ", ", fn {class, m} -> branch_label(class, m, env) end)
        %{note: names, helper: nil, ends: nil, effects: step_effects(effects)}

      _ ->
        helper = helper(body, env, own)

        %{
          note: ref_note(body, env, own) || body_calls(body, env),
          helper: helper,
          ends: ending(body, key, helper, env),
          effects: leaving(body, env)
        }
    end
  end

  # A method reference to a method of another bean names it.
  defp ref_note(nil, _env, _own), do: nil

  defp ref_note(target, env, own) do
    case bean_of(target, env) do
      nil -> nil
      ^own -> nil
      bean -> name_of(bean, env) <> "." <> call_name(target.name)
    end
  end

  # A method's name as a call: `save(Item)` as it is, `save` as `save()`.
  defp call_name(name), do: if(String.contains?(name, "("), do: name, else: name <> "()")

  # The calls of code of the application in a lambda's body, at most three.
  defp body_calls(%SdmapSdk.Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}, env)
       when is_list(nodes) do
    nodes
    |> Enum.filter(&(&1["kind"] == "call" and &1["lambda"] != true and is_binary(&1["method"])))
    |> Enum.map(& &1["method"])
    |> Enum.filter(&own_code?(&1 |> String.split("#") |> hd(), env))
    |> Enum.map(&call_label(&1, env.by_key[&1], env))
    |> Enum.uniq()
    |> Enum.take(3)
    |> Enum.join(", ")
  end

  defp body_calls(_body, _env), do: nil

  # What a lambda's body gives as a Mono, Flux or stream: the generic
  # result of the last call it makes, such as `Mono<a.b.Price>`.
  defp inner_type(%SdmapSdk.Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}, env)
       when is_list(nodes) do
    nodes
    |> Enum.filter(&(&1["kind"] == "call" and &1["lambda"] != true and is_binary(&1["method"])))
    |> List.last()
    |> case do
      nil ->
        nil

      n ->
        get_in(env.by_key[n["method"]] || %{attributes: %{}}, [
          Access.key(:attributes),
          "generic_returns"
        ])
    end
  end

  defp inner_type(_body, _env), do: nil

  # "reactor.core.publisher.Mono<a.b.Price>" -> "a.b.Price".
  defp generic_arg(type) when is_binary(type) do
    case Regex.run(~r/<([^<>,]+)>/, type) do
      [_, arg] -> arg
      _ -> nil
    end
  end

  defp generic_arg(_type), do: nil

  # The type of the elements before and after each step, from the
  # descriptors of the lambdas and method references.
  defp pipeline_types(steps, family) do
    start =
      steps
      |> Enum.reduce_while(nil, fn s, _ ->
        cond do
          s.fun_in != nil and
              (Pipeline.keeps_type?(s.op) or Pipeline.maps?(s.op) or s.op == "collect") ->
            {:halt, object_type(s.fun_in)}

          Pipeline.keeps_type?(s.op) ->
            {:cont, nil}

          true ->
            {:halt, nil}
        end
      end)

    {steps, _t, _one} =
      Enum.reduce(steps, {[], start, family == :mono}, fn s, {acc, t, one?} ->
        {out, next, one?} = step_out(s, t, family, one?)
        {[%{s | out: out} | acc], next, one?}
      end)

    {start, Enum.reverse(steps)}
  end

  # What a step gives: its label, the element type after it, and whether
  # there is at most one element.
  defp step_out(%{op: "switchIfEmpty"}, t, family, one?),
    do: {pipeline_type(t, family, :exactly_one), t, one?}

  defp step_out(%{op: "buffer"}, t, family, one?) do
    list = t && "List<" <> simple_type(t) <> ">"
    {pipeline_type(list, family, nil), list, one?}
  end

  defp step_out(s, t, family, one?) do
    cond do
      Pipeline.keeps_type?(s.op) ->
        {pipeline_type(t, family, nil), t, one?}

      Pipeline.maps?(s.op) ->
        out = object_type(if s.op == "map", do: s.fun_out, else: s.inner)
        {pipeline_type(out, family, nil), out, one?}

      true ->
        case result_of(s, simple_type(t) || "…") do
          nil -> {"…", nil, one?}
          result -> {result, nil, true}
        end
    end
  end

  # What a step that ends the elements gives, or nil.
  defp result_of(%{op: op}, st) when op in ["toList", "collectList"], do: "List<" <> st <> ">"

  defp result_of(%{op: "collect", collector: names} = s, st) do
    cond do
      "toList" in names -> "List<" <> st <> ">"
      "toSet" in names -> "Set<" <> st <> ">"
      "groupingBy" in names -> "Map<" <> (simple_type(object_type(s.fun_out)) || "…") <> ", …>"
      true -> nil
    end
  end

  defp result_of(%{op: op}, st) when op in ["findFirst", "findAny", "min", "max"],
    do: "Optional<" <> st <> ">"

  defp result_of(%{op: op}, _st) when op in ["anyMatch", "allMatch", "noneMatch", "removeIf"],
    do: "boolean"

  defp result_of(%{op: "count"}, _st), do: "long"
  defp result_of(%{op: op}, _st) when op in ["then", "forEach", "subscribe"], do: "no result"
  defp result_of(_s, _st), do: nil

  # An element type with how many there are: `Order [*]`, `Order [0..1]`.
  defp pipeline_type(nil, _family, _one), do: "…"
  defp pipeline_type(t, :mono, :exactly_one), do: simple_type(t) <> " [1]"
  defp pipeline_type(t, :mono, _one), do: simple_type(t) <> " [0..1]"
  defp pipeline_type(t, _family, _one), do: simple_type(t) <> " [*]"

  defp pipeline_header(:stream, t), do: "↻ for each " <> (simple_type(t) || "element")

  defp pipeline_header(:flux, t),
    do: "↻ for each " <> (simple_type(t) || "element") <> ", as it arrives"

  defp pipeline_header(:mono, t), do: "one " <> (simple_type(t) || "element") <> " or none, later"

  # Erased types say nothing about the elements.
  defp object_type(t) when t in [nil, "java.lang.Object", "boolean"], do: nil
  defp object_type(t), do: t

  defp simple_type(nil), do: nil

  defp simple_type(t) do
    case String.split(t, "<", parts: 2) do
      [base, rest] -> simple(base) <> "<" <> rest
      [base] -> simple(base)
    end
  end

  # ---- Dispatch ----

  # Turns each dispatched call into a decision with one branch per method
  # it may reach, joined by a merge after them: new nodes after the last
  # one, the edges out of the call leaving the merge, and the new nodes in
  # every region the call is in.
  defp branch(nodes, edges, flow) do
    nodes
    |> Enum.filter(fn {_i, n} -> elem(n, 0) == :dispatch end)
    |> Enum.sort()
    |> Enum.reduce({nodes, edges, flow}, fn {i, {:dispatch, line, label, branches}},
                                            {nodes, edges, flow} ->
      first = (nodes |> Map.keys() |> Enum.max()) + 1
      merge = first + length(branches)
      numbered = Enum.with_index(branches, first)

      nodes =
        Enum.reduce(numbered, Map.put(nodes, i, {:decision, line, label}), fn {{_, n}, j}, acc ->
          Map.put(acc, j, n)
        end)
        |> Map.put(merge, {:merge})

      edges =
        Enum.map(edges, fn
          {^i, t, g} -> {merge, t, g}
          edge -> edge
        end) ++
          Enum.flat_map(numbered, fn {{guard, _}, j} -> [{i, j, guard}, {j, merge, nil}] end)

      added = Enum.map(numbered, &elem(&1, 1)) ++ [merge]
      {nodes, edges, Map.update(flow, "regions", [], &add_to_regions(&1, i, added))}
    end)
  end

  defp add_to_regions(regions, i, added) when is_list(regions),
    do: Enum.map(regions, &add_to_region(&1, i, added))

  defp add_to_regions(regions, _i, _added), do: regions

  defp add_to_region(%{"nodes" => nodes} = region, i, added) when is_list(nodes),
    do: if(i in nodes, do: %{region | "nodes" => nodes ++ added}, else: region)

  defp add_to_region(region, _i, _added), do: region

  # ---- Object nodes and returns ----

  # Takes object nodes and returns out of the control flow: an object node
  # becomes an input of the node after it or an output of the node before
  # it, if there is one, and a return passes its edge on to what follows.
  defp detach(graph) do
    removable =
      graph.nodes
      |> Enum.filter(fn {_i, n} -> elem(n, 0) in [:object, :skip] end)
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
      {:skip} -> along(graph, j, dir, steps - 1)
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
          {{:fold, _, _, _, _, _}, [v]} when v != u -> link(rep, u, v, graph.nodes[v], preds[v])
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
  defp link(rep, u, v, {:fold, _, _, _, _, _}, 1) do
    if Map.has_key?(rep, v), do: rep, else: Map.put(rep, v, Map.get(rep, u, u))
  end

  defp link(rep, _u, _v, _node, _preds), do: rep

  # Joins the internal steps `members` into step `r`.
  defp join(nodes, r, members) do
    Enum.reduce(members, nodes, fn v, nodes ->
      {:fold, line, calls, reaches, steps, prepared} = nodes[r]
      {:fold, _, more_calls, more_reaches, more_steps, more_prepared} = nodes[v]

      nodes
      |> Map.put(
        r,
        {:fold, line, calls ++ more_calls, reaches ++ more_reaches, steps ++ more_steps,
         SdmapUml.Prepare.join(prepared, more_prepared)}
      )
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
    protected =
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
        {inside, h, exception(r["exception"], env)}
      end

    protected
    |> Enum.group_by(fn {inside, h, _} -> {h, inside} end, &elem(&1, 2))
    |> Enum.map(fn {{h, inside}, caught} -> [inside, h, caught(caught)] end)
    |> Enum.sort_by(fn [inside, h, caught] -> {h, caught, inside} end)
  end

  defp regions(_regions, _at, _env), do: []

  # The exceptions one handler catches in the same nodes, as a multi-catch
  # writes them; a handler of any exception catches the others too.
  defp caught(names) do
    names = names |> Enum.uniq() |> Enum.sort()
    if "any" in names, do: "any", else: Enum.join(names, " | ")
  end

  defp exception("any", _env), do: "any"

  defp exception(c, env) when is_binary(c),
    do: if(hidden?(c, env), do: @hidden, else: simple(c))

  defp exception(_other, _env), do: "any"

  defp params(list) when is_list(list), do: for(p <- list, is_binary(p), do: simple(p))
  defp params(_other), do: []

  defp result(r) when is_binary(r) and r != "void", do: simple(r)
  defp result(_other), do: nil

  defp node_json(i, graph, env) do
    ins = graph.ins |> Map.get(i, []) |> Enum.uniq()
    outs = graph.outs |> Map.get(i, []) |> Enum.uniq()
    shape_json(graph.nodes[i], ins, outs, env)
  end

  defp shape_json(node, ins, outs, env) do
    case node do
      {kind} ->
        [Atom.to_string(kind), nil, nil, nil, ins, outs, nil]

      {:decision, line, c} ->
        ["decision", line, c, nil, ins, outs, c == nil]

      {:loop, line, text} ->
        ["loop", line, text, nil, ins, outs, nil]

      {kind, line, text} when kind in [:create, :end, :update, :throw, :receive, :send] ->
        [kind_name(kind), line, text, nil, ins, outs, nil]

      {:action, line, label, n, effects} ->
        action_json(line, label, n, effects, ins, outs, env)

      {:object, dir, text} ->
        ["object", nil, text, nil, ins, outs, Atom.to_string(dir)]

      node ->
        calling_json(node, ins, outs, env)
    end
  end

  defp kind_name(:end), do: "return"
  defp kind_name(kind), do: Atom.to_string(kind)

  # An action of a bean on a method it inherits: its activity is in the
  # file of the method's class.
  defp calling_json({:action, line, label, n, effects, {:class, file, _method}}, ins, outs, env),
    do: ["action", line, label, n, ins, outs, [file, action_effects_json(effects, env)]]

  # An action that opens the activity of the method for the object's
  # class: its key as the third entry.
  defp calling_json({:action, line, label, n, effects, {:variant, helper, key}}, ins, outs, env) do
    [kind, line, label, n, ins, outs, [file, effects_json]] =
      case helper do
        nil -> action_json(line, label, n, effects, ins, outs, env)
        helper -> calling_json({:action, line, label, n, effects, helper}, ins, outs, env)
      end

    [kind, line, label, n, ins, outs, [file, effects_json, key]]
  end

  defp calling_json({:pipeline, line, family, intype, steps}, ins, outs, env) do
    effects =
      Enum.reduce(steps, {0, 0}, fn %{effects: {d, a}}, {ds, as} -> {ds ||| d, as ||| a} end)

    [
      "pipeline",
      line,
      pipeline_header(family, intype),
      nil,
      ins,
      outs,
      [
        pipeline_type(intype, family, nil),
        for(
          s <- steps,
          do: [
            s.label,
            Enum.map(s.chips, &Tuple.to_list/1),
            s.note,
            s.out,
            s.style,
            ref(s.helper, env),
            s.receive,
            effects_json(s.effects, env) | end_json(s.ends)
          ]
        ),
        effects_json(effects, env),
        Atom.to_string(family)
      ]
    ]
  end

  defp calling_json({:creation, line, {type, result}, copy?, parts}, ins, outs, env) do
    title = "Create " <> (type || "object") <> if(copy?, do: " (copy)", else: "")
    outs = if result, do: Enum.uniq(outs ++ [result]), else: outs
    ["creation", line, title, nil, ins, outs, creation_json(parts, env)]
  end

  defp calling_json({:request, line, label, n, effects}, ins, outs, env) do
    file = if n, do: file(n, env)
    # A gRPC request shows its messages instead of its contract.
    effects_json =
      effects |> action_effects_json(env) |> Enum.reject(&match?([_, "grpc", "call" | _], &1))

    ["action", line, label, n, ins, outs, [file, effects_json]]
  end

  defp calling_json({:lambda, line, helper, effects, ends}, ins, outs, env),
    do: [
      "lambda",
      line,
      lambda_request(helper, env),
      nil,
      ins,
      outs,
      [ref(helper, env), action_effects_json(effects, env) | end_json(ends)]
    ]

  defp calling_json({:fold, line, calls, reaches, steps, []}, ins, outs, env),
    do: ["internal", line, nil, nil, ins, outs, internal(calls, reaches, steps, env)]

  defp calling_json({:fold, line, calls, reaches, steps, prepared}, ins, outs, env) do
    outs = Enum.uniq(outs ++ SdmapUml.Prepare.results(prepared))
    label = SdmapUml.Prepare.label(prepared)
    ["prepare", line, label, nil, ins, outs, internal(calls, reaches, steps, env)]
  end

  # The parts of a block: `["step", attribute, value, calls, tail, uses,
  # op]`, op `←` or `+=` where it adds elements
  # (see `creation_uses/2` and `creation_computed/2`),
  # `["call", call]`, `["guard", condition, [[guard, parts], …]]` and
  # `["loop", attribute, op, head, items]` for a loop that adds to the
  # attribute, its body `["call", call]` and `["test", condition, on,
  # back]` (the guards on in the body and back to the head); a value is
  # text, `nil` where the step's calls give it, or `[k]` for the k-th call
  # that feeds several steps.
  defp creation_json(parts, env) do
    Enum.map(parts, fn
      {:step, {name, op}, value, calls, tail, uses} ->
        ["step", name, value, Enum.map(calls, &shape_json(&1, [], [], env)), tail, uses, op]

      {:call, child} ->
        ["call", shape_json(child, [], [], env)]

      {:loop, {name, op}, head, items} ->
        ["loop", name, op, head, Enum.map(items, &loop_item_json(&1, env))]

      {:guard, condition, branches} ->
        ["guard", condition, for({g, ps} <- branches, do: [g, creation_json(ps, env)])]
    end)
  end

  defp loop_item_json({:call, child}, env), do: ["call", shape_json(child, [], [], env)]
  defp loop_item_json({:test, condition, on, back}, _env), do: ["test", condition, on, back]

  defp action_json(line, label, n, effects, ins, outs, env) do
    file = if not boundary?(env.by_id[env.ids[n]], env), do: file(n, env)
    ["action", line, label, n, ins, outs, [file, action_effects_json(effects, env)]]
  end

  defp internal(calls, reaches, steps, env) do
    [
      calls |> Enum.uniq() |> Enum.take(@max_names),
      reaches |> Enum.uniq() |> Enum.sort() |> Enum.take(@max_names),
      for(
        {label, helper, effects, ends} <- steps,
        do: [label, ref(helper, env), effects_json(effects, env) | end_json(ends)]
      ),
      steps
      |> Enum.reduce({0, 0}, fn {_, _, {d, a}, _}, {ds, as} -> {ds ||| d, as ||| a} end)
      |> effects_json(env)
    ]
  end

  # Why the map ends at a call, as the last field of its step or lambda,
  # left out where it does not end.
  defp end_json(nil), do: []
  defp end_json(reason), do: [reason]

  # How a node names the activity it opens: by its key in the same file,
  # or as `[file, key]` in the file of a class.
  defp ref(nil, _env), do: nil

  defp ref({kind, file, element}, env) when kind in [:class, :bean],
    do: [file, key(element, env)]

  defp ref(%SdmapSdk.Element{} = element, env), do: key(element, env)

  # The file with the activity of method number `n`, if any.
  defp file(n, env), do: env |> Map.get(:files, %{}) |> Map.get(env.ids[n])
end
