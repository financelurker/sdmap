# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Sequence do
  @moduledoc """
  Sequence diagrams from the `calls` links of a map.

  An **entry point** is a method that the outside world reaches: a method
  that `exposes` an element (such as an HTTP endpoint), `listens` on a
  channel (such as a Kafka topic) or `handles` a trigger (such as a
  schedule). Its sequence starts
  with a message from the entry element to the method's class, followed by
  the calls the method makes, each a message from the caller's class to
  the callee's class (a message to itself for a call within one class).

  **Contracts.** A method that `requests` an operation or `publishes` to a
  channel (see `crossings/2`) sends a message to the contract, after its
  calls; the contract passes it on to each method of the map that serves
  the operation or listens on the channel, under the same contract id
  (also in another source of the map), and their calls follow as usual.
  Messages on a channel are asynchronous (an open arrow), except to a
  listener whose `listens` link has `synchronous: true` (it runs before
  sending returns, such as a Spring event listener); the message to the
  channel is synchronous if any of its listeners is. Contracts are
  lifelines of their own. A listener that does not run just as the message comes
  says when it does: `(after commit)`, `(possible, if #order.paid)`. Where nothing in the map
  receives it, a note says so. What the
  framework sends once the method is over (`phase`) comes behind its steps,
  in `opt if it fails` if only then. Code that serves a contract and is no method, such as
  a routine of a database, is a lifeline of its own. What a method reads, writes or
  requires is a message that says so, `read`, to the table or the setting.

  **Order.** The calls of a method stand in the blocks of its control flow
  (`SdmapReach.Blocks`, drawn by `SdmapUml.Frames`): in its branches,
  loops and `catch`es, at each place of the code that makes them. A block
  without a call is not drawn. What a call does is drawn at the first of its
  places, and again only if that is short; else a note says "as above". Code
  that the map says never runs stands in `opt condition unknown`.
  Where the map has no control flow of a method, its calls come in the
  order of their `order` attribute (see the specification of `calls`
  links), those without it last, by id; where its jumps do not make blocks
  or the map has cut it, too, and a note says so.

  **Depth.** `depth` is how many levels of calls are shown below the entry
  method: 1 shows its own calls, 2 also the calls these make, and so on.
  A method with more below that says that it goes on, so that no flow ends without a word.

  **Dispatch.** A call marked `dispatch: true` (see the specification of
  `calls` links) may reach a method that overrides or implements the
  called one, directly or further down (`overrides` and `implements`
  links, see `dispatches/3`). The methods it may reach are those that
  `SdmapReach.Dispatch.reached/2` gives, as queries follow them; where the
  map does not tell, they are the called
  method, if it has code in the map (is neither `abstract` nor inherited
  from a library type, attribute `inherited`), and every overriding or
  implementing method with code. A call is shown as an `alt` fragment
  whenever the called method is an extension point: it is `abstract`
  (such as an interface method) or other methods of the map override or
  implement it. The fragment names the called method and has one
  alternative per method, labelled with its class (see `alternative/2`
  for the bodies of lambdas), in the order of their keys, also if there
  is only one: more may come at run time. An
  abstract method without implementations in the map gets a fragment
  that says so, unless it requests or publishes to a contract itself (a
  declarative client, such as a Feign interface): then it is a plain
  message, with its contracts below it. A call of an overridable method that nothing overrides,
  and of an inherited one that nothing in the map overrides or
  implements, is a plain message. There is no limit on the number of
  alternatives besides the limit on messages.

  **Labels.** A message to a method is labelled with its signature, with
  parameter names and result (see `SdmapUml.Signature.label/1`), such as
  `findById(id: long): Optional<Owner>`.

  **Lambda bodies.** A call to a synthetic method (such as the body of a
  lambda, `lambda$welcome$0`) is not shown as a message: the calls it makes
  appear in its place, as if the caller made them. As a method that a
  dispatched call may reach, it is one alternative, which holds the calls
  it makes and is empty if it makes none; a note says so where all are.

  **Code in parallel.** What a method starts beside itself (see "Code that
  runs in parallel" in the specification and `SdmapReach.Concurrent`), or a
  framework runs asynchronously, is a `par` fragment, from the first start
  to where the method has waited for all of it, or to its end: a part for
  each task, with open arrows, and last a part for what the method does
  meanwhile. One task with nothing beside it is only an open arrow. Notes
  on the caller say what it waits for, and there what it starts.

  **Preparing messages.** A run of consecutive calls that only prepare
  a message (the calls of its builder, see `SdmapUml.Prepare`) is one step
  "Prepare <message>", a note on the caller, instead of a message for
  each call. `builders` (see `SdmapUml.Prepare.builders/1`) names the
  classes whose calls do so; without it, every call is a message.

  **Cycles.** A call of a method that is already being expanded on the way
  down is shown once more, marked as recursion, and not expanded again.

  **Cross-cutting behaviour.** With `aspects` (see `aspects/2`), what
  intercepts a call (see the specification's "Cross-cutting behaviour")
  stands as `SdmapUml.Aspects` places it, from the outside in: code whose flow
  the map knows (an advice method) is a message from the caller to its class
  (`«aspect»`, or `«callback»`) before or after the call, with its own calls
  like the call's; code round the call has a `rect` with a note that names it.
  Anything else, such as the transactions of a framework, is a note before the
  call: `also: Transactions`.
  Only what the call passes is there (`SdmapSdk.Aspect.Index.passes?/3`): a call
  within one class passes no proxy. What intercepts the entry method, and the
  entry element with `side: "in"`, stands round the whole diagram. The call
  stands where the code round it goes on to it (its step `proceed`), so what
  the code does later comes behind the call. A call that a framework runs
  asynchronously (concern `async`) is an open arrow. A message to a contract
  that leaves code has round it what it passes there (rule 7): what intercepts the clients it goes through (`clients`), outside what
  intercepts the contract with `side: "out"`.

  Where the code round a call does not always go on to it, the message
  says so, such as `ship() (possible)`; a call that never runs has no
  calls of its own, `ship() (never runs)`.

  A call of a method that reads or writes through the life of entity objects
  has, at the step that does it or else, innermost, round the call, the
  callbacks that run there (`SdmapUml.Aspects.callbacks/3`): their methods are
  messages like advice, with the events in the text.

  An interceptor that a framework provides for one type, such as the validation
  of a class, is a note, followed by the messages to each code that intercepts
  it, such as the checks of the class and those of the classes in it, at most
  #{5} such interceptors deep; a note says where more are left out.

  **Branches.** Methods that serve several entries, each in a branch of
  their own (such as a function with a clause for each command of a
  command line), have the calls of the branch named on the link to the
  entry (attribute `calls`, by method): the entry's diagram shows only
  these calls of the methods it names.

  **Size.** At most #{500} calls per diagram, and no more text than Mermaid
  draws (50,000 characters); a note says when more calls were left out.

  Lifelines are the classes in the order they first appear. Everything is a
  pure function of the elements and links given: a call into a method the
  map does not contain is not shown.
  """

  alias SdmapReach.{Blocks, CallTargets, Concurrent, Interceptions, MethodRun, Order, Passing}
  alias SdmapReach.{Transaction, Words}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.Element
  alias SdmapUml.{Aspects, Choices, Commits, Frames, Gaps, Mermaid, Names, Signature}

  @uses ~w(publishes reads requests requires uses writes)
  @max_messages 500
  @max_provided 5
  @max_text Mermaid.max_text()
  # Up to this many messages, a call is drawn whole at each of its places.
  @repeated 2
  @max_names 3
  @notes %{
    waits: "waits for ",
    starts: "starts ",
    unheard: "no transaction, so it does not run: "
  }
  @parts %{task: "in parallel", several: "in parallel, several at once", rest: "meanwhile"}

  @typedoc """
  An entry point: the element reached from outside and the method that
  serves it, with what its link names of what methods call and use for it, when a
  listener runs (`SdmapReach.Words.received/1`), and the transaction that it comes with
  (`SdmapReach.Transaction.entered/1`), and whether some of what the map describes was not
  read (`SdmapReach.Words.unread?/1`).
  """
  @type entry :: %{
          required(:element) => SdmapSdk.Element.t(),
          required(:method) => SdmapSdk.Element.t(),
          optional(:calls) => SdmapReach.named() | nil,
          optional(:beans) => [String.t()] | nil,
          optional(:received) => [String.t()],
          optional(:within) => :none | nil,
          optional(:unread) => boolean()
        }

  @typedoc """
  A call: the called method and the calls shown below it; or a message to
  a contract, passed on to the methods that offer it; or a dispatched call
  with its alternatives, of which the body of a lambda is a `body` with
  the calls it makes; or the `blocks` of a method's code, with what stands
  `at` their nodes, each step with a name of its own.
  """
  @type call ::
          %{
            required(:method) => SdmapSdk.Element.t(),
            required(:recursion) => boolean(),
            required(:calls) => [call()],
            optional(:cut) => boolean(),
            optional(:frames) => [frame()],
            optional(:async) => boolean()
          }
          | %{
              required(:contract) => SdmapSdk.Element.t(),
              required(:async) => boolean(),
              required(:synchronous) => MapSet.t(String.t()),
              required(:calls) => [call()],
              optional(:frames) => [frame()],
              optional(:unserved) => String.t() | nil,
              optional(:delivered) => true,
              optional(:often) => Transaction.often()
            }
          | %{
              required(:alternatives) => [call()],
              required(:called) => SdmapSdk.Element.t(),
              optional(:runs) => SdmapSdk.Aspect.Index.runs(),
              optional(:async) => boolean(),
              optional(:frames) => [frame()]
            }
          | %{
              required(:body) => SdmapSdk.Element.t(),
              required(:calls) => [call()],
              optional(:runs) => SdmapSdk.Aspect.Index.runs(),
              optional(:async) => boolean(),
              optional(:frames) => [frame()]
            }
          | %{proceed: true}
          | %{step: true, frames: [frame()]}
          | %{prepare: [SdmapUml.Prepare.prepared()]}
          | %{parallel: [{:task | :several | :rest, [call()]}]}
          | %{note: :waits | :starts | :jumps, for: [call()]}
          | %{
              blocks: [Blocks.block()],
              at: %{non_neg_integer() => [{term(), [call()]}]},
              of: SdmapSdk.Element.t()
            }
          | %{unknown: [call()]}
          | %{begins: Transaction.scope(), calls: [call()]}
          | %{choice: Choices.of() | :some, of: [[call()]]}

  @typedoc """
  Cross-cutting behaviour round a call: its note and whether it goes `round` the
  call, for which it has a `rect`, and the calls
  of the code that intercepts, before and after the call.
  """
  @type frame :: %{
          note: String.t() | nil,
          round: boolean(),
          before: [call()],
          after: [call()]
        }

  @typedoc """
  Where a method goes on to what it intercepts, by its id (its step
  `proceed`): behind how many of its calls, as `calls/1` orders them,
  behind what it calls and uses, which of the calls before the code makes
  again behind it, by the number of calls that they follow, and its line.
  """
  @type proceeds :: %{
          String.t() =>
            {non_neg_integer(), MapSet.t(String.t()), %{non_neg_integer() => [String.t()]},
             pos_integer() | nil}
        }

  @typedoc "What intercepts a step of a method, and the callbacks that run there."
  @type at_step :: {[SdmapSdk.Link.t()], [Aspects.callbacks()]}

  @typedoc """
  What intercepts steps of methods, by the id of the method: `nodes`, by
  the number of the node (`SdmapSdk.Aspect.Index.at_steps/2`), `round` its
  calls, by the id of the method they call, and `behind`, what intercepts
  its other steps, and the callbacks at the steps that access data, each with
  the node, by how many of its calls, as `calls/1` orders them, come before.
  """
  @type at_steps :: %{
          String.t() => %{
            nodes: %{non_neg_integer() => [SdmapSdk.Link.t()]},
            round: %{String.t() => [SdmapSdk.Link.t()]},
            behind: %{non_neg_integer() => [{non_neg_integer(), at_step()}]}
          }
        }

  @typedoc """
  The `intercepts` links that apply to a method or a contract, by its id,
  from the outside in, as `SdmapSdk.Aspect.Index.interceptors/2` or
  `SdmapSdk.Aspect.Index.resolve/2` give them.
  """
  @type interceptors :: (String.t() -> [SdmapSdk.Link.t()])

  @typedoc """
  The cross-cutting behaviour of a map, as `aspects/2` gives it: the
  `interceptors`, the callbacks round the accesses of each method
  through the life of entity objects (`SdmapUml.Aspects.callbacks/2`) and
  `outgoing`, what a call that leaves code along a link passes
  (`SdmapSdk.Aspect.Index.outgoing/2`), and where the code that intercepts
  goes on (`t:proceeds/0`), what runs at steps of methods
  (`t:at_steps/0`), and the object that a method calls another on
  (`SdmapReach.Passing.lookup/2`), and `access`, which reads what
  intercepts the code that intercepts
  (`SdmapReach.Interceptions.nested/2`), and the calls behind a call
  that aspects may keep from returning (`possible`, see
  `SdmapReach.Returns.possible/1`). The interceptors alone stand for a
  map without callbacks or outgoing calls.
  """
  @type aspects ::
          interceptors()
          | %{
              required(:interceptors) => interceptors(),
              required(:callbacks) => %{String.t() => [Aspects.callbacks()]},
              optional(:outgoing) => (SdmapSdk.Link.t() -> [SdmapSdk.Link.t()]),
              optional(:proceeds) => proceeds(),
              optional(:at_steps) => at_steps(),
              optional(:object) => (String.t(), String.t() -> SdmapReach.Passing.at()),
              optional(:access) => Interceptions.access(),
              optional(:possible) => MapSet.t({String.t(), String.t()}),
              optional(:begins) => %{{String.t(), String.t()} => Transaction.scope()}
            }

  @typedoc """
  The methods that calls may be dispatched to: a map from `{caller id,
  called id}` to the methods with code that the call may reach, for each
  `calls` link marked `dispatch: true` to an extension point (an
  abstract method, or one that other methods override); empty for an
  abstract method that nothing in the map implements. `:unused` for a call that a chain
  does not follow (`SdmapReach.unused?/1`).
  """
  @type dispatches :: %{{String.t(), String.t()} => [SdmapSdk.Element.t()] | :unused}

  @typedoc """
  The contracts each method uses: a map from a method's id to the
  contracts it requests or publishes to, each with whether its messages
  are asynchronous, the methods that offer it, with what each of their
  links names (`named`), and the ids of those that
  receive a message synchronously (all of them for a request) and of
  those that may not receive it (`possible`), when those run that do not
  just as the message comes (`received`), the links of those that wait for the end of the
  sender's transaction (`waits`), the transactions that the others come with (`within`), whether the framework sends it
  because the method failed (`fails`), the type of the link if no code of the map receives
  what it sends (`unserved`), the
  clients the calls go through (`clients` of the links, sorted), the
  applications in which the method uses another contract instead
  (`others`, see `SdmapReach.others/2`), and where the use stands in the
  code of the method: behind how many of its calls, as `calls/1` orders
  them (`at`, see `SdmapReach.Order.in_order/3`), and at which `nodes` of
  its control flow, as far as the map tells. The uses of a method are
  sorted by that, then by the name and id of the contract.
  """
  @type crossings :: %{
          String.t() => [
            %{
              contract: SdmapSdk.Element.t(),
              async: boolean(),
              handlers: [SdmapSdk.Element.t()],
              named: %{String.t() => SdmapReach.named()},
              synchronous: MapSet.t(String.t()),
              possible: MapSet.t(String.t()),
              received: %{String.t() => [String.t()]},
              waits: %{String.t() => SdmapSdk.Link.t()},
              within: %{String.t() => :none | nil},
              fails: boolean(),
              unserved: String.t() | nil,
              clients: [String.t()],
              others: [String.t()],
              at: non_neg_integer(),
              nodes: [non_neg_integer()],
              beside: boolean()
            }
          ]
        }

  @doc "The maximum number of messages in one diagram."
  @spec max_messages() :: pos_integer()
  def max_messages, do: @max_messages

  @doc """
  The calls of each method, in order: a map from a method's id to the ids
  of the methods it calls.
  """
  @spec calls([SdmapSdk.Link.t()]) :: %{String.t() => [String.t()]}
  def calls(links) do
    links
    |> Enum.filter(&(&1.type == "calls"))
    |> Enum.group_by(& &1.from)
    |> Map.new(fn {from, list} ->
      {from, list |> Enum.sort_by(&call_order/1) |> Enum.map(& &1.to)}
    end)
  end

  defp call_order(%{attributes: %{"order" => n}, to: to}) when is_integer(n), do: {0, n, to}
  defp call_order(%{to: to}), do: {1, 0, to}

  @doc """
  The methods that calls marked `dispatch: true` of the whole map may
  reach, by key and id. `targets` is what the calls of the map run, if the
  caller has it.
  """
  @spec dispatches([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], CallTargets.t() | nil) ::
          dispatches()
  def dispatches(elements, links, targets \\ nil) do
    by_id = Map.new(elements, &{&1.id, &1})
    targets = targets || CallTargets.find(elements, links)
    implementations = CallTargets.implementations(targets, by_id)
    dispatches(links, by_id, implementations, CallTargets.methods(targets, by_id))
  end

  @doc """
  The same for a part of the map: `reached` has the methods that a call
  reaches where the map tells (see `SdmapReach.CallTargets.methods/2`). Any
  other call may reach all `implementations` of the called method (see
  `SdmapReach.Dispatch.implementations/2`).
  """
  @spec dispatches(
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          %{String.t() => [SdmapSdk.Element.t()]},
          dispatches()
        ) :: dispatches()
  def dispatches(links, by_id, implementations, reached) do
    unused =
      for l <- links, SdmapReach.unused?(l), into: %{}, do: {{l.from, l.to}, :unused}

    for l <- links,
        l.type == "calls" and Map.get(l.attributes, "dispatch") == true,
        not SdmapReach.unused?(l),
        methods = reached[{l.from, l.to}] || dispatch_targets(l.to, implementations, by_id),
        methods != nil,
        into: unused,
        do: {{l.from, l.to}, methods}
  end

  # The methods a dispatched call of `id` may reach, if it is an extension
  # point; nil otherwise.
  defp dispatch_targets(id, implementations, by_id) do
    case {implementations[id], by_id[id]} do
      {nil, %SdmapSdk.Element{} = called} ->
        if abstract?(called) and not inherited?(called), do: [], else: nil

      {methods, _called} ->
        methods
    end
  end

  # A method without code in the map: abstract, or inherited from a
  # library type (attribute `inherited`), whose code is not in the map.
  defp abstract?(element),
    do: "abstract" in Map.get(element.attributes, "access", []) or inherited?(element)

  defp inherited?(element), do: Map.has_key?(element.attributes, "inherited")

  @doc """
  The entry points of the map, sorted by the name and id of the entry
  element, then the id of the method. Only the map's exposed contracts
  are entries (see `SdmapSpec.Contract.exposed/2`): the public Java API only
  if the map has no other contracts.
  """
  @spec entry_points([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: [entry()]
  def entry_points(elements, links) do
    exposed =
      elements
      |> Enum.filter(&(&1.type in ~w(operation channel trigger)))
      |> SdmapSpec.Contract.exposed(&get_in(&1.attributes, ["contract", "technology"]))
      |> MapSet.new(& &1.id)

    by_id =
      for e <- elements,
          MapSet.member?(exposed, e.id) or e.type == "function",
          into: %{},
          do: {e.id, e}

    for l <- links,
        {element_id, method_id} <- entry_ends(l),
        element = by_id[element_id],
        method = by_id[method_id],
        element != nil and method != nil and method.type == "function" do
      entry(l, element, method)
    end
    |> Enum.uniq_by(&{&1.element.id, &1.method.id})
    |> Enum.sort_by(&{&1.element.name, &1.element.id, &1.method.id})
  end

  @doc "The entry of a link by which `method` serves `element`."
  @spec entry(SdmapSdk.Link.t(), SdmapSdk.Element.t(), SdmapSdk.Element.t()) :: entry()
  def entry(link, element, method) do
    %{
      element: element,
      method: method,
      calls: SdmapReach.named(link),
      beans: Map.get(link.attributes, "beans"),
      received: Words.received(link),
      within: Transaction.entered(link)
    }
  end

  defp entry_ends(%{type: type, from: method, to: element})
       when type in ["exposes", "listens", "handles"],
       do: [{element, method}]

  defp entry_ends(_link), do: []

  @doc """
  The contracts that methods use and the methods on the other side: for
  each method that `requests` an operation or `publishes` to a channel,
  the contract (sorted by name and id) and the methods that offer it
  (`SdmapReach.offerers/2`). A message is asynchronous unless a handler's `listens` link has
  `synchronous: true`, and a request if its link has `synchronous: false`:
  the method then runs on beside it (`beside`). Each use stands where the code of the method has
  it among its calls (`at`, see `t:crossings/0`): at the end, if the map
  does not say where.
  """
  @spec crossings([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: crossings()
  def crossings(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})
    reach = SdmapReach.access(elements, links)

    used =
      for l <- links,
          l.type in @uses,
          contract = by_id[l.to],
          by_id[l.from] != nil and contract != nil,
          do: {l, contract}

    steps = Enum.group_by(used, fn {l, _contract} -> l.from end)
    places = places(links, steps, by_id)
    all_uses = SdmapReach.uses(used)

    offerers =
      for {_l, contract} <- used, uniq: true, into: %{} do
        {contract.id, SdmapReach.offerers(contract, reach)}
      end

    for {l, contract} <- used, reduce: %{} do
      acc ->
        use =
          contract
          |> crossing(l, offerers[contract.id])
          |> Map.put(:clients, Map.get(l.attributes, "clients", []))
          |> Map.put(:others, SdmapReach.others(all_uses[l.from], contract))
          |> Map.merge(choices(l))
          |> Map.merge(places[l])

        Map.update(acc, l.from, [use], &[use | &1])
    end
    |> Map.new(fn {from, uses} ->
      {from, uses |> merge_clients() |> Enum.sort_by(&{&1.at, &1.contract.name, &1.contract.id})}
    end)
  end

  defp choices(%{attributes: %{"choices" => _} = a}), do: %{choices: Choices.by_node(a)}
  defp choices(_link), do: %{}

  # Uses of one contract alike, but for their clients, are one, with all
  # of their clients, at the first of their places.
  defp merge_clients(uses) do
    uses
    |> Enum.group_by(&Map.drop(&1, [:clients, :at, :nodes]))
    |> Enum.map(fn {use, list} ->
      clients = list |> Enum.flat_map(& &1.clients) |> Enum.uniq() |> Enum.sort()
      nodes = list |> Enum.flat_map(& &1.nodes) |> Enum.uniq() |> Enum.sort()
      at = list |> Enum.map(& &1.at) |> Enum.min()
      Map.merge(use, %{clients: clients, at: at, nodes: nodes})
    end)
  end

  # Where each use stands in the code of its method (the specification's
  # "The order within a method"): behind the last of the method's calls,
  # as `calls/1` orders them, that the code makes before it, and at the
  # last call on each of its lines.
  defp places(links, steps, by_id) do
    calls =
      links
      |> Enum.filter(&(&1.type == "calls" and is_map_key(steps, &1.from)))
      |> Enum.group_by(& &1.from)

    key = fn id -> with %{key: key} <- by_id[id], do: key end

    for {from, uses} <- steps, reduce: %{} do
      places ->
        calls = calls |> Map.get(from, []) |> Enum.sort_by(&call_order/1)
        rank = calls |> Enum.with_index(1) |> Map.new()
        uses = Enum.sort_by(uses, fn {_l, contract} -> {contract.name, contract.id} end)

        flow = by_id[from].attributes["control_flow"]
        lines = Order.lines(flow)

        (Enum.map(calls, &{&1}) ++ Enum.map(uses, fn {l, _contract} -> {l} end))
        |> Order.in_order(flow, key)
        |> Enum.reduce({places, 0}, fn
          {%{type: "calls"} = l}, {places, at} ->
            {places, max(at, rank[l])}

          {l}, {places, at} ->
            nodes = lines |> Order.uses(l) |> Enum.flat_map(&Enum.take(&1, -1))

            {Map.put(places, l, %{at: at, nodes: nodes}), at}
        end)
        |> elem(0)
    end
  end

  # A request reaches every handler synchronously; a message only those that take
  # it at once. The method goes on beside a request that it does not wait for; a
  # message that nobody takes at once is none, it ends with being sent.
  defp crossing(contract, use, offerers) do
    sync =
      for {l, m, _} <- offerers, use.type == "requests" or Concurrent.at_once?(l), do: m.id

    %{
      contract: contract,
      does: Words.does(use) || contract.name,
      async: Concurrent.unanswered?(use, Enum.map(offerers, &elem(&1, 0))),
      beside: Concurrent.goes_on?(use),
      handlers: for({_, m, _} <- offerers, do: m),
      named: of_each(offerers, &SdmapReach.named/1),
      synchronous: MapSet.new(sync),
      received: of_each(offerers, &if(Words.received(&1) != [], do: Words.received(&1))),
      waits: of_each(offerers, &(Transaction.end_of(&1) && Transaction.heard(&1, contract.id))),
      within: for({l, m, _} <- offerers, into: %{}, do: {m.id, Transaction.entered(l)}),
      event: use.type == "publishes",
      unserved: unserved_by(use, offerers),
      any_order: Transaction.order(Enum.map(offerers, &elem(&1, 0))) == :any,
      fails: Order.after_method(use) == "after_throwing",
      possible: for({_, m, true} <- offerers, into: MapSet.new(), do: m.id)
    }
  end

  defp unserved_by(%{type: type}, []) when type in ["publishes", "requests"], do: type
  defp unserved_by(_use, _offerers), do: nil

  defp of_each(offerers, value),
    do: for({l, m, _} <- offerers, said = value.(l), into: %{}, do: {m.id, said})

  @doc """
  The cross-cutting behaviour of a map, for `mermaid/8`: what intercepts
  its methods and contracts (the `intercepts` links that apply to an id,
  from the outside in, `SdmapSdk.Aspect.Index.interceptors/2`) and the
  callbacks round accesses through the life of entity objects
  (`SdmapUml.Aspects.callbacks/2`), or `nil` if the map has no `intercepts`
  links. `targets` is what the calls of the map run, if the caller has it.
  """
  @spec aspects([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], CallTargets.t() | nil) ::
          aspects() | nil
  def aspects(elements, links, targets \\ nil) do
    begins = begins(links)

    if begins != %{} or Enum.any?(links, &(&1.type == "intercepts")) do
      by_id = Map.new(elements, &{&1.id, &1})
      index = Index.new(by_id, links)
      intercepts_to = links |> Enum.filter(&(&1.type == "intercepts")) |> Enum.group_by(& &1.to)

      access = %{
        element: &Map.get(by_id, &1),
        intercepts_to: &Map.get(intercepts_to, &1, []),
        represented_by: &Map.get(index.represented_by, &1, [])
      }

      callbacks = Aspects.callbacks(by_id, links)

      %{
        interceptors: &Index.interceptors(index, &1),
        callbacks: callbacks,
        outgoing: &Index.outgoing(access, &1),
        proceeds: proceeds(elements, links),
        at_steps: at_steps(elements, links, callbacks),
        object: CallTargets.object(targets || CallTargets.find(elements, links), by_id),
        access: Map.put(access, :resolve, &Index.interceptors(index, &1)),
        possible: SdmapReach.Returns.possible(links),
        begins: begins
      }
    end
  end

  @doc """
  What calls do with the transaction where code begins one with them, such as with the lambda
  for a `TransactionTemplate`, by caller and called.
  """
  @spec begins([SdmapSdk.Link.t()]) :: %{{String.t(), String.t()} => Transaction.scope()}
  def begins(links) do
    for %{type: "calls", attributes: %{"transaction" => _}} = l <- links,
        into: %{},
        do: {{l.from, l.to}, Transaction.scope([{l, nil}])}
  end

  @doc """
  What intercepts steps of the methods among `elements`, with the `callbacks`
  (`SdmapUml.Aspects.callbacks/3`) at steps that access data.
  """
  @spec at_steps([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], %{
          String.t() => [Aspects.callbacks()]
        }) :: at_steps()
  def at_steps(elements, links, callbacks \\ %{}) do
    intercepts =
      links
      |> Enum.filter(&(&1.type == "intercepts" and Index.at_steps?(&1)))
      |> Enum.group_by(& &1.to)

    called_back = for {id, found} <- callbacks, Enum.any?(found, &(&1.nodes != [])), do: id
    ids = MapSet.new(Map.keys(intercepts) ++ called_back)

    if MapSet.size(ids) == 0 do
      %{}
    else
      keys = Map.new(elements, &{&1.id, &1.key})
      access = %{intercepts_to: &Map.get(intercepts, &1, [])}

      calls =
        links
        |> Enum.filter(&(&1.type == "calls" and &1.from in ids))
        |> Enum.group_by(& &1.from)

      for %Element{id: id, attributes: a} <- elements, id in ids, into: %{} do
        at_steps = Index.at_steps(access, id)
        called_back = Aspects.by_node(Map.get(callbacks, id, []))
        {id, at_steps_of(a["control_flow"], Map.get(calls, id, []), keys, at_steps, called_back)}
      end
    end
  end

  defp at_steps_of(flow, calls, keys, at_steps, callbacks) do
    round = Order.round_calls(flow, at_steps)
    round = for %{to: to} <- calls, links = round[keys[to]], into: %{}, do: {to, links}
    followed = MapSet.new(calls, &keys[&1.to])

    intercepted =
      for {node, [first | _] = links} <- Order.apart(flow, at_steps, followed),
          do: {at_node(first.attributes["phase"], node), {node, {links, []}}}

    nodes = if callbacks != %{}, do: List.to_tuple(flow["nodes"])

    called_back =
      for {node, found} <- callbacks,
          {phase, sides} <- at_sides(found, elem(nodes, node), followed),
          do: {at_node(phase, node), {node, {[], sides}}}

    {steps, _n} =
      (Enum.map(Enum.sort_by(calls, &call_order/1), &{&1}) ++ intercepted ++ called_back)
      |> Order.in_order(flow, &keys[&1])
      |> Enum.flat_map_reduce(0, fn
        {_call}, n -> {[], n + 1}
        {_first, step}, n -> {[{n, step}], n}
      end)

    behind = Enum.group_by(steps, &elem(&1, 0), &elem(&1, 1))
    %{nodes: at_steps, round: round, behind: behind}
  end

  # Where `SdmapReach.Order.in_order/3` puts what runs at a node.
  defp at_node(phase, node),
    do: %SdmapSdk.Link{
      type: "intercepts",
      from: "",
      to: "",
      attributes: %{"phase" => phase, "at" => node}
    }

  # The callbacks at a step that calls a method of the map stand before and
  # behind that call.
  defp at_sides(callbacks, node, followed) do
    if node["method"] in followed,
      do: [
        {"before", Enum.map(callbacks, &%{&1 | after: []})},
        {"after", Enum.map(callbacks, &%{&1 | before: []})}
      ],
      else: [{"before", callbacks}]
  end

  @doc "Where the methods among `elements` go on to what they intercept."
  @spec proceeds([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: proceeds()
  def proceeds(elements, links) do
    marked =
      for %{attributes: %{"steps" => _}} = e <- elements,
          node = SdmapReach.Order.proceeds(e.attributes),
          into: %{},
          do: {e.id, {e, node}}

    links = links |> Enum.filter(&is_map_key(marked, &1.from)) |> Enum.group_by(& &1.from)
    called = for {_, ls} <- links, l <- ls, into: MapSet.new(), do: l.to
    keys = for e <- elements, e.id in called, into: %{}, do: {e.id, e.key}

    Map.new(marked, fn {id, {method, node}} ->
      {calls, others} = links |> Map.get(id, []) |> Enum.split_with(&(&1.type == "calls"))
      steps = Enum.map(Enum.sort_by(calls, &call_order/1), &{&1})
      rank = steps |> Enum.with_index(1) |> Map.new()

      before =
        (steps ++ Enum.map(others, &{&1}) ++ [{{:node, node}}])
        |> SdmapReach.Order.in_order(method.attributes["control_flow"], &keys[&1])
        |> Enum.take_while(&(&1 != {{:node, node}}))

      at = before |> Enum.map(&Map.get(rank, &1, 0)) |> Enum.max(fn -> 0 end)
      calls = for {{l}, n} <- rank, into: %{}, do: {keys[l.to], {l.to, n}}
      again = method.attributes |> SdmapReach.Order.behind() |> again(calls, at)
      {id, {at, MapSet.new(before, fn {l} -> l.to end), again, line(method, node)}}
    end)
  end

  defp line(%{attributes: %{"control_flow" => %{"nodes" => nodes}}}, i),
    do: Enum.at(nodes, i)["line"]

  @doc """
  Whether a method follows a link ahead of the place where it goes on to
  what it intercepts (its entry in `t:proceeds/0`), behind it, or both.
  """
  @spec sides(tuple(), SdmapSdk.Link.t()) :: [:ahead | :behind]
  def sides({_at, before, again, line}, %{to: to} = link) do
    cond do
      to not in before -> [:behind]
      Enum.any?(again, fn {_n, ids} -> to in ids end) or below?(link, line) -> [:ahead, :behind]
      true -> [:ahead]
    end
  end

  # A call is placed by its nodes, any other link by its lines.
  defp below?(%{type: type, attributes: %{"lines" => lines}}, line)
       when type != "calls" and is_integer(line),
       do: Enum.any?(lines, &(&1 > line))

  defp below?(_link, _line), do: false

  # The calls among the first `at` that the code makes again, among the
  # methods `behind`, each behind the later call before it.
  defp again(behind, calls, at) do
    behind
    |> Enum.flat_map(&List.wrap(calls[&1]))
    |> Enum.map_reduce(at, fn
      {to, n}, last when n <= at -> {{last, to}, last}
      {_to, n}, last -> {nil, max(last, n)}
    end)
    |> elem(0)
    |> Enum.reject(&is_nil/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The calls of a method, as `calls/1` gives them, with `:proceed` where
  # it goes on to what it intercepts (its entry in `t:proceeds/0`, or `nil`),
  # and `{:again, id}` for a call that it makes before and behind that.
  defp with_proceed(calls, nil), do: calls

  defp with_proceed(calls, {at, _contracts, again, _line}) do
    {before, later} = Enum.split(calls, at)
    repeated = fn n -> for id <- Map.get(again, n, []), do: {:again, id} end

    behind =
      later |> Enum.with_index(at + 1) |> Enum.flat_map(fn {id, n} -> [id | repeated.(n)] end)

    before ++ [:proceed | repeated.(at)] ++ behind
  end

  defp proceeds_of(%{proceeds: proceeds}, id), do: proceeds[id]
  defp proceeds_of(_interceptors, _id), do: nil

  defp at_steps_of(%{at_steps: at_steps}, id),
    do: Map.get(at_steps, id, %{round: %{}, behind: %{}})

  defp at_steps_of(_interceptors, _id), do: %{round: %{}, behind: %{}}

  defp interceptors(%{interceptors: interceptors}), do: interceptors
  defp interceptors(interceptors) when is_function(interceptors, 1), do: interceptors

  # A link with what intercepts its code.
  defp nested(link, %{access: access}), do: Interceptions.nested(link, access)
  defp nested(link, _interceptors), do: {link, []}

  # Whether what intercepts a place lets it run.
  defp runs(links, aspects),
    do: links |> Enum.map(&elem(nested(&1, aspects), 0)) |> Index.runs() |> elem(1)

  # The callbacks at a call of a method whose code the map does not have.
  defp callbacks_of(%{callbacks: callbacks}, caller, id),
    do: callbacks |> Aspects.at_call(caller, id) |> Enum.filter(&(&1.nodes == []))

  defp callbacks_of(_interceptors, _caller, _id), do: []

  # What a call to a contract passes as it leaves code: what intercepts
  # its clients, then what intercepts the contract with `side: "out"`.
  defp outgoing(%{outgoing: outgoing}, use),
    do:
      outgoing.(%SdmapSdk.Link{
        type: "requests",
        from: "",
        to: use.contract.id,
        attributes:
          case Map.get(use, :clients, []) do
            [] -> %{}
            clients -> %{"clients" => clients}
          end
      })

  defp outgoing(_interceptors, _use), do: []

  @doc """
  The calls below a method, `depth` levels deep, with lambda bodies
  inlined and recursion cut. `by_id` maps element ids to elements, `calls`
  is the result of `calls/1`, `crossings` of `crossings/2` and
  `dispatches` of `dispatches/3` and `builders` of
  `SdmapUml.Prepare.builders/1`.
  """
  @spec tree(
          SdmapSdk.Element.t(),
          non_neg_integer(),
          map(),
          map(),
          crossings(),
          dispatches(),
          SdmapUml.Prepare.builders()
        ) :: [call()]
  def tree(method, depth, by_id, calls, crossings \\ %{}, dispatches \\ %{}, builders \\ %{}),
    do:
      method
      |> cut_tree(
        depth,
        by_id,
        graph(method, calls, crossings, dispatches, builders, nil),
        @max_messages
      )
      |> elem(0)

  # What the expansion reads, and the application the chain is in: that
  # of the element it starts from, then that of each contract it crosses.
  # Code that several applications share is in the map once and uses the
  # contract of each; in one of them it uses only that one's (`others` of
  # a use, rule 9 of following a chain).
  defp graph(start, calls, crossings, dispatches, builders, aspects),
    do:
      {calls, crossings, dispatches, builders, aspects,
       %{home: start.source, whole: {calls, crossings, dispatches}}}

  # The tree and whether calls were left out to stay within the maximum.
  defp cut_tree(method, depth, by_id, graph, max) do
    {tree, count} = expand(method.id, depth, [method.id], by_id, graph, @max_messages - max)
    {tree, count > @max_messages}
  end

  defp expand(_id, 0, _path, _by_id, _graph, count), do: {[], count}

  defp expand(
         id,
         depth,
         path,
         by_id,
         {calls, crossings, _dispatches, _builders, aspects, %{home: home}} = graph,
         count
       ) do
    uses = crossings |> Map.get(id, []) |> Enum.reject(&(home in &1.others))
    proceeds = proceeds_of(aspects, id)
    method = by_id[id]
    flow = method && method.attributes["control_flow"]
    concurrent = Concurrent.read(flow)
    called = Order.calls_and_creates(flow)

    use = fn use, state ->
      step(state, use.nodes, use.beside, &cross(use, depth, path, by_id, graph, &1))
    end

    # Each use behind the calls that the code makes before it.
    {_done, rest, state} =
      calls
      |> Map.get(id, [])
      |> with_proceed(proceeds)
      |> with_at_steps(at_steps_of(aspects, id).behind)
      |> Enum.reduce({0, uses, {[], count}}, fn
        {:at_step, node, step}, {done, uses, state} ->
          at_step = &at_step(step, depth, path, by_id, graph, &1)
          {done, uses, step(state, [node], false, at_step)}

        :proceed, {done, uses, state} ->
          {here, later} = Enum.split_with(uses, &before_place?(&1, proceeds))
          {steps, count} = Enum.reduce(here, state, use)
          {done, later, {proceed(steps, Order.proceeds(method.attributes)), count}}

        to, {done, uses, state} ->
          {here, later} = Enum.split_while(uses, &(&1.at <= done))
          state = Enum.reduce(here, state, use)
          {again?, to} = if is_tuple(to), do: {true, elem(to, 1)}, else: {false, to}
          key = with %{key: key} <- by_id[to], do: key
          nodes = Map.get(called, key, [])
          call = &expand_call(to, id, depth, path, by_id, graph, &1)
          starts? = Concurrent.starts?(concurrent, key)

          {if(again?, do: done, else: done + 1), later,
           step(state, if(again?, do: {:again, nodes}, else: nodes), starts?, call)}
      end)

    {steps, count} = Enum.reduce(rest, state, use)

    steps = steps |> Enum.reverse() |> placed()
    {method |> MethodRun.arrange(concurrent, steps) |> arranged(method), count}
  end

  # The calls of a method, as `with_proceed/2` gives them, with
  # `{:at_step, node, at_step}` for what runs at its other steps (`behind` of
  # its entry in `t:at_steps/0`), each behind the calls before it.
  defp with_at_steps(calls, at_steps) when at_steps == %{}, do: calls

  defp with_at_steps(calls, at_steps) do
    here = fn n -> for {node, step} <- Map.get(at_steps, n, []), do: {:at_step, node, step} end

    {calls, _n} =
      Enum.flat_map_reduce(calls, 0, fn
        id, n when is_binary(id) -> {[id | here.(n + 1)], n + 1}
        other, n -> {[other], n}
      end)

    here.(0) ++ calls
  end

  # What runs at a step of a method that the diagram does not show, such
  # as a field or a method outside the map.
  defp at_step({links, callbacks}, depth, path, by_id, graph, {acc, count}) do
    case frames(links, callbacks, depth, path, by_id, graph, count) do
      {[], count} -> {acc, count}
      {frames, count} -> {[%{step: true, frames: frames} | acc], count}
    end
  end

  # What `expand` gives, as a step before the others, if it gives anything:
  # the nodes it stands at, whether it runs beside the method, its calls.
  defp step({steps, count}, nodes, starts?, expand) do
    {calls, new} = expand.({[], count})
    {added(steps, nodes, starts?, Enum.reverse(calls)), counted(steps, calls, count, new)}
  end

  # Calls in a row that prepare a message are one step.
  defp counted([{_, _, [%{prepare: _}]} | _], [%{prepare: _}], count, _new), do: count
  defp counted(_steps, _calls, _count, new), do: new

  defp added(steps, _nodes, _starts?, []), do: steps
  defp added(steps, nodes, starts?, calls), do: [{nodes, starts? or async?(calls), calls} | steps]

  defp async?(calls), do: Enum.any?(calls, &match?(%{method: _, async: true}, &1))

  # Each step at each of its nodes, as `SdmapReach.MethodRun.arrange/3` takes them; one
  # without stays behind the step before it. `n` is its place in the list.
  defp placed(steps) do
    {places, _last} =
      steps
      |> Enum.with_index()
      |> Enum.flat_map_reduce(0, fn
        {{[], open?, calls}, n}, last ->
          {[{{last, n}, {nil, open?, place(nil, n, calls)}}], last}

        {{{:again, _nodes}, open?, calls}, n}, last ->
          {[{{last, n}, {nil, open?, place(:again, n, calls)}}], last}

        {{[first | _] = nodes, open?, calls}, n}, _last ->
          {for(i <- nodes, do: {{i, n}, {i, open?, place(i, n, calls)}}), first}
      end)

    places |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))
  end

  defp place(node, n, calls), do: {node, n, %{n: n, node: node, calls: calls}}

  # What runs, in the words of `t:call/0`.
  defp arranged(parts, method) do
    choices =
      for part <- parts,
          %{node: node} = place <- places(part),
          call <- place.calls,
          choice <- Map.get(chooses(call), node, []),
          do: choice

    made = method && Choices.made(method, choices)
    parts |> Enum.flat_map(&part(&1, made, method)) |> joined()
  end

  defp places({kind, places}) when kind in [:row, :jumps, :apart], do: places
  defp places({:blocks, _blocks, at}), do: at |> Map.values() |> Enum.concat()
  defp places(_beside), do: []

  defp part({:row, places}, made, _method), do: places |> chosen(made) |> in_a_row()

  defp part({:jumps, places}, made, _method),
    do: [%{note: :jumps, for: []} | places |> chosen(made) |> in_a_row()]

  defp part({:apart, places}, made, _method), do: places |> chosen(made) |> apart()

  defp part({:blocks, blocks, at}, made, method) do
    at = Map.new(at, fn {i, places} -> {i, chosen(places, made)} end)
    places = for i <- Blocks.nodes(blocks), place <- at[i], do: place

    if Enum.all?(blocks, &match?({:node, _}, &1)) and places == Enum.uniq_by(places, & &1.n) do
      Enum.flat_map(places, & &1.calls)
    else
      at = Map.new(at, fn {i, places} -> {i, Enum.map(places, &{&1.n, &1.calls})} end)
      {blocks, at} = prepared(blocks, at)
      [%{blocks: blocks, at: at, of: method}]
    end
  end

  defp part({:parallel, parts}, _made, method),
    do: [%{parallel: for({kind, parts} <- parts, do: {kind, arranged(parts, method)})}]

  defp part({note, places}, _made, _method),
    do: [%{note: note, for: Enum.flat_map(places, & &1.calls)}]

  # What a call does with some of its texts only, as one step
  # (`SdmapUml.Choices`).
  defp chosen(places, made) do
    places
    |> Enum.chunk_by(&{&1.node, Enum.any?(&1.calls, fn call -> is_map_key(call, :choices) end)})
    |> Enum.flat_map(fn [%{n: n, node: node} | _] = places ->
      calls = Enum.flat_map(places, & &1.calls)

      if Enum.any?(calls, &is_map_key(&1, :choices)) and is_integer(node),
        do: [%{n: n, node: node, calls: by_choice(calls, node, made)}],
        else: places
    end)
  end

  defp by_choice(calls, node, made),
    do: calls |> Choices.parts(node, &chooses/1, made) |> Enum.flat_map(&choice/1)

  defp chooses(%{choices: choices}), do: choices
  defp chooses(_call), do: %{}

  defp choice({:always, calls}), do: calls
  defp choice({:some, calls}), do: for(call <- calls, do: %{choice: :some, of: [[call]]})
  defp choice({:one_of, n, ways}), do: [%{choice: n, of: ways}]

  # Steps that no block has: the code never gets to the node of one, as far
  # as the map tells.
  defp apart(places) do
    places
    |> Enum.uniq_by(& &1.n)
    |> Enum.chunk_by(&is_integer(&1.node))
    |> Enum.flat_map(fn
      [%{node: nil} | _] = places -> in_a_row(places)
      places -> [%{unknown: in_a_row(places)}]
    end)
  end

  defp in_a_row(places) do
    places
    |> Enum.uniq_by(& &1.n)
    |> Enum.sort_by(& &1.n)
    |> Enum.flat_map(& &1.calls)
    |> joined()
  end

  # A call that prepares a message joins the step of the call before it, if
  # that prepares one too.
  defp joined([%{prepare: a}, %{prepare: b} | rest]),
    do: joined([%{prepare: SdmapUml.Prepare.join(a, b)} | rest])

  defp joined([call | rest]), do: [call | joined(rest)]
  defp joined([]), do: []

  # The same within blocks: what nodes in a row prepare stands at the first.
  defp prepared(blocks, at) do
    {blocks, {at, _open}} =
      Enum.flat_map_reduce(blocks, {at, nil}, fn
        {:node, i} = node, {at, open} ->
          case {at[i], open && at[open]} do
            {[{_, [%{prepare: b}]}], [{n, [%{prepare: a}]}]} ->
              {[], {Map.put(at, open, [{n, [%{prepare: SdmapUml.Prepare.join(a, b)}]}]), open}}

            _ ->
              {[node], {at, i}}
          end

        block, {at, _open} ->
          {block, at} = prepared_in(block, at)
          {[block], {at, nil}}
      end)

    {blocks, at}
  end

  defp prepared_in({:choice, ways}, at) do
    {ways, at} = prepared_ways(ways, at)
    {{:choice, ways}, at}
  end

  defp prepared_in({:loop, place, condition, on}, at) do
    {on, at} = prepared(on, at)
    {{:loop, place, condition, on}, at}
  end

  defp prepared_in({:each, what, on}, at) do
    {on, at} = prepared(on, at)
    {{:each, what, on}, at}
  end

  defp prepared_in({:try, on, options}, at) do
    {on, at} = prepared(on, at)
    {options, at} = prepared_ways(options, at)
    {{:try, on, options}, at}
  end

  defp prepared_in(block, at), do: {block, at}

  defp prepared_ways(ways, at) do
    Enum.map_reduce(ways, at, fn {way, on}, at ->
      {on, at} = prepared(on, at)
      {{way, on}, at}
    end)
  end

  # The calls that stand in blocks, each once, in the order of the code.
  defp in_order(%{blocks: blocks, at: at}) do
    blocks
    |> Blocks.nodes()
    |> Enum.flat_map(&at[&1])
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.flat_map(&elem(&1, 1))
  end

  # Whether a use of a contract stands before the place where its method
  # goes on to what it intercepts.
  defp before_place?(use, {at, contracts, _again, _line}),
    do: use.at < at or (use.at == at and use.contract.id in contracts)

  # The place where a method goes on, put before the steps so far (which
  # are in reverse order), unless a method that it calls goes on for it.
  defp proceed(steps, node) do
    if Enum.any?(steps, &proceed?(elem(&1, 2))),
      do: steps,
      else: [{List.wrap(node), false, [%{proceed: true}]} | steps]
  end

  # Whether the calls hold the place where code goes on.
  defp proceed?(calls) do
    Enum.any?(calls, fn
      %{proceed: true} -> true
      %{alternatives: calls} -> proceed?(calls)
      %{calls: calls} -> proceed?(calls)
      %{parallel: parts} -> parts |> parts() |> proceed?()
      %{blocks: _} = blocks -> blocks |> in_order() |> proceed?()
      %{unknown: calls} -> proceed?(calls)
      %{choice: _, of: ways} -> Enum.any?(ways, &proceed?/1)
      _ -> false
    end)
  end

  defp parts(parts), do: Enum.flat_map(parts, &elem(&1, 1))

  # The use of a contract, with the methods on the other side, put before
  # what is in acc (which is in reverse order).
  defp cross(_use, _depth, _path, _by_id, _graph, {acc, count}) when count >= @max_messages,
    do: {acc, @max_messages + 1}

  defp cross(use, depth, path, by_id, graph, {acc, count}) do
    {_, _, _, builders, aspects, %{whole: {calls, crossings, dispatches} = whole}} = graph
    chain = %{home: use.contract.source, whole: whole}
    behind = {calls, crossings, dispatches, builders, aspects, chain}
    {handlers, count} = handle(use, depth, path, by_id, behind, count + 1)
    {frames, count} = leaving(use, depth, path, by_id, graph, count)

    crossed =
      %{
        contract: use.contract,
        does: use.does,
        async: use.async,
        synchronous: use.synchronous,
        event: use.event,
        unserved: use.unserved,
        any_order: use.any_order,
        fails: use.fails,
        within: use.within,
        calls: for(h <- handlers, do: h |> likely(use) |> received(use))
      }
      |> with_frames(frames)
      |> Map.merge(Map.take(use, [:choices]))

    {[crossed | acc], count}
  end

  # A handler that may not receive the request or message. For one that waits, `SdmapUml.Commits`
  # tells where it knows the transaction.
  defp likely(%{method: %{id: id}} = call, %{possible: possible, waits: waits}) do
    case waits do
      %{^id => %{attributes: %{"fallback" => _}}} -> call
      _ when is_map_key(call, :runs) and call.runs != :always -> call
      _ -> if id in possible, do: Map.put(call, :runs, :possible), else: call
    end
  end

  defp likely(call, _use), do: call

  # When a handler runs, if not just as the message comes.
  defp received(%{method: %{id: id}} = call, %{received: said} = use) when is_map_key(said, id) do
    call = Map.put(call, :received, said[id])
    if link = use.waits[id], do: Map.put(call, :waits, link), else: call
  end

  defp received(call, _use), do: call

  # The frames round a call that leaves code (see `outgoing/2`).
  defp leaving(_use, _depth, _path, _by_id, {_, _, _, _, nil, _}, count), do: {[], count}

  defp leaving(use, depth, path, by_id, {_, _, _, _, aspects, _} = graph, count) do
    # The clients' frames are outside those of the contract, whatever
    # their stages.
    {contract, clients} =
      aspects |> outgoing(use) |> Enum.split_with(&Map.has_key?(&1.attributes, "side"))

    {outer, count} = frames(clients, depth, path, by_id, graph, count)
    {inner, count} = frames(contract, depth, path, by_id, graph, count)
    {outer ++ inner, count}
  end

  defp with_frames(node, []), do: node
  defp with_frames(node, frames), do: Map.put(node, :frames, frames)

  # The methods on the other side of a contract, each like a call that makes
  # what its link names.
  defp handle(use, depth, path, by_id, graph, count) do
    use.handlers
    |> Enum.reduce({[], count}, fn target, {acc, count} ->
      cond do
        count >= @max_messages ->
          {acc, @max_messages + 1}

        target.id in path ->
          {[%{method: target, recursion: true, calls: []} | acc], count + 1}

        true ->
          inside = entry_graph(graph, %{calls: use.named[target.id]})

          {below, count2} =
            expand(target.id, depth - 1, [target.id | path], by_id, inside, count + 1)

          {node, count2} =
            framed(
              %{
                method: target,
                recursion: false,
                calls: below,
                cut: depth == 1 and goes_on?(target.id, inside)
              },
              nil,
              depth,
              path,
              by_id,
              graph,
              count2
            )

          {[node | acc], count2}
      end
    end)
    |> then(fn {acc, count} -> {Enum.reverse(acc), count} end)
  end

  # Whether a method calls something or uses a contract.
  defp goes_on?(id, {calls, crossings, _, _, _, %{home: home}}) do
    Map.get(calls, id, []) != [] or
      Enum.any?(Map.get(crossings, id, []), &(home not in &1.others))
  end

  # The call of `to` from the method `id`, put before what is in acc
  # (which is in reverse order).
  defp expand_call(
         to,
         id,
         depth,
         path,
         by_id,
         {_calls, crossings, dispatches, builders, _, _} = graph,
         {acc, count}
       ) do
    called = by_id[to]
    prepared = called && SdmapUml.Prepare.step(called.key, builders)

    case {Map.get(dispatches, {id, to}), called} do
      _ when prepared != nil ->
        {[%{prepare: [prepared]} | acc], count + 1}

      # An abstract method that requests or publishes itself, such as
      # of a declarative client: its use is the call's, so it costs no
      # level of depth.
      {[], _called} when is_map_key(crossings, to) ->
        call(to, depth + 1, path, by_id, graph, acc, count)

      # Its result is left alone, so it does nothing more.
      {:unused, _called} ->
        with {[%{cut: _} = node | acc], count} <- call(to, 1, path, by_id, graph, acc, count),
             do: {[Map.delete(node, :cut) | acc], count}

      {methods, %SdmapSdk.Element{} = called} when is_list(methods) and count < @max_messages ->
        {node, count} = dispatched(methods, called, depth, path, by_id, graph, count + 1)
        {[node | acc], count}

      _ ->
        call(to, depth, path, by_id, graph, acc, count)
    end
  end

  # One alternative for each method a dispatched call may reach: a call
  # of it, or the calls that the body of a lambda makes, which are not
  # alternatives of their own.
  defp alternatives(methods, depth, path, by_id, graph, count) do
    {acc, count} =
      Enum.reduce(methods, {[], count}, fn method, {acc, count} ->
        if synthetic?(method) and method.id not in path and count < @max_messages do
          {calls, count} = expand(method.id, depth, [method.id | path], by_id, graph, count)
          {frame, count} = framed_code(method, calls, depth, path, by_id, graph, count)
          {[Map.put(frame, :body, method) | acc], count}
        else
          call(method.id, depth, path, by_id, graph, acc, count)
        end
      end)

    {Enum.reverse(acc), count}
  end

  # The call of a method, put before the calls in acc (which are in
  # reverse order).
  defp call(to, depth, path, by_id, graph, acc, count) do
    target = by_id[to]

    cond do
      target == nil ->
        {acc, count}

      # One more than the maximum marks a cut tree.
      count >= @max_messages ->
        {acc, @max_messages + 1}

      synthetic?(target) and to not in path ->
        {inner, count} = expand(to, depth, [to | path], by_id, graph, count)
        {inlined(inner, begun(elem(graph, 4), hd(path), to), acc), count}

      synthetic?(target) ->
        {acc, count}

      to in path ->
        {[%{method: target, recursion: true, calls: []} | acc], count + 1}

      true ->
        {below, count2} = expand(to, depth - 1, [to | path], by_id, graph, count + 1)
        caller = by_id[hd(path)]
        cut = depth == 1 and goes_on?(to, graph)
        node = %{method: target, recursion: false, calls: below, cut: cut}
        {node, count2} = framed(node, caller, depth, path, by_id, graph, count2)
        {[node | acc], count2}
    end
  end

  # What a lambda calls, in the transaction that begins with it, if one does.
  defp inlined(calls, nil, acc), do: Enum.reverse(calls, acc)
  defp inlined(calls, scope, acc), do: [%{begins: scope, calls: calls} | acc]

  # The frames of what intercepts a call of node.method from caller (nil
  # when not called from code), with the calls of the code that does.
  defp framed(node, _caller, _depth, _path, _by_id, {_, _, _, _, nil, _}, count),
    do: {node, count}

  defp framed(node, caller, depth, path, by_id, {_, _, _, _, aspects, _} = graph, count) do
    callee_class = class_id(node.method, by_id)
    caller_class = caller && class_id(caller, by_id)

    links =
      node.method.id
      |> interceptors(aspects).()
      |> Passing.through(object(aspects, caller, node.method), caller_class, callee_class)

    links = at_call(aspects, caller, node.method) ++ links

    callbacks = callbacks_of(aspects, caller, node.method.id)

    may? = possible?(aspects, caller, node.method)

    if links == [] and callbacks == [] do
      {if(may?, do: Map.put(node, :runs, :possible), else: node), count}
    else
      runs = if may?, do: may(runs(links, aspects)), else: runs(links, aspects)
      {node, count} = if runs == :never, do: stopped(node, count), else: {node, count}
      {frames, count} = frames(links, callbacks, depth, path, by_id, graph, count)

      {Map.merge(node, %{
         frames: frames,
         async: Enum.any?(links, &Concurrent.async?(by_id[&1.from])),
         scope: Transaction.scope(for l <- links, do: {l, by_id[l.from]}),
         runs: runs
       }), count}
    end
  end

  # The calls of a method that is no message of its own (the body of a
  # lambda, a method without code), framed as those of a call of it.
  defp framed_code(method, calls, depth, path, by_id, graph, count) do
    node = %{method: method, calls: calls}
    {node, count} = framed(node, by_id[hd(path)], depth, path, by_id, graph, count)
    {Map.delete(node, :method), count}
  end

  # What intercepts the step at which a method calls another.
  defp at_call(_aspects, nil, _method), do: []

  defp at_call(aspects, %{id: from}, %{id: to}),
    do: Map.get(at_steps_of(aspects, from).round, to, [])

  defp object(%{object: object}, %Element{id: from}, %Element{id: to}), do: object.(from, to)
  defp object(_aspects, _caller, _method), do: nil

  # What a call of a lambda does with the transaction, if the code begins one with it.
  defp begun(%{begins: begins}, from, to), do: begins[{from, to}]
  defp begun(_aspects, _from, _to), do: nil

  defp possible?(%{possible: possible}, %{id: from}, %{id: to}), do: {from, to} in possible
  defp possible?(_aspects, _caller, _called), do: false

  defp may(:always), do: :possible
  defp may(runs), do: runs

  # A call that never runs, without the calls below it.
  defp stopped(node, count), do: {%{node | calls: []}, count - size(node.calls)}

  # A dispatched call: one alternative per method it may reach, framed by
  # the callbacks of the called method; without any, framed as a call of
  # that method, such as of a repository that a framework implements.
  defp dispatched([], called, depth, path, by_id, graph, count) do
    {frame, count} = framed_code(called, [], depth, path, by_id, graph, count)
    {frame |> Map.delete(:calls) |> Map.merge(%{alternatives: [], called: called}), count}
  end

  defp dispatched(methods, called, depth, path, by_id, graph, count) do
    aspects = elem(graph, 4)
    links = at_call(aspects, by_id[hd(path)], called)
    # Round the call, whichever method it reaches.
    inside = put_elem(graph, 4, without_at_steps(aspects, hd(path)))
    {alternatives, count} = alternatives(methods, depth, path, by_id, inside, count)

    alternatives =
      if possible?(aspects, by_id[hd(path)], called),
        do: Enum.map(alternatives, &Map.update(&1, :runs, :possible, fn r -> may(r) end)),
        else: alternatives

    # Such as of a repository method that a framework implements.
    callbacks = if aspects, do: callbacks_of(aspects, by_id[hd(path)], called.id), else: []
    {frames, count} = frames(links, callbacks, depth, path, by_id, graph, count)
    node = %{alternatives: alternatives, called: called}

    case frames do
      [] -> {node, count}
      frames -> {Map.merge(node, %{frames: frames, runs: runs(links, aspects)}), count}
    end
  end

  defp without_at_steps(%{at_steps: at_steps} = aspects, id),
    do: %{aspects | at_steps: Map.delete(at_steps, id)}

  defp without_at_steps(aspects, _id), do: aspects

  # What `intercepts` links and callbacks put round a call, from the outside in,
  # each with the calls of the code that runs, and the text at the call last.
  defp frames(links, callbacks \\ [], depth, path, by_id, graph, count) do
    links
    |> Enum.map(&(&1 |> nested(elem(graph, 4)) |> Aspects.entry(by_id)))
    |> framed_by(callbacks, depth, path, by_id, graph, count)
  end

  defp framed_by(entries, callbacks, depth, path, by_id, graph, count) do
    {steps, also} = Aspects.placed(entries, callbacks)

    {frames, count} =
      Enum.map_reduce(steps, count, fn entry, count ->
        {calls, count} = advice(entry, depth, path, by_id, graph, count)
        note = if entry.side == :round, do: said(entry.label, Aspects.note(entry))
        frame = %{note: note, round: note != nil, before: calls, after: []}
        frame = if entry.side == :after, do: %{frame | before: [], after: calls}, else: frame
        {frame, count}
      end)

    {if(also, do: frames ++ [text(also)], else: frames), count}
  end

  defp text(note), do: %{note: note, round: false, before: [], after: []}

  defp said(name, nil), do: name
  defp said(name, note), do: Aspects.joined([name, note])

  # The calls of the code of an entry, each with what intercepts it.
  defp advice(%{link: %{from: id}} = entry, depth, path, by_id, graph, count) do
    {acc, count} =
      if Aspects.for_one?(by_id[id]),
        do: within(entry, depth, path, by_id, graph, {[], count}),
        else: advise(by_id[id], entry, depth, path, by_id, graph, {[], count})

    {Enum.reverse(acc), count}
  end

  # What an interceptor of a framework runs, behind a note that names it, some
  # levels of such interceptors deep.
  defp within(%{link: %{from: id}} = entry, depth, path, by_id, graph, {acc, count}) do
    links = interceptors(elem(graph, 4)).(id)
    named = &said(entry.label <> &1, Aspects.note(entry))
    said = &{[%{step: true, frames: [text(named.(&1))]} | acc], count + 1}

    cond do
      links == [] ->
        said.("")

      count >= @max_messages ->
        {acc, @max_messages + 1}

      id in path ->
        said.(" as above")

      Enum.count(path, &Aspects.for_one?(by_id[&1])) == @max_provided ->
        said.(" … and more, not shown")

      true ->
        {frames, count} = frames(links, depth, [id | path], by_id, graph, count + 1)
        # What it says of the order, or names only, belongs to the name.
        {texts, frames} = Enum.split_with(frames, &(&1.note != nil and not &1.round))
        name = Enum.reduce(texts, named.(""), &said(&2, &1.note))
        {[%{step: true, frames: [text(name) | frames]} | acc], count}
    end
  end

  defp advise(_method, _entry, _depth, _path, _by_id, _graph, {acc, count})
       when count >= @max_messages,
       do: {acc, @max_messages + 1}

  defp advise(%Element{id: id} = m, entry, depth, path, by_id, graph, {acc, count}) do
    if id in path do
      {[%{method: m, recursion: true, calls: [], said: text_of(m, entry)} | acc], count + 1}
    else
      {below, count} = expand(id, depth - 1, [id | path], by_id, graph, count + 1)
      {frames, count} = framed_by(entry.round, [], depth, [id | path], by_id, graph, count)

      node =
        with_frames(%{method: m, recursion: false, calls: below, said: text_of(m, entry)}, frames)

      {[node | acc], count}
    end
  end

  # What the message to code that intercepts says of it. That round the call has
  # its note at the frame.
  defp text_of(method, entry) do
    kind = if entry.kind == "callbacks", do: "«callback» ", else: "«aspect» "
    note = if entry.side != :round, do: Aspects.note(entry)
    said(kind <> Signature.label(method) <> Aspects.said(entry), note)
  end

  # The id of the class a method belongs to, or nil.
  defp class_id(method, by_id) do
    case by_id[method.parent] do
      %{type: "unit", id: id} -> id
      _ -> nil
    end
  end

  defp synthetic?(element), do: "synthetic" in Map.get(element.attributes, "access", [])

  @doc "The number of messages below the entry message in a tree."
  @spec size([call()]) :: non_neg_integer()
  def size(tree) do
    Enum.reduce(tree, 0, fn
      %{alternatives: calls} = alt, acc -> acc + 1 + size(calls) + framed_size(alt)
      %{body: _, calls: calls} = body, acc -> acc + size(calls) + framed_size(body)
      %{prepare: _}, acc -> acc + 1
      %{proceed: true}, acc -> acc
      %{step: true} = step, acc -> acc + framed_size(step)
      %{note: _}, acc -> acc
      %{parallel: parts}, acc -> acc + size(parts(parts))
      %{blocks: _} = blocks, acc -> acc + size(in_order(blocks))
      %{unknown: calls}, acc -> acc + size(calls)
      %{begins: _, calls: calls}, acc -> acc + size(calls)
      %{choice: _, of: ways}, acc -> acc + size(Enum.concat(ways))
      call, acc -> acc + 1 + size(call.calls) + framed_size(call)
    end)
  end

  defp framed_size(call) do
    call |> Map.get(:frames, []) |> Enum.reduce(0, &(&2 + size(&1.before) + size(&1.after)))
  end

  @doc """
  The Mermaid `sequenceDiagram` of an entry point, `depth` levels deep,
  with the frames of `aspects` (see `aspects/2`), if given.
  Names are written as entity codes (see `SdmapUml.Mermaid.escape/1`).
  """
  @spec mermaid(
          entry(),
          pos_integer(),
          map(),
          map(),
          crossings(),
          dispatches(),
          SdmapUml.Prepare.builders(),
          aspects() | nil
        ) :: String.t()
  def mermaid(
        %{element: element} = entry,
        depth,
        by_id,
        calls,
        crossings \\ %{},
        dispatches \\ %{},
        builders \\ %{},
        aspects \\ nil
      ) do
    graph = graph(element, calls, crossings, dispatches, builders, aspects)
    entry |> fitting(depth, by_id, entry_graph(graph, entry)) |> elem(1)
  end

  # The tree of an entry and its text. Mermaid draws no text that is longer
  # than `@max_text`, so such a one is written `dense/1`, and if that does
  # not do, with fewer messages.
  defp fitting(entry, depth, by_id, graph, max \\ @max_messages) do
    {tree, text} = drawn(entry, depth, by_id, graph, max)
    text = if byte_size(text) > @max_text, do: dense(text), else: text
    size = byte_size(text)

    if size > @max_text and max > 1,
      do: fitting(entry, depth, by_id, graph, min(div(max * @max_text, size), div(max * 9, 10))),
      else: {tree, text}
  end

  # The same diagram in fewer characters: parentheses need no code here.
  defp dense(text) do
    text
    |> String.replace(~r/^ +/m, "")
    |> String.replace("#40;", "(")
    |> String.replace("#41;", ")")
  end

  defp drawn(%{element: element, method: method} = entry, depth, by_id, graph, max) do
    {tree, cut?} = cut_tree(method, depth, by_id, graph, max)
    {entry_frames, runs, scope} = entry_frames(entry, depth, by_id, graph)

    {tree, cut?} =
      if runs == :never,
        do: {[], false},
        else: {Commits.at_the_end(tree, scope, entry[:within]), cut?}

    first = class_of(method, by_id)

    lifelines =
      lifelines([first | around(entry_frames, classes(tree, by_id), &classes(&1, by_id))])

    ids = lifelines |> Enum.with_index() |> Map.new(fn {c, i} -> {c, "p#{i + 1}"} end)
    unread? = Map.get(entry, :unread, false)
    none = Words.about_all("no implementation in the map", unread?)
    ids = Map.merge(ids, %{no_implementation: none, unread: unread?})
    by_id = told_apart(by_id, lifelines)

    mark = Aspects.mark(runs, Map.get(entry, :received, []))

    lines =
      [
        "sequenceDiagram",
        "  participant p0 as #{label(lifeline(element))}"
      ] ++
        Enum.map(lifelines, &"  participant #{ids[&1]} as #{label(name_of(&1, by_id))}") ++
        Enum.flat_map(lifelines, &class_notes(by_id[&1], ids[&1])) ++
        frame_lines(
          entry_frames,
          "p0",
          first,
          ids,
          by_id,
          [
            "  p0->>#{ids[first]}: #{label(Signature.label(method) <> mark)}"
            | gap_notes(method, ids[first]) ++ messages(tree, first, ids, by_id)
          ]
        ) ++
        if(cut?,
          do: ["  Note over #{ids[first]}: more calls not shown"],
          else: []
        )

    {tree, lines |> Enum.reject(&(&1 == :proceed)) |> Enum.map_join(&(&1 <> "\n"))}
  end

  @doc """
  The methods that the diagram of `mermaid/8` sends messages to, in the
  order of their first message, the entry method first; each once.
  """
  @spec methods(
          entry(),
          pos_integer(),
          map(),
          map(),
          crossings(),
          dispatches(),
          SdmapUml.Prepare.builders(),
          aspects() | nil
        ) :: [SdmapSdk.Element.t()]
  def methods(
        %{element: element, method: method} = entry,
        depth,
        by_id,
        calls,
        crossings \\ %{},
        dispatches \\ %{},
        builders \\ %{},
        aspects \\ nil
      ) do
    graph = graph(element, calls, crossings, dispatches, builders, aspects)
    graph = entry_graph(graph, entry)
    {tree, _text} = fitting(entry, depth, by_id, graph)
    {entry_frames, _runs, _scope} = entry_frames(entry, depth, by_id, graph)

    [method | called([%{method: method, calls: tree, frames: entry_frames}])]
    |> Enum.reject(&(&1 == :proceed))
    |> Enum.uniq_by(& &1.id)
  end

  # Of an entry whose link names what serves it, each method it names makes
  # only these calls and uses only these contracts, and a dispatched call
  # reaches only the methods named, or all where the names hold none of them.
  defp entry_graph(graph, %{calls: only}) when is_map(only),
    do: Enum.reduce(only, graph, &named/2)

  defp entry_graph(graph, _entry), do: graph

  defp named({{:uses, id}, named}, graph) do
    used = graph |> elem(1) |> Map.get(id, []) |> Enum.filter(&(&1.contract.id in named))
    put_elem(graph, 1, Map.put(elem(graph, 1), id, used))
  end

  defp named({id, named}, {calls, crossings, dispatches, builders, aspects, chain}) do
    {made, dispatches} =
      calls
      |> Map.get(id, [])
      |> Enum.flat_map_reduce(dispatches, fn to, dispatches ->
        case Enum.filter(Map.get(dispatches, {id, to}, []), &(&1.id in named)) do
          [] -> {if(to in named, do: [to], else: []), dispatches}
          methods -> {[to], Map.put(dispatches, {id, to}, methods)}
        end
      end)

    {Map.put(calls, id, made), crossings, dispatches, builders, aspects, chain}
  end

  # The frames round the whole diagram: what intercepts the entry method
  # and the entry element (with side "in"), and whether they let it run.
  defp entry_frames(_entry, _depth, _by_id, {_, _, _, _, nil, _}), do: {[], :always, nil}

  defp entry_frames(%{method: method} = entry, depth, by_id, {_, _, _, _, aspects, _} = graph) do
    interceptors = interceptors(aspects)

    contract =
      entry.element.id |> interceptors.() |> Enum.filter(&(&1.attributes["side"] == "in"))

    at = Passing.entered(entry[:beans])

    links =
      Passing.through(interceptors.(method.id), at, nil, class_id(method, by_id)) ++ contract

    {frames, _} = frames(links, depth, [method.id], by_id, graph, 0)
    {frames, runs(links, aspects), Transaction.scope(for l <- links, do: {l, by_id[l.from]})}
  end

  defp called(tree) do
    Enum.flat_map(tree, fn
      %{alternatives: calls} = alt ->
        frames = Map.get(alt, :frames, [])

        around(frames, called(calls), &called/1)

      %{body: _, calls: calls} = body ->
        around(Map.get(body, :frames, []), called(calls), &called/1)

      %{prepare: _} ->
        []

      %{note: _} ->
        []

      %{parallel: parts} ->
        parts |> parts() |> called()

      %{blocks: _} = blocks ->
        blocks |> in_order() |> called()

      %{unknown: calls} ->
        called(calls)

      %{begins: _, calls: calls} ->
        called(calls)

      %{choice: _, of: ways} ->
        ways |> Enum.concat() |> called()

      %{proceed: true} ->
        [:proceed]

      %{step: true, frames: frames} ->
        around(frames, [], &called/1)

      %{contract: _} = use ->
        frames = Map.get(use, :frames, [])

        around(frames, called(use.calls), &called/1)

      call ->
        frames = Map.get(call, :frames, [])

        around(frames, [call.method | called(call.calls)], &called/1)
    end)
  end

  # What is there of the frames round `inner`, the first outermost: what
  # `items` gives for the calls of the code that intercepts, and `inner`
  # where that code goes on (`:proceed`), or else behind the calls before.
  defp around(frames, inner, items) do
    List.foldr(frames, inner, fn frame, inner ->
      List.foldr(frame.before, inner ++ items.(frame.after), &proceeding(items.([&1]), &2))
    end)
  end

  defp proceeding(items, inner) do
    case Enum.split_while(items, &(&1 != :proceed)) do
      {before, [:proceed | later]} -> before ++ inner ++ later
      {before, []} -> before ++ inner
    end
  end

  defp messages(tree, from, ids, by_id, arrow \\ "->>") do
    Enum.flat_map(tree, fn
      %{alternatives: calls, called: called} = alt ->
        name = called_name(called, by_id) <> Aspects.mark(Map.get(alt, :runs, :always))
        inner = alternatives_messages(calls, name, from, ids, by_id, arrow)
        frame_lines(Map.get(alt, :frames, []), ids[from], from, ids, by_id, inner)

      %{prepare: prepared} ->
        ["  Note over #{ids[from]}: #{label(SdmapUml.Prepare.label(prepared))}"]

      %{note: :jumps} ->
        ["  Note over #{ids[from]}: #{Frames.no_blocks()}"]

      %{unknown: calls} ->
        ["  opt condition unknown"] ++
          Frames.indent(messages(calls, from, ids, by_id, arrow)) ++ ["  end"]

      %{choice: choice, of: ways} ->
        ways
        |> Enum.map(&messages(&1, from, ids, by_id, arrow))
        |> Choices.lines(choice, ids[from])

      %{blocks: _} = blocks ->
        block_lines(blocks, ids[from], &messages(&1, from, ids, by_id, arrow))

      %{above: %Element{} = called} ->
        ["  Note over #{ids[from]}: #{label(called_name(called, by_id) <> " as above")}"]

      %{note: note, for: calls} ->
        ["  Note over #{ids[from]}: #{label(note(note, note_names(note, calls)))}"]

      # Its open arrow says enough of one task with nothing beside it.
      %{parallel: [{:task, calls}]} ->
        messages(calls, from, ids, by_id, "-)")

      %{parallel: parts} ->
        write = fn
          :rest, calls -> messages(calls, from, ids, by_id, arrow)
          _task, calls -> messages(calls, from, ids, by_id, "-)")
        end

        part_lines(parts, write) ++ ["  end"]

      %{proceed: true} ->
        [:proceed]

      %{step: true, frames: frames} ->
        frame_lines(frames, ids[from], from, ids, by_id, [])

      %{delivered: true, contract: contract} = use ->
        lines = handled(use, contract, ids, by_id)

        case Words.sent(use.often, contract.name) do
          nil -> lines
          {block, text} -> ["  #{block} #{label(text)}"] ++ Frames.indent(lines) ++ ["  end"]
        end

      %{contract: contract} = use ->
        arrow = if use.async, do: "-)", else: "->>"
        line = "  #{ids[from]}#{arrow}#{ids[contract.id]}: #{label(use.does)}"

        order =
          if use.any_order and use[:above] == nil,
            do: ["  Note right of #{ids[contract.id]}: #{Words.any_order()}"],
            else: []

        inner =
          [line | above(use, ids[contract.id])] ++
            order ++ unserved(use, ids) ++ handled(use, contract, ids, by_id)

        lines = frame_lines(Map.get(use, :frames, []), ids[from], contract.id, ids, by_id, inner)
        if use.fails, do: ["  opt if it fails"] ++ Frames.indent(lines) ++ ["  end"], else: lines

      call ->
        to = class_of(call.method, by_id)
        arrow = if Map.get(call, :async), do: "-)", else: arrow
        mark = Aspects.mark(Map.get(call, :runs, :always), Map.get(call, :received, []))
        text = Signature.label(call.method) <> mark
        line = "  #{ids[from]}#{arrow}#{ids[to]}: #{label(text)}"

        inner =
          if call.recursion,
            do: [line, "  Note right of #{ids[to]}: recursion"],
            else:
              [line | above(call, ids[to])] ++
                deeper(call, ids[to]) ++
                gaps(call, ids[to]) ++ messages(call.calls, to, ids, by_id)

        frame_lines(Map.get(call, :frames, []), ids[from], to, ids, by_id, inner)
    end)
  end

  defp unserved(%{unserved: type} = use, ids)
       when is_binary(type) and not is_map_key(use, :above),
       do: ["  Note right of #{ids[use.contract.id]}: #{Words.unserved(type, ids.unread)}"]

  defp unserved(_use, _ids), do: []

  defp above(%{above: true}, at), do: ["  Note right of #{at}: as above"]
  defp above(_call, _at), do: []

  defp deeper(%{cut: true} = call, at) when not is_map_key(call, :above),
    do: ["  Note right of #{at}: #{Words.deeper()}"]

  defp deeper(_call, _at), do: []

  # What the map does not know of a method, where the diagram shows what it
  # does.
  defp gaps(%{above: true}, _at), do: []
  defp gaps(%{method: method}, at), do: gap_notes(method, at)

  # What is not known of a class counts for each of its methods.
  defp class_notes(%{type: "unit"} = class, at),
    do: for(text <- Gaps.texts(class), do: "  Note over #{at}: #{label(text)}")

  defp class_notes(_other, _at), do: []

  defp gap_notes(method, at),
    do: for(text <- Gaps.texts(method), do: "  Note right of #{at}: #{label(text)}")

  # What stands in the blocks of a method: a call that it makes at several
  # places at each of them, but what a long one does only at the first.
  defp block_lines(%{blocks: blocks, at: at, of: method}, from, write) do
    draw = fn {n, calls}, drawn ->
      calls = if n in drawn, do: Enum.map(calls, &short/1), else: calls
      {write.(calls), MapSet.put(drawn, n)}
    end

    at_node = &Enum.flat_map_reduce(at[&1], &2, draw)
    blocks |> Frames.lines(method, from, MapSet.new(), at_node) |> elem(0)
  end

  defp short(call) do
    case size([call]) > @repeated && call do
      %{method: _} -> %{call | calls: []} |> Map.delete(:frames) |> Map.put(:above, true)
      %{contract: _} -> %{call | calls: []} |> Map.delete(:frames) |> Map.put(:above, true)
      %{alternatives: _} -> %{above: call.called}
      _ -> call
    end
  end

  defp part_lines(parts, write) do
    parts
    |> Enum.with_index()
    |> Enum.flat_map(fn {{kind, calls}, i} -> [part(kind, i) | write.(kind, calls)] end)
  end

  @doc "The line that opens a part of a `par` fragment, its first with `i` 0."
  @spec part(:task | :several | :rest, non_neg_integer()) :: String.t()
  def part(kind, i), do: if(i == 0, do: "  par ", else: "  and ") <> part(kind)

  @doc "What a part of a `par` fragment is."
  @spec part(:task | :several | :rest) :: String.t()
  def part(kind), do: @parts[kind]

  @doc "The text of a note on what a method waits for, starts or does not run, by the first of its names."
  @spec note(:waits | :starts | :unheard, [String.t()]) :: String.t()
  def note(kind, names) do
    names = Enum.uniq(names)
    more = if length(names) > @max_names, do: ["…"], else: []
    @notes[kind] <> Enum.join(Enum.take(names, @max_names) ++ more, ", ")
  end

  # A listener that does not run has no message with its signature.
  defp note_names(:unheard, calls),
    do: for(%{method: method} <- calls, do: Signature.label(method))

  defp note_names(_note, calls), do: Enum.flat_map(calls, &called_names/1)

  defp called_names(%{called: called}), do: [called.name]
  defp called_names(%{method: method}), do: [method.name]
  defp called_names(%{contract: contract}), do: [contract.name]

  defp called_names(%{blocks: _} = blocks),
    do: blocks |> in_order() |> Enum.flat_map(&called_names/1)

  defp called_names(%{unknown: calls}), do: Enum.flat_map(calls, &called_names/1)
  defp called_names(%{begins: _, calls: calls}), do: Enum.flat_map(calls, &called_names/1)

  defp called_names(%{choice: _, of: ways}),
    do: ways |> Enum.concat() |> Enum.flat_map(&called_names/1)

  defp called_names(%{parallel: parts}), do: parts |> parts() |> Enum.flat_map(&called_names/1)
  defp called_names(_call), do: []

  # What stands round lines, the first outermost: the messages to the code that
  # runs, and for a frame `round` them a rect with a note over the caller (a
  # participant id) and the callee.
  defp frame_lines(frames, from_id, to, ids, by_id, inner) do
    over =
      if from_id == ids[to], do: from_id, else: "#{from_id},#{ids[to]}"

    List.foldr(frames, inner, &one_frame(&1, over, &2, from_id, ids, by_id))
  end

  defp one_frame(frame, over, inner, from_id, ids, by_id) do
    note =
      if frame.note, do: ["  Note over #{over}: #{Mermaid.escape_lines(frame.note)}"], else: []

    lines = note ++ around([frame], inner, &advice_messages(&1, from_id, ids, by_id))
    if frame.round, do: ["  rect rgba(127, 127, 127, 0.12)" | lines] ++ ["  end"], else: lines
  end

  defp advice_messages(calls, from_id, ids, by_id) do
    Enum.flat_map(calls, fn
      %{step: true, frames: frames} ->
        List.foldr(frames, [], &one_frame(&1, from_id, &2, from_id, ids, by_id))

      call ->
        to = class_of(call.method, by_id)
        line = "  #{from_id}->>#{ids[to]}: #{label(call.said)}"

        inner =
          if call.recursion,
            do: [line, "  Note right of #{ids[to]}: recursion"],
            else: [line | gaps(call, ids[to]) ++ messages(call.calls, to, ids, by_id)]

        frame_lines(Map.get(call, :frames, []), from_id, to, ids, by_id, inner)
    end)
  end

  # The messages from a contract to the methods that handle it, and behind one with a
  # transaction of its own to those that wait for its end.
  defp handled(use, contract, ids, by_id) do
    Enum.flat_map(use.calls, fn
      %{method: _} = call ->
        arrow = if MapSet.member?(use.synchronous, call.method.id), do: "->>", else: "-)"
        messages([call], contract.id, ids, by_id, arrow)

      other ->
        messages([other], contract.id, ids, by_id)
    end)
  end

  # An alt fragment that names the called method, one alternative per
  # call, labelled with its class; a note if there is none.
  defp alternatives_messages([], name, from, ids, _by_id, _arrow) do
    [
      "  alt #{Mermaid.escape_wrapped(name)}",
      "  Note over #{ids[from]}: #{ids.no_implementation}",
      "  end"
    ]
  end

  defp alternatives_messages(calls, name, from, ids, by_id, arrow) do
    calls
    |> Enum.with_index()
    |> Enum.flat_map(fn {call, i} ->
      # The calls of the body of a lambda are the caller's.
      {method, mark, lines} =
        case call do
          %{body: body} ->
            lines = gap_notes(body, ids[from]) ++ messages(call.calls, from, ids, by_id, arrow)
            frames = Map.get(call, :frames, [])

            {body, Aspects.mark(Map.get(call, :runs, :always)),
             frame_lines(frames, ids[from], from, ids, by_id, lines)}

          call ->
            {call.method, "", messages([call], from, ids, by_id, arrow)}
        end

      class = alternative(method, name_of(class_of(method, by_id), by_id)) <> mark

      head =
        if i == 0,
          do: "  alt #{Mermaid.escape_wrapped(name <> ": " <> class)}",
          else: "  else #{Mermaid.escape_wrapped(class)}"

      [head | lines]
    end)
    |> noted(ids[from])
    |> Kernel.++(["  end"])
  end

  # Mermaid cannot place a frame without anything in it, such as of a lambda
  # that makes no calls, and then draws the rest of the diagram over it.
  defp noted(lines, from) do
    if Enum.all?(lines, &(is_binary(&1) and String.starts_with?(&1, ["  alt ", "  else "]))),
      do: lines ++ ["  Note over #{from}: makes no calls"],
      else: lines
  end

  @doc """
  The label of an alternative of a dispatched call: the name of the
  method's class; for the body of a lambda (a synthetic method, but no bridge, see
  `implementations/2`), the class, `λ` and the first line
  of its code, if its control flow has lines, such as `Client λ:12`, since
  a class may hold several lambdas.
  """
  @spec alternative(SdmapSdk.Element.t(), String.t()) :: String.t()
  def alternative(method, class) do
    nodes =
      case Map.get(method.attributes, "control_flow") do
        %{"nodes" => nodes} when is_list(nodes) -> nodes
        _ -> []
      end

    lines = for %{"line" => line} when is_integer(line) <- nodes, do: line

    cond do
      not lambda_body?(method) -> class
      lines == [] -> class <> " λ"
      true -> "#{class} λ:#{Enum.min(lines)}"
    end
  end

  defp lambda_body?(method),
    do: synthetic?(method) and "bridge" not in method.attributes["access"]

  # The called method of a dispatched call with its class, such as
  # `Greeting.greet()`.
  defp called_name(called, by_id) do
    case by_id[called.parent] do
      %{type: "unit"} = class -> class.name <> "." <> called.name
      _ -> called.name
    end
  end

  defp classes(tree, by_id) do
    Enum.flat_map(tree, fn
      %{alternatives: calls} = alt ->
        frames = Map.get(alt, :frames, [])

        around(frames, classes(calls, by_id), &classes(&1, by_id))

      %{body: _, calls: calls} = body ->
        around(Map.get(body, :frames, []), classes(calls, by_id), &classes(&1, by_id))

      %{prepare: _} ->
        []

      %{note: _} ->
        []

      %{parallel: parts} ->
        parts |> parts() |> classes(by_id)

      %{blocks: _} = blocks ->
        blocks |> in_order() |> classes(by_id)

      %{unknown: calls} ->
        classes(calls, by_id)

      %{choice: _, of: ways} ->
        ways |> Enum.concat() |> classes(by_id)

      %{proceed: true} ->
        [:proceed]

      %{step: true, frames: frames} ->
        around(frames, [], &classes(&1, by_id))

      %{contract: contract} = use ->
        frames = Map.get(use, :frames, [])

        around(frames, [contract.id | classes(use.calls, by_id)], &classes(&1, by_id))

      call ->
        frames = Map.get(call, :frames, [])

        called = [class_of(call.method, by_id) | classes(call.calls, by_id)]
        around(frames, called, &classes(&1, by_id))
    end)
  end

  defp lifelines(classes), do: classes |> Enum.reject(&(&1 == :proceed)) |> Enum.uniq()

  # The class a method belongs to, or the method itself if its parent is
  # not in the map.
  defp class_of(method, by_id) do
    case by_id[method.parent] do
      %{type: "unit", id: id} -> id
      _ -> method.id
    end
  end

  # Classes of the same name among the lifelines get as much of their whole
  # name as tells them apart.
  defp told_apart(by_id, lifelines) do
    classes = for id <- lifelines, %{type: "unit"} = class <- [by_id[id]], do: class

    classes
    |> Names.apart(&Names.of_class/1, &%{&1 | name: &2})
    |> Enum.reduce(by_id, &Map.put(&2, &1.id, &1))
  end

  defp name_of(id, by_id), do: lifeline(by_id[id])

  # The name of a lifeline: that of its element, and behind that of a
  # contract its technology, as the view with abstractions writes it, so
  # that a class and the event of its name differ.
  defp lifeline(%{name: name, attributes: %{"contract" => %{"technology" => technology}}})
       when is_binary(technology),
       do: "#{name} (#{technology})"

  defp lifeline(%{name: name}), do: name

  defp label(""), do: " "
  defp label(text), do: Mermaid.escape(text)
end
