# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Known do
  @moduledoc """
  What the activities know of the map: `ask/2` answers their questions, and is the only
  way that `SdmapWebmap.Activity` reads the map.

  So it is known what an activity was made from. In an `env` with the `tables` of the
  map (`tables/1`), `asked/2` gives, with what a function returns, the questions that it
  asked and digests of the answers. As long as these are the same (`same?/3` and
  `same_answer?/2`), the function returns the same.

  The effects of code are places among all effects of the map, and another effect moves
  these places. So the digest of a set of effects is that of the effects in it, each with
  all that `effect/2` and the numbers of the elements tell of it.
  """

  alias SdmapReach.{Dispatch, Places}
  alias SdmapReach.Effects, as: Reached
  alias SdmapSdk.Element
  alias SdmapWebmap.Activity.{Aspects, Shared}

  @typedoc "What may be asked: the kind of the question, then what it is about."
  @type question :: tuple()

  @typedoc """
  What was asked for the activity of a method, with ids in the place of elements: the
  numbers of the questions that others ask, too, those that only it asks, and the digest
  of the answers to these.
  """
  @type asked :: {[number()], [question()], digest()}

  @typedoc "A question that several methods ask: its number (a digest of it), and the digest of its answer."
  @type answered :: {number(), question(), digest()}

  @type digest :: <<_::96>>

  # The effects of code that has none (`t:SdmapReach.Effects.found/0`).
  @none {[], [], {[], [], []}}

  @typedoc "An `env` for asking with notes: the tables of a map (`tables/1`), and what a process keeps."
  @type asking :: %{:tables => map(), :kept => Shared.kept(), optional(atom()) => term()}

  @doc "The answer to a question about the map of `env`, `nil` for what is not there."
  @spec ask(map(), question()) :: term()
  def ask(%{tables: tables, kept: kept}, question) do
    case Process.get({kept, :asked}) do
      nil -> answer(question, tables)
      asked -> noted(question, asked, kept, tables)
    end
  end

  def ask(env, question), do: answer(question, env)

  @doc """
  An effect of a set that an answer has, by its place among all, with nothing noted: the
  digest of that answer has it.
  """
  @spec effect(map(), non_neg_integer()) :: tuple()
  def effect(env, place), do: env |> effects() |> Map.fetch!(:all) |> elem(place)

  @doc "All effects of the map of `env` (see `effect/2`)."
  @spec effects(map()) :: map()
  def effects(%{tables: tables}), do: effects(tables)
  def effects(env), do: Map.get(env, :effects, %{})

  @doc "The numbers of the elements, for those of the effects of an answer (see `effect/2`)."
  @spec effect_numbers(map()) :: %{String.t() => non_neg_integer()}
  def effect_numbers(%{tables: %{numbers: numbers}}), do: numbers
  def effect_numbers(%{numbers: numbers}), do: numbers

  # ---- The answers ----

  defp answer({:number, id}, t), do: t.numbers[id]
  defp answer({:id, n}, t), do: t.ids[n]
  defp answer({:element, id}, t), do: t.by_id[id]
  defp answer({:code, key}, t), do: t.by_key[key]
  defp answer({:code?, key}, t), do: is_map_key(t.by_key, key)
  defp answer({:root?, package}, t), do: MapSet.member?(t.roots, package)
  defp answer({:behaviour?, id}, t), do: MapSet.member?(t.behaviours, id)
  defp answer({:bean, n}, t), do: t.beans[n]
  defp answer({:field, class, name}, t), do: t.fields[class][name]
  defp answer({:file, id}, t), do: table(t, :files)[id]
  defp answer({:class_file, id}, t), do: table(t, :classes)[id]
  defp answer({:variants, id}, t), do: Map.get(table(t, :variants), id, %{})
  defp answer({:messages, id}, t), do: Map.get(table(t, :offered), id, [])
  defp answer({:anonymous, class}, t), do: Map.get(table(t, :anonymous), class, [])
  defp answer({:namesake?, name}, t), do: name in Map.get(t, :namesakes, [])
  defp answer({:prepares, key}, t), do: SdmapUml.Prepare.step(key, table(t, :builders))
  defp answer({:resources, id}, t), do: Map.get(t.resources, t.numbers[id], [])

  # Whether a method is known to hand over code that may run.
  defp answer({:handed?, from, to}, t),
    do: not is_map_key(t, :handed) or MapSet.member?(t.handed, {from, to})

  # The methods that a method calls, each with its bean, without the targets of a
  # call that has several if `sure?`.
  defp answer({:calls, id, sure?}, t) do
    for [n, _class, bean] when is_integer(n) <-
          t.calls |> Map.get(id, []) |> SdmapWebmap.Activity.flat_calls(sure?),
        uniq: true,
        do: {n, bean}
  end

  defp answer({:dispatch?}, t), do: is_map(t[:dispatch])
  defp answer({:class_name, class}, t), do: Dispatch.class_name(t.dispatch, class)

  defp answer({:targets, target, node, caller, this}, t),
    do: if(t[:dispatch], do: Dispatch.targets(t.dispatch, target, node, caller, this), else: [])

  # Whether code has effects of its own and calls no further code of the application.
  defp answer({:boundary?, id}, t) do
    case t[:effects] do
      %{by_method: %{^id => {[_ | _], _all, _unsure}}} ->
        not MapSet.member?(Map.get(t, :calling, MapSet.new()), id)

      _ ->
        false
    end
  end

  defp answer({:contract, id}, t), do: Map.get(t.effects.by_contract, id, [])
  defp answer({:found, key, caller}, t), do: found(key, caller, Map.get(t, :effects))

  defp answer({:place, method}, t) do
    case t[:requests] do
      nil -> SdmapUml.Requests.nothing()
      index -> SdmapUml.Requests.place(method, index)
    end
  end

  defp answer({:requests?}, t), do: is_map(t[:requests])
  defp answer({:handlers, links}, t), do: SdmapUml.Requests.handlers(links, t.requests)
  defp answer({:unserved, links}, t), do: SdmapUml.Requests.unserved(links, t.requests)
  defp answer({:groups, links}, t), do: SdmapUml.Requests.groups(links, t.requests)

  # What runs at the end of a transaction that begins with code (`SdmapWebmap.AtEnd`), and
  # which of the listeners of what `links` send wait for that.
  defp answer({:ends, id}, t), do: Map.get(Map.get(t, :ends, %{}), id, [])

  defp answer({:waits, links}, t) do
    for {link, code} <- SdmapUml.Requests.listens(links, t.requests),
        SdmapReach.Transaction.end_of(link) != nil,
        do: code.id
  end

  defp answer({:order, links}, t), do: SdmapUml.Requests.order(links, t.requests)

  # What intercepts code (see `SdmapWebmap.Activity.Aspects`).
  defp answer({:aspects?}, t), do: is_map(t[:aspects])

  defp answer({:intercepts?}, t) do
    case t[:aspects] do
      nil -> false
      index -> Enum.any?(~w(methods contracts leaving at_steps callbacks)a, &(index[&1] != %{}))
    end
  end

  defp answer({:intercepts?, id}, t), do: is_map_key(t.aspects.methods, id)
  defp answer({:leaves?}, t), do: t.aspects.leaving != %{}
  defp answer({:passes, from, to}, t), do: Aspects.leaving(t.aspects, from, to)
  defp answer({:provided, id}, t), do: Aspects.provided(t.aspects, id)
  defp answer({:own, id}, t), do: t |> in_effect() |> Aspects.own(id)
  defp answer({:at_steps, id}, t), do: Aspects.at_steps(t.aspects, id)
  defp answer({:calls_back?, id}, t), do: Aspects.calls_back?(t.aspects, id)
  defp answer({:goes_on_to, id}, t), do: Map.get(t.aspects.intercepted, id, {[], 0})
  defp answer({:step, at_step, out}, t), do: t |> in_effect() |> Aspects.step(at_step, out)

  defp answer({:call, callee, class, caller, object, at_step, out}, t),
    do: t |> in_effect() |> Aspects.call(callee, class, caller, object, at_step, out)

  # What a call of `method` leads to: its effects, with those of what runs with it.
  defp answer({:leaving, method, caller}, t) do
    id = answer({:given, method.id, caller}, t)

    case t[:aspects] && SdmapUml.Interceptors.running(t.aspects, id, method.parent, caller) do
      [_ | _] = running -> answer({:found, {id, running}, caller}, t)
      _ -> answer({:found, id, caller}, t)
    end
  end

  # What the caller runs of a method for the constants that it gives.
  defp answer({:given, id, caller}, t) do
    case t[:effects] do
      %{given: given} -> Map.get(given, {caller.id, id}, id)
      _ -> id
    end
  end

  defp answer({:intercepted?, method, caller}, %{aspects: %{} = index}),
    do: Aspects.call(index, method.id, method.parent, caller) != {{[:place], nil}, :always}

  defp answer({:intercepted?, _method, _caller}, _t), do: false

  # Whether a framework runs the call beside its caller.
  defp answer({:async?, method, caller}, %{aspects: %{} = index} = t) do
    is_map_key(index.methods, method.id) and
      Aspects.async?(index, method.id, method.parent, caller, t.by_id)
  end

  defp answer({:async?, _method, _caller}, _t), do: false

  # All of a call at once (see `noted/4`), and all that is asked of an element.
  defp answer({:runs, method, caller}, t),
    do: Map.new([:leaving, :intercepted?, :async?], &{&1, answer({&1, method, caller}, t)})

  defp answer({:about, id}, t) do
    number = t.numbers[id]

    facts =
      for kind <- ~w(element behaviour? boundary? file class_file resources)a,
          do: answer({kind, id}, t)

    {number, t.beans[number], facts,
     for({id, class} <- answer({:variants, id}, t), do: {id, class.key})}
  end

  defp answer({:key, key}, t),
    do: {with(%{id: id} <- t.by_key[key], do: id), answer({:prepares, key}, t)}

  defp answer({:method, id}, t) do
    method = t.by_id[id]
    asked = [{:place, method}, {:messages, id}]

    asked =
      if t[:aspects], do: [{:at_steps, id}, {:goes_on_to, id}, {:own, id} | asked], else: asked

    Enum.map(asked, &answer(&1, t))
  end

  defp table(t, name), do: Map.get(t, name, %{})

  defp in_effect(%{effects: effects} = t), do: Aspects.with_effects(t.aspects, effects)
  defp in_effect(t), do: Aspects.with_effects(t.aspects, %{by_method: %{}, reading: %{}})

  # ---- Effects ----

  # The effects kept under a key (see `SdmapWebmap.Activity.effects/4`) where the code of
  # `caller` (nil if none) calls what has them.
  defp found(_key, _caller, nil), do: @none

  defp found(key, caller, effects) do
    there = in_transaction(key, effects, caller)

    case {for_entry(Map.get(effects.by_method, there), there, effects, caller),
          foreign(effects, caller)} do
      {nil, _foreign} ->
        @none

      {found, nil} ->
        found

      {{direct, all, may}, foreign} ->
        {Places.difference(direct, foreign), Places.difference(all, foreign), may}
    end
    |> at(called(key, effects, caller))
  end

  # The key of what the caller calls in a transaction that only reads.
  defp in_transaction({id, running}, effects, caller) when is_list(running),
    do: {in_transaction(id, effects, caller), running}

  defp in_transaction(id, %{reading: reading}, %{id: caller}),
    do: if(is_map_key(reading, {caller, id}), do: {:reading, id}, else: id)

  defp in_transaction(id, _effects, _caller), do: id

  # Whether the caller surely runs what the code of a key does.
  defp called({id, running}, effects, caller) when is_list(running),
    do: called(id, effects, caller)

  defp called(id, %{unsure: unsure, unused: unused}, %{id: caller}) do
    cond do
      {caller, id} in unused -> :never
      {caller, id} in unsure -> :possible
      true -> :always
    end
  end

  defp called(_id, _effects, _caller), do: :always

  # In a method that runs for entries alone, what a call reaches for them.
  defp for_entry(found, key, %{entered: entered}, %Element{id: caller}) when found != nil do
    case entered do
      %{^caller => %{^key => {all, unsure}}} -> {elem(found, 0), all, unsure}
      _ -> found
    end
  end

  defp for_entry(found, _key, _effects, _caller), do: found

  # The effects that a chain in the application of the caller does not have: nil in a map
  # without shared code, and none for shared code itself.
  defp foreign(%{elsewhere: by_home}, %Element{source: source}), do: by_home[source]
  defp foreign(_effects, _caller), do: nil

  @doc "The effects of a step that runs so."
  @spec at(Reached.found(), :always | :possible | :never) :: Reached.found()
  def at(effects, :always), do: effects

  def at({direct, all, {_possible, _conditional, later}}, :possible),
    do: {direct, all, {all, [], later}}

  def at(_effects, :never), do: @none

  # ---- What was asked ----

  # Questions about one element, of the method whose activity is made, and about a call
  # of the code of an element in it.
  @of_element ~w(number element behaviour? boundary? file class_file variants resources)a
  @of_method ~w(place messages at_steps goes_on_to own)a
  @of_call ~w(leaving intercepted? async?)a
  # Those that only one method asks.
  @own ~w(method runs given targets found passes step call handed?)a

  # What is noted is the question that covers this one: what is known of an element, of a
  # method as the one whose activity is made, or of a call. So few questions are to be
  # asked again for each step of the code.
  defp noted({kind, id} = question, asked, kept, t) when kind in @of_element do
    note({:about, id}, asked, kept)
    answer(question, t)
  end

  defp noted({kind, n} = question, asked, kept, t) when kind in [:id, :bean] do
    note(if(id = t.ids[n], do: {:about, id}, else: question), asked, kept)
    answer(question, t)
  end

  defp noted({kind, key} = question, asked, kept, t) when kind in [:code, :code?, :prepares] do
    asked = note({:key, key}, asked, kept)
    answer = answer(question, t)
    if kind == :code and answer != nil, do: note({:about, answer.id}, asked, kept)
    answer
  end

  defp noted({kind, method} = question, asked, kept, t) when kind in @of_method do
    note({:method, id_of(method)}, asked, kept)
    answer(question, t)
  end

  defp noted({kind, callee, caller}, asked, kept, t) when kind in @of_call,
    do: {:runs, callee, caller} |> known(asked, kept, t) |> Map.fetch!(kind)

  defp noted(question, asked, kept, t), do: known(question, asked, kept, t)

  defp note(question, asked, _kept) when is_map_key(asked, question), do: asked
  defp note(question, asked, kept), do: put(question, :later, asked, kept)

  defp put(question, answer, asked, kept) do
    asked = Map.put(asked, question, answer)
    Process.put({kept, :asked}, asked)
    asked
  end

  # An answer that is kept until the activity is made.
  defp known(question, asked, kept, t) do
    noted = with_ids(question)

    with :error <- Map.fetch(asked, noted) do
      answer = answer(question, t)
      put(noted, answer, asked, kept)
      {:ok, answer}
    end
    |> elem(1)
  end

  defp with_ids(question),
    do: question |> Tuple.to_list() |> Enum.map(&by_id/1) |> List.to_tuple()

  defp by_id(%Element{id: id}), do: {:element, id}
  defp by_id(other), do: other

  defp id_of(%Element{id: id}), do: id
  defp id_of(id), do: id

  @doc """
  The tables of an `env` for asking with notes: with the digest of each effect, by its
  place, that of the effect and all that an activity tells of it.
  """
  @spec tables(map()) :: map()
  def tables(env), do: Map.put(env, :digests, digests(env[:effects], env.numbers))

  defp digests(nil, _numbers), do: {}

  defp digests(%{all: all, digests: digests}, numbers) do
    for {effect, digest} <- Enum.zip(Tuple.to_list(all), Tuple.to_list(digests)) do
      {_name, _tech, _shape, _dir, _data, id} =
        if elem(effect, 0) == :joined, do: elem(effect, 1), else: effect

      digest({digest, id && numbers[id]})
    end
    |> List.to_tuple()
  end

  @doc """
  What `fun` returns, what it asked with `env`, and those of the questions of others that
  this process has not met before.
  """
  @spec asked(map(), (-> result)) :: {result, asked(), [answered()]} when result: term()
  def asked(%{kept: kept, tables: t}, fun) do
    Process.put({kept, :asked}, %{})
    result = fun.()

    {own, others} =
      {kept, :asked} |> Process.delete() |> Enum.split_with(&(elem(elem(&1, 0), 0) in @own))

    own = Enum.sort(own)

    {numbers, first} =
      Enum.map_reduce(others, [], fn {question, answer}, first ->
        case Process.get({kept, question}) do
          nil ->
            <<number::64, _::binary>> = digest(question)
            Process.put({kept, question}, number)
            {number, [{number, question, digest(shown(question, answer, kept, t))} | first]}

          number ->
            {number, first}
        end
      end)

    digest = digest(for {question, answer} <- own, do: shown(question, answer, kept, t))
    {result, {numbers, Enum.map(own, &elem(&1, 0)), digest}, first}
  end

  @doc "Whether the questions of a method alone have the same answers as when they were asked."
  @spec same?([question()], digest(), map()) :: boolean()
  def same?(own, digest, %{tables: t, kept: kept}),
    do: digest(for question <- own, do: shown(question, :later, kept, t)) == digest

  @doc "Whether a question has the same answer as when it was asked."
  @spec same_answer?(answered(), map()) :: boolean()
  def same_answer?({_number, question, digest}, %{tables: t, kept: kept}),
    do: digest(shown(question, :later, kept, t)) == digest

  # What stands for an answer in a digest: `:later` for one that is to be asked. One about
  # an element that is gone has no answer.
  defp shown(question, :later, kept, t) do
    [kind | about] = Tuple.to_list(question)

    about =
      Enum.map(about, fn
        {:element, id} -> t.by_id[id] || :gone
        other -> other
      end)

    if :gone in about do
      :gone
    else
      question = List.to_tuple([kind | about])
      shown(question, answer(question, t), kept, t)
    end
  rescue
    # A link in the question may lead to an element that is gone.
    _ -> :gone
  end

  defp shown({:runs, _, _}, runs, kept, t),
    do: [of_found(runs.leaving, kept, t), runs.intercepted?, runs.async?]

  defp shown({:found, _, _}, found, kept, t), do: of_found(found, kept, t)
  defp shown({:contract, _}, set, kept, t), do: of_set(set, kept, t)
  defp shown(_question, answer, kept, _t), do: with_digests(answer, kept)

  # Effects by what they are, since others move their places.
  defp of_found({direct, all, {possible, conditional, later}}, kept, t),
    do: for(set <- [direct, all, possible, conditional, later], do: of_set(set, kept, t))

  # Many methods have the same effects.
  defp of_set([], _kept, _t), do: []

  defp of_set(set, kept, t) do
    once(kept, {:set, set}, fn ->
      digest(for place <- Places.to_list(set), do: elem(t.digests, place))
    end)
  end

  # An answer with the digest of each element in its place, which is made once.
  defp with_digests(%Element{id: id} = element, kept),
    do: once(kept, {:digest, id}, fn -> digest(element) end)

  defp with_digests([head | tail], kept),
    do: [with_digests(head, kept) | with_digests(tail, kept)]

  defp with_digests(tuple, kept) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> with_digests(kept) |> List.to_tuple()

  defp with_digests(%{} = map, kept) when not is_struct(map),
    do: Map.new(map, fn {key, value} -> {key, with_digests(value, kept)} end)

  defp with_digests(other, _kept), do: other

  defp once(kept, key, fun) do
    with nil <- Process.get({kept, key}) do
      made = fun.()
      Process.put({kept, key}, made)
      made
    end
  end

  @doc "The digest of a term."
  @spec digest(term()) :: digest()
  def digest(term) do
    <<digest::binary-size(12), _::binary>> =
      :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic]))

    digest
  end
end
