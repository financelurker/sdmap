# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Weaving do
  @moduledoc """
  What the compiler of AspectJ (`ajc`) wove into a class, taken apart
  again: the code as its author wrote it, and the advice round it.

  The compiler writes the calls of the advice into the methods. Round a
  method it moves the method's own code to `m_aroundBody0()` and leaves a
  call of the advice, or a copy of it (`m_aroundBody1$advice()`), in its
  place. It keeps the class as it was in the attribute
  `org.aspectj.weaver.WeaverState` (`original/1`), so that it can weave
  again. That is the mark by which a class counts as woven: a method of its
  own that is called `aspectOf()` is in the class as it was, a helper is
  not.

  `unweave/4` reads the woven code only for the advice: each call of one on
  an aspect (`Audit.aspectOf().log()`), the outermost first, whether a
  test comes before it (`if()`, `cflow()`, a type that only the run knows),
  and whether it runs round the whole method. Its caller decides which of
  them stands for the execution of the method, and which for a place within
  it, such as a call or a field. A method has its own code again, and for
  advice within it the instruction of that code (`t:step/0`): the woven
  code has the same calls and fields in the same order.

  Only a method with advice that its caller does not know keeps the woven
  code, with the calls of the advice within it, since nothing else tells
  that it runs; with `@Around` advice within it, also the helpers.

  A class that was compiled with `-XnotReweavable` has no original, and
  stays as it is.
  """

  @state "org.aspectj.weaver.WeaverState"
  @synthetic "org.aspectj.weaver.AjSynthetic"
  @runtime "org.aspectj.runtime."
  @around ~r/_aroundBody(\d+)(\$advice)?\z/
  @closure ~r/\$AjcClosure(\d+)\z/

  @typedoc "A method or field as the class file has it, its attributes not read yet."
  @type raw :: %{
          access: non_neg_integer(),
          name: String.t(),
          descriptor: String.t(),
          attrs: %{String.t() => binary()}
        }

  @type ref :: {String.t(), String.t(), String.t()}

  @typedoc """
  An instruction, by what it means here: a call (`:special` for one of a
  constructor, a private method or a method of a super class), an object it creates, a
  static field or a field it reads (`:get`) or writes (`:set`), the target of a jump on a condition, a test
  (`instanceof`), the end of a way (`return`, `throw`, `goto`), one that
  only moves values, or any other.
  """
  @type instruction ::
          {non_neg_integer(), pos_integer(),
           {:call, ref(), :static | :special | :object}
           | {:new, String.t()}
           | {:static, ref(), :get | :set}
           | {:field, ref(), :get | :set}
           | {:jump, integer()}
           | :test
           | :end
           | :move
           | :own}

  @typedoc """
  A call of advice in woven code: the aspect, and the advice method, or,
  where the compiler wrote a copy of it, the types that it takes and the
  lines of the source that it is from. `place` is where in the method:
  before all of its code, after it, round all of it, or within it. `kind`
  is `:around` for advice that calls the code it is round itself, which has
  the `number`; `at` and `pc` are where its call begins and ends.
  """
  @type advice :: %{
          aspect: String.t(),
          method: ref() | {:copy, descriptor :: String.t(), lines :: [pos_integer()]},
          place: :before | :after | :around | :within,
          conditional: boolean(),
          kind: :call | :around,
          number: String.t() | nil,
          at: non_neg_integer(),
          pc: non_neg_integer()
        }

  @typedoc """
  What advice stands for: the execution of the method, or a place within
  it, where it runs `:before` or `:after` that place, `:around` it, or at
  the start of a `:handler`; with the advice method. `:unknown` where the
  caller does not know the advice.
  """
  @type decide ::
          (advice() ->
             {:execution, ref()}
             | {:within, ref(), :before | :after | :around | :handler}
             | :unknown)

  @typedoc """
  A place within a method: the instruction of the method's own code, and
  whether the advice runs in front of it, not round it, since the place
  itself is none (the start of a handler).
  """
  @type step :: %{at: non_neg_integer(), front: boolean()}

  @typedoc "The advice round the execution of a method, or a step of it, the outermost first."
  @type woven :: %{method: ref(), conditional: boolean(), step: step() | nil}

  @typedoc "The code of a method: its instructions, source lines, and handlers with what they catch."
  @type code :: %{
          code: [instruction()],
          lines: [pos_integer()],
          handlers: [{non_neg_integer(), String.t() | nil}]
        }

  @typedoc """
  A place at which AspectJ can weave advice: the instruction (`at`), as
  the `at` of a `t:step/0`, and what is called, read or written, or the
  class of exceptions that a handler catches.
  """
  @type join_point :: %{
          at: non_neg_integer(),
          kind: :call | :get | :set | :handler,
          ref: ref() | String.t(),
          static: boolean()
        }

  @doc """
  The class file as it was before weaving: from the access flags on, and
  how many constants it had, which are the first ones of the woven class;
  or `nil`.
  """
  @spec original(%{String.t() => binary()}) :: {binary(), pos_integer()} | nil
  def original(%{@state => state}), do: original(state, 0)
  def original(_attrs), do: nil

  # It stands at the end of the attribute behind its length, behind data of
  # no fixed length, as the number and size of its constants and the rest.
  defp original(state, at) when at + 14 <= byte_size(state) do
    size = byte_size(state) - at - 4

    case state do
      <<_::binary-size(^at), ^size::32, count::16, _size::32, _access::16, this::16, super::16,
        _::binary>>
      when this in 1..(count - 1)//1 and super in 1..(count - 1)//1 ->
        {binary_part(state, at + 10, size - 6), count}

      _ ->
        original(state, at + 1)
    end
  end

  defp original(_state, _at), do: nil

  @doc """
  The methods of a woven class without what the compiler added, and the
  advice round each, by name and descriptor; and the numbers of the
  closures (`K$AjcClosure1`) that they still use.

  `read` gives the code of a method.
  """
  @spec unweave([raw()], [raw()], (raw() -> code()), decide()) ::
          {[raw()], %{{String.t(), String.t()} => [woven()]}, [String.t()]}
  def unweave(methods, original, read, decide) do
    was = Map.new(original, &{{&1.name, &1.descriptor}, &1})
    {helpers, own} = Enum.split_with(methods, &helper?(&1, was))
    helpers = Map.new(helpers, &{&1.name, &1})

    bodies =
      for {name, m} <- helpers, [_, n] <- [Regex.run(@around, name)], into: %{}, do: {n, m}

    ctx = %{helpers: helpers, bodies: bodies, read: read, decide: decide}
    own = Enum.reject(own, &(&1.name == "<clinit>" and only_prepares?(&1, ctx)))

    {own, advice} =
      own
      |> Enum.map(&unwoven(&1, was[{&1.name, &1.descriptor}], ctx))
      |> Enum.unzip()

    {used, closures} = used(own, ctx, MapSet.new(), MapSet.new())
    kept = for m <- methods, m.name in used, is_map_key(helpers, m.name), do: prepared(m, ctx)

    {own ++ kept,
     for({m, [_ | _] = a} <- Enum.zip(own, advice), into: %{}, do: {{m.name, m.descriptor}, a}),
     Enum.sort(closures)}
  end

  @doc """
  The places within a method at which AspectJ can weave advice, as its
  `code` has them: calls, but for those of a super class's constructor or
  method (`super.save()`), which `class` tells; new objects; fields; and
  the handlers of an exception, which a `finally` is not.
  """
  @spec join_points(code(), String.t()) :: [join_point()]
  def join_points(%{code: code, handlers: handlers}, class) do
    own =
      for {{kind, how}, {owner, _, _} = ref, at, _pc} <- own_steps(code),
          how != :super and (how != :special or owner == class),
          do: %{at: at, kind: kind, ref: ref, static: how == :static}

    own ++
      for {at, type} when type != nil <- handlers,
          do: %{at: at, kind: :handler, ref: type, static: false}
  end

  @doc """
  Whether a field is one in which the compiler keeps the objects of
  aspects, join points or counters.
  """
  @spec helper_field?(raw()) :: boolean()
  def helper_field?(%{name: name}),
    do:
      name =~
        ~r/\Aajc\$(initFailureCause|perSingletonInstance|perCflowStack|cflow(Counter|Stack)\$\d+|tjp_\d+|.*\$perObjectField)\z/

  @doc """
  Whether an interface only marks the classes whose objects an aspect may
  belong to (`perthis`).
  """
  @spec marker?(String.t()) :: boolean()
  def marker?(name), do: String.ends_with?(name, "$ajcMightHaveAspect")

  @doc """
  The class and the number of a closure that the compiler added for
  `@Around` advice, or `nil` for another class.

      iex> SdmapJavaArchive.Weaving.closure("com.shop.Orders$AjcClosure3")
      {"com.shop.Orders", "3"}
      iex> SdmapJavaArchive.Weaving.closure("com.shop.Orders$Line")
      nil
  """
  @spec closure(String.t()) :: {String.t(), String.t()} | nil
  def closure(name) do
    with [closure, number] <- Regex.run(@closure, name),
         do: {String.replace_suffix(name, closure, ""), number}
  end

  @doc """
  The name that a method of an `aspect` has in its source, where the
  compiler gives it another one: the kind of an advice, which has no name,
  the pointcut, or the method that the aspect declares for a class.

      iex> SdmapJavaArchive.Weaving.source_name("ajc$before$com_shop_Audit$2$b13d8e3c")
      "before"
      iex> SdmapJavaArchive.Weaving.source_name("ajc$pointcut$$orders$bd")
      "orders"
      iex> SdmapJavaArchive.Weaving.source_name("ajc$interMethod$com_shop_Audit$com_shop_Order$log")
      "log"
      iex> SdmapJavaArchive.Weaving.source_name("save")
      "save"
  """
  @spec source_name(String.t()) :: String.t()
  def source_name("ajc$" <> rest = name) do
    case String.split(rest, "$") do
      ["interMethod" <> _, _aspect, _class | name] when name != [] -> Enum.join(name, "$")
      ["pointcut", "", name, _hash] -> name
      ["around", _aspect, _number, hash] -> if hash =~ "proceed", do: "proceed", else: "around"
      [kind, _aspect, _number, _hash] -> kind
      _ -> name
    end
  end

  def source_name(name), do: name

  # Methods that the compiler adds. An aspect in AspectJ's own language has
  # some of them before it is woven; they carry a mark.
  defp helper?(m, was) do
    (is_map_key(m.attrs, @synthetic) or not is_map_key(was, {m.name, m.descriptor})) and
      (m.name in ["aspectOf", "hasAspect"] or m.name =~ @around or prepares?(m.name) or
         m.name =~
           ~r/\Aajc\$(preClinit|postClinit|.*\$perObject[GS]et|declare_.*)\z/)
  end

  # A static initializer that only sets up what the compiler added.
  defp only_prepares?(m, ctx) do
    %{code: code} = ctx.read.(m)
    Enum.all?(code, fn {_, _, what} -> not own?(what) or woven_call?(what, ctx) end)
  end

  defp prepares?(name), do: name in ["ajc$perObjectBind", "ajc$perCflowPush"]

  # The helpers that the methods still call, and the closures.
  defp used([], _ctx, used, closures), do: {used, closures}

  defp used([m | rest], ctx, used, closures) do
    %{code: code} = ctx.read.(m)

    called =
      for {_, _, {:call, {_, name, _}, _}} <- code,
          is_map_key(ctx.helpers, name) and name not in used,
          uniq: true,
          do: name

    made = for {_, _, {:new, class}} <- code, [_, n] <- [Regex.run(@closure, class)], do: n
    # A closure calls the code that was moved for it.
    moved = for n <- made, body = body(ctx, n), body.name not in used, uniq: true, do: body.name

    names = Enum.uniq(called ++ moved)

    used(
      Enum.map(names, &ctx.helpers[&1]) ++ rest,
      ctx,
      Enum.into(names, used),
      Enum.into(made, closures)
    )
  end

  ## A method

  # A method without an original is one that an aspect declares for the
  # class.
  defp unwoven(m, nil, _ctx), do: {m, []}

  defp unwoven(m, was, ctx) do
    if m.attrs["Code"] == was.attrs["Code"], do: {m, []}, else: taken_apart(m, was, ctx)
  end

  defp taken_apart(m, was, ctx) do
    {advice, last} = layers(m, ctx, %{})
    decided = Enum.map(advice, &{ctx.decide.(&1), &1})
    inside = for {d, a} <- decided, not match?({:execution, _}, d), do: a

    round =
      for {{:execution, ref}, a} <- decided,
          do: %{method: ref, conditional: a.conditional, step: nil}

    cond do
      List.keyfind(decided, :unknown, 0) == nil ->
        own = %{m | attrs: Map.put(m.attrs, "Code", was.attrs["Code"])}
        {own, if(inside == [], do: round, else: round ++ steps(m, was, ctx))}

      around?(inside) or (last != m and m.name == "<init>") ->
        {prepared(m, ctx), []}

      true ->
        {within(m, last, inside, ctx), round}
    end
  end

  defp around?(advice), do: Enum.any?(advice, &(&1.kind == :around))

  # The advice in the code of a method and in the code that was moved for
  # advice round all of it, the outermost first; and the method that has
  # the innermost code.
  defp layers(m, ctx, seen) do
    %{code: code} = ctx.read.(m)
    found = found(code, m.name, ctx)
    {before, rest} = Enum.split_with(found, &(&1.place == :before))
    {round, rest} = Enum.split_with(rest, &(&1.place == :around))
    # The code after the method runs from the inside out.
    outer = before ++ Enum.uniq_by(Enum.reverse(rest), &{&1.aspect, &1.method, &1.place})

    with [%{number: n} = a] <- round,
         %{name: name} = body when not is_map_key(seen, name) <- body(ctx, n) do
      {inner, last} = layers(body, ctx, Map.put(seen, name, true))
      {outer ++ [a | inner], last}
    else
      _ -> {outer ++ Enum.map(round, &%{&1 | place: :within}), m}
    end
  end

  # The code that was moved for the closure or the copy with the number.
  defp body(ctx, number), do: ctx.bodies[Integer.to_string(String.to_integer(number) - 1)]

  ## The calls of advice

  defp found(code, name, ctx) do
    {calls, woven} = calls(code, ctx)
    own = for {pc, _, what} <- code, own?(what), pc not in woven, do: pc
    # What a constructor does before the rest is the call of another one.
    own = if name == "<init>", do: Enum.drop(own, 1), else: own

    # Advice round a part of the code stands for that part.
    parts = if own == [], do: [], else: for(%{kind: :around, pc: pc} <- calls, do: pc)
    own = Enum.sort(own ++ parts)
    ends = {List.first(own), List.last(own)}
    for call <- calls, do: Map.put(call, :place, place(call, ends))
  end

  # Where a call is, from the places of the first and the last instruction
  # of the method's own.
  defp place(%{kind: :around}, {nil, nil}), do: :around
  defp place(%{kind: :around}, _ends), do: :within
  defp place(_call, {nil, nil}), do: :before
  defp place(%{at: at}, {first, _last}) when first > at, do: :before
  defp place(%{at: at}, {_first, last}) when last < at, do: :after
  defp place(_call, _ends), do: :within

  defp own?(what), do: what not in [:move, :end] and not match?({:jump, _}, what)

  # The calls of advice, and the places of all instructions that belong to
  # them: from `aspectOf()` to the call of the advice, what makes the join
  # point, and the tests before.
  defp calls(code, ctx) do
    start = %{calls: [], woven: [], aspect: nil, number: nil, tests: [], last: nil, bound: []}

    state =
      Enum.reduce(code, start, fn {pc, _len, what}, state ->
        state = if state.aspect || woven_call?(what, ctx), do: mark(state, pc), else: state
        state = call(what, pc, state, ctx)
        if what == :test or match?({:call, _, _}, what), do: %{state | last: pc}, else: state
      end)

    own = own_before(code, MapSet.new(state.woven))

    Enum.map_reduce(Enum.reverse(state.calls), MapSet.new(state.woven), fn call, woven ->
      {tests, call} = Map.pop!(call, :tests)
      tests = tests(tests, own)
      # That the aspect of an object or flow is there is no question where
      # the code made it just before.
      call = %{call | conditional: tests != [] and call.conditional}
      {call, for({from, _to, test} <- tests, pc <- [from, test], into: woven, do: pc)}
    end)
  end

  # How many instructions of the method's own are in front of each.
  defp own_before(code, woven) do
    {own, _count} =
      Enum.map_reduce(code, 0, fn {pc, _, what}, n ->
        {{pc, n}, if(own?(what) and pc not in woven, do: n + 1, else: n)}
      end)

    Map.new(own)
  end

  # The jumps over a call of advice, the nearest first, that belong to it:
  # those that skip nothing of the method's own but the tests of the
  # others. A condition that the author wrote skips more.
  defp tests(jumps, own) do
    jumps
    |> Enum.reduce_while({[], 0}, fn {from, to, _test} = jump, {inner, n} ->
      n = n + own_test(inner, from, own)

      if own[to] != nil and own[to] - own[from] == n,
        do: {:cont, {[jump | inner], n}},
        else: {:halt, {inner, n}}
    end)
    |> elem(0)
  end

  # Whether the test of the last jump is the method's own by its look, and
  # behind the jump at `from`.
  defp own_test([{jump, _to, test} | _], from, own) when is_integer(test) and test > from,
    do: min(own[jump] - own[test], 1)

  defp own_test(_inner, _from, _own), do: 0

  defp mark(state, pc), do: %{state | woven: [pc | state.woven]}

  defp call({:jump, to}, pc, state, _ctx),
    do: %{state | tests: [{pc, to, state.last} | state.tests]}

  defp call({:new, class}, _pc, %{aspect: aspect} = state, _ctx) when aspect != nil do
    case Regex.run(@closure, class) do
      [_, n] -> %{state | number: n}
      nil -> state
    end
  end

  defp call({:call, {class, name, _}, _}, _pc, state, _ctx)
       when name in ["ajc$perObjectBind", "ajc$perCflowPush"],
       do: %{state | bound: [class | state.bound]}

  defp call({:call, {class, "aspectOf", "(" <> _}, _}, pc, state, _ctx),
    do: %{mark(state, pc) | aspect: {class, pc}, number: nil}

  defp call({:call, {class, name, descriptor} = ref, _}, pc, %{aspect: {aspect, at}} = state, ctx) do
    copy = Regex.run(@around, name)

    cond do
      match?([_, _, "$advice"], copy) and is_map_key(ctx.helpers, name) ->
        %{lines: lines} = ctx.read.(ctx.helpers[name])
        done(state, aspect, {:copy, descriptor, lines}, at, pc, Enum.at(copy, 1))

      String.starts_with?(class, @runtime) or class =~ @closure ->
        state

      true ->
        done(state, aspect, ref, at, pc, state.number)
    end
  end

  defp call(_what, _pc, state, _ctx), do: state

  defp done(state, aspect, method, at, pc, number) do
    around = Enum.filter(state.tests, fn {from, to, _test} -> from < at and to > pc end)

    call = %{
      aspect: aspect,
      method: method,
      kind: if(number, do: :around, else: :call),
      number: number,
      conditional: aspect not in state.bound,
      tests: around,
      at: at,
      pc: pc
    }

    %{
      state
      | calls: [call | state.calls],
        aspect: nil,
        # The others end before the next call.
        tests: around
    }
  end

  defp woven_call?({:call, {class, name, _}, _}, ctx),
    do:
      String.starts_with?(class, @runtime) or class =~ @closure or
        name in ["aspectOf", "hasAspect"] or prepares?(name) or is_map_key(ctx.helpers, name)

  defp woven_call?({:static, {_, "ajc$" <> _, _}, _access}, _ctx), do: true
  defp woven_call?(_what, _ctx), do: false

  ## Advice at a step of a method

  # The advice within a method, each at an instruction of the code that
  # its author wrote, the outermost of each first.
  defp steps(m, was, ctx) do
    {tokens, _seen} = flat(m, ctx, %{})
    placed = placed(tokens)
    find = finder(tokens, placed, ctx.read.(was))

    placed
    |> Enum.flat_map(fn {call, ref, place} ->
      for {step, sure?} <- find.(place) do
        woven = %{method: ref, conditional: call.conditional or not sure?, step: step}
        {step, elem(place, 0) == :after, woven}
      end
    end)
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.sort()
    |> Enum.flat_map(fn {_step, all} ->
      # The code behind a step runs from the inside out, that of a
      # `finally` on each way out.
      {behind, front} = Enum.split_with(all, &elem(&1, 1))
      Enum.uniq(for {_, _, woven} <- front ++ Enum.reverse(behind), do: woven)
    end)
  end

  # Finds the steps in the original code of a place among the calls and
  # fields of the woven code, each with whether it is surely that one.
  defp finder(tokens, placed, original) do
    own = for({_kind, ref, at, pc} <- own_steps(original.code), do: {ref, at, pc})
    own = Enum.with_index(own)
    {last, _, _} = List.last(original.code)
    aligned = aligned(tokens, own)

    # Where one is not in the original, the next that is.
    {at, _next} =
      aligned
      |> Enum.reverse()
      |> Enum.map_reduce(last, fn
        nil, next -> {{next, nil}, next}
        {i, pc}, _next -> {{pc, i}, pc}
      end)

    at = at |> Enum.reverse() |> List.to_tuple()
    handlers = handler_steps(placed, at, handlers(original.handlers, own))

    fn
      {:handler, handler, _n} ->
        Map.get(handlers, handler, [])

      {side, n} when n in 0..(tuple_size(at) - 1)//1 ->
        {pc, i} = elem(at, n)
        [{%{at: pc, front: side == :front or i == nil}, i != nil}]

      {_side, _n} ->
        [{%{at: last, front: true}, true}]
    end
  end

  # The steps of each handler with advice: the original one that catches the
  # same behind the same call or field. Where there are not as many of them,
  # the first one stands for all, not surely.
  defp handler_steps(placed, at, handlers) do
    for({_, _, {:handler, handler, n}} <- placed, uniq: true, do: {handler, n})
    |> Enum.group_by(fn {{_pc, type}, n} -> {type, behind(at, n)} end, &elem(&1, 0))
    |> Enum.flat_map(fn {key, here} ->
      there = for at <- Map.get(handlers, key, []), do: %{at: at, front: true}

      if length(here) == length(there),
        do: Enum.zip_with(Enum.sort(here), there, &{&1, [{&2, true}]}),
        else: [{Enum.min(here), Enum.map(there, &{&1, false})}]
    end)
    |> Map.new()
  end

  # How many calls and fields of the original are in front of the one with
  # the number `n` in the woven code.
  defp behind(_at, 0), do: 0

  defp behind(at, n) do
    case elem(at, n - 1) do
      {_pc, nil} -> nil
      {_pc, i} -> i + 1
    end
  end

  # The handlers by what they catch and how many calls and fields are in
  # front of each.
  defp handlers(handlers, own) do
    calls = for {{_ref, _at, pc}, _i} <- own, do: {pc, 1, nil}

    {found, _n} =
      (calls ++ for({pc, type} <- handlers, do: {pc, 0, type}))
      |> Enum.sort()
      |> Enum.flat_map_reduce(0, fn
        {_pc, 1, nil}, n -> {[], n + 1}
        {pc, 0, type}, n -> {[{{type, n}, pc}], n}
      end)

    Enum.group_by(found, &elem(&1, 0), &elem(&1, 1))
  end

  # The calls and the fields of the code as it is written, with the code
  # that was moved for advice in its place, and the calls of the advice
  # within the method. Code that was moved has one place: `seen` has the
  # methods that are in the tokens already.
  defp flat(m, ctx, seen) do
    %{code: code, handlers: handlers} = ctx.read.(m)
    {_calls, woven} = calls(code, ctx)
    advice = Map.new(found(code, m.name, ctx), &{&1.pc, &1})
    seen = Map.put(seen, m.name, true)
    starts = Map.new(handlers)

    {tokens, {_handler, seen}} =
      Enum.flat_map_reduce(code, {nil, seen}, fn {pc, _, what}, {handler, seen} ->
        handler = if is_map_key(starts, pc), do: {pc, starts[pc]}, else: handler
        flat_token(advice[pc], if(pc not in woven, do: what), {handler, seen}, ctx)
      end)

    {tokens, seen}
  end

  defp flat_token(nil, nil, state, _ctx), do: {[], state}

  defp flat_token(nil, what, {handler, seen}, _ctx) do
    {tokens, handler} = own_token(what, handler)
    {tokens, {handler, seen}}
  end

  defp flat_token(call, _what, {handler, seen}, ctx) do
    {tokens, seen} = advice(call, handler, ctx, seen)
    {tokens, {handler, seen}}
  end

  defp own_token({kind, ref, _}, _handler) when kind in [:static, :field],
    do: {[{:own, ref}], nil}

  defp own_token({:call, ref, _}, _handler), do: {[{:own, ref}], nil}
  defp own_token(what, handler), do: {[], if(own?(what), do: nil, else: handler)}

  defp advice(%{kind: :around, number: n} = call, handler, ctx, seen) do
    case body(ctx, n) do
      %{name: name} = body when not is_map_key(seen, name) ->
        {inner, seen} = flat(body, ctx, seen)
        {[{:open, call, ctx.decide.(call)} | inner] ++ [:close], seen}

      _ ->
        {[{:call, call, ctx.decide.(%{call | place: :within}), handler}], seen}
    end
  end

  defp advice(call, handler, ctx, seen),
    do: {[{:call, call, ctx.decide.(call), handler}], seen}

  # The calls and fields of a method as it was, each with what it is, the
  # place of its step (that of `new` for a constructor) and its own.
  defp own_steps(code) do
    {own, _open} =
      Enum.flat_map_reduce(code, %{}, fn
        {pc, _, {:new, class}}, open ->
          {[], Map.update(open, class, [pc], &[pc | &1])}

        {pc, _, {:call, {class, "<init>", _} = ref, _}}, open ->
          case open do
            %{^class => [at | rest]} -> {[{{:call, :new}, ref, at, pc}], %{open | class => rest}}
            _ -> {[{{:call, :super}, ref, pc, pc}], open}
          end

        {pc, _, {:call, ref, how}}, open ->
          {[{{:call, how}, ref, pc, pc}], open}

        {pc, _, {kind, ref, access}}, open when kind in [:static, :field] ->
          {[{{access, kind}, ref, pc, pc}], open}

        _, open ->
          {[], open}
      end)

    own
  end

  # The number and the step of each call and field of the woven code in the
  # original: the next of the same name, or nil.
  defp aligned(tokens, own) do
    by_ref =
      Enum.group_by(own, fn {{ref, _, _}, _i} -> ref end, fn {{_, at, _}, i} -> {i, at} end)

    {at, _} =
      Enum.map_reduce(for({:own, ref} <- tokens, do: ref), {by_ref, -1}, &aligned_step/2)

    at
  end

  defp aligned_step(ref, {left, last}) do
    case left |> Map.get(ref, []) |> Enum.drop_while(fn {i, _at} -> i <= last end) do
      [{i, _} = found | rest] -> {found, {Map.put(left, ref, rest), i}}
      [] -> {nil, {Map.put(left, ref, []), last}}
    end
  end

  # Each advice within the method with its place among the calls and
  # fields, from the outside in: `:before`, `:after` or `:round` the one
  # with a number, in `:front` of it where it is round none, or at the start
  # of a handler.
  defp placed(tokens) do
    {placed, _} =
      tokens
      |> Enum.with_index()
      |> Enum.reduce({[], {0, []}}, fn
        {{:own, _ref}, _i}, {placed, {n, open}} ->
          {placed, {n + 1, open}}

        {{:open, call, decided}, i}, {placed, {n, open}} ->
          {placed, {n, [{i, call, decided, n} | open]}}

        {:close, _i}, {placed, {n, [{i, call, {:within, ref, _}, first} | open]}} ->
          place = if n == first, do: {:front, n}, else: {:round, first}
          {[{i, {call, ref, place}} | placed], {n, open}}

        {:close, _i}, {placed, {n, [_ | open]}} ->
          {placed, {n, open}}

        {{:call, call, {:within, ref, kind}, handler}, i}, {placed, {n, open}} ->
          {[{i, {call, ref, place(kind, n, handler)}} | placed], {n, open}}

        {{:call, _call, _decided, _handler}, _i}, state ->
          state
      end)

    placed |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))
  end

  defp place(:handler, n, {_pc, _type} = handler), do: {:handler, handler, n}
  defp place(:after, n, _handler) when n > 0, do: {:after, n - 1}
  defp place(:around, n, _handler), do: {:round, n}
  defp place(:before, n, _handler), do: {:before, n}
  defp place(_kind, n, _handler), do: {:front, n}

  ## Advice within a method of unknown advice

  # The woven code of `last` with the calls of the advice `inside` it,
  # without the other calls of advice.
  defp within(m, last, inside, ctx) do
    %{code: code} = ctx.read.(last)
    keep = for %{pc: pc} <- inside, into: MapSet.new(), do: pc

    others =
      for %{pc: pc} <- found(code, last.name, ctx), pc not in keep, into: MapSet.new(), do: pc

    %{m | attrs: Map.put(m.attrs, "Code", without(last, code, others))}
  end

  # A method with all calls of advice.
  defp prepared(m, ctx) do
    %{code: code} = ctx.read.(m)
    %{m | attrs: Map.put(m.attrs, "Code", without(m, code, MapSet.new()))}
  end

  # The code without the calls at the places `others`, and without what
  # only prepares calls of advice.
  defp without(last, code, others) do
    <<head::binary-size(8), bytes::binary>> = last.attrs["Code"]

    # The instructions follow each other from the first byte on.
    code =
      for {pc, len, what} <- code do
        with {:call, {_, _, descriptor}, how} <- what,
             true <- pc in others or prepares_call?(what),
             <<_::binary>> = stand_in <- stand_in(descriptor, how == :static, len) do
          stand_in
        else
          _ -> binary_part(bytes, pc, len)
        end
      end

    done = IO.iodata_to_binary(code)
    size = byte_size(done)
    head <> done <> binary_part(bytes, size, byte_size(bytes) - size)
  end

  defp prepares_call?({:call, {class, name, _}, _}),
    do: String.starts_with?(class, @runtime) or name == "aspectOf" or prepares?(name)

  # Instructions of the same length that leave as many values as the call
  # would, or nil if there is no room: `pop2`, `pop`, `aconst_null`, `nop`.
  defp stand_in(descriptor, static?, len) do
    [_, params, returns] = Regex.run(~r/\A\((.*)\)(.*)\z/s, descriptor)

    taken =
      ~r/\[*(?:L[^;]*;|.)/s
      |> Regex.scan(params)
      |> Enum.map(fn [type] -> slots(type) end)
      |> Enum.sum()

    change = slots(returns) - taken - if(static?, do: 0, else: 1)
    drop = max(-change, 0)

    bytes =
      :binary.copy(<<0x58>>, div(drop, 2)) <>
        :binary.copy(<<0x57>>, rem(drop, 2)) <> :binary.copy(<<0x01>>, max(change, 0))

    if byte_size(bytes) <= len, do: bytes <> :binary.copy(<<0>>, len - byte_size(bytes))
  end

  defp slots("V"), do: 0
  defp slots(type) when type in ["J", "D"], do: 2
  defp slots(_type), do: 1
end
