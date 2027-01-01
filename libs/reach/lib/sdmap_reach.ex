# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach do
  @moduledoc """
  Where a chain goes on from a contract, as steps 3 and 5 of the
  specification's "Following a chain" say, for every reader of a map: the
  core's query (through its index and its scan) and the outputs that
  follow a call to the code that handles it (`offerers/2`).

    * From a contract, to the contracts of the same contract id and those
      that a `matches` link joins with one of them, of the same concept.
      Their realization links with role `in` lead to the code.
    * A `configuration` contract ends the chain.
    * A `data` contract ends the chain too, unless a `trigger` stands for
      data arriving there: a trigger of the same technology, namespace and
      address, or one that a `matches` link joins with it. Then the chain
      goes on to those triggers (and to the code that handles them)
      instead.

  And which contracts the code of an artifact uses that several
  applications contain, as rule 9 says (`homes/2`, `home/2`, `behind/4`,
  `own/3`, `uses/1`, `others/2`).
  """

  alias SdmapReach.{Concurrent, Transaction}
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  @offer_links ~w(exposes listens handles offers)
  @use_links ~w(publishes reads reads_resource requests writes)

  @typedoc """
  How the map is read: `same` gives the contracts of a contract id,
  `matched` the contracts that a `matches` link joins with a contract, and
  `offers` (needed by `offerers/2` only) the links to a contract with the
  element each comes from (`nil` if it is not in the map).
  """
  @type access :: %{
          required(:same) => (String.t() -> [Element.t()]),
          required(:matched) => (Element.t() -> [Element.t()]),
          optional(:offers) => (Element.t() -> [{Link.t(), Element.t() | nil}])
        }

  @doc """
  Whether the chain ends at `contract`, and the contracts whose code it
  goes on to (for an ending contract: those of a chain that starts there),
  sorted by id, without repeats.
  """
  @spec from(Element.t(), access()) :: {boolean(), [Element.t()]}
  def from(%Element{} = contract, access) do
    concept = Contract.concept(contract.type)
    group = with_self(access.same.(contract_id(contract)), contract)
    joined = group |> Enum.flat_map(access.matched) |> Enum.flat_map(&same_of(&1, access))
    base = sorted(group ++ Enum.filter(joined, &(Contract.concept(&1.type) == concept)))

    case concept do
      "configuration" ->
        {true, base}

      "data" ->
        case sorted(triggers(contract, access) ++ of_concept(joined, "trigger")) do
          [] -> {true, base}
          triggers -> {false, triggers}
        end

      _ ->
        {false, base}
    end
  end

  @doc """
  The contracts from which a chain goes on to `contract`, the reverse of
  `from/2`: those of the same contract id and those a `matches` link joins
  with one of them, of the same concept, and for a `trigger`, the data
  contracts it stands for data arriving at. Sorted by id, without repeats.
  """
  @spec to(Element.t(), access()) :: [Element.t()]
  def to(%Element{} = contract, access) do
    concept = Contract.concept(contract.type)
    group = with_self(access.same.(contract_id(contract)), contract)
    joined = group |> Enum.flat_map(access.matched) |> Enum.flat_map(&same_of(&1, access))
    base = group ++ Enum.filter(joined, &(Contract.concept(&1.type) == concept))

    case concept do
      "trigger" -> sorted(base ++ data(contract, access) ++ of_concept(joined, "data"))
      _ -> sorted(base)
    end
  end

  @doc """
  The code that offers `contract`, where a chain goes on to (`from/2`):
  the elements other than contracts with an `exposes`, `listens`, `handles` or
  `offers` link to one of those contracts, each once, with that link and
  whether it is only possible (its contract has another contract id, joined
  by a `matches` link, or the link is not sure (`unsure?/1`)). Sorted as they
  run: what is only possible last, unless the map gives it a `precedence`, listeners that run
  later (`SdmapReach.Concurrent.later/1`) behind those that the sender waits for, then by
  `precedence`, those without one behind the others, link type, key and id.
  """
  @spec offerers(Element.t(), access()) :: [{Link.t(), Element.t(), boolean()}]
  def offerers(%Element{} = contract, access) do
    {_ends, contracts} = from(contract, access)
    own = contract_id(contract)

    for c <- contracts,
        {l, m} <- access.offers.(c),
        l.type in @offer_links,
        m != nil and Contract.concept(m.type) == nil do
      {l, m, contract_id(c) != own or unsure?(l)}
    end
    |> Enum.sort_by(fn {l, m, possible} ->
      # No number: an atom comes behind all of them.
      given = l.attributes["precedence"] || :last
      late? = {Concurrent.later(l) != [], Transaction.end_of(l) == :behind}
      {possible and given == :last, late?, given, possible, l.type, m.key, m.id}
    end)
    |> Enum.uniq_by(fn {_, m, _} -> m.id end)
  end

  @doc """
  Whether a link leaves open if what it says holds: one that says so itself
  (`SdmapSdk.Link.possible?/1`), and that of a listener with a `condition`, which the
  map does not evaluate.
  """
  @spec unsure?(Link.t()) :: boolean()
  def unsure?(%Link{type: "listens", attributes: %{"condition" => _}}), do: true
  def unsure?(%Link{} = link), do: Link.possible?(link)

  @doc """
  Whether what a link leads to runs where its code does: only possibly where
  the link says so (`unsure?/1`), for a call of code of an object that a library
  gets (`handed`), and for a write that may not be stored (`unstored?/1`). A step of a chain that code which intercepts it keeps from
  running says so in the same attribute (`:never`).
  """
  @spec runs(Link.t()) :: SdmapSdk.Aspect.Index.runs()
  def runs(%Link{attributes: %{"runs" => "never"}}), do: :never
  def runs(%Link{type: "calls", attributes: %{"handed" => true}}), do: :possible
  def runs(%Link{type: "writes", attributes: %{"persists" => "possible"}}), do: :possible
  def runs(%Link{} = link), do: if(unsure?(link), do: :possible, else: :always)

  @doc """
  Whether the caller leaves alone what a method returns that does nothing outside the
  application unless that is used (`unused`, see `SdmapReach.Results`). A chain does not
  follow such a call.
  """
  @spec unused?(Link.t()) :: boolean()
  def unused?(%Link{attributes: attributes}), do: attributes["unused"] == true

  @doc """
  Whether what a `writes` link writes, or what the method that a `calls` link
  leads to writes itself to a relational table (`losable?/2`), may not be
  stored, as the code runs in a transaction that only reads or that it may roll
  back (`persists`).
  """
  @spec unstored?(Link.t()) :: boolean()
  def unstored?(%Link{attributes: attributes}), do: attributes["persists"] == "possible"

  @doc """
  Whether an exception after it undoes what a link writes, or what the method that it
  leads to writes to relational tables (`persists`).
  """
  @spec undone?(Link.t()) :: boolean()
  def undone?(%Link{attributes: attributes}), do: attributes["persists"] == "unless_error"

  @doc """
  Whether a transaction that only reads or is rolled back may lose what a link
  writes to its target: rows of a relational table, not a file or a message.
  """
  @spec losable?(Link.t(), Element.t() | nil) :: boolean()
  def losable?(%Link{type: "writes"}, %Element{attributes: %{"contract" => contract}}),
    do: Contract.relational?(contract["technology"])

  def losable?(_link, _target), do: false

  @doc "The `calls` links that are `unstored?/1`, as calling and called method."
  @spec unstored([Link.t()]) :: MapSet.t({String.t(), String.t()})
  def unstored(links) do
    for %Link{type: "calls"} = l <- links, unstored?(l), into: MapSet.new(), do: {l.from, l.to}
  end

  @doc "When a link's data is written, if not where the code asks for it (`deferred`), as outputs say it, or nil."
  @spec deferred(Link.t()) :: String.t() | nil
  def deferred(%Link{attributes: %{"deferred" => "transaction"}}),
    do: "at the end of the transaction"

  def deferred(%Link{}), do: nil

  @doc "What outputs say beside a link: why it may not store its data (`unstored?/1`), or `deferred/1`."
  @spec stored(Link.t()) :: String.t() | nil
  def stored(%Link{type: "writes", attributes: %{"persists" => "possible"}}),
    do: "in a transaction that only reads or may be rolled back"

  def stored(%Link{} = link), do: deferred(link)

  @doc """
  The access for a map given as lists of elements and links, for readers
  without an index of their own.
  """
  @spec access([Element.t()], [Link.t()]) :: access()
  def access(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    same =
      elements
      |> Enum.filter(&(Contract.concept(&1.type) != nil))
      |> Enum.group_by(&contract_id/1)
      |> Map.new(fn {id, list} -> {id, Enum.sort_by(list, & &1.id)} end)

    matched =
      for l <- links,
          l.type == "matches",
          {a, b} <- [{l.from, l.to}, {l.to, l.from}],
          other = by_id[b],
          other != nil,
          reduce: %{} do
        acc -> Map.update(acc, a, [other], &[other | &1])
      end

    offers =
      for l <- links, l.type in @offer_links, reduce: %{} do
        acc -> Map.update(acc, l.to, [{l, by_id[l.from]}], &[{l, by_id[l.from]} | &1])
      end

    %{
      same: &Map.get(same, &1, []),
      matched: &(matched |> Map.get(&1.id, []) |> Enum.sort_by(fn e -> e.id end)),
      offers: &Map.get(offers, &1.id, [])
    }
  end

  @typedoc """
  Where a chain is: the application, as the source of its contracts; `nil`
  where that is not known or makes no difference (`homes/2`). In code
  behind an entry whose link names the calls that serve it (attribute
  `calls`) or the contracts used for it (`uses`), with these. In a method that is called in a transaction which
  may lose its data (`unstored?/1`), `{:reading, home}`, and in one that does nothing
  as its caller leaves alone what it returns (`unused?/1`), `{:unused, home}`.
  """
  @type home ::
          application() | {application(), named()} | {:reading | :unused, home()}

  @typedoc """
  What the link of an entry names: by method the methods that it calls for the
  entry, and as `{:uses, method}` the contracts that it uses for it.
  """
  @type named :: %{(String.t() | {:uses, String.t()}) => [String.t()]}

  @typedoc "The source of an application's contracts, or nil."
  @type application :: String.t() | nil

  @doc "The application of a chain, without the calls that serve its entry."
  @spec application(home()) :: application()
  def application({kind, home}) when kind in [:reading, :unused], do: application(home)
  def application({application, _calls}), do: application
  def application(application), do: application

  @doc "Where a chain is in the method that a link of a method in `home` leads to."
  @spec called(Link.t(), home()) :: home()
  def called(link, {kind, home}) when kind in [:reading, :unused], do: called(link, home)

  def called(%Link{type: "calls"} = link, home) do
    cond do
      unused?(link) -> {:unused, home}
      unstored?(link) -> {:reading, home}
      true -> home
    end
  end

  def called(_link, home), do: home

  @doc """
  The sources of the applications that share code, sorted. An artifact
  that several applications contain is in the map once, though it runs in
  each of them: where it uses what each application has for itself (its
  events, its tables), it has a realization link of one type to the
  contract of each, of one technology and address. `element` gives an
  element by its id.
  """
  @spec homes([Link.t()], (String.t() -> Element.t() | nil)) :: [String.t()]
  def homes(links, element) do
    # Only code that leads to contracts of several sources can use copies.
    {_source, several} =
      for %Link{from: from, to: to} <- links,
          %Element{attributes: %{"contract" => _}, source: source} <- [element.(to)],
          reduce: {%{}, %{}} do
        {first, several} ->
          case first do
            %{^from => ^source} -> {first, several}
            %{^from => _other} -> {first, Map.put(several, from, true)}
            _ -> {Map.put(first, from, source), several}
          end
      end

    for(
      %Link{from: from} = l when is_map_key(several, from) <- links,
      c = element.(l.to),
      key = copy(l, c),
      do: {{from, key}, c.source}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {_use, sources} -> several(Enum.uniq(sources)) end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp several([_one]), do: []
  defp several(sources), do: sources

  @doc """
  The application a chain is in once it has come to `contract`: its
  source, if that is one of `homes`.
  """
  @spec home(Element.t() | nil, [String.t()]) :: application()
  def home(%Element{source: source}, homes), do: if(source in homes, do: source)
  def home(nil, _homes), do: nil

  @doc """
  The application a chain is in at the code that `link` leads to from a
  contract: that of the contract the code offers (`home/2`; `element`
  gives an element by its id), with what the link names (`named/1`). Code that
  intercepts there runs in the application the chain is in (`home`).
  """
  @spec behind(Link.t(), home(), (String.t() -> Element.t() | nil), [String.t()]) :: home()
  def behind(%Link{type: "intercepts"}, home, _element, _homes), do: application(home)

  def behind(%Link{to: to} = link, _home, element, homes) do
    application = if homes != [], do: home(element.(to), homes)
    named = named(link)
    home = if named, do: {application, named}, else: application
    if unstored?(link), do: {:reading, home}, else: home
  end

  @doc """
  What the link of an entry names (its attributes `calls` and `uses`), or
  `nil`.
  """
  @spec named(Link.t()) :: named() | nil
  def named(%Link{attributes: attributes}) do
    case attributes do
      %{"uses" => uses} ->
        Enum.into(uses, attributes["calls"] || %{}, fn {id, to} -> {{:uses, id}, to} end)

      %{"calls" => calls} when is_map(calls) ->
        calls

      _ ->
        nil
    end
  end

  @doc "Whether an entry that names `named` says what the method calls or uses."
  @spec names?(named(), String.t()) :: boolean()
  def names?(named, method),
    do: is_map_key(named, method) or is_map_key(named, {:uses, method})

  @doc "Whether code uses `contract` for an entry that names `named`."
  @spec uses?(named(), String.t(), String.t()) :: boolean()
  def uses?(named, method, contract) do
    case named do
      %{{:uses, ^method} => contracts} -> contract in contracts
      _ -> true
    end
  end

  @doc """
  The `steps` of code that a chain in the application `home` follows
  (rule 9): of steps of one link type to the contract of several
  applications, only the one to the contract of `home`, if there is one, and
  of a method whose entry names what it `uses`, only these contracts.
  `step` gives the link and the target of a step. Steps that are links have
  `persists` where the chain is in a transaction that may lose what they write
  (`losable?/2`). Where it is in code whose result is `unused?/1`, it follows none.
  """
  @spec own([step], home(), (step -> {Link.t(), Element.t() | nil})) :: [step] when step: var
  def own(steps, nil, _step), do: steps
  def own(_steps, {:unused, _home}, _step), do: []

  def own(steps, {:reading, home}, step) do
    for s <- own(steps, home, step) do
      {link, target} = step.(s)

      if is_struct(s, Link) and losable?(link, target),
        do: %{s | attributes: Map.put(s.attributes, "persists", "possible")},
        else: s
    end
  end

  def own(steps, {application, named}, step) do
    for s <- own(steps, application, step),
        {link, _target} = step.(s),
        link.type not in @use_links or uses?(named, link.from, link.to),
        do: s
  end

  def own(steps, home, step) do
    keyed = for s <- steps, {link, target} = step.(s), do: {s, copy(link, target), target}

    here =
      for {_s, key, %Element{source: ^home}} <- keyed, key != nil, into: MapSet.new(), do: key

    for {s, key, target} <- keyed,
        key == nil or target.source == home or not MapSet.member?(here, key),
        do: s
  end

  @doc """
  The `steps` along one link of code (each the link, the element and
  whether it is reached by dispatch) that a chain in `home` follows: of a
  method that its entry names (attribute `calls`), only the calls that
  serve the entry, and of a dispatched call the methods named, or all if
  the names say nothing about methods that it may run (`counts?`, see
  `SdmapReach.Dispatch.counts?/3`).
  """
  @spec serving([step], home(), (Element.t() -> boolean())) :: [step]
        when step: {Link.t(), Element.t(), boolean()}
  def serving(steps, {:reading, home}, counts?), do: serving(steps, home, counts?)

  def serving([{%Link{type: "calls", from: from}, _, _} | _] = steps, {_, calls}, counts?)
      when is_map_key(calls, from) do
    named = for {_, m, _} = step <- steps, m.id in calls[from], do: step
    if Enum.any?(named, fn {_, m, _} -> counts?.(m) end) or named == [], do: named, else: steps
  end

  def serving(steps, _home, _counts?), do: steps

  @typedoc "How the code of a method uses contracts, and in which sources, for `others/2`."
  @type uses :: %{
          contracts: %{String.t() => [{term(), String.t()}]},
          sources: %{term() => [String.t()]}
        }

  @doc "The uses of the methods, by their id, that lead there by `steps`: links with their targets."
  @spec uses([{Link.t(), Element.t() | nil}]) :: %{String.t() => uses()}
  def uses(steps) do
    for(
      {l, %Element{} = t} <- steps,
      key = copy(l, t),
      do: {l.from, contract_id(t), key, t.source}
    )
    |> Enum.group_by(&elem(&1, 0))
    |> Map.new(fn {from, all} ->
      {from,
       %{
         contracts: Enum.group_by(all, &elem(&1, 1), &{elem(&1, 2), elem(&1, 3)}),
         sources:
           all
           |> Enum.group_by(&elem(&1, 2), &elem(&1, 3))
           |> Map.new(fn {key, sources} -> {key, Enum.uniq(sources)} end)
       }}
    end)
  end

  @doc """
  The applications that a chain is not in if code with the `uses` (`uses/1`) goes on
  to `contract`: the sources of the other contracts that the code uses in the
  same way, one for each application, sorted.
  """
  @spec others(uses() | nil, Element.t()) :: [String.t()]
  def others(nil, _contract), do: []

  def others(uses, contract) do
    to = Map.get(uses.contracts, contract_id(contract), [])
    own = Enum.map(to, &elem(&1, 1))

    for({key, _source} <- to, source <- uses.sources[key], source not in own, do: source)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # What tells the contracts apart that code uses in the same way, one
  # for each application: the link type, and the type, technology and
  # address of the contract.
  defp copy(%Link{type: type}, %Element{type: kind, attributes: %{"contract" => contract}}) do
    with true <- is_map_key(Contract.realization_links(), type),
         %{"technology" => technology, "address" => address} <- contract,
         do: {type, kind, technology, address},
         else: (_ -> nil)
  end

  defp copy(_link, _target), do: nil

  @doc "Whether the chain ends at `contract`; see `from/2`."
  @spec ends?(Element.t(), access()) :: boolean()
  def ends?(contract, access), do: contract |> from(access) |> elem(0)

  @doc "The contract id of a contract element (its id if it has none)."
  @spec contract_id(Element.t()) :: String.t()
  def contract_id(element), do: get_in(element.attributes, ["contract", "id"]) || element.id

  @doc """
  The operation, as its technology and address, that a call of the method
  `key` (its element `callee`, if the map has it) from `caller` makes, or
  `nil`: a stub method (`role: "stub"` in the attribute of a technology,
  such as `grpc`), or a method of the `stub` class of one of the caller's
  `requests` in such an attribute, named after the operation (`getQuote`
  for `pkg.Pricing/GetQuote`).
  """
  @spec stub_address(Element.t(), String.t(), Element.t() | nil) :: {String.t(), String.t()} | nil
  def stub_address(caller, key, callee),
    do: stub_role(callee) || stub_request(caller, key)

  defp stub_role(nil), do: nil

  defp stub_role(%Element{attributes: attributes}) do
    Enum.find_value(Enum.sort(attributes), fn
      {technology, %{"role" => "stub", "address" => address}} -> {technology, address}
      _ -> nil
    end)
  end

  defp stub_request(caller, key) do
    [class | rest] = String.split(key, "#", parts: 2)
    name = rest |> List.first("") |> String.split("(", parts: 2) |> hd()

    caller.attributes
    |> Enum.sort()
    |> Enum.flat_map(fn
      {technology, %{"requests" => [_ | _] = requests}} ->
        Enum.map(requests, &{technology, &1["stub"], &1["address"]})

      _ ->
        []
    end)
    |> Enum.find_value(fn {technology, stub, address} ->
      if stub == class and is_binary(address) and rpc_name(address) == name,
        do: {technology, address}
    end)
  end

  defp rpc_name(address) do
    case address |> String.split("/") |> List.last() do
      <<first::utf8, rest::binary>> -> String.downcase(<<first::utf8>>) <> rest
      other -> other
    end
  end

  # The triggers of the same technology, namespace and address.
  defp triggers(contract, access) do
    case Map.get(contract.attributes, "contract") do
      %{"technology" => technology, "address" => address} = c
      when is_binary(technology) and is_binary(address) ->
        access.same.(Contract.id("trigger", technology, c["namespace"], address))

      _ ->
        []
    end
  end

  # The data contracts of the same technology, namespace and address.
  defp data(contract, access) do
    case Map.get(contract.attributes, "contract") do
      %{"technology" => technology, "address" => address} = c
      when is_binary(technology) and is_binary(address) ->
        access.same.(Contract.id("data", technology, c["namespace"], address))

      _ ->
        []
    end
  end

  defp same_of(element, access), do: with_self(access.same.(contract_id(element)), element)

  defp with_self(list, element),
    do: if(Enum.any?(list, &(&1.id == element.id)), do: list, else: [element | list])

  defp of_concept(elements, concept),
    do: Enum.filter(elements, &(Contract.concept(&1.type) == concept))

  defp sorted(elements), do: elements |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)
end
