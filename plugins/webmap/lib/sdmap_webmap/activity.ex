# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity do
  @moduledoc """
  The activity of a bean's behaviour, as the page draws it: the method's
  `control_flow` (see the specification's data model) brought to the terms
  of the map.

    * A call of another bean's method, or of a behaviour of the bean, is an
      `action`: a call behaviour action that the page can jump from.
    * A call that something intercepts (see
      `SdmapWebmap.Activity.Aspects`) is an `action`, too, inside its
      frames, whatever class it is of.
    * Other calls of the bean's own helpers, of classes that are no beans, of
      libraries and of the JDK are folded into `internal` steps: a chain of
      them without a branch, and in the same protected regions, is one step.
      A step names what it calls and the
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
      with by name, which adds "(possible)", or `?.run/1()` if none.
    * A call that only prepares a message (a call of its builder, see
      `SdmapUml.Prepare`, with the classes in `builders`) is an internal
      step that joins the chain of internal steps around it as any other;
      a step with such calls is a `prepare` step instead, labelled
      "Prepare <message>", with what it results in (the message, or its
      builder if no call builds it) as outputs.
    * Where the control flow creates an object (a step `creation` of the
      specification: a builder, setters on a new object, a copy), the
      nodes that do it are one `creation` node "Create <type>", with the type as its output and its
      parts: a step per attribute with its value and the calls that
      compute it (each as the node it is anywhere else, a plain getter
      too), calls that feed several steps, and conditions.
    * A call that makes a request or publishes (see `SdmapUml.Requests`)
      is an action of its own, never part of an internal or prepare step:
      "contract → handler" (a gRPC method without its package), which
      targets the handler's method, so that it opens there, with the
      contracts and the messages they carry as effects; a gRPC call
      shows only its messages, not its contract. Where several
      methods may handle it, it is a decision with a branch for each;
      where the map has none, the action says "no provider in the map", or
      "no listener in the map" for a message.
      A call of its fluent chain is part of it, and a field read on the
      same line whose type is the class of the call (the stub, the
      `RestTemplate`) is its input. Links found by a heuristic add
      "(possible)".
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
    * Code that the method runs in parallel is a branch of its own from a
      `fork` to a `join` or a `flow_final` (see
      `SdmapWebmap.Activity.Parallel`).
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
    * Where advice goes on to what it intercepts (a step `proceed`), the
      call names the method that runs there, or how many may, with a step
      for each of the first that opens it.
    * Code that intercepts a call, or the whole method, has a step of its own
      with its effects (see `aspects` below); the call has those of the method.

  A call opens, down to the code, wherever the method it calls has a
  control flow and is no boundary: a helper (a method of the bean's class
  that is no behaviour) from the bean's own file, a method of a class that
  no bean represents from that class's file (see `class_file/2`), a method
  of another bean from that bean's file (`files`), which also holds the
  methods of the bean that are no behaviours but that code outside the
  bean calls.
  `bean/3` adds the activities of the helpers that the behaviours reach,
  under their keys (see `key/2`), and names the methods of such classes
  they reach; `classes/3` makes the files of those classes, with what they
  reach in turn. So code of a class that is no bean opens, and its calls
  of beans are actions again, as in a bean's activity.

  A method through which the application leaves itself by a contract and
  that calls no further code of the application (`calling`) is a
  boundary: it has effects of its own (see `effects/4`) and no activity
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
      `decision`, `fork`, `join`, `flow_final`, `throw`, `receive`, `send`,
      `action`, `lambda`, `create`, `internal`, `prepare` or `object`;
      `line` the source line or `nil`; `text` the condition of a decision
      (`nil` if computed), the value a `return` returns (`nil` if not
      known), the variables of an `update`, the error a `throw` raises
      where the compiler adds it (`nil` otherwise), the call that waits at a
      `join` (`nil` if none), the label of an action,
      `create`, `prepare` or
      `object`; `target` the element number of an action's method;
      `inputs` and `outputs` the object nodes of the node; `extra` for an
      `internal` or `prepare` step `[calls, reaches, steps, effects]` (for
      a `prepare` step, `calls` names only those that prepare no message)
      with `steps` its calls in order as `[label, ref, effects]`, with
      why the map ends there as a fourth field if it does, and
      `effects` those of all of them, for
      an `action` `[file, effects]` with the file (`uml/f/<file>.js`) that
      holds the activity of its method or `nil` (a request that nothing in
      the map handles adds `nil` and the numbers of the contracts it leaves
      through, where another map may handle it), for a `lambda`
      `[ref, effects]`, with why the map ends there as a third field if
      it does, for a decision whether its condition is computed,
      for an `object` node `"in"` or `"out"`, otherwise `nil`; a `ref`
      names the activity a call opens: its key in the same file, `[file,
      key]` in the file of a class (`uml/c/…`), or `nil`; `effects` are
      `[name, technology, shape, direction, deep]` each (see `effect()`),
      with the key of the message's structure as a sixth field if the map
      knows it (see `SdmapWebmap.Structures`), `deep` 1 for those
      further in, the direct ones first, then each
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
    * `aspects`: the cross-cutting behaviour, if any (see
      `SdmapWebmap.Activity.Aspects`): `own` round the whole activity, and
      `nodes` as `[node, items]` for the nodes with any. The items stand in the
      order they run: the number of a step, `nil` for the activity or node itself,
      `[number, items]` for code round the items. Such a step is an `action` that
      opens the code, with a note or `nil` and its kind (`code`, `framework` or
      `callbacks`) as elements more; no edge names it. What code round a node does
      has steps `before proceed()` and `after proceed()`, with its name last. `also` is the text at the
      whole activity; a node has its text as the element after `extra`.
      `requests` are the nodes whose code has what intercepts it in its own
      activity, not at the node
    * `messages`: the messages that the contracts the method offers
      (`exposes` or `listens` on) carry, as effects (see `offered/2`), if
      any: the request coming in, the response going out
  """

  alias SdmapReach.{Chains, Concurrent, Interceptions, Places, Words}
  alias SdmapReach.Effects, as: Reached
  alias SdmapSdk.{ClassName, ControlFlow}
  alias SdmapUml.Signature
  alias SdmapWebmap.Activity.{Aspects, EffectSets, Kept, Known, Parallel, Pipeline, Shared}

  import SdmapWebmap.Activity.Known, only: [ask: 2, at: 2]

  @type env :: %{
          optional(:kept) => Shared.kept(),
          optional(:namesakes) => MapSet.t(String.t()),
          optional(:files) => %{String.t() => String.t()},
          optional(:effects) => effects(),
          optional(:classes) => %{String.t() => String.t()},
          optional(:in_classes) => boolean(),
          optional(:implementations) => %{String.t() => [SdmapSdk.Element.t()]},
          optional(:dispatch) => SdmapReach.Dispatch.t(),
          optional(:caller) => SdmapSdk.Element.t(),
          optional(:variants) => %{String.t() => %{String.t() => SdmapSdk.Element.t()}},
          optional(:this) => SdmapSdk.Element.t(),
          optional(:calling) => MapSet.t(String.t()),
          optional(:handed) => MapSet.t({String.t(), String.t()}),
          optional(:builders) => SdmapUml.Prepare.builders(),
          optional(:offered) => %{String.t() => [effect()]},
          optional(:aspects) => Aspects.t(),
          optional(:requests) => SdmapUml.Requests.t(),
          optional(:ends) => %{
            String.t() => [{SdmapReach.Transaction.often(), SdmapWebmap.AtEnd.row()} | :more]
          },
          optional(:anonymous) => %{String.t() => [SdmapSdk.Element.t()]},
          by_key: %{String.t() => SdmapSdk.Element.t()},
          by_id: %{String.t() => SdmapSdk.Element.t()},
          fields: %{String.t() => %{String.t() => String.t()}},
          numbers: %{String.t() => non_neg_integer()},
          ids: %{non_neg_integer() => String.t()},
          beans: %{non_neg_integer() => non_neg_integer()},
          behaviours: MapSet.t(String.t()),
          roots: MapSet.t(String.t()),
          calls: %{String.t() => list()},
          resources: %{non_neg_integer() => [String.t()]}
        }

  @typedoc """
  An effect outside the application: the contract's name (or that of a
  message it carries), its technology (or `nil`; for a table that nothing in
  the map defines, how it is known), the shape that draws it
  (`table`, `records`, `file`, `folder`, `call`, `channel`, `message` or
  `other`; `gap` for what the map does not know, by the kind of the
  diagnostic, of the method with the id), whether the code takes from it (`in`) or gives to it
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

  @typedoc "Some of all effects, by their places."
  @type places :: Places.t()

  @typedoc """
  The effects of the methods (see `effects/4`): all effects, sorted, as
  a tuple, and for each method with any, its direct ones, all it
  reaches and those of them that do not always happen
  (`t:SdmapReach.Effects.unsure/0`) as `t:places/0` in that tuple, and for each contract that code
  requests or publishes to, the place of its effect and those of the messages
  it carries (`by_contract`). `digests` has the digest of each effect with all that a step
  tells of it, by its place. `roots` has for the place of each joined table
  (see `t:joined/0`) those of the effects of its root tables, in order, and
  `joined` these places. `behind` has, for each contract that code requests or
  publishes to, the methods of the map that receive it, when they run if the sender
  does not wait for them (`SdmapReach.Concurrent.later/1`), and whether only
  possibly; `goes_on` has the places of the effects with such methods.
  `entered` holds, for each method that runs for entries alone whose links
  name what they call, what each method behind it reaches for them, and what of
  that does not always happen. `unsure` has the calls that may not run
  (`SdmapReach.runs/1`), `unused` those that do nothing (`SdmapReach.unused?/1`), `given` what they run
  for the constants that they give (`SdmapReach.CallTargets.apart/3`), and `reading` those in a transaction that only reads
  of what writes (`SdmapReach.unstored?/1`), by the calling and the called method;
  `reading` with the lambda that makes the call.
  `elsewhere` is, for each application that shares code with others, the
  effects that a chain in it does not have (see `effects/4`).
  """
  @type effects :: %{
          optional(:given) => %{{String.t(), String.t()} => String.t()},
          all: tuple(),
          digests: tuple(),
          by_method: %{SdmapReach.Effects.key() => {places(), places(), {places(), places()}}},
          by_contract: %{String.t() => places()},
          entered: %{
            String.t() => %{SdmapReach.Effects.key() => {places(), {places(), places()}}}
          },
          unsure: MapSet.t({String.t(), String.t()}),
          unused: MapSet.t({String.t(), String.t()}),
          reading: %{{String.t(), String.t()} => String.t()},
          elsewhere: %{String.t() => places()},
          roots: %{non_neg_integer() => [non_neg_integer()]},
          joined: places(),
          behind: %{String.t() => [{String.t(), String.t() | nil, boolean()}]},
          goes_on: MapSet.t(non_neg_integer())
        }

  # At most this many helpers of a bean are followed for what an internal step
  # reaches, so that the work for a step does not grow with the map; the last
  # name says so where it cut some.
  @max_helpers 500
  @more_helpers "… and more: only #{@max_helpers} methods are followed"
  # What stands for the name of something that the output hides.
  @hidden "…"
  # What stands behind a class name that others share and behind its key (see
  # `among/4`), and as it is written in JSON.
  @mark <<0>>
  @written_mark "\\u0000"

  # The effects of code that has none (`t:SdmapReach.Effects.found/0`).
  @none {[], [], {[], [], []}}

  # At most this many effects of a call, then their number and the list of all
  # for the panel (see `SdmapWebmap.Activity.EffectSets`).
  @max_effects 6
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
  helpers (`SdmapWebmap.Activity.Kept.placed/1` gives them by `key/2`), and the
  methods of other classes that these reach.
  """
  @spec bean([SdmapSdk.Element.t()], env() | Known.asking(), non_neg_integer() | nil) ::
          {[Kept.kept()], [SdmapSdk.Element.t()]}
  def bean(methods, env, own) do
    {kept, outside} = reach(methods, env, own, {[], []}, %{}, in_turn(env))
    {kept, outside |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)}
  end

  @doc """
  The activity of an interceptor that a framework provides: an action for
  each code that intercepts it, which opens that code's activity.
  """
  @spec provided(String.t(), env() | Known.asking()) :: map()
  def provided(id, env) do
    {items, also} = ask(env, {:provided, id})
    {_numbers, {_next, actions}} = items_json(items, {1, []}, env)
    actions = Enum.reverse(actions)
    last = length(actions) + 1

    %{
      "nodes" =>
        [["initial", nil, nil, nil, [], [], nil] | actions] ++
          [["final", nil, nil, nil, [], [], nil]],
      "edges" => for(i <- 1..last, do: [i - 1, i, nil]),
      "regions" => [],
      "params" => [],
      "result" => nil,
      "truncated" => false
    }
    |> with_text(also)
  end

  # What such an activity says of its own steps, wherever it is drawn.
  defp with_text(activity, nil), do: activity

  defp with_text(activity, text),
    do: Map.put(activity, "aspects", %{"own" => [nil], "nodes" => [], "within" => text})

  # The number of code and the file that holds its activity.
  defp opened(id, env) do
    n = ask(env, {:number, id})
    {n, n && (file(n, env) || class_file(ask(env, {:element, id}), env))}
  end

  @typedoc """
  Maps a function over a list, in order, calling it with each item and
  the `env` that `classes/3` got (or the same term, read from elsewhere).
  """
  @type mapper :: ([SdmapSdk.Element.t()], (SdmapSdk.Element.t(), map() -> term()) -> [term()])

  @doc """
  The activities of the methods `methods` of classes that are no beans
  (see `class_file/2`) and of those that they reach in such classes,
  directly or through others: `SdmapWebmap.Activity.Kept.placed/1` gives them
  by the file of each class and `key/2`. The methods found in each round are
  built by `map`, which may spread them over schedulers.
  """
  @spec classes([SdmapSdk.Element.t()], env() | Known.asking(), mapper()) :: [Kept.kept()]
  def classes(methods, env, map) do
    {kept, []} = reach(methods, Map.put(env, :in_classes, true), nil, {[], []}, %{}, map)
    kept
  end

  defp in_turn(env), do: fn list, fun -> Enum.map(list, &fun.(&1, env)) end

  # What is outside is collected in reverse.
  defp reach([], _env, _own, {kept, outside}, _seen, _map),
    do: {Enum.reverse(kept), Enum.reverse(outside)}

  defp reach(methods, env, own, found, seen, map) do
    seen = Enum.reduce(methods, seen, &Map.put(&2, &1.id, true))
    in_classes? = env[:in_classes] == true

    {next, found} =
      methods
      |> map.(fn m, env ->
        env = if in_classes?, do: Map.put(env, :in_classes, true), else: env
        Kept.unit(env, {m.id, own, in_classes?}, fn -> built(m, env, own) end)
      end)
      |> Enum.reduce({[], found}, fn {refs, unit}, {next, {kept, outside}} ->
        # Methods of other beans are built in their bean's file.
        refs = Enum.reject(refs, &match?({:bean, _, _}, &1))

        {inside, more} =
          Enum.split_with(refs, &(in_classes? or not match?({:class, _, _}, &1)))

        {Enum.reduce(inside, next, &[target(&1, env) | &2]),
         {[unit | kept], Enum.reduce(more, outside, &[target(&1, env) | &2])}}
      end)

    next =
      next
      |> Enum.reverse()
      |> Enum.reject(&Map.has_key?(seen, &1.id))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.id)

    reach(next, env, own, found, seen, map)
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
      for class <- m |> variant_classes(env) |> Map.values() |> Enum.sort_by(& &1.key),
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
    with true <- m |> variant_classes(env) |> is_map_key(class.id),
         n when n != nil <- ask(env, {:number, class.id}) do
      key(m, env) <> "@" <> Integer.to_string(n)
    else
      _ -> nil
    end
  end

  defp variant_classes(m, env), do: ask(env, {:variants, m.id})

  # Where an activity goes: under its key in the bean's file, or in the
  # file of its class.
  defp place(m, env, key \\ nil) do
    key = key || key(m, env)
    if env[:in_classes] == true, do: {class_file(m, env), key}, else: key
  end

  # What an activity reaches, as the element or as its id (see `Kept.unit/3`).
  defp target(target, env \\ nil)

  defp target({kind, _file, target}, env) when kind in [:class, :bean], do: target(target, env)
  defp target(%SdmapSdk.Element{} = element, _env), do: element
  defp target(id, %{tables: tables}), do: Map.fetch!(tables.by_id, id)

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
        m.attributes["kind"] != "constructor",
        not synthetic?(m),
        reduce: %{} do
      acc -> Map.update(acc, class, [m], &[m | &1])
    end
  end

  @doc """
  The types of the fields that each class declares, by the key of the class
  and the name of the field, from `by_key`. Of two fields of the same name, the
  first counts.
  """
  @spec fields(%{String.t() => SdmapSdk.Element.t()}) ::
          %{String.t() => %{String.t() => String.t()}}
  def fields(by_key) do
    for {key, %{attributes: %{"fields" => [_ | _] = fields}}} <- by_key, into: %{} do
      types =
        for %{"name" => name, "type" => type} <- Enum.reverse(fields),
            into: %{},
            do: {name, type}

      {key, types}
    end
  end

  @doc """
  The file (`c-` and a digest) that holds the activities of the methods
  of the class of `method`, if that class is no bean, or that of an interceptor
  that a framework provides (`provided/2`), otherwise `nil`.
  """
  @spec class_file(SdmapSdk.Element.t(), env()) :: String.t() | nil
  def class_file(%SdmapSdk.Element{type: "component", id: id}, env),
    do: ask(env, {:class_file, id})

  def class_file(%SdmapSdk.Element{parent: parent}, env) when is_binary(parent),
    do: ask(env, {:class_file, parent})

  def class_file(_method, _env), do: nil

  @doc """
  The effects outside the application of each method, by its id: those
  of the contracts it `requests`, `publishes` to or `writes`, and of the
  datasets it `reads` (`direct`), with the messages that the contracts it
  requests or publishes to carry (`carries` links, see the
  specification): a request goes out with the call, a response comes in
  (shape `message`), except those of a request, which only the call
  itself shows (`by_contract`); and those of all the methods it calls and
  of what runs with it, as `SdmapReach.Effects.reached/4` finds them, with
  its direct ones (`all`); each sorted: `reached` of `SdmapUml.Effects.reached/5`
  with those of `outside/3`. A call has the effects its activity
  shows: of the methods that its places reach (see `SdmapReach.Dispatch.reached/2`),
  or else of all implementations.
  Contracts that the output does not
  show are named "…"; the same gRPC method in several namespaces is one
  effect (see `SdmapUml.Build.same_operations/1`). Methods without any are
  left out.

  A table that a query reaches only through joins of associations is a
  joined effect (see `t:joined/0`): where the effect of its root's table
  is shown too, the page shows it as one of that effect's joins
  (`each_effect/2`).

  The activity of a method of an application that shares code with others
  leaves out the effects in `elsewhere` (see
  `SdmapReach.Effects.elsewhere/3`).

  Where something intercepts a call (see `SdmapUml.Interceptors.running/4`), or code
  goes on to what it intercepts (see `SdmapUml.Sequence.proceeds/2`), the effects are
  also apart, under the other keys of `t:SdmapReach.Effects.key/0`.
  """
  @spec effects(
          outside(),
          %{by_method: map(), entered: map(), reading: MapSet.t(), elsewhere: map()},
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()}
        ) :: effects()
  def effects(outside, reached, links, by_id) do
    all = Tuple.to_list(outside.all)
    roots = join_roots(all)
    behind = behind(all, links, by_id)
    received = for e <- all, do: received?(e, behind)

    %{
      all: outside.all,
      digests: digests(all, outside.all, roots, received),
      by_method: reached.by_method,
      by_contract: outside.by_contract,
      entered: reached.entered,
      unsure:
        for(
          %{type: "calls"} = l <- links,
          SdmapReach.runs(l) == :possible,
          into: MapSet.new(),
          do: {l.from, l.to}
        ),
      unused: for(l <- links, SdmapReach.unused?(l), into: MapSet.new(), do: {l.from, l.to}),
      reading: round_lambdas(reached.reading, links, by_id),
      elsewhere: reached.elsewhere,
      roots: roots,
      joined: roots |> Map.keys() |> Places.new(),
      behind: behind,
      goes_on:
        for(
          {true, i} <- Enum.with_index(received),
          into: MapSet.new(),
          do: i
        )
    }
  end

  # The digest of each effect, by its place, with all that a step tells of it.
  defp digests(all, by_place, roots, received) do
    all
    |> Enum.zip(received)
    |> Enum.with_index(fn {effect, received?}, i ->
      Known.digest({effect, received?, for(r <- Map.get(roots, i, []), do: elem(by_place, r))})
    end)
    |> List.to_tuple()
  end

  # The methods behind each contract among the effects `all`.
  defp behind(all, links, by_id) do
    sent =
      for {_name, _tech, _shape, _dir, _data, id} <- all,
          %{type: type} = contract when type in ["operation", "channel"] <- [by_id[id]],
          uniq: true,
          do: contract

    places = if sent != [], do: Interceptions.places(by_id, links)
    access = if sent != [], do: SdmapReach.access(Map.values(by_id), links)

    for {id, receivers} <- Chains.receivers(sent, access, places), into: %{} do
      {id, for({method, from, possible} <- receivers, do: {method, later(from), possible})}
    end
  end

  # When the listener runs, and under which condition.
  defp later(%SdmapSdk.Link{} = link) do
    case SdmapReach.Words.arrives(link) do
      [] -> nil
      words -> Enum.join(words, ", ")
    end
  end

  defp later(_contract), do: nil

  defp received?({_name, _tech, _shape, _dir, _data, id}, behind),
    do: Map.get(behind, id, []) != []

  defp received?(_joined, _behind), do: false

  @typedoc "The effects of the methods themselves, and those of each contract (see `t:effects/0`)."
  @type outside :: %{
          own: [{String.t(), non_neg_integer(), SdmapSdk.Link.t()}],
          all: tuple(),
          by_contract: %{String.t() => places()}
        }

  @doc """
  The effects outside the application of the methods themselves, for
  `SdmapUml.Effects.reached/5`, of the links by which code leaves it (`leaving`, see
  `t:SdmapUml.Effects.facts/0`), and those of each contract.
  """
  @spec outside([{String.t(), SdmapSdk.Link.t()}], [SdmapSdk.Link.t()], %{
          String.t() => SdmapSdk.Element.t()
        }) :: outside()
  def outside(leaving, links, by_id) do
    carried = carried(links, by_id)
    served = served(links, by_id, carried)

    entity_tables = entity_tables(links, by_id)
    same = SdmapUml.Build.same_operations(Map.values(by_id))
    canon = fn l -> %{l | to: Map.get(same, l.to, l.to)} end

    found =
      for {from, l} <- leaving,
          e <- [
            joined(l, effect(canon.(l), by_id, served), entity_tables)
            | method_messages(l, carried)
          ],
          do: {from, e, l}

    found = gaps(by_id) ++ found

    contracts =
      for %{type: type, to: to} when type in ["requests", "publishes"] <- links,
          uniq: true,
          do: to

    all =
      (Enum.map(found, &elem(&1, 1)) ++ Enum.flat_map(contracts, &Map.get(carried, &1, [])))
      |> Enum.uniq()
      |> Enum.sort_by(&effect_order/1)

    place = all |> Enum.with_index() |> Map.new()

    by_contract =
      for to <- contracts, into: %{} do
        effects = [
          effect(canon.(%{type: "requests", to: to}), by_id, served) | Map.get(carried, to, [])
        ]

        {to, effects |> Enum.map(&place[&1]) |> Places.new()}
      end

    own = for {from, e, l} <- found, do: {from, place[e], l}
    %{own: own, all: List.to_tuple(all), by_contract: by_contract}
  end

  # A sequence diagram shows the calls of a lambda as those of the method round
  # it: that of a method which is called there otherwise too is stored.
  defp round_lambdas(reading, links, by_id) do
    round =
      for(
        %{type: "calls"} = l <- links,
        target = by_id[l.to],
        synthetic?(target),
        do: {l.to, l.from}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    to = MapSet.new(reading, &elem(&1, 1))

    for(
      %{type: "calls", from: from, to: called} <- links,
      called in to,
      {method, true} <- SdmapReach.Origins.leading([from], round),
      do: {{method, called}, from}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.filter(fn {{_, called}, from} -> Enum.all?(from, &({&1, called} in reading)) end)
    |> Enum.into(Map.new(reading, &{&1, elem(&1, 0)}), fn {call, [from | _]} -> {call, from} end)
  end

  # The effects of both. One happens as surely as where it is surest, and at once if it
  # does in one of them.
  defp both({direct, all, unsure}, {d, a, u}) do
    may = fn may, m ->
      Places.union(Places.difference(may, a), Places.difference(m, all))
      |> Places.union(Places.intersection(may, m))
    end

    {Places.union(direct, d), Places.union(all, a),
     unsure(
       may.(only_possible(unsure), only_possible(u)),
       may.(not_always(unsure), not_always(u)),
       may.(elem(unsure, 2), elem(u, 2))
     )}
  end

  # The effects of the one of several methods that runs.
  defp either([first | rest] = several) do
    {direct, all, {_possible, _conditional, later}} = Enum.reduce(rest, first, &both/2)

    may = fn which ->
      sure = for {_direct, all, unsure} <- several, do: Places.difference(all, which.(unsure))
      Places.difference(all, Enum.reduce(sure, &Places.intersection/2))
    end

    {direct, all, unsure(may.(&only_possible/1), may.(&not_always/1), later)}
  end

  defp only_possible({possible, _conditional, _later}), do: possible
  defp not_always({possible, conditional, _later}), do: Places.union(possible, conditional)

  defp unsure(possible, not_always, later),
    do: {possible, Places.difference(not_always, possible), later}

  # What the map does not know of a method may be an effect: each kind is one,
  # which leads to the method, whose panel tells it in full.
  defp gaps(by_id) do
    for {id, %{type: "function", attributes: %{"diagnostics" => [_ | _] = diagnostics}}} <- by_id,
        %{"code" => code} <- diagnostics,
        uniq: true,
        do:
          {id, {String.replace(code, "_", " "), "not known", "gap", "out", nil, id},
           %SdmapSdk.Link{type: "calls", from: id, to: id}}
  end

  # Effects in the order of their names, a joined table after the same
  # table read directly; before them, where the map may miss some, so that a
  # short list still says so.
  defp effect_order({_name, _tech, "gap", _dir, _data, _id} = effect), do: {{}, 0, effect}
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

  # For the place of each joined effect among `all` the places of the effects
  # of its root tables, in order.
  defp join_roots(all) do
    indexed = Enum.with_index(all)

    tables =
      for {{_, _, "table", _, _, id}, i} <- indexed, reduce: %{} do
        acc -> Map.update(acc, id, [i], &(&1 ++ [i]))
      end

    for {{:joined, _effect, roots}, i} <- indexed,
        into: %{},
        do: {i, Enum.flat_map(roots, &Map.get(tables, &1, []))}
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
        about = SdmapSpec.Contract.known_from(element) || tech
        {name, about, shape, dir, effect_data(shape, id, served), id}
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
  no effects of the method (see `effects/4`): offering a contract does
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
  # Classes that an operation or channel carries (an HTTP body, a Kafka
  # message) are not drawn yet: the diagrams of `SdmapUml` do not show them
  # either, and an effect does not say that it is a list of them.
  defp carried(links, by_id) do
    links
    |> Enum.filter(&(&1.type == "carries" and Map.has_key?(by_id, &1.to)))
    |> Enum.reject(&class_of_contract?(&1, by_id))
    |> Enum.flat_map(fn l ->
      tech = by_id |> Map.get(l.from) |> technology()
      message = by_id[l.to]
      data = if message.type == "data_type", do: message.key

      for direction <- directions(l.attributes),
          do: {l.from, {message.name, tech, "message", direction, data, message.id}}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, list} -> {id, list |> Enum.uniq() |> Enum.sort()} end)
  end

  defp class_of_contract?(link, by_id) do
    match?(%{type: type} when type in ["operation", "channel"], by_id[link.from]) and
      by_id[link.to].type == "unit"
  end

  # A response comes in, everything else goes out.
  defp directions(attributes),
    do: for(r <- SdmapSpec.Carries.responses(attributes), do: if(r, do: "in", else: "out"))

  # The messages that go out with a publication: those of a request only the request
  # action itself and the activity of its handler show (`by_contract`).
  defp method_messages(%{type: "publishes", to: to}, carried), do: Map.get(carried, to, [])
  defp method_messages(_link, _carried), do: []

  defp technology(%SdmapSdk.Element{attributes: %{"contract" => %{"technology" => tech}}})
       when is_binary(tech),
       do: tech

  defp technology(_element), do: nil

  # A file of the technology `file` whose path ends in a slash is a folder.
  defp shape(element, "dataset", "file") do
    if folder?(element), do: "folder", else: "file"
  end

  defp shape(%{attributes: a}, "dataset", tech) do
    if a["shape"] == "table" or is_map_key(a, "graph"), do: "table", else: shape("dataset", tech)
  end

  defp shape(_element, type, tech), do: shape(type, tech)

  defp shape("dataset", tech) when tech in ["folder", "directory"], do: "folder"
  defp shape("dataset", _tech), do: "records"
  defp shape("operation", _tech), do: "call"
  defp shape("channel", _tech), do: "channel"
  defp shape(_type, _tech), do: "other"

  defp folder?(%SdmapSdk.Element{attributes: attributes}) do
    path = get_in(attributes, ["file", "path"]) || get_in(attributes, ["contract", "address"])
    is_binary(path) and String.ends_with?(path, "/")
  end

  # Whether a method is a boundary: it has effects of its own and calls no
  # further code of the application.
  defp boundary?(nil, _env), do: false
  defp boundary?(%SdmapSdk.Element{id: id}, env), do: ask(env, {:boundary?, id})

  # The effects of a call of `target`: its direct ones and all it
  # reaches (see `effects/4`), without those that a chain in
  # the application of the calling method does not have.
  defp leaving(nil, _env), do: @none

  defp leaving(%SdmapSdk.Element{} = method, %{caller: caller} = env)
       when caller != nil and caller.id != method.id and not is_map_key(env, :alone),
       do: ask(env, {:leaving, method, caller})

  defp leaving(%SdmapSdk.Element{} = method, env),
    do: method.id |> for_caller(env) |> found(env)

  # The effects kept under a key (see `effects/4`), as `leaving/2` gives
  # them.
  defp found(key, env), do: ask(env, {:found, key, env[:caller]})

  # What the method whose activity is built runs of another for the constants that it gives.
  defp for_caller(id, %{caller: %{id: caller} = method} = env) when caller != id,
    do: ask(env, {:given, id, method})

  defp for_caller(id, _env), do: id

  # Whether the map knows of code that intercepts, unless it has run already (`alone`).
  defp aspects?(env), do: not is_map_key(env, :alone) and ask(env, {:aspects?})

  # The effects of an action as JSON: as `effects_json/2`, but a message
  # from the action's side: what it sends goes in, what it receives comes
  # out.
  defp action_effects_json(effects, env), do: once(effects, env, true)

  # Effects as JSON: the first @max_effects (see `effect_json/3`), then, if
  # there are more, the number of all of them and the list of all, `{:listed,
  # key, numbers}`, of which the file of the activity has the key.
  defp effects_json(effects, env), do: once(effects, env, false)

  # The list that `effects_json/2` or `action_effects_json/2` gave.
  defp made({:shared, _} = shared, env), do: Shared.list(shared, env.kept)
  defp made(list, _env), do: list

  # Many calls lead to the same effects.
  defp once(effects, env, action?) do
    case env do
      %{kept: kept} ->
        Shared.once(kept, {effects, action?}, fn -> list_json(effects, env, action?) end)

      _ ->
        list_json(effects, env, action?)
    end
  end

  defp list_json(effects, env, action?),
    do: effects |> in_order(env) |> each_effect(env) |> listed_json(env, action?)

  defp listed_json(listed, env, action?) do
    numbers = Enum.map(listed, &effect_number(&1, env, action?))

    case Enum.split(numbers, @max_effects) do
      {_, []} ->
        Enum.map(numbers, &shown_effect(&1, env))

      {first, _others} ->
        Enum.map(first, &shown_effect(&1, env)) ++
          [
            length(numbers),
            {:listed, EffectSets.key(numbers, Known.effects(env).digests), numbers}
          ]
    end
  end

  defp shown_effect(number, env),
    do: effect_json(number, Known.effects(env).all, Known.effect_numbers(env))

  @doc """
  All effects of a method, such as one that receives a contract, as numbers for
  `effect_json/3`.
  """
  @spec all_effects(SdmapSdk.Element.t(), env()) :: EffectSets.set()
  def all_effects(method, env) do
    env = Map.put(env, :caller, method)

    for effect <- method.id |> found(env) |> in_order(env) |> each_effect(env),
        do: effect_number(effect, env, false)
  end

  @doc "Whether an effect happens, as a number of the web map's files."
  @spec happens(Reached.happens()) :: 0 | 2 | 4
  def happens(:always), do: 0
  def happens(:possible), do: 2
  def happens(:conditional), do: 4

  # Each effect as whether it is deeper in the flow (0 or 1, see `happens/1`), goes on
  # in the map (8) and happens in another thread (16), its place among all and how many tables it joins.
  defp each_effect({parts, unsure, joins}, env) do
    received = Map.get(Known.effects(env), :goes_on, MapSet.new())
    later = unsure |> elem(2) |> Places.to_list() |> MapSet.new()

    for {set, deep} <- parts, {i, happens} <- Reached.with_happens(set, unsure) do
      goes_on = if i in received, do: 8, else: 0
      later = if i in later, do: 16, else: 0
      {deep + happens(happens) + goes_on + later, i, Map.get(joins, i, 0)}
    end
  end

  # The direct effects and those deeper in the flow (1). A joined table
  # whose root's table is among them is one of its joins.
  defp in_order({_direct, [], unsure}, _env), do: {[], unsure, %{}}

  defp in_order({direct, all, unsure}, env) do
    {hidden, joins} = fold_joins(all, Known.effects(env))
    shown = Places.difference(all, hidden)

    {[{Places.intersection(shown, direct), 0}, {Places.difference(shown, direct), 1}], unsure,
     joins}
  end

  # An effect of a step as a number, in the order of the step's effects:
  # `each_effect/2`, and whether it is a message seen from an action.
  defp effect_number({deep, i, joins}, env, action?) do
    turned = if action? and effect_shape(i, env) == "message", do: 1, else: 0
    <<number::64>> = <<deep::16, i::32, turned::1, min(joins, 0x7FFF)::15>>
    number
  end

  defp effect_shape(i, env) do
    case Known.effect(env, i) do
      {:joined, effect, _roots} -> elem(effect, 2)
      effect -> elem(effect, 2)
    end
  end

  # The joined effects of a set that join a root table of the set (to
  # the first such root), and for each root's place the number of tables
  # it joins.
  defp fold_joins(set, effects) do
    joined = effects |> Map.get(:joined, []) |> Places.intersection(set) |> Places.to_list()
    there = if joined != [], do: set |> Places.to_list() |> MapSet.new()

    pairs =
      for i <- joined, r = Enum.find(effects.roots[i], &MapSet.member?(there, &1)), do: {i, r}

    tables =
      Enum.group_by(pairs, &elem(&1, 1), fn {i, _root} ->
        {:joined, {_, _, _, _, _, id}, _} = elem(effects.all, i)
        id
      end)

    {pairs |> Enum.map(&elem(&1, 0)) |> Places.new(),
     Map.new(tables, fn {r, ids} -> {r, ids |> Enum.uniq() |> length()} end)}
  end

  @doc """
  An effect by its number in a list of a step's effects, as JSON: `[name,
  technology, shape, direction, deep]`, where `deep` counts 1 for an effect deeper
  in the flow, 2 for one that is only possible, 4 for one that happens on
  some ways through the code only, 8 for a contract that a method of the map
  receives and 16 for one that happens in another thread, for which nothing here
  waits, then the structure it names as
  `{:structure, key}` (or `nil`) and the element's number, if the output shows the
  element, then the number of tables it joins, if any. `all` are the effects
  that `effects/4` found.
  """
  @spec effect_json(non_neg_integer(), tuple(), %{String.t() => non_neg_integer()}) :: list()
  def effect_json(number, all, numbers) do
    <<deep::16, i::32, turned::1, joins::15>> = <<number::64>>

    {name, tech, shape, dir, data, id} =
      case elem(all, i) do
        {:joined, effect, _roots} -> effect
        effect -> effect
      end

    dir = if turned == 1, do: opposite(dir), else: dir
    written_effect({name, tech, shape, dir, data, id}, deep, numbers, joins)
  end

  defp written_effect({name, tech, shape, dir, data, id}, deep, numbers, joins \\ 0) do
    case {data && {:structure, data}, id && numbers[id], joins} do
      {nil, nil, 0} -> [name, tech, shape, dir, deep]
      {data, nil, 0} -> [name, tech, shape, dir, deep, data]
      {data, n, 0} -> [name, tech, shape, dir, deep, data, n]
      {data, n, joins} -> [name, tech, shape, dir, deep, data, n, joins]
    end
  end

  @doc """
  The key of a method's activity in the file of its bean: its element
  number, or for a helper that the output shows nowhere `~` and the start
  of its element id.
  """
  @spec key(SdmapSdk.Element.t(), env()) :: String.t()
  def key(%SdmapSdk.Element{id: id}, env) do
    case ask(env, {:number, id}) do
      nil -> "~" <> binary_part(id, 0, min(12, byte_size(id)))
      n -> Integer.to_string(n)
    end
  end

  defp with_helpers(%SdmapSdk.Element{attributes: attributes} = method, env, own) do
    case Map.get(attributes, "control_flow") do
      %{"nodes" => [_ | _], "edges" => edges} = flow when is_list(edges) ->
        # The region of a handler shows that a call leads there.
        flow = %{flow | "edges" => Enum.reject(edges, &(&1["guard"] == "exception"))}

        %{"nodes" => nodes} =
          flow =
          flow |> SdmapUml.Lambdas.at_runs(steps(attributes, "chain")) |> SdmapUml.Cleanups.once()

        placement = placement(method, env)

        {activity, helpers, places} =
          activity(nodes, flow, attributes, Map.put(env, :caller, method), own, placement)

        activity =
          case leaving(method, env) do
            {[], _all, _possible} ->
              activity

            {direct, _all, unsure} ->
              Map.put(activity, "effects", list_json({direct, direct, unsure}, env, false))
          end

        activity =
          activity
          |> with_aspects(method, env, places)
          |> with_sent(method, placement, env)
          |> with_ends(ask(env, {:ends, method.id}), env)

        case ask(env, {:messages, method.id}) do
          [] ->
            {activity, helpers}

          list ->
            {Map.put(
               activity,
               "messages",
               Enum.map(list, &written_effect(&1, 0, message_numbers(&1, env)))
             ), helpers}
        end

      _ ->
        nil
    end
  end

  defp message_numbers({_name, _tech, _shape, _dir, _data, id}, env),
    do: if(id, do: %{id => ask(env, {:number, id})}, else: %{})

  # The cross-cutting behaviour (see `SdmapWebmap.Activity.Aspects`) as `aspects`.
  defp with_aspects(activity, method, env, {requests, objects, at_steps, accesses}) do
    if ask(env, {:intercepts?}) do
      calls = calls(activity, method, env, {requests, objects, at_steps})
      {own, also} = ask(env, {:own, method.id})
      also = Aspects.also(also, unplaced(activity, method, env, requests))

      activity
      |> marked(calls)
      |> with_steps(calls, requests, accesses, Map.put(env, :caller, method))
      |> with_place({own, also}, env)
    else
      activity
    end
  end

  # What the framework sends once the method is over: steps behind the whole activity.
  defp with_sent(activity, _method, %{returned: r, ended: []}, _env) when r == %{}, do: activity

  defp with_sent(activity, method, %{returned: returned, ended: ended}, env) do
    read = SdmapReach.MethodRun.read(method)

    steps =
      for link <- Enum.uniq(ended ++ Enum.concat(Map.values(returned))),
          {_nodes, condition} = SdmapReach.MethodRun.use(read, link, method),
          request <- requests(request(nil, [link], env)) do
        json = shape_json(request, [], [], env)
        if condition == :always, do: json, else: json ++ [SdmapReach.Flow.text(condition)]
      end

    behind(activity, steps)
  end

  # Steps behind the whole activity.
  defp behind(%{"nodes" => nodes} = activity, steps) do
    aspects = Map.get(activity, "aspects", %{"own" => [nil], "nodes" => []})
    behind = Enum.to_list(length(nodes)..(length(nodes) + length(steps) - 1)//1)

    %{activity | "nodes" => nodes ++ steps}
    |> Map.put("aspects", %{aspects | "own" => aspects["own"] ++ behind})
  end

  # What runs at the end of the transaction that begins with the method. What sending the
  # events does stands where they are sent.
  defp with_ends(activity, [], _env), do: activity

  defp with_ends(activity, rows, env), do: behind(activity, Enum.map(rows, &ended(&1, env)))

  defp ended(:more, _env), do: ["action", nil, "… more", nil, [], [], [nil, []]]

  defp ended({often, %{id: id} = row}, env) do
    text = row.contract <> " → " <> handler_label(ask(env, {:element, id}), env) <> row.mark
    json = shape_json({:request, nil, text, ask(env, {:number, id}), @none}, [], [], env)

    case Words.sent(often, row.contract) do
      nil -> json
      {_block, words} -> json ++ [words]
    end
  end

  defp requests({:dispatch, _line, _label, branches}),
    do: Enum.map(branches, fn {_class, request, _object} -> request end)

  # The first one says what sending the event does.
  defp requests({:heard, _line, _label, effects, groups}) do
    [first | rest] = for {_moment, _order, requests} <- groups, request <- requests, do: request
    [put_elem(first, 4, effects) | rest]
  end

  defp requests(request), do: [request]

  # What stands round the whole activity.
  defp with_place(activity, {[:place], nil}, _env), do: activity

  defp with_place(activity, {items, also}, env) do
    nodes = activity["nodes"]
    {own, {_next, steps}} = items_json(items, {length(nodes), []}, env)
    aspects = Map.get(activity, "aspects", %{"nodes" => []}) |> Map.put("own", own)
    aspects = if also, do: Map.put(aspects, "also", also), else: aspects

    %{activity | "nodes" => nodes ++ Enum.reverse(steps)}
    |> Map.put("aspects", aspects)
  end

  # A call that what intercepts it does not (always) let run says so.
  defp marked(activity, calls) do
    runs = for {i, _place, {_callee, runs}} <- calls, runs != :always, into: %{}, do: {i, runs}

    Map.update!(activity, "nodes", fn nodes ->
      nodes |> Enum.with_index() |> Enum.map(fn {node, i} -> mark(node, runs[i]) end)
    end)
  end

  # What runs at the calls: a step for each, behind the nodes of the activity.
  # The call then keeps what the method itself does.
  defp with_steps(activity, [], _requests, _accesses, _env), do: activity

  defp with_steps(activity, calls, requests, accesses, env) do
    nodes = activity["nodes"]
    kinds = nodes |> Enum.map(&hd/1) |> List.to_tuple()

    {placed, {{_next, steps}, texts}} =
      Enum.flat_map_reduce(calls, {{length(nodes), []}, %{}}, fn
        {i, {items, also}, runs}, {acc, texts} ->
          {json, acc} = items_json(items, acc, env)
          {json, acc, text} = text_at(elem(kinds, i), also, json, acc)
          placed = if json == [nil], do: [], else: [[i, json]]
          {placed, {acc, Map.put(texts, i, {text, runs})}}
      end)

    nodes =
      for {node, i} <- Enum.with_index(nodes) do
        case texts[i] do
          nil -> node
          {nil, runs} -> alone(node, runs, accesses[i], env)
          {text, runs} -> alone(node, runs, accesses[i], env) ++ [text]
        end
      end

    requests = for i <- Enum.sort(requests), is_map_key(texts, i), do: i
    aspects = %{"own" => [nil], "nodes" => placed}
    aspects = if requests == [], do: aspects, else: Map.put(aspects, "requests", requests)

    %{activity | "nodes" => nodes ++ Enum.reverse(steps)}
    |> Map.put("aspects", aspects)
  end

  # The nodes that hold no text of their own.
  # The nodes of a call that are steps of their own.
  @steps [:action, :dispatch, :heard, :request]

  @bare ~w(initial final return merge decision fork join flow_final loop pipeline creation)

  # A text at such a node is a step before it.
  defp text_at(kind, also, json, {next, steps}) when kind in @bare and also != nil do
    step = ["action", nil, also, nil, [], [], [nil, []], nil, "framework"]
    {[next | json], {next + 1, [step | steps]}, nil}
  end

  defp text_at(_kind, also, json, acc), do: {json, acc, also}

  defp alone(node, {nil, _runs}, _access, _env), do: node

  defp alone(node, {callee, runs}, access, env) do
    effects = callee |> called_effects(env) |> both(access || @none) |> at(runs)
    List.update_at(node, 6, &List.replace_at(&1, 1, action_effects_json(effects, env)))
  end

  # The effects of a method itself, without those of the callbacks at its calls.
  defp called_effects(called, env) do
    id = for_caller(called, env)
    {direct, all, unsure} = found(id, env)
    all = if ask(env, {:calls_back?, id}), do: direct, else: all
    {direct, all, unsure}
  end

  @doc """
  The effects of a method that the method `env.caller` calls, or of code that
  intercepts (by its key, see `effects/4`), beside a row of a sequence: as those
  of an action, without the list of all. `runs` tells whether the row runs.
  """
  @spec row_effects(term(), SdmapSdk.Aspect.Index.runs(), map()) :: list()
  def row_effects(key, runs, env) do
    effects = if is_binary(key), do: called_effects(key, env), else: found(key, env)
    effects |> at(runs) |> beside(env)
  end

  @doc "`effects`, such as of `accesses/2`, beside a row as `row_effects/3` gives them."
  @spec beside(tuple(), map()) :: list()
  def beside(effects, env) do
    {parts, unsure, joins} = in_order(effects, env)
    first = Enum.map(parts, fn {set, deep} -> {Places.first(set, @max_effects), deep} end)

    first =
      {first, unsure, joins}
      |> each_effect(env)
      |> Enum.take(@max_effects)
      |> Enum.map(&(&1 |> effect_number(env, true) |> shown_effect(env)))

    case Enum.sum_by(parts, fn {set, _deep} -> Places.size(set) end) do
      size when size > @max_effects -> first ++ [size]
      _few -> first
    end
  end

  # What runs at a place (`SdmapUml.Aspects.items/1`) as numbers of steps.
  defp items_json(items, acc, env) do
    Enum.flat_map_reduce(items, acc, fn
      :place, acc ->
        {[nil], acc}

      {:step, entry}, acc ->
        added(step_json(entry, entry.label, found(entry.link.from, env), env), acc)

      {:part, entry, side, key}, acc ->
        case found(key, env) do
          {_direct, [], _possible} -> {[], acc}
          effects -> added(step_json(%{entry | on: nil}, "#{side} proceed()", effects, env), acc)
        end

      {:round, entry, inner}, acc ->
        {[at], acc} = added(step_json(entry, entry.label, @none, env), acc)
        {inner, acc} = items_json(inner, acc, env)
        {[[at, inner]], acc}
    end)
  end

  defp added(step, {next, steps}), do: {[next], {next + 1, [step | steps]}}

  # Code that intercepts as an action that opens its activity.
  defp step_json(entry, label, effects, env) do
    effects = at(effects, SdmapUml.Aspects.reached(entry))
    {n, file} = opened(entry.link.from, env)
    node = ["action", nil, label, n, [], [], [file, action_effects_json(effects, env)]]

    if label == entry.label,
      do: node ++ [Aspects.note(entry), entry.kind],
      else: node ++ [nil, entry.kind, entry.label]
  end

  defp mark(node, nil), do: node

  defp mark(node, runs) do
    List.update_at(node, 2, &String.trim_leading("#{&1}#{SdmapUml.Aspects.mark(runs)}"))
  end

  # The nodes that something intercepts, with what runs there. A call that
  # makes a request (see `request/3`) is no call of its handler's method:
  # it has what it leaves by. A call in the branch for a
  # class of object (`objects`) has what intercepts it for that class, and one
  # for a lambda that of its body. What intercepts a step of the method
  # (`at_steps`) is there, whatever the step does.
  defp calls(activity, method, env, {requests, objects, at_steps}) do
    for {[kind, _line, _text, target | _] = node, i} <- Enum.with_index(activity["nodes"]),
        at_step = Map.get(at_steps, i, {[], []}),
        request? <- [i in requests],
        {callee, class} <- [
          if(!request?, do: callee(kind, target, objects[i], env)) || {nil, nil}
        ],
        out = outgoing(node, if(request?, do: method.id, else: callee), env),
        callee != nil or at_step != {[], []} or out != {[], nil},
        {place, runs} = at_node(callee, class, method, at_step, out, env),
        {place, runs} != {{[:place], nil}, :always} or branch?(callee, class, env),
        do: {i, place, {callee, runs}}
  end

  # The other branches may have some: this one has only its own effects.
  defp branch?(callee, class, env),
    do: class != nil and callee != nil and ask(env, {:intercepts?, callee})

  defp at_node(nil, _class, _method, at_step, out, env), do: ask(env, {:step, at_step, out})

  defp at_node(callee, class, method, at_step, out, env),
    do: ask(env, {:call, callee, parent_of(callee, env), method, class, at_step, out})

  # The method that a node calls, with the class of the object if it is the
  # branch for one.
  defp callee("action", n, class, env) when is_integer(n), do: {ask(env, {:id, n}), class}
  defp callee("lambda", _n, {:body, id}, _env), do: {id, nil}
  defp callee(_kind, _n, _class, _env), do: nil

  # What a call that leaves code passes (see
  # `SdmapWebmap.Activity.Aspects.leaving/3`), unless it opens: then it is there
  # at the step that leaves.
  defp outgoing([kind, _, _, _, _, _, [nil, effects] | _], method_id, env)
       when kind in ["action", "lambda"] and method_id != nil do
    left = if ask(env, {:leaves?}), do: contracts_left(effects, env), else: []
    passed = for {name, id} <- left, do: {name, ask(env, {:passes, method_id, id})}

    case passed |> Enum.map(&elem(&1, 1)) |> Enum.uniq() do
      [] ->
        {[], nil}

      [same] ->
        same

      _ ->
        {[], passed |> Enum.flat_map(&passed_text/1) |> SdmapUml.Aspects.joined()}
    end
  end

  defp outgoing(_node, _method_id, _env), do: {[], nil}

  # The contracts among the direct effects of a node, with their names.
  defp contracts_left(effects, env) do
    for [name, _tech, _shape, _dir, deep, _data, n | _] when deep in [0, 2, 8, 10] <-
          made(effects, env),
        is_integer(n),
        id = ask(env, {:id, n}),
        match?(%{type: type} when type in ["operation", "channel"], ask(env, {:element, id})),
        uniq: true,
        do: {name, id}
  end

  # What only some of the contracts of a node have, as a text.
  defp passed_text({_name, {[], nil}}), do: []

  defp passed_text({name, {entries, also}}) do
    labels = entries |> Enum.map(& &1.label) |> Enum.uniq() |> Enum.join(", ")
    texts = Enum.reject([labels, also], &(&1 in ["", nil]))
    ["at #{name}: " <> SdmapUml.Aspects.joined(texts)]
  end

  # What the method passes as it leaves code at no node of the activity.
  defp unplaced(activity, method, env, requests),
    do: if(ask(env, {:leaves?}), do: left_unplaced(activity, method, env, requests))

  defp left_unplaced(activity, method, env, requests) do
    there =
      for {[_, _, _, _, _, _, [_ref, effects] | _], i} <- Enum.with_index(activity["nodes"]),
          i in requests,
          left <- contracts_left(effects, env),
          into: MapSet.new(),
          do: left

    texts =
      for {name, id} = left <- contracts_left(Map.get(activity, "effects", []), env),
          left not in there,
          text <- passed_text({name, ask(env, {:passes, method.id, id})}),
          do: text

    if texts != [], do: SdmapUml.Aspects.joined(texts)
  end

  defp parent_of(id, env) do
    case ask(env, {:element, id}) do
      %SdmapSdk.Element{parent: parent} -> parent
      _ -> nil
    end
  end

  defp activity(raw_nodes, flow, attributes, env, own, placement) do
    at_steps = at_steps(env)
    accesses = accesses(placement, env)

    classified =
      raw_nodes
      |> Enum.with_index()
      |> Map.new(fn {n, i} ->
        env = if is_map_key(at_steps, i), do: Map.put(env, :framed, true), else: env

        {i,
         n
         |> place_node(i, placement, env, own)
         |> framed_step(n, env)
         |> accessing(n, accesses[i], env)}
      end)
      |> mechanics(attributes)
      |> returned_values(raw_nodes, attributes)

    {classified, ins} = used_fields(classified, raw_nodes, placement)
    {classified, ins} = pipelines(classified, ins, raw_nodes, attributes, env, own)

    {nodes, ins} =
      classified
      |> called_lambdas(raw_nodes, env, own)
      |> callbacks(raw_nodes, env, own)
      |> handed(raw_nodes, env, own)
      |> proceeding(attributes, env, own)
      |> loops(raw_nodes, attributes)
      |> creations(ins, raw_nodes, attributes, env, own)

    nodes = Map.drop(nodes, flow |> ControlFlow.unreached() |> MapSet.to_list())

    edges =
      for %{"from" => f, "to" => t} = e <- flow["edges"],
          Map.has_key?(nodes, f) and Map.has_key?(nodes, t),
          uniq: true,
          do: {f, t, loop_guard(nodes[f], guard(e))}

    {nodes, edges} = own_ends(nodes, edges)
    {nodes, edges, flow} = behind(nodes, edges, flow, placement.behind, env)
    several = dispatched(nodes, accesses)
    {nodes, edges, flow} = heard(nodes, edges, flow)
    {nodes, edges, flow, objects} = branch(nodes, edges, flow)
    accesses = at_branches(accesses, several, edges)
    graph = %{nodes: nodes, edges: edges, ins: ins, outs: %{}, attached: %{}}
    original = graph
    graph = graph |> detach() |> Parallel.draw(flow, asynchronous(raw_nodes, placement, env))
    graph = Enum.reduce(Map.keys(at_steps) ++ Map.keys(accesses), graph, &apart(&2, &1))
    {graph, rep} = joined(graph, Map.get(flow, "regions", []))
    kept = graph.nodes |> Map.keys() |> Enum.sort()
    index = kept |> Enum.with_index() |> Map.new()
    places = places(original, rep, index)
    at = fn i -> places[Map.get(graph.attached, i, i)] end

    activity = %{
      "nodes" => Enum.map(kept, &node_json(&1, graph, env)),
      "edges" =>
        graph.edges
        |> Enum.map(&edge_json(&1, index))
        |> Enum.sort_by(fn [f, t, g | _] -> {f, t, g || ""} end),
      "regions" => regions(Map.get(flow, "regions", []), at, env),
      "params" => params(attributes),
      "result" => result(Map.get(attributes, "returns")),
      "truncated" => Map.get(flow, "truncated") == true
    }

    requests =
      for {i, j} <- index,
          match?({:request, _, _, _, _}, graph.nodes[i]),
          into: MapSet.new(),
          do: j

    objects = for {i, key} <- objects, is_map_key(index, i), into: %{}, do: {index[i], key}

    at_steps =
      for {i, {links, callbacks}} <- Enum.sort(at_steps), j = at.(i), j != nil, reduce: %{} do
        acc ->
          Map.update(acc, j, {links, callbacks}, fn {ls, cs} ->
            {Enum.uniq(ls ++ links), Enum.uniq(cs ++ callbacks)}
          end)
      end

    accesses = accesses |> Map.take(kept) |> Map.new(fn {i, effects} -> {index[i], effects} end)
    {activity, helpers(kept, graph), {requests, objects, at_steps, accesses}}
  end

  defp dispatched(nodes, accesses),
    do: for({i, {:dispatch, _, _, _}} <- nodes, is_map_key(accesses, i), do: i)

  # What a dispatched call reads and writes is at each of its branches.
  defp at_branches(accesses, [], _edges), do: accesses

  defp at_branches(accesses, several, edges) do
    {split, others} = Map.split(accesses, several)
    for {i, t, _guard} <- edges, is_map_key(split, i), into: others, do: {t, split[i]}
  end

  defp at_steps(%{caller: caller} = env),
    do: if(aspects?(env), do: ask(env, {:at_steps, caller.id}), else: %{})

  # A step that something intercepts stands in the activity, also one that
  # otherwise only gives an object to the next or says nothing.
  defp framed_step(node, n, %{framed: true} = env)
       when elem(node, 0) in [:object, :skip],
       do: fold(line(n), step_label(n, env))

  defp framed_step(node, _n, _env), do: node

  # An internal step in a frame is not joined with those round it.
  defp apart(graph, i) do
    case graph.nodes[i] do
      {:fold, _, _, _, _, _} = step -> put_in(graph.nodes[i], {:apart, step})
      _ -> graph
    end
  end

  @doc """
  What a step of a method does, as a frame round it names it: the field
  that it reads or writes, the method that it calls or the object that it
  creates, `nil` for any other. `env` has the elements by their keys and
  the names of the packages of the application (`by_key`, `roots`).
  """
  @spec step_label(map(), map()) :: String.t() | nil
  def step_label(%{"kind" => kind, "field" => field} = n, env) when kind in ["read", "write"] do
    class = text(n["class"])
    if hidden?(class, env), do: @hidden, else: "#{kind} #{class_named(class, env)}.#{text(field)}"
  end

  def step_label(%{"kind" => "create"} = n, env) do
    class = text(n["class"])
    if hidden?(class, env), do: @hidden, else: "new #{class_named(class, env)}()"
  end

  def step_label(%{"kind" => "call", "method" => key} = n, env) when is_binary(key),
    do: call_label(n, key, ask(env, {:code, key}), env)

  def step_label(_node, _env), do: nil

  @doc """
  The data that the method `env.caller` itself reads and writes, by the node that does
  it (see `SdmapUml.Requests`), as effects; under `nil` what no node is known for.
  """
  @spec accesses(SdmapUml.Requests.placement(), map()) :: %{
          (non_neg_integer() | nil) => tuple()
        }
  def accesses(%{accesses: links}, _env) when links == %{}, do: %{}

  def accesses(%{accesses: links}, env) do
    {direct, _all, {possible, _conditional, _later}} = leaving(env.caller, env)

    known =
      direct
      |> Places.to_list()
      |> Enum.group_by(fn i ->
        case Known.effect(env, i) do
          {:joined, {_name, _tech, _shape, dir, _data, id}, _roots} -> {dir, id}
          {_name, _tech, _shape, dir, _data, id} -> {dir, id}
        end
      end)

    for {node, links} <- links,
        places = Enum.flat_map(links, &Map.get(known, {direction(&1), &1.to}, [])),
        places != [],
        into: %{} do
      places = places |> Enum.uniq() |> Places.new()
      {node, {places, places, {Places.intersection(places, possible), [], []}}}
    end
  end

  @doc "`effects`, such as of `accesses/2`, in code that only possibly runs."
  @spec possibly(tuple()) :: tuple()
  def possibly(effects), do: at(effects, :possible)

  defp direction(%{type: "reads"}), do: "in"
  defp direction(_link), do: "out"

  # A step at which the method itself reads or writes data has that as its effect.
  defp accessing(node, _n, nil, _env), do: node

  defp accessing({:fold, line, names, reaches, steps, prepared}, _n, effects, _env)
       when steps != [] do
    {last, others} = List.pop_at(steps, -1)
    steps = others ++ [put_elem(last, 2, both(elem(last, 2), effects))]
    {:fold, line, names, reaches, steps, prepared}
  end

  defp accessing({:lambda, line, helper, own, ends}, _n, effects, _env),
    do: {:lambda, line, helper, both(own, effects), ends}

  defp accessing(node, _n, effects, _env) when elem(node, 0) in [:action, :request],
    do: put_elem(node, 4, both(elem(node, 4), effects))

  defp accessing({:heard, line, label, own, groups}, _n, effects, _env),
    do: {:heard, line, label, both(own, effects), groups}

  # Whichever of several methods runs, it does that.
  defp accessing({:dispatch, line, label, branches}, n, effects, env) do
    branches =
      for {guard, node, runs} <- branches, do: {guard, accessing(node, n, effects, env), runs}

    {:dispatch, line, label, branches}
  end

  defp accessing(_node, n, effects, env), do: fold(line(n), step_label(n, env), [], nil, effects)

  # The calls that a framework runs beside the method, and those that make a
  # request whose answer the method does not wait for.
  defp asynchronous(nodes, placement, env) do
    requests =
      for {i, links} <- Enum.concat(placement.calls, placement.behind),
          Enum.any?(links, &Concurrent.goes_on?/1),
          do: i

    requests ++ by_framework(nodes, env)
  end

  defp by_framework(nodes, %{caller: caller} = env) do
    for {%{"kind" => "call", "method" => key}, i} <- Enum.with_index(nodes),
        aspects?(env),
        %{} = code <- [ask(env, {:code, key})],
        ask(env, {:async?, code, caller}),
        do: i
  end

  # Where the method's requests and publications are made (see
  # `SdmapUml.Requests`).
  defp placement(method, env), do: ask(env, {:place, method})

  # ---- Returns ----

  # Each return is an end of its own, named by the value it returns where
  # the data flow proves it: a parameter, a call (`getName()`), a field, a
  # number or `this`; a text constant stands as `"…"`, since it may hold a
  # secret. A return with a `text` has that instead: the value as its
  # language writes it.
  defp returned_values(nodes, raw_nodes, attributes) do
    names = Map.get(attributes, "parameter_names", [])
    raw = List.to_tuple(raw_nodes)

    Map.new(nodes, fn
      {i, {:end, line, nil}} ->
        n = elem(raw, i)
        {i, {:end, line, n["text"] || return_text(n["value"], raw, names)}}

      other ->
        other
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
      %{"kind" => "call", "method" => m} when is_binary(m) -> call_text(method_name(m))
      %{"kind" => "create", "class" => c} when is_binary(c) -> "new " <> simple(c) <> "()"
      _ -> nil
    end
  end

  defp return_text(_value, _raw, _names), do: nil

  # A name with its arity (`load/1`) is no call as code writes it: only the
  # analyzer can say how it is written (`text`).
  defp call_text(name), do: if(String.contains?(name, "/"), do: nil, else: name <> "()")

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

  # A field read that a later call is made on (its `on`): an input of that
  # call, not of the node after it. The object a getter is called on does not
  # show: what the getter reads does.
  defp used_fields(nodes, raw_nodes, placement) do
    for {i, j} <- field_users(raw_nodes),
        {:object, :in, text} <- [nodes[i]],
        j = Map.get(placement.joined, j, j),
        nodes[j] != {:skip},
        reduce: {nodes, %{}} do
      {nodes, ins} ->
        {Map.put(nodes, i, {:skip}), Map.update(ins, j, [text], &(&1 ++ [text]))}
    end
  end

  # The call that each field read is for, in the order of the reads: a call
  # takes the last read of its field that no call before it took.
  defp field_users(raw_nodes) do
    raw_nodes
    |> Enum.with_index()
    |> Enum.reduce({%{}, []}, fn
      {%{"kind" => "read", "field" => field}, i}, {open, users} ->
        {Map.update(open, field, [i], &[i | &1]), users}

      {%{"kind" => "call", "on" => %{"field" => field}}, j}, {open, users} ->
        case open do
          %{^field => [i | rest]} -> {%{open | field => rest}, [{i, j} | users]}
          _ -> {open, users}
        end

      _, acc ->
        acc
    end)
    |> elem(1)
    |> Enum.sort()
  end

  # A call that makes requests or publishes (`links`, see
  # `SdmapUml.Requests`): an action "contract → handler" that targets the
  # handler's method, with the contracts and their messages as effects; a
  # decision with a branch for each where several may handle it; where
  # nothing in the map does, how the flow ends (`SdmapUml.Requests.unserved/2`).
  defp request(line, links, env) do
    contract = contract_label(links, env)
    effects = links |> Enum.map(&asked(&1, env)) |> Enum.reduce(@none, &both/2)

    mark =
      if Enum.all?(links, &SdmapReach.unsure?/1), do: SdmapUml.Aspects.mark(:possible), else: ""

    request = fn {h, possible, received} ->
      mark = handler_mark(possible or mark != "", received)

      {:request, line, contract <> " → " <> handler_label(h, env) <> mark,
       ask(env, {:number, h.id}), effects}
    end

    at_end = at_end(links, env)

    case Enum.reject(ask(env, {:handlers, links}), fn {h, _, _} -> h.id in at_end end) do
      [] when at_end != [] ->
        # What they do stands behind the whole activity, what sending leads to here.
        {:request, line, contract <> mark, nil, effects}

      [] ->
        # In the order of their names.
        contracts =
          links |> Enum.map(&ask(env, {:element, &1.to})) |> Enum.sort_by(&{&1.name, &1.id})

        leaves = for c <- contracts, n = ask(env, {:number, c.id}), uniq: true, do: n

        none = ask(env, {:unserved, links})
        {:request, line, contract <> " → " <> none <> mark, {:leaves, leaves, none}, effects}

      [handler] ->
        request.(handler)

      handlers ->
        groups = without(ask(env, {:groups, links}), at_end)

        several(
          {line, contract <> mark <> any_order(links, env), effects},
          handlers,
          groups,
          request,
          env
        )
    end
  end

  # The listeners that stand at the end of the transaction which begins with the method: not
  # those of what another thread sends.
  defp at_end(links, %{caller: %{id: id}} = env) do
    case ask(env, {:ends, id}) do
      [] ->
        []

      rows ->
        shown = for {_often, %{id: id}} <- rows, into: MapSet.new(), do: id
        Enum.filter(ask(env, {:waits, links}), &(:more in rows or &1 in shown))
    end
  end

  defp at_end(_links, _env), do: []

  defp without(groups, []), do: groups
  defp without(nil, _ids), do: nil

  defp without(groups, ids) do
    for {moment, order, all} <- groups,
        [_ | _] = left <- [Enum.reject(all, fn {h, _, _} -> h.id in ids end)],
        do: {moment, order, left}
  end

  defp any_order(links, env),
    do: if(ask(env, {:order, links}) == :any, do: " (#{Words.any_order()})", else: "")

  # One of these handlers gets the message, or each.
  defp several({line, label, _effects}, handlers, nil, request, env) do
    {:dispatch, line, label,
     for({h, _, _} = one <- handlers, do: {class_label(h, env), request.(one), nil})}
  end

  # All of them do. What sending the event does stands once, where it is sent.
  defp several({line, label, effects}, _handlers, groups, request, _env) do
    step = &put_elem(request.(&1), 4, @none)
    groups = for {moment, order, all} <- groups, do: {moment, order, Enum.map(all, step)}
    {:heard, line, label, effects, groups}
  end

  # When a handler gets the message, if not just as it is sent.
  defp handler_mark(false, []), do: ""

  defp handler_mark(possible, received),
    do: SdmapUml.Aspects.mark(if(possible, do: :possible, else: :always), received)

  # The effects of a link to a contract.
  defp asked(%{to: to} = link, env) do
    places = ask(env, {:contract, to})
    at({places, places, {[], [], []}}, SdmapReach.runs(link))
  end

  # The contracts' names (see `SdmapUml.Requests.contract_name/1`).
  defp contract_label(links, env) do
    links
    |> Enum.map(fn l ->
      case ask(env, {:element, l.to}) do
        nil -> @hidden
        contract -> SdmapUml.Requests.contract_name(contract)
      end
    end)
    |> Enum.uniq()
    |> Enum.join(" | ")
  end

  @doc """
  Code that offers a contract, as a flow from another map reaches it:
  `[number, file, key, label, possible]`, with the number of its element,
  the file (`uml/f/<file>.js`) and key of its activity (`nil` if it has
  none), its label as the action of a request names it, and whether it
  is only possible.
  """
  @spec offer(SdmapSdk.Element.t(), boolean(), env()) :: list()
  def offer(code, possible, env) do
    file = ask(env, {:file, code.id})

    [
      ask(env, {:number, code.id}),
      file,
      file && key(code, env),
      handler_label(code, env),
      possible
    ]
  end

  # Code with no class, such as a routine of a database, has only its name.
  defp handler_label(%{type: type, name: name}, _env) when type != "function", do: name

  defp handler_label(h, env) do
    # A label for other maps, with no other class beside it.
    env = Map.put(env, :short, true)

    owner =
      case bean_of(h, env) do
        nil -> simple(owner_key(h, env) || h.key |> String.split("#") |> hd())
        bean -> name_of(bean, env)
      end

    args = if Signature.parameters(h.attributes) == [], do: "()", else: "(…)"
    owner <> "." <> Signature.name(h) <> args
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
  defp called({:apart, step}), do: called(step)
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
    shown = ask(env, {:code, class})
    label = "new " <> class_named(class, env)

    cond do
      (methods = anonymous_methods(class, env, own)) != [] ->
        anonymous(line(n), shown, methods)

      (call = constructor(n, label, env, own)) != nil ->
        call

      shown && ask(env, {:number, shown.id}) != nil ->
        {:create, line(n), label}

      hidden?(class, env) ->
        fold(line(n), @hidden)

      true ->
        fold(line(n), label <> "()")
    end
  end

  defp classify(%{"kind" => "call", "dynamic" => call} = n, env, own) when is_binary(call) do
    if is_binary(n["method"]),
      do: n |> Map.delete("dynamic") |> classify(env, own) |> by_name(),
      else: fold(line(n), "?." <> call <> "()")
  end

  defp classify(%{"kind" => "call", "lambda" => true} = n, env, own) do
    key = text(n["method"])
    body = ask(env, {:code, key})

    if lambda_body?(body),
      do: lambda(line(n), body, env, own),
      else: called(n, key, body, env, own)
  end

  defp classify(%{"kind" => "call"} = n, env, own) do
    key = text(n["method"])
    called(n, key, ask(env, {:code, key}), env, own)
  end

  defp classify(n, _env, _own), do: {:fold, line(n), [], [], [], []}

  defp called(n, key, target, env, own) do
    case ask(env, {:prepares, key}) do
      nil -> plain_call(n, key, target, env, own)
      prepared -> prepare(line(n), call_label(n, key, target, env), prepared)
    end
  end

  # A constructor of the application whose code causes something: a call
  # that opens it, as of any other method.
  defp constructor(%{"method" => key} = n, label, env, own) when is_binary(key) do
    with %SdmapSdk.Element{} = target <- ask(env, {:code, key}),
         effects when effects != @none <- leaving(target, env) do
      helper = helper(target, env, own)

      if intercepted?(target, env),
        do: intercepted(helper, line(n), label, ask(env, {:number, target.id}), target, env),
        else: fold(line(n), label <> "()", [], helper, effects, ending(target, key, helper, env))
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
      for m <- ask(env, {:anonymous, class}),
          helper = helper(m, env, own),
          do: {method_name(m.key) <> "()", helper, leaving(m, env), nil}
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
    {:fold, line, [label], [], callback_steps({label, nil, @none, nil}, methods), []}
  end

  defp plain_call(n, key, target, env, own) do
    case target && accessor(target, env) do
      {dir, field} -> {:object, dir, field}
      _ -> dispatch(n["dispatch"] == true, n, target, key, env, own)
    end
  end

  # A lambda's body is a synthetic method; a method reference names any
  # other method.
  defp lambda_body?(body), do: body != nil and synthetic?(body)

  defp lambda(line, body, env, own) do
    helper = lambda_body(body, env, own)
    ends = if helper == nil, do: lambda_end(body)
    {:lambda, line, helper, leaving(body, env), ends}
  end

  # Why a lambda body of the application does not open.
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
         true <- ask(env, {:requests?}),
         [{_i, links} | _] <-
           body |> placement(env) |> Map.get(:calls) |> Enum.sort() do
      case request(nil, links, env) do
        {:request, _, label, _, _} -> label
        {:dispatch, _, label, _} -> label
        {:heard, _, label, _, _} -> label
      end
    else
      _ -> nil
    end
  end

  defp synthetic?(%SdmapSdk.Element{attributes: attributes}),
    do: "synthetic" in Map.get(attributes, "access", [])

  # An internal step of one call, with why the map ends there, if it does
  # (see `ending/4`).
  defp fold(line, label, reaches \\ [], helper \\ nil, effects \\ @none, ends \\ nil),
    do: {:fold, line, [label], reaches, [{label, helper, effects, ends}], []}

  defp by_name({:fold, line, names, reaches, steps, prepared}) do
    names = Enum.map(names, &(&1 <> " (possible)"))
    steps = Enum.map(steps, fn {label, h, e, x} -> {label <> " (possible)", h, e, x} end)
    {:fold, line, names, reaches, steps, prepared}
  end

  defp by_name(classified), do: classified

  # An internal step of one call that prepares a message: its label is
  # among the step's calls, not among its names.
  defp prepare(line, label, prepared),
    do: {:fold, line, [], [], [{label, nil, @none, nil}], [prepared]}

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
      file = ask(env, {:file, target.id}) -> {:bean, file, target}
      true -> nil
    end
  end

  defp helper(_target, _env, _own), do: nil

  defp helper_of_bean(target, env),
    do: if(not ask(env, {:behaviour?, target.id}), do: target)

  # Why the map ends at a call of code of the application (a class in one
  # of the map's own packages, see `root/1`) that opens nothing and is no
  # boundary: `unresolved` if the method's code is not in the map (such as
  # one declared in a library type, also an inherited one), `no code` if it has no control flow (an
  # abstract or native method), `not opened` if the page has no activity
  # for it. Nil where the call opens, where it is a boundary, and
  # for other calls of libraries and the JDK, where the map ends as
  # expected.
  defp ending(target, key, helper, env) do
    class = owner_key(target, env) || key |> String.split("#", parts: 2) |> hd()

    if helper == nil and own_code?(class, env), do: ending(target, env)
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
    case String.split(class, ".", parts: 3) do
      [_class] -> false
      [package, _class] -> ask(env, {:root?, package})
      [first, second, _rest] -> ask(env, {:root?, first <> "." <> second})
    end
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
      class = ask(env, {:element, parent})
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

    case ask(env, {:field, text(class_key), field}) do
      nil -> {field, nil}
      type -> {field <> " : " <> simple(type), type}
    end
  end

  defp bean_class?(type, env) do
    case type && ask(env, {:code, type}) do
      %{} = class -> class_bean(class, env) != nil
      _ -> false
    end
  end

  defp call(node, target, key, env, own) do
    line = line(node)

    case target && ask(env, {:number, target.id}) do
      nil ->
        helper = helper(target, env, own)

        fold(
          line,
          call_label(node, key, target, env),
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
  defp call(node, target, key, env, own, class) do
    line = line(node)
    bean = class_bean(class, env)
    n = ask(env, {:number, target.id})

    cond do
      bean == nil or bean == own or n == nil ->
        named_call(node, target, key, env, own, class)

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

  defp named_call(node, target, key, env, own, class) do
    name =
      case class_bean(class, env) do
        nil -> dispatched_name(class, env)
        bean -> name_of(bean, env)
      end

    case call(node, target, key, env, own) do
      {:action, l, _label, n, effects} ->
        {:action, l, name <> "." <> target.name, n, effects}

      {:action, l, _label, n, effects, helper} ->
        {:action, l, name <> "." <> target.name, n, effects, helper}

      {:fold, l, [_label], reaches, [{_, helper, effects, ends}], prepared} ->
        label = name <> "." <> (target.name |> String.split("(", parts: 2) |> hd()) <> "()"
        {:fold, l, [label], reaches, [{label, helper, effects, ends}], prepared}

      other ->
        other
    end
  end

  defp class_bean(%SdmapSdk.Element{id: id}, env) do
    case ask(env, {:number, id}) do
      nil -> nil
      n -> ask(env, {:bean, n})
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
    case targets(target, n, env) do
      [] ->
        call(n, target, key, env, own)

      [{class, m}] when class != nil ->
        if class.id == m.parent,
          do: call(n, m, m.key, env, own),
          else: call(n, m, m.key, env, own, class)

      targets ->
        branches = for {class, m} <- targets, do: branch(n, class, m, env, own)
        {:dispatch, line(n), call_label(n, key, target, env), branches}
    end
  end

  defp dispatch(_dispatch?, n, target, key, env, own) do
    case {n, call(n, target, key, env, own)} do
      {%{"indirect" => true}, {:fold, line, names, reaches, [{label, helper, effects, _}], p}} ->
        {:fold, line, names, reaches, [{label, helper, effects, "reflection"}], p}

      {_n, call} ->
        call
    end
  end

  defp targets(target, n, env), do: ask(env, {:targets, target, n, env[:caller], env[:this]})

  # The guard of a branch, its node, and what `calls/5` needs to know.
  defp branch(n, class, m, env, own) do
    runs = if class, do: class.key, else: {:body, m.id}
    {branch_label(class, m, env), branch_node(n, class, m, env, own), runs}
  end

  # A branch of a dispatched call: a call of the method on an object of
  # the class, or the body of a lambda that implements the called method,
  # as a lambda.
  defp branch_node(n, nil, method, env, own), do: lambda(line(n), method, env, own)

  defp branch_node(n, class, method, env, own),
    do: call(n, method, method.key, env, own, class)

  defp branch_label(nil, method, env), do: class_label(method, env)

  # Short also where others share the name: it has one line, and the call
  # that it leads to has the whole name.
  defp branch_label(class, _method, env),
    do: ask(env, {:class_name, class})

  # The name of a method's class, as `SdmapReach.Dispatch.class_name/2` gives
  # it, for a lambda body with where it is.
  defp class_label(method, env) do
    class =
      case {ask(env, {:dispatch?}), ask(env, {:element, method.parent})} do
        {true, %SdmapSdk.Element{type: "unit"} = c} ->
          dispatched_name(c, env)

        _ ->
          class_named(owner_key(method, env) || method.key, env)
      end

    SdmapUml.Sequence.alternative(method, class)
  end

  defp shown_call(target, n, line, env, own) do
    bean = bean_of(target, env)

    cond do
      bean != nil and bean != own ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env)}

      ask(env, {:behaviour?, target.id}) ->
        {:action, line, target.name, n, leaving(target, env)}

      intercepted?(target, env) ->
        class = if bean == nil, do: class_named(owner_key(target, env) || target.key, env) <> "."
        intercepted(helper(target, env, own), line, "#{class}#{target.name}", n, target, env)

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
          call_label(%{}, target.key, target, env),
          [],
          helper,
          leaving(target, env),
          ending(target, target.key, helper, env)
        )
    end
  end

  # A call that something intercepts, or that runs only if intercepting code
  # lets it, is no internal step, also one of a class that is no bean of the
  # map: it is an action, for its frames and its mark.
  defp intercepted?(_target, %{framed: true}), do: true

  defp intercepted?(target, %{caller: caller} = env),
    do: not is_map_key(env, :alone) and ask(env, {:intercepted?, target, caller})

  defp intercepted(nil, line, label, n, target, env),
    do: {:action, line, label, n, leaving(target, env)}

  defp intercepted(helper, line, label, n, target, env),
    do: {:action, line, label, n, leaving(target, env), helper}

  defp bean_of(%{type: "function", parent: parent}, env) when is_binary(parent) do
    case ask(env, {:number, parent}) do
      nil -> nil
      class -> ask(env, {:bean, class})
    end
  end

  defp bean_of(_element, _env), do: nil

  defp name_of(number, env) do
    bean = ask(env, {:element, ask(env, {:id, number})})
    among(bean.name, bean.name, bean.key, env)
  end

  defp class_named(key, env) do
    name = simple(key)
    among(name, name |> String.split(".") |> List.last(), key, env)
  end

  defp dispatched_name(class, env),
    do: among(ask(env, {:class_name, class}), class.name, class.key, env)

  # What a class is called in a label (`shown`). If others of the map share
  # its `name` (`namesakes`), its key goes with it until the activity is
  # complete: `told_apart/1` then gives it the name that it needs there.
  defp among(shown, name, key, env) do
    if not is_map_key(env, :short) and ask(env, {:namesake?, name}),
      do: Enum.join([shown, shown, key, ""], @mark),
      else: shown
  end

  @doc """
  The text of an activity as JSON with its classes called by their short
  names, those that share one in this activity by their whole names.
  """
  @spec told_apart(String.t()) :: String.t()
  def told_apart(json) do
    case String.split(json, @written_mark) do
      [_] ->
        json

      parts ->
        parts = class_names(parts, [])
        classes = for {_text, name, key} <- parts, uniq: true, do: [name, key]
        called = SdmapUml.Names.naming(classes, & &1)

        parts
        |> Enum.map(fn
          {text, name, key} -> [text, called.([name, key])]
          text -> text
        end)
        |> IO.iodata_to_binary()
    end
  end

  @doc "Whether a text as JSON has classes whose names `told_apart/1` gives them."
  @spec names_classes?(String.t()) :: boolean()
  def names_classes?(json), do: String.contains?(json, @written_mark)

  # The texts before a class name with that name and the key of the class. A
  # mark that stands in the code itself stays as it is.
  defp class_names([rest], found), do: Enum.reverse(found, [rest])

  defp class_names([text, name, key | [_ | _] = rest] = parts, found) do
    if name != "" and String.ends_with?(text, name) do
      text = binary_part(text, 0, byte_size(text) - byte_size(name))
      class_names(rest, [{text, name, key} | found])
    else
      class_names(tl(parts), [[text, @written_mark] | found])
    end
  end

  defp class_names([text | rest], found), do: class_names(rest, [[text, @written_mark] | found])

  # "Class.method()" of the call `node` of a method that the map does not
  # show, "new Class()" of a constructor.
  defp call_label(node, key, target, env) do
    {class, method} =
      case String.split(key, "#", parts: 2) do
        [c, m] -> {c, m |> String.split("(", parts: 2) |> hd()}
        [c] -> {c, ""}
      end

    class = owner_key(target, env) || class

    cond do
      target == nil and hidden?(class, env) -> @hidden
      constructor?(node, target) -> "new " <> class_named(class, env) <> "()"
      method == "" -> class_named(class, env)
      true -> class_named(class, env) <> "." <> method <> "()"
    end
  end

  defp constructor?(node, target),
    do:
      node["constructor"] == true or
        (target != nil and target.attributes["kind"] == "constructor")

  defp owner_key(%{parent: parent}, env) when is_binary(parent) do
    case ask(env, {:element, parent}) do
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
    class != "" and not ask(env, {:code?, class}) and
      ask(env, {:root?, root(class)})
  end

  @doc false
  @spec root(String.t()) :: String.t()
  def root(key), do: key |> String.split(".") |> Enum.take(2) |> Enum.join(".")

  # The method name of a key `class#name(descriptor)`.
  defp method_name(key) do
    case String.split(key, "#", parts: 2) do
      [_class, method] -> method |> String.split("(", parts: 2) |> hd()
      _ -> ""
    end
  end

  # The simple name of a class: "java.util.Map$Entry" is "Map.Entry".
  defp simple(name), do: name |> text() |> ClassName.short()

  @doc """
  The calls of a method (see `calls/8` in `SdmapWebmap.Uml`) with the
  targets of dispatched calls, what runs in parallel and the calls of
  intercepted steps in their place; with `sure?` without the targets where
  a call has several.
  """
  @spec flat_calls([list()], boolean()) :: [list()]
  def flat_calls(calls, sure? \\ false),
    do:
      Enum.flat_map(calls, fn
        ["alt", _name, [_, _ | _] | _guards] when sure? ->
          []

        ["alt", _name, targets | _guards] ->
          Enum.reject(targets, &is_nil/1)

        ["frame", _name, parts] ->
          Enum.flat_map(parts, fn [_, calls] -> flat_calls(calls, sure?) end)

        ["step", _place, _text, calls, _mark] ->
          flat_calls(calls, sure?)

        ["transaction", _scope, calls] ->
          flat_calls(calls, sure?)

        call ->
          [call]
      end)

  # The beans and resources that a helper of bean `own` reaches: the beans
  # other than `own` that it and the helpers it calls call, and the
  # resources they link to, by name; those only behind a call with several
  # targets are possible.
  defp reached(id, env, own) do
    [sure, all] =
      for sure? <- [true, false],
          do: [id] |> follow({env, own, sure?}, MapSet.new([id]), []) |> MapSet.new()

    all
    |> Enum.sort()
    |> Enum.map(&if(&1 in sure or &1 == @more_helpers, do: &1, else: &1 <> " (possible)"))
  end

  defp follow([], _scope, _seen, acc), do: Enum.concat(acc)

  defp follow(ids, {env, own, sure?} = scope, seen, acc) do
    found =
      for id <- ids, {n, bean} <- ask(env, {:calls, id, sure?}) do
        if bean == own, do: {:next, ask(env, {:id, n})}, else: {:name, name_of(bean, env)}
      end

    next =
      for {:next, id} <- found,
          not MapSet.member?(seen, id),
          not ask(env, {:behaviour?, id}),
          uniq: true,
          do: id

    names = for({:name, name} <- found, do: name) ++ resources(ids, env)
    seen = Enum.into(next, seen)

    if MapSet.size(seen) > @max_helpers,
      do: Enum.concat([[@more_helpers], names | acc]),
      else: follow(next, scope, seen, [names | acc])
  end

  defp resources(ids, env), do: Enum.flat_map(ids, &ask(env, {:resources, &1}))

  @doc """
  The names of the resources that each element refers to, of the elements that
  refer to any, by number: `links` are the links of each element, by number, and
  `element` gives the element with a number.
  """
  @spec resources_of(%{non_neg_integer() => list()}, (non_neg_integer() -> map())) ::
          %{non_neg_integer() => [String.t()]}
  def resources_of(links, element) do
    for {n, links} <- links,
        names =
          for(
            ["out", other | _] <- links,
            %{type: type, name: name} = element.(other),
            type in @resource_types,
            do: name
          ),
        names != [],
        into: %{},
        do: {n, names}
  end

  # ---- Pipelines ----

  # Replaces each chain of operators (the steps `chain` of the
  # specification) by one node at its first node, in several parts where a
  # call among the arguments has a node of its own (see
  # `Pipeline.parts/2`). The other nodes become returns, which `detach/1`
  # takes out of the flow, and the fields they read inputs of the block.
  # An outer chain stands for the ones in its arguments.
  defp pipelines(nodes, ins, raw_nodes, attributes, env, own) do
    raw = List.to_tuple(raw_nodes)

    drawn? =
      &(elem(raw, &1)["lambda"] != true and elem(nodes[&1], 0) in @steps)

    parts =
      for chain <-
            attributes
            |> steps("chain")
            |> Enum.reverse()
            |> Enum.sort_by(&(-length(&1["nodes"]))),
          part <- Pipeline.parts(chain, drawn?),
          do: part

    {nodes, ins, _drawn} =
      Enum.reduce(parts, {nodes, ins, []}, fn %{"nodes" => all} = part, {nodes, ins, drawn} ->
        if drawn -- all == drawn do
          ins = read_inputs(part, raw, nodes, ins)
          {nodes, ins} = put_block(pipeline_node(part, raw, env, own), all, nodes, ins)
          {nodes, ins, all ++ drawn}
        else
          {nodes, ins, drawn}
        end
      end)

    {nodes, ins}
  end

  # ---- Creating objects ----

  # Replaces each part of the flow that creates an object (the steps
  # `creation` of the specification) by one `creation` node at its first
  # node: a step per attribute, holding the calls that compute its value as
  # the nodes they are anywhere else, so that they open the same way. The
  # other nodes become returns, and their inputs those of the block. An
  # outer step stands for the ones in it, unless it cannot be drawn.
  defp creations(nodes, ins, raw_nodes, attributes, env, own) do
    names = Map.get(attributes, "parameter_names", [])
    raw = List.to_tuple(raw_nodes)

    attributes
    |> steps("creation")
    |> Enum.reverse()
    |> Enum.sort_by(&(-length(&1["nodes"])))
    |> Enum.reduce({nodes, ins, []}, fn step, {nodes, ins, drawn} ->
      with [] <- drawn -- (drawn -- step["nodes"]),
           node when node != nil <- creation_node(step, nodes, raw, names, env, own) do
        ins = read_inputs(step, raw, nodes, ins)
        {nodes, ins} = put_block(node, step["nodes"], nodes, ins)
        {nodes, ins, step["nodes"] ++ drawn}
      else
        _ -> {nodes, ins, drawn}
      end
    end)
    |> then(fn {nodes, ins, _drawn} -> {nodes, ins} end)
  end

  # A field that a block reads is an input of it, unless it is the value of
  # an attribute, which names it.
  defp read_inputs(step, raw, nodes, ins) do
    given =
      for %{"node" => i, "argument" => k} <- all_parts(Map.get(step, "parts", [])),
          %{"field" => field} <- [raw |> elem(i) |> Map.get("from", []) |> Enum.at(k)],
          do: field

    for i <- step["nodes"],
        {:object, :in, text} <- [nodes[i]],
        %{"kind" => "read", "field" => field} <- [elem(raw, i)],
        field not in given,
        reduce: ins do
      ins -> Map.update(ins, i, [text], &(&1 ++ [text]))
    end
  end

  defp all_parts(parts),
    do: parts ++ for(%{"branches" => bs} <- parts, b <- bs, part <- b["parts"], do: part)

  # The block at its first node, the others returns, their inputs its.
  defp put_block(node, [first | rest] = all, nodes, ins) do
    moved = Enum.flat_map(all, &Map.get(ins, &1, []))
    nodes = nodes |> Map.put(first, node) |> skipped(rest)
    ins = Map.drop(ins, all)
    {nodes, if(moved == [], do: ins, else: Map.put(ins, first, moved))}
  end

  defp creation_node(%{"nodes" => all, "parts" => parts} = step, nodes, raw, names, env, own) do
    shared = for(%{"call" => i} <- parts, do: i) |> Enum.with_index() |> Map.new()
    ctx = %{nodes: nodes, raw: raw, names: names, env: env, own: own, shared: shared}
    heads = for %{"head" => d} <- parts, do: d
    taken? = Enum.any?(all -- heads, &(elem(nodes[&1], 0) in [:pipeline, :request, :loop]))
    parts = creation_parts(parts, ctx)

    if not taken? and Enum.all?(creation_children(parts), &(&1 != nil)) do
      line = Enum.find_value(all, &line(elem(raw, &1)))
      title = {step["type"] && simple(step["type"]), step["result"] && simple(step["result"])}
      {:creation, line, title, step["copy"] == true, parts}
    end
  end

  defp creation_parts(parts, ctx) do
    Enum.map(parts, fn
      %{"head" => d, "node" => i, "name" => name, "body" => items} ->
        {:loop, {name, "+="}, loop_header(elem(ctx.raw, d)["for_each"]),
         Enum.map(items, fn
           %{"call" => c} -> {:call, creation_child(c, ctx)}
           %{"decision" => t} = test -> {:test, condition(t, ctx), test["on"], test["back"]}
         end) ++ adder(i, ctx)}

      %{"node" => i, "name" => name} = set ->
        calls = Map.get(set, "calls", [])
        children = Enum.map(calls, &creation_child(&1, ctx))
        op = if set["adds"], do: "+=", else: "←"
        tail = if d = set["chosen_by"], do: (condition(d, ctx) || "…") <> " ? … : …"
        {value, computed} = creation_argument(elem(ctx.raw, i), set["argument"], calls, ctx)
        {:step, {name, op}, value, children, tail, creation_uses(calls, ctx) ++ computed}

      %{"call" => i} ->
        {:call, creation_child(i, ctx)}

      %{"decision" => d, "branches" => branches} ->
        {:guard, condition(d, ctx),
         for(%{"guard" => g, "parts" => ps} <- branches, do: {g, creation_parts(ps, ctx)})}
    end)
  end

  defp condition(d, ctx), do: elem(ctx.raw, d)["condition"]

  defp creation_argument(_node, nil, _calls, _ctx), do: {nil, []}

  defp creation_argument(node, k, calls, ctx) do
    value = node |> Map.get("from", []) |> List.wrap() |> Enum.at(k)
    {creation_value(value, calls, ctx), creation_computed(value, ctx)}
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
            ask(ctx.env, {:code, n["method"]}),
            n["method"],
            ctx.env,
            ctx.own
          )

        # A lambda that `callbacks/4` hung on the setter that gets it.
        {:skip} when is_map_key(n, "lambda") ->
          classify(n, ctx.env, ctx.own)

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
    for j <- refs(value), k = ctx.shared[j], k != nil, uniq: true, do: [-1, k]
  end

  # The nodes whose results a value is made of.
  defp refs(%{"node" => j}), do: [j]
  defp refs(%{"of" => value}), do: refs(value)
  defp refs(%{"computed" => values}), do: Enum.flat_map(values, &refs/1)
  defp refs(%{"one_of" => values}), do: Enum.flat_map(values, &refs/1)
  defp refs(_value), do: []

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

  # The head of a loop over elements (a decision with `for_each`, see the
  # specification) is one `loop` node, "↻ for each Item i in items": the
  # other nodes of its step `iteration`, which only walk the elements,
  # leave the flow.
  # Its edges say "done" where the loop ends and nothing into the body.
  defp loops(nodes, raw_nodes, attributes) do
    heads =
      for {%{"kind" => "decision", "for_each" => %{} = each} = d, i} <- Enum.with_index(raw_nodes),
          into: %{},
          do: {i, {:loop, line(d), loop_header(each)}}

    walk = for step <- steps(attributes, "iteration"), i <- step["nodes"], do: i
    nodes |> skipped(walk) |> Map.merge(heads)
  end

  # What a layer needs to run and the source does not say (the steps
  # `mechanics` of the specification) leaves the flow.
  defp mechanics(nodes, attributes),
    do: skipped(nodes, for(step <- steps(attributes, "mechanics"), i <- step["nodes"], do: i))

  defp steps(attributes, kind),
    do: for(%{"kind" => ^kind} = step <- Map.get(attributes, "steps", []), do: step)

  defp skipped(nodes, numbers), do: Enum.reduce(numbers, nodes, &Map.put(&2, &1, {:skip}))

  # "↻ for each Item i in items", leaving out what the code does not name.
  defp loop_header(each) do
    element = if each["element"], do: each["element"] |> simple_type() |> ClassName.dotted()

    ["↻ for each", element || "element", each["variable"], each["over"] && "in " <> each["over"]]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp loop_guard({:loop, _, _}, "true"), do: nil
  defp loop_guard({:loop, _, _}, "false"), do: "done"
  defp loop_guard(_node, guard), do: guard

  # ---- Callbacks ----

  # A lambda that the method itself calls (`r.run()`, see
  # `SdmapUml.Lambdas.calls/1`) stands at the call, by its line, and leaves
  # the place where the code makes it. One that nothing is known to run
  # (`kept`) and that no step of a call gets is a step marked as possible;
  # one that nothing can run is a step that opens nothing.
  defp called_lambdas(nodes, raw_nodes, env, own) do
    calls = SdmapUml.Lambdas.calls(raw_nodes)
    got = calls |> Map.values() |> List.flatten()
    raw = List.to_tuple(raw_nodes)

    called =
      for {j, [i]} <- calls,
          lambda = elem(raw, i),
          elem(raw, j)["method"] == lambda["method"],
          lambda_body?(ask(env, {:code, lambda["method"]})),
          into: nodes do
        {j, step(line(elem(raw, j)), chip(lambda, env, own))}
      end

    receivers = SdmapUml.Lambdas.receivers(raw_nodes)

    for {%{"kept" => true} = n, i} <- Enum.with_index(raw_nodes),
        nodes[i] != {:skip} and not match?({:fold, _, _, _, [_], []}, nodes[receivers[i]]),
        into: called do
      {i, step(line(n), made_chip(n, env, own))}
    end
    |> skipped(got)
  end

  defp step(line, {label, _, _, _} = step), do: {:fold, line, [label], [], [step], []}

  # A lambda by whether it runs. Nothing can run one that the method only
  # keeps and has no link to.
  defp made_chip(%{"kept" => true} = n, env, own) do
    {text, _helper, _effects, _ends} = chip = chip(n, env, own)
    if never?(n, env), do: {text, nil, @none, nil}, else: possible(chip)
  end

  defp made_chip(n, env, own), do: chip(n, env, own)

  defp never?(%{"kept" => true, "method" => key}, %{caller: caller} = env) do
    code = ask(env, {:code, key})
    code != nil and not ask(env, {:handed?, caller.id, code.id})
  end

  defp never?(_node, _env), do: false

  defp possible({text, helper, effects, ends}),
    do: {text <> " (possible)", helper, at(effects, :possible), ends}

  # A lambda or method reference passed to a call the map does not show
  # (`tx.execute(λ)`, `retry(λ)`, `future.thenApply(repo::save)`, see
  # `SdmapUml.Lambdas.receivers/1`) becomes a chip on that call, so that
  # it stands where it runs, not before: the call's internal step opens
  # the lambda's body or the method a reference names, as a step of its
  # own after the call where the call opens something itself or gets
  # several. The lambda node leaves the flow. A lambda whose body makes a
  # request stays a node, named after the request, and so does a dispatched
  # reference with several targets.
  defp callbacks(nodes, raw_nodes, env, own) do
    raw = List.to_tuple(raw_nodes)

    {attach, stay} =
      raw_nodes
      |> SdmapUml.Lambdas.receivers()
      |> Enum.split_with(fn {i, _j} -> attachable?(nodes[i], env) end)

    attach
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.sort()
    |> Enum.reduce(nodes, fn {j, lambdas}, nodes -> attach(nodes, j, lambdas, raw, env, own) end)
    |> after_receivers(for {i, j} <- stay, next_to?(i, j, nodes, raw), do: {i, j})
  end

  defp attach(nodes, j, lambdas, raw, env, own) do
    case nodes[j] do
      {:fold, line, _calls, reaches, [{label, helper, effects, ends}], []} ->
        made = lambdas |> Enum.sort() |> Enum.map(&elem(raw, &1))
        label = callback_label(label, Enum.map(made, &elem(chip(&1, env, own), 0)))
        chips = Enum.map(made, &made_chip(&1, env, own))

        steps = callback_steps({label, helper, effects, ends}, chips)

        nodes
        |> skipped(lambdas)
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
          for key <- keys, target = ask(env, {:code, key}), target != nil do
            handed_chip(key, raw_nodes, env, own)
          end

        Map.put(nodes, j, {:fold, line, names, reaches, steps ++ chips, prepared})
    end
  end

  # Where the method goes on to what it intercepts (a step `proceed`), it
  # runs one of these methods: each a step behind the call that opens it.
  defp proceeding(nodes, attributes, %{caller: caller} = env, own) do
    {methods, count} =
      if ask(env, {:aspects?}), do: ask(env, {:goes_on_to, caller.id}), else: {[], 0}

    # What intercepts the method has run already where the call goes on.
    env = Map.put(env, :alone, true)

    chips = for id <- methods, do: chip(%{"method" => ask(env, {:element, id}).key}, env, own)
    chips = if count > 1, do: Enum.map(chips, &possible/1), else: chips

    to =
      case chips do
        [] -> ""
        [{label, _, _, _}] when count == 1 -> " → " <> label
        _ -> " → #{count} methods"
      end

    more = count - length(chips)
    more = if more > 0, do: [{"… #{more} more methods", nil, @none, nil}], else: []

    for step <- steps(attributes, "proceed"),
        i <- step["nodes"],
        {:fold, line, names, reaches, steps, prepared} <- [nodes[i]],
        reduce: nodes,
        do: (nodes ->
               Map.put(
                 nodes,
                 i,
                 {:fold, line, Enum.map(names, &(&1 <> to)), reaches, steps ++ chips ++ more,
                  prepared}
               ))
  end

  # One of several lambdas of the method that the call may run (without
  # `kept`) counts like a branch of the code.
  defp handed_chip(key, raw_nodes, env, own) do
    made = Enum.find(raw_nodes, &(&1["lambda"] == true and &1["method"] == key))
    chip = chip(made || %{"method" => key}, env, own)
    if made != nil and made["kept"] != true, do: chip, else: possible(chip)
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

  # Whether only reads, other lambdas and nodes that left the flow stand
  # between lambda `i` and the call `j` that gets it.
  defp next_to?(i, j, nodes, raw) do
    Enum.all?((i + 1)..(j - 1)//1, fn k ->
      nodes[k] == {:skip} or match?(%{"kind" => "read"}, elem(raw, k)) or
        elem(raw, k)["lambda"] == true
    end)
  end

  # A lambda as `{"λ:12", body, effects, ends}`, a method reference as
  # `{"ItemRepository::save", method, effects, ends}` (or as its language
  # writes it, the node's `text`: `&Repo.save/1`), each with what opens
  # and why the map ends there, if it does.
  defp chip(%{"method" => key} = n, env, own) do
    target = ask(env, {:code, key})

    if lambda_body?(target) do
      {:lambda, line, helper, effects, ends} = lambda(line(n), target, env, own)
      {"λ" <> if(line, do: ":#{line}", else: ""), helper, effects, ends}
    else
      %{helper: helper, effects: effects, ends: ends} = reference(n, key, target, env, own)
      {n["text"] || reference_text(key, env), helper, effects, ends}
    end
  end

  defp reference_text(key, env) do
    [class, _function] = String.split(key, "#", parts: 2)
    class_named(class, env) <> "::" <> method_name(key)
  end

  # One step where the call opens nothing itself and gets one lambda,
  # else the call and then a step for each lambda.
  # A lambda that is only possible stays apart.
  defp callback_steps({label, nil, known, nil} = step, [{text, helper, effects, ends} = chip]) do
    if String.ends_with?(text, " (possible)"),
      do: [step, chip],
      else: [{label, helper, both(known, effects), ends}]
  end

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
    line = Enum.find_value(chain["nodes"], &line(elem(raw, &1)))
    type = shown_type(chain["type"])
    steps = Enum.map(chain["operators"], &pipeline_step(&1, raw, env, own))
    header = Pipeline.header(chain, type)

    # A publisher in another thread still hands on one element after the other.
    several? =
      not Map.get(chain, "later", false) and
        Enum.any?(chain["operators"], &(elem(raw, &1["node"])["parallel"] == true))

    header = if several?, do: Parallel.several(header), else: header

    {:pipeline, line, header, Pipeline.data(chain, type), steps}
  end

  defp pipeline_step(%{"node" => i} = operator, raw, env, own) do
    node = elem(raw, i)
    nodes = operator |> Map.get("nodes", []) |> Enum.map(&elem(raw, &1))

    {nodes, parts} =
      nodes
      |> Enum.map(&{&1, pipeline_arg(&1, operator["fails"] == true, env, own)})
      |> Kernel.++(handed_parts(node, nodes, Tuple.to_list(raw), env, own))
      |> Enum.unzip()

    # A step opens a function it is given rather than a call before it.
    opens =
      for {n, %{helper: h, ends: e} = p} <- Enum.zip(nodes, parts),
          h || e,
          do: {n["lambda"] != true, p}

    {_call?, opened} = Enum.min_by(opens, &elem(&1, 0), fn -> {false, %{}} end)
    type = shown_type(operator["type"])

    # A constant that the label names needs no chip.
    constants =
      if operator["limit"] || operator["error"],
        do: [],
        else: node |> Map.get("arguments", []) |> Enum.reject(&is_nil/1)

    %{
      label: Pipeline.label(operator) || method_name(text(node["method"])),
      chips: for(c <- constants, do: {"const", c}) ++ for(%{chip: c} <- parts, c != nil, do: c),
      note: parts |> Enum.map(& &1[:note]) |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join("; "),
      style: Pipeline.style(operator),
      helper: opened[:helper],
      ends: opened[:ends],
      effects: step_effects(parts),
      receive: receive_text(operator["receives"], type),
      out: Pipeline.data(operator, type)
    }
  end

  # The code that the call of a step may run beyond what it gets, such as
  # what the list of `tasks.forEach(Runnable::run)` keeps (the node's
  # `handed`): named as possible like behind any other call, at most three. A
  # single one opens.
  defp handed_parts(node, given, raw_nodes, env, own) do
    chips =
      for key <- node["handed"] || [],
          ask(env, {:code?, key}),
          not Enum.any?(given, &(&1["method"] == key)),
          do: handed_chip(key, raw_nodes, env, own)

    single? = match?([_], chips)

    for {{text, helper, effects, ends}, i} <- Enum.with_index(chips) do
      note = Enum.at([text, text, text, "…"], i)

      {%{},
       %{
         note: note,
         helper: if(single?, do: helper),
         effects: effects,
         ends: if(single?, do: ends)
       }}
    end
  end

  # What a step that calls and waits receives.
  defp receive_text(nil, _type), do: nil

  defp receive_text(count, type),
    do:
      "receive " <>
        if(count == "many", do: Pipeline.data(%{"elements" => count}, type), else: type)

  defp step_effects(parts) do
    Enum.reduce(parts, @none, &both(&2, Map.get(&1, :effects, @none)))
  end

  # What an argument of a step shows: a lambda its line and what its body
  # calls, a method reference or a call of the application the method, a
  # creation the class.
  defp pipeline_arg(%{"kind" => "call", "method" => key} = n, _error?, env, own)
       when is_binary(key) do
    body = ask(env, {:code, key})

    cond do
      never?(n, env) ->
        {label, helper, effects, ends} = made_chip(n, env, own)
        %{chip: {"lam", label}, note: "", helper: helper, ends: ends, effects: effects}

      n["lambda"] == true and lambda_body?(body) ->
        {:lambda, line, helper, effects, ends} = lambda(line(n), body, env, own)

        %{
          chip: {"lam", "λ" <> if(line, do: ":#{line}", else: "")},
          note: body_note(n, helper, body, env),
          helper: helper,
          ends: ends,
          effects: effects
        }

      n["lambda"] == true or body != nil ->
        n |> reference(key, body, env, own) |> Map.put(:chip, {"ref", method_name(key) <> "()"})

      true ->
        %{}
    end
  end

  defp pipeline_arg(%{"kind" => "create", "class" => class}, error?, env, _own),
    do: %{chip: {if(error?, do: "err", else: "ref"), class_named(class, env)}}

  defp pipeline_arg(_node, _error?, _env, _own), do: %{}

  # Where the request of a lambda goes says more than the call that makes it.
  defp body_note(n, helper, body, env) do
    calls = lambda_request(helper, env) || body_calls(body, env)
    if n["kept"], do: "#{calls} (possible)", else: calls
  end

  # What a reference to a method opens and causes. A dispatched one stands
  # for the methods that may run (see `targets/3`): a single one opens,
  # several are named and give their effects together.
  defp reference(n, key, body, env, own) do
    case n["dispatch"] == true and body != nil and targets(body, n, env) do
      [{_class, m}] ->
        reference(%{}, m.key, m, env, own)

      [_, _ | _] = targets ->
        effects = for {_class, m} <- targets, do: leaving(m, env)
        names = Enum.map_join(targets, ", ", fn {class, m} -> branch_label(class, m, env) end)
        %{note: names, helper: nil, ends: nil, effects: either(effects)}

      _ ->
        helper = helper(body, env, own)

        %{
          note: ref_note(body, env, own) || body_calls(body, env),
          helper: helper,
          ends: if(n["indirect"], do: "reflection", else: ending(body, key, helper, env)),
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
    |> Enum.filter(
      &(&1["kind"] == "call" and &1["lambda"] != true and is_binary(&1["method"]) and
          own_code?(&1["method"] |> String.split("#") |> hd(), env))
    )
    |> Enum.map(&call_label(&1, &1["method"], ask(env, {:code, &1["method"]}), env))
    |> Enum.uniq()
    |> Enum.take(3)
    |> Enum.join(", ")
  end

  defp body_calls(_body, _env), do: nil

  # A type of the map with every class in it by its simple name.
  defp shown_type(nil), do: nil
  defp shown_type(type), do: ClassName.short(type)

  defp simple_type(nil), do: nil

  defp simple_type(t) do
    case String.split(t, "<", parts: 2) do
      [base, rest] -> simple(base) <> "<" <> rest
      [base] -> simple(base)
    end
  end

  # ---- Requests behind a call ----

  # Puts what stands behind a call (see `SdmapUml.Requests`) into a node of
  # its own after it, in every region that the call is in.
  defp behind(nodes, edges, flow, requests, _env) when requests == %{}, do: {nodes, edges, flow}

  defp behind(nodes, edges, flow, requests, env) do
    lines = Enum.map(flow["nodes"], &line/1) |> List.to_tuple()

    added =
      for {{i, links}, j} <-
            requests
            |> Map.take(Map.keys(nodes))
            |> Enum.sort()
            |> Enum.with_index(first_free(nodes)),
          into: %{},
          do: {i, {j, request(elem(lines, i), links, env)}}

    edges =
      Enum.map(edges, fn {f, t, g} -> {after_call(added, f), t, g} end) ++
        for {i, {j, _}} <- Enum.sort(added), do: {i, j, nil}

    regions =
      for region <- Map.get(flow, "regions", []) do
        inside = for i <- region["nodes"], {j, _} <- [added[i]], do: j
        %{region | "nodes" => region["nodes"] ++ inside}
      end

    {Map.merge(nodes, Map.new(added, &elem(&1, 1))), edges, Map.put(flow, "regions", regions)}
  end

  defp after_call(added, i), do: with({j, _node} <- added[i], do: j) || i

  defp first_free(nodes), do: (nodes |> Map.keys() |> Enum.max()) + 1

  # ---- Listeners ----

  # Turns each event that several listeners get into what they do: one step after another
  # where that is their order, else a fork with a way for each. The method goes on once
  # those are done that run as it sends the event; the ways of the others end.
  defp heard(nodes, edges, flow) do
    case Enum.filter(nodes, fn {_i, n} -> elem(n, 0) == :heard end) do
      [] -> {nodes, edges, flow}
      events -> events |> Enum.sort() |> heard(nodes, edges, flow)
    end
  end

  defp heard(events, nodes, edges, flow) do
    {found, _free} =
      Enum.map_reduce(events, first_free(nodes), fn {i, node}, free ->
        {steps, ways, last} = at_listeners(node, i, free)
        {{i, steps, ways, last}, free + map_size(steps) - 1}
      end)

    last = Map.new(found, fn {i, _steps, _ways, last} -> {i, last} end)
    added = Map.new(found, fn {i, steps, _ways, _last} -> {i, Map.keys(steps) -- [i]} end)
    edges = for {f, t, g} <- edges, do: {Map.get(last, f, f), t, g}

    {Enum.reduce(found, nodes, fn {_i, steps, _ways, _last}, all -> Map.merge(all, steps) end),
     Enum.concat([edges | Enum.map(found, &elem(&1, 2))]), with_added(flow, added)}
  end

  # The steps in every region that the step is in for which they stand.
  defp with_added(%{"regions" => regions} = flow, added) when is_list(regions) do
    regions =
      for region <- regions do
        case region do
          %{"nodes" => nodes} when is_list(nodes) ->
            %{region | "nodes" => nodes ++ Enum.flat_map(nodes, &Map.get(added, &1, []))}

          _ ->
            region
        end
      end

    %{flow | "regions" => regions}
  end

  defp with_added(flow, _added), do: flow

  # The steps of one by their numbers, the edges between them, and the last one.
  defp at_listeners({:heard, _line, _label, effects, [{:now, :fixed, [first | rest]}]}, i, free) do
    first = put_elem(first, 4, effects)
    steps = Enum.with_index(rest, free)
    last = if rest == [], do: i, else: free + length(rest) - 1
    {Map.new([{first, i} | steps], &swap/1), in_a_row([i | Enum.map(steps, &elem(&1, 1))]), last}
  end

  defp at_listeners({:heard, line, label, effects, groups}, i, free) do
    sent = %{i => {:request, line, label, nil, effects}, free => {:fork}}

    {ways, next} =
      Enum.flat_map_reduce(groups, free + 1, fn {moment, order, requests}, next ->
        ways = if order == :fixed, do: [requests], else: Enum.map(requests, &[&1])

        Enum.map_reduce(ways, next, fn way, next ->
          {{moment == :now, Enum.with_index(way, next)}, next + length(way)}
        end)
      end)

    steps = for {_now?, way} <- ways, step <- way, into: sent, do: swap(step)
    numbers = for {now?, way} <- ways, do: {now?, [free | Enum.map(way, &elem(&1, 1))]}
    {now, later} = Enum.split_with(numbers, &elem(&1, 0))

    ends = for {{_, way}, k} <- Enum.with_index(later, next), do: {way ++ [k], k}
    steps = for {_way, k} <- ends, into: steps, do: {k, {:flow_final}}
    edges = [{i, free, nil} | Enum.flat_map(ends, &in_a_row(elem(&1, 0)))]
    next = next + length(ends)

    case now do
      [] ->
        {steps, edges, free}

      [{_, way}] ->
        {steps, edges ++ in_a_row(way), List.last(way)}

      ways ->
        joined = Enum.flat_map(ways, fn {_, way} -> in_a_row(way ++ [next]) end)
        {Map.put(steps, next, {:join, nil, nil, nil}), edges ++ joined, next}
    end
  end

  defp swap({step, i}), do: {i, step}

  defp in_a_row(numbers),
    do: for([a, b] <- Enum.chunk_every(numbers, 2, 1, :discard), do: {a, b, nil})

  # ---- Dispatch ----

  # Turns each dispatched call into a decision with one branch per method
  # it may reach, joined by a merge after them: new nodes after the last
  # one, the edges out of the call leaving the merge, and the new nodes in
  # every region the call is in.
  defp branch(nodes, edges, flow) do
    calls = nodes |> Enum.filter(fn {_i, n} -> elem(n, 0) == :dispatch end) |> Enum.sort()
    branched(calls, nodes, edges, flow)
  end

  defp branched([], nodes, edges, flow), do: {nodes, edges, flow, %{}}

  defp branched(calls, nodes, edges, flow) do
    {calls, _free} =
      Enum.map_reduce(calls, first_free(nodes), fn {i, {:dispatch, line, label, branches}},
                                                   first ->
        merge = first + length(branches)
        {{i, {:decision, line, label}, Enum.with_index(branches, first), merge}, merge + 1}
      end)

    branches = for {_i, _decision, branches, _merge} <- calls, branch <- branches, do: branch
    own = for {i, decision, _, merge} <- calls, new <- [{i, decision}, {merge, {:merge}}], do: new
    nodes = Enum.into(own ++ for({{_, n, _}, j} <- branches, do: {j, n}), nodes)
    merges = for {i, _, _, merge} <- calls, into: %{}, do: {i, merge}

    added =
      for {i, _, branches, merge} <- calls,
          {{guard, _, _}, j} <- branches,
          edge <- [{i, j, guard}, {j, merge, nil}],
          do: edge

    edges = for({from, to, g} <- edges, do: {Map.get(merges, from, from), to, g}) ++ added

    within =
      for {i, _, branches, merge} <- calls,
          into: %{},
          do: {i, Enum.map(branches, &elem(&1, 1)) ++ [merge]}

    objects = for {{_, _, key}, j} <- branches, into: %{}, do: {j, key}
    {nodes, edges, Map.update(flow, "regions", [], &in_regions(&1, within)), objects}
  end

  defp in_regions(regions, added) when is_list(regions),
    do: Enum.map(regions, &in_region(&1, added))

  defp in_regions(regions, _added), do: regions

  defp in_region(%{"nodes" => nodes} = region, added) when is_list(nodes) do
    new = nodes |> Enum.uniq() |> Enum.sort() |> Enum.flat_map(&Map.get(added, &1, []))
    %{region | "nodes" => nodes ++ new}
  end

  defp in_region(region, _added), do: region

  # ---- Object nodes and returns ----

  # Takes object nodes and returns out of the control flow: an object node
  # becomes an input of the node after it or an output of the node before
  # it, if there is one, and a return passes its edge on to what follows.
  defp detach(graph) do
    removable =
      graph.nodes |> Enum.filter(&(elem(elem(&1, 1), 0) in [:object, :skip])) |> Enum.sort()

    {ins, outs} = {objects(removable, :in), objects(removable, :out)}
    to = Map.merge(belongs(graph, Map.keys(ins), :succ), belongs(graph, Map.keys(outs), :pred))

    # An object node without a node to belong to stays one of its own.
    gone = for {i, n} <- removable, elem(n, 0) == :skip or to[i] != nil, do: i

    %{
      graph
      | ins: append(graph.ins, ins, to),
        outs: append(graph.outs, outs, to),
        attached: for({i, j} <- to, j != nil, into: graph.attached, do: {i, j}),
        nodes: Map.drop(graph.nodes, gone),
        edges: bypassed(graph.edges, gone)
    }
  end

  defp objects(nodes, dir), do: for({i, {:object, ^dir, text}} <- nodes, into: %{}, do: {i, text})

  # The texts of each node, then those of the object nodes that belong to it.
  defp append(texts, objects, to) do
    objects
    |> Enum.sort()
    |> Enum.filter(fn {i, _} -> to[i] end)
    |> Enum.group_by(fn {i, _} -> to[i] end, &elem(&1, 1))
    |> Map.merge(texts, fn _to, new, old -> old ++ new end)
  end

  # The node that each of these object nodes belongs to: the only one after
  # (or before) it, past other object nodes and returns, if it can take data.
  defp belongs(_graph, [], _dir), do: %{}

  defp belongs(%{nodes: nodes, edges: edges}, objects, dir) do
    {from, to} = if dir == :succ, do: {0, 1}, else: {1, 0}
    next = Enum.group_by(edges, &elem(&1, from), &elem(&1, to))

    objects
    |> ends(fn i ->
      case next |> Map.get(i, []) |> Enum.uniq() do
        [j] -> onward(j, nodes[j], dir)
        _ -> {:end, nil}
      end
    end)
    |> Map.take(objects)
  end

  defp onward(j, node, _dir) when elem(node, 0) in [:object, :skip], do: {:next, j}
  defp onward(j, node, dir), do: {:end, if(takes_data?(node, dir), do: j)}

  defp takes_data?(n, :succ), do: elem(n, 0) not in [:initial, :final, :merge, :fork, :join]

  defp takes_data?(n, :pred),
    do: elem(n, 0) not in [:initial, :final, :merge, :decision, :fork, :join]

  # Where the way from each of these nodes ends, and from each on that way:
  # `step` gives the next node (`{:next, j}`) or the end (`{:end, e}`). It is
  # asked once per node. A way in a circle ends nowhere.
  defp ends(starts, step) do
    Enum.reduce(starts, %{}, fn i, known ->
      {e, way} = walk(i, step, known, %{})
      Map.merge(known, Map.new(way, fn {j, _} -> {j, e} end))
    end)
  end

  defp walk(i, step, known, way) do
    cond do
      is_map_key(known, i) ->
        {known[i], way}

      is_map_key(way, i) ->
        {nil, way}

      true ->
        way = Map.put(way, i, true)

        case step.(i) do
          {:next, j} -> walk(j, step, known, way)
          {:end, e} -> {e, way}
        end
    end
  end

  # The edges without the nodes `gone`: what led to one leads to what it led
  # to, with its guard. An edge that this adds comes after all others, and
  # each stands once. Looks at the edges of each such node only.
  defp bypassed(edges, []), do: edges

  defp bypassed(edges, gone) do
    links = Enum.reduce(edges, %{at: %{}, seen: %{}, of: %{}, next: 0}, &link_edge(&2, &1))
    links = Enum.reduce(gone, links, &bypass(&2, &1))
    links.at |> Enum.sort() |> Enum.map(&elem(&1, 1))
  end

  defp bypass(links, i) do
    numbers = links.of |> Map.get(i, %{}) |> Map.keys() |> Enum.sort()
    edges = Enum.map(numbers, &links.at[&1])
    links = Enum.reduce(numbers, links, &unlink_edge(&2, &1))
    outs = for {^i, t, _} <- edges, t != i, do: t
    added = for {f, ^i, g} <- edges, f != i, t <- outs, f != t, do: {f, t, g}
    Enum.reduce(added, links, &link_edge(&2, &1))
  end

  defp link_edge(%{seen: seen} = links, edge) when is_map_key(seen, edge), do: links

  defp link_edge(links, {f, t, _} = edge) do
    n = links.next
    of = for i <- [f, t], reduce: links.of, do: (of -> put_in(of, [Access.key(i, %{}), n], true))
    seen = Map.put(links.seen, edge, true)
    %{at: Map.put(links.at, n, edge), seen: seen, of: of, next: n + 1}
  end

  defp unlink_edge(links, n) do
    {{f, t, _} = edge, at} = Map.pop!(links.at, n)
    of = for i <- [f, t], reduce: links.of, do: (of -> Map.update!(of, i, &Map.delete(&1, n)))
    %{links | at: at, seen: Map.delete(links.seen, edge), of: of}
  end

  # ---- Folding internal steps ----

  # Joins each chain of internal steps without a branch into its first
  # step. Returns the graph and, for each joined step, the step it is in.
  # A chain ends where a protected region starts or ends, so that a region
  # has only what it protects, and before a handler, where exceptions
  # come in.
  defp joined(graph, regions) do
    preds =
      Enum.frequencies(Enum.map(graph.edges, &elem(&1, 1)) ++ Enum.map(regions, & &1["handler"]))

    around = around(regions)
    succs = Enum.group_by(graph.edges, &elem(&1, 0), &elem(&1, 1))

    rep =
      graph.nodes
      |> Map.keys()
      |> Enum.sort()
      |> Enum.reduce(%{}, fn u, rep ->
        with {:fold, _, _, _, _, _} <- graph.nodes[u],
             [v] when v != u <- Enum.uniq(Map.get(succs, u, [])),
             true <- around[u] == around[v] do
          link(rep, u, v, graph.nodes[v], preds[v])
        else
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

  # The regions that each node is in, by their places in the list.
  defp around(regions) do
    for {%{"nodes" => nodes}, r} <- Enum.with_index(regions), i <- nodes, reduce: %{} do
      around -> Map.update(around, i, [r], &[r | &1])
    end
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

  # The node of the result that stands for each node of the method's flow
  # (or for the node an object node belongs to): itself, the step it was
  # folded into, or the first node after a return.
  defp places(original, rep, index) do
    next = original.edges |> Enum.reverse() |> Map.new(fn {f, t, _} -> {f, t} end)

    original.nodes
    |> Map.keys()
    |> ends(fn i ->
      case {index[rep.(i)], next[i]} do
        {nil, j} when j != nil -> {:next, j}
        {n, _} -> {:end, n}
      end
    end)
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

    caught = Enum.group_by(protected, fn {inside, h, _} -> {inside, h} end, &elem(&1, 2))

    # In the order in which an exception looks for its handler.
    for {inside, h, _} <- protected,
        uniq: true,
        do: [inside, h, caught(caught[{inside, h}])]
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

  defp params(attributes) do
    if Signature.by_arity?(attributes),
      do: Signature.parameters(attributes),
      else: for(p <- List.wrap(attributes["parameters"]), is_binary(p), do: simple(p))
  end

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

      {:join, line, text, _node} ->
        ["join", line, text, nil, ins, outs, nil]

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

  # An action on a method whose activity is in another file: that of the
  # class it is inherited from, or of the bean it belongs to.
  defp calling_json({:action, line, label, n, effects, {kind, file, _method}}, ins, outs, env)
       when kind in [:class, :bean],
       do: ["action", line, label, n, ins, outs, [file, action_effects_json(effects, env)]]

  # An action of the bean's own helper: its activity is in the bean's file.
  defp calling_json(
         {:action, line, label, n, effects, %SdmapSdk.Element{}},
         ins,
         outs,
         %{caller: caller} = env
       ),
       do: [
         "action",
         line,
         label,
         n,
         ins,
         outs,
         [ask(env, {:file, caller.id}), action_effects_json(effects, env)]
       ]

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

  defp calling_json({:pipeline, line, header, intype, steps}, ins, outs, env) do
    effects =
      Enum.reduce(steps, @none, &both(&2, &1.effects))

    [
      "pipeline",
      line,
      header,
      nil,
      ins,
      outs,
      [
        intype,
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
        effects_json(effects, env)
      ]
    ]
  end

  defp calling_json({:creation, line, {type, result}, copy?, parts}, ins, outs, env) do
    title = "Create " <> (type || "object") <> if(copy?, do: " (copy)", else: "")
    outs = if result, do: Enum.uniq(outs ++ [result]), else: outs
    ["creation", line, title, nil, ins, outs, creation_json(parts, env)]
  end

  defp calling_json({:request, line, label, {:leaves, contracts, none}, effects}, ins, outs, env) do
    ["action", line, label, nil, ins, outs, [file, effects]] =
      calling_json({:request, line, label, nil, effects}, ins, outs, env)

    ["action", line, label, nil, ins, outs, [file, effects, nil, contracts, none]]
  end

  defp calling_json({:request, line, label, n, effects}, ins, outs, env) do
    file = if n, do: file(n, env)
    # A request that carries messages shows them instead of its contract.
    listed =
      effects
      |> in_order(env)
      |> each_effect(env)
      |> Enum.map(&{&1, effect_shape(elem(&1, 1), env)})

    messages? = Enum.any?(listed, &match?({_, "message"}, &1))
    shown = for {e, shape} <- listed, not (messages? and shape == "call"), do: e
    ["action", line, label, n, ins, outs, [file, listed_json(shown, env, true)]]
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

  # A call into a library that reads or writes data does nothing else.
  defp calling_json(
         {:apart, {:fold, line, [label], [], [{label, nil, effects, nil}], []}},
         ins,
         outs,
         env
       )
       when effects != @none,
       do: ["action", line, label, nil, ins, outs, [nil, action_effects_json(effects, env)]]

  defp calling_json({:apart, step}, ins, outs, env), do: calling_json(step, ins, outs, env)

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
    file = if not boundary?(ask(env, {:element, ask(env, {:id, n})}), env), do: file(n, env)
    ["action", line, label, n, ins, outs, [file, action_effects_json(effects, env)]]
  end

  defp internal(calls, reaches, steps, env) do
    [
      Enum.uniq(calls),
      reaches |> Enum.uniq() |> Enum.sort(),
      for(
        {label, helper, effects, ends} <- steps,
        do: [label, ref(helper, env), effects_json(effects, env) | end_json(ends)]
      ),
      steps
      |> Enum.reduce(@none, fn {_, _, effects, _}, all -> both(all, effects) end)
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
  defp file(n, env), do: ask(env, {:file, ask(env, {:id, n})})
end
