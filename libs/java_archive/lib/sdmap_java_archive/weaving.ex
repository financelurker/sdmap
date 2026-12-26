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
  them stands for the execution of the method. Then:

    * a method where all do has its own code again;
    * a method with advice at a place within it, such as before a call,
      keeps the woven code, with the calls of that advice, and without what
      only prepares them;
    * a method with `@Around` advice at a place within it keeps the woven
      code and the helpers that it needs: which part of the method the
      advice may keep from running shows only there.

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
  An instruction, by what it means here: a call, an object it creates, a
  static field it reads or writes, the target of a jump on a condition, a test
  (`instanceof`), the end of a way (`return`, `throw`, `goto`), one that
  only moves values, or any other.
  """
  @type instruction ::
          {non_neg_integer(), pos_integer(),
           {:call, ref(), boolean()}
           | {:new, String.t()}
           | {:static, ref()}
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

  @typedoc "The advice method, if the advice stands for the execution of the method."
  @type decide :: (advice() -> {:execution, ref()} | :within)

  @typedoc "The advice round the execution of a method, the outermost first."
  @type woven :: %{method: ref(), conditional: boolean()}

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

  `read` gives the instructions of a method and the lines of its source.
  """
  @spec unweave([raw()], [raw()], (raw() -> {[instruction()], [pos_integer()]}), decide()) ::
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
    {code, _lines} = ctx.read.(m)
    Enum.all?(code, fn {_, _, what} -> not own?(what) or woven_call?(what, ctx) end)
  end

  defp prepares?(name), do: name in ["ajc$perObjectBind", "ajc$perCflowPush"]

  # The helpers that the methods still call, and the closures.
  defp used([], _ctx, used, closures), do: {used, closures}

  defp used([m | rest], ctx, used, closures) do
    {code, _lines} = ctx.read.(m)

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
    if m.attrs["Code"] == was.attrs["Code"] do
      {m, []}
    else
      {advice, last} = layers(m, ctx)
      decided = Enum.map(advice, &{ctx.decide.(&1), &1})
      inside = for {:within, a} <- decided, do: a

      round =
        for {{:execution, ref}, a} <- decided, do: %{method: ref, conditional: a.conditional}

      cond do
        inside == [] -> {%{m | attrs: Map.put(m.attrs, "Code", was.attrs["Code"])}, round}
        Enum.any?(inside, &(&1.kind == :around)) -> {prepared(m, ctx), []}
        last != m and m.name == "<init>" -> {prepared(m, ctx), []}
        true -> {within(m, last, inside, ctx), round}
      end
    end
  end

  # The advice in the code of a method and in the code that was moved for
  # advice round all of it, the outermost first; and the method that has
  # the innermost code.
  defp layers(m, ctx) do
    {code, _lines} = ctx.read.(m)
    found = found(code, m.name, ctx)
    {before, rest} = Enum.split_with(found, &(&1.place == :before))
    {round, rest} = Enum.split_with(rest, &(&1.place == :around))
    # The code after the method runs from the inside out.
    outer = before ++ Enum.uniq_by(Enum.reverse(rest), &{&1.aspect, &1.method, &1.place})

    with [%{number: n} = a] <- round,
         %{} = body <- body(ctx, n) do
      {inner, last} = layers(body, ctx)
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

    {Enum.reverse(state.calls), MapSet.new(state.woven)}
  end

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
        {_code, lines} = ctx.read.(ctx.helpers[name])
        done(state, aspect, {:copy, descriptor, lines}, at, pc, Enum.at(copy, 1))

      String.starts_with?(class, @runtime) or class =~ @closure ->
        state

      true ->
        done(state, aspect, ref, at, pc, state.number)
    end
  end

  defp call(_what, _pc, state, _ctx), do: state

  defp done(state, aspect, method, at, pc, number) do
    # That the aspect of an object or flow is there is no question where
    # the code made it just before.
    around = Enum.filter(state.tests, fn {from, to, _test} -> from < at and to > pc end)
    tests = for {from, _to, test} <- around, do: {from, test}

    call = %{
      aspect: aspect,
      method: method,
      kind: if(number, do: :around, else: :call),
      number: number,
      conditional: tests != [] and aspect not in state.bound,
      at: at,
      pc: pc
    }

    %{
      state
      | calls: [call | state.calls],
        aspect: nil,
        # The others end before the next call.
        tests: around,
        woven: Enum.flat_map(tests, &Tuple.to_list/1) ++ state.woven
    }
  end

  defp woven_call?({:call, {class, name, _}, _}, ctx),
    do:
      String.starts_with?(class, @runtime) or class =~ @closure or
        name in ["aspectOf", "hasAspect"] or prepares?(name) or is_map_key(ctx.helpers, name)

  defp woven_call?({:static, {_, "ajc$" <> _, _}}, _ctx), do: true
  defp woven_call?(_what, _ctx), do: false

  ## Advice within a method

  # The woven code of `last` with the calls of the advice `inside` it,
  # without the other calls of advice.
  defp within(m, last, inside, ctx) do
    {code, _lines} = ctx.read.(last)
    keep = for %{pc: pc} <- inside, into: MapSet.new(), do: pc

    others =
      for %{pc: pc} <- found(code, last.name, ctx), pc not in keep, into: MapSet.new(), do: pc

    %{m | attrs: Map.put(m.attrs, "Code", without(last, code, others))}
  end

  # A method with all calls of advice.
  defp prepared(m, ctx) do
    {code, _lines} = ctx.read.(m)
    %{m | attrs: Map.put(m.attrs, "Code", without(m, code, MapSet.new()))}
  end

  # The code without the calls at the places `others`, and without what
  # only prepares calls of advice.
  defp without(last, code, others) do
    <<head::binary-size(8), bytes::binary>> = last.attrs["Code"]

    # The instructions follow each other from the first byte on.
    code =
      for {pc, len, what} <- code do
        with {:call, {_, _, descriptor}, static?} <- what,
             true <- pc in others or prepares_call?(what),
             <<_::binary>> = stand_in <- stand_in(descriptor, static?, len) do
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
