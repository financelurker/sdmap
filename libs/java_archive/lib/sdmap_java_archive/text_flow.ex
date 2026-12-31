# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.TextFlow do
  @moduledoc """
  The texts that a method passes to calls, returns and stores, with where
  they come from, so that they can be followed through other methods.

      String url = eu ? "https://eu.example.org" : host();
      urls.forEach(u -> rest.getForObject(u, String.class));

  `SdmapJavaArchive.ClassFile.parse/2` runs it with the option
  `text_flow: true` on the instructions of `SdmapJavaArchive.Paths`. It
  assembles texts as `SdmapJavaArchive.Addresses` does, and beyond that:

    * it follows the jumps forward: where branches join, a value is one of
      those of the branches. A loop body counts once;
    * the result of a call of the code's own, the elements of a
      collection, and what a passed lambda gives are parts of their own
      (`t:part/0`), which `SdmapJavaFlow.Texts` resolves with the other
      methods of the map;
    * what is read of a constant of an enum keeps the constant, as in
      `Status.PAID.sql` or `status.sql()`, for the classes that `enum?`
      names;
    * after `if (c instanceof Host)`, a call on `c`, or on a variable that
      `c` is assigned to, is one on a `Host`, whatever the variable is
      declared as.

  Values are bounded; one past the bound is unknown. The bytecode is only
  read.
  """

  alias SdmapJavaArchive.Addresses

  @max_options 8
  @max_size 200

  # Calls that build a collection, or a stream, from their arguments.
  @collecting [
    {"java.util.Arrays", "asList"},
    {"java.util.Collections", "singleton"},
    {"java.util.Collections", "singletonList"},
    {"java.util.List", "of"},
    {"java.util.Optional", "of"},
    {"java.util.Optional", "ofNullable"},
    {"java.util.Set", "of"},
    {"java.util.stream.Stream", "of"}
  ]
  @collections ~w(java.util.ArrayDeque java.util.ArrayList java.util.HashSet
                  java.util.LinkedHashSet java.util.LinkedList java.util.TreeSet)
  # Calls that give an element, and those that give the elements again.
  @taking ~r/^((next|poll|pop|remove|orElseThrow)\(\)|(get|remove)\(I\)|orElse\()/
  @passing ~w(iterator stream unmodifiableList unmodifiableSet unmodifiableCollection copyOf)
  @iterating ~w(forEach ifPresent)
  @suppliers [
    {"java.util.function.Supplier", "get"},
    {"java.util.concurrent.Callable", "call"}
  ]

  @typedoc """
  A part of a value: those of `t:SdmapJavaArchive.Addresses.part/0`, and

    * `{:one_of, values}`: one of these, by the path taken (sorted);
    * `{:result, member, arguments}`: what a method of the code returns;
      `{:result, member, arguments, class}` if an `instanceof` tells the
      class of the object it is called on;
    * `{:list, values}`: a collection or array of these;
    * `{:element, value}`: an element of the collection `value`;
    * `{:lambda, member, arguments}`: a lambda or method reference, with
      the arguments it captures (without its object);
    * `{:called, value}`: what the supplier `value` gives;
    * `{:of, value, part}`: the field or result `part` of the object `value`,
      for an enum;
    * `{:new, constructor, arguments}`: an object of an enum;
    * `{:class, class}`: a class constant (`X.class`).
  """
  @type part ::
          Addresses.part()
          | {:one_of, [value()]}
          | {:result, Addresses.member(), [value() | nil]}
          | {:result, Addresses.member(), [value() | nil], String.t()}
          | {:list, [value()]}
          | {:element, value()}
          | {:lambda, Addresses.member(), [value() | nil]}
          | {:called, value()}
          | {:of, value(), part()}
          | {:new, Addresses.member(), [value() | nil]}
          | {:class, String.t()}

  @typedoc "A value: its parts in order."
  @type value :: [part()]

  @typedoc """
  What a method does with texts: its `calls` in bytecode order, with the
  value of each argument (`nil` for a primitive one), of the object the
  call is made on, with the class that an `instanceof` tells of it, or
  `:this`, as `on`, and, as `occurrence`, how many calls of the same method
  are before it; the `lambdas` it hands out, with what they get as their
  first arguments, and method references also with the object they run on
  and how many of the same are before them; the values it `returns`; those it `writes` to fields;
  and the fields of `others`, which it reads of an object that is not
  `this`.
  """
  @type t :: %{
          calls: [
            %{
              call: Addresses.member(),
              occurrence: non_neg_integer(),
              arguments: [value() | nil],
              receiver: value() | nil,
              on: String.t() | :this | nil
            }
          ],
          lambdas: [
            %{
              call: Addresses.member(),
              arguments: [value() | nil],
              receiver: value() | nil,
              reference: non_neg_integer()
            }
          ],
          returns: [value()],
          writes: [{Addresses.member(), value()}],
          others: [Addresses.member()]
        }

  @typedoc """
  An instruction: as `SdmapJavaArchive.Paths` reads it, but a lambda with
  its target and the kind of its handle, a class constant, and loads from
  and stores into arrays of references told apart.
  """
  @type instruction ::
          SdmapJavaArchive.Paths.instruction()
          | {:lambda, Addresses.member(), atom(), String.t()}
          | {:class, String.t()}
          | {:instanceof, String.t()}
          | :array_load
          | :array_store

  @typedoc """
  What a call of a library gives: an object that stands for the first argument,
  with a text before it that tells which call made it; the object that it is
  called on; what the lambda gives that it is passed; the call itself with that
  object (`{:of, object, {:result, member, arguments}}`), such as a step of a path;
  or `nil` if that is not known.
  """
  @type gives :: {:first, String.t()} | :same | :called | :of | nil

  @doc """
  What a method does with texts, from its instructions with their pcs in
  bytecode order, its descriptor and whether it is static; `enum?` says
  whether a class is one of an enum, and `gives` what a call of a library
  gives (`t:gives/0`), with how many calls of the same method are before it.
  """
  @spec scan(
          [{non_neg_integer(), instruction()}],
          String.t(),
          boolean(),
          (String.t() -> boolean()),
          (Addresses.member(), non_neg_integer() -> gives())
        ) :: t()
  def scan(
        instructions,
        descriptor,
        static?,
        enum? \\ fn _ -> false end,
        gives \\ fn _, _ -> nil end
      ) do
    state =
      Map.merge(Addresses.start(descriptor, static?), %{
        live?: true,
        enum?: enum?,
        gives: gives,
        arriving: %{},
        calls: [],
        lambdas: [],
        returns: [],
        writes: [],
        others: [],
        loaded: nil
      })

    state =
      Enum.reduce(instructions, state, fn {pc, instruction}, s ->
        s =
          instruction
          |> step(pc, arrive(s, pc))
          |> bound()
          |> Map.put(:loaded, loaded(instruction))

        # Only the snapshots of jumps still ahead are kept.
        %{s | arriving: Map.delete(s.arriving, pc)}
      end)

    for key <- [:calls, :lambdas, :returns, :writes, :others],
        into: %{},
        do: {key, state |> Map.fetch!(key) |> Enum.reverse()}
  end

  @doc "The value with what a call passes in place of the parameters."
  @spec substitute(value() | nil, [value() | nil]) :: value() | nil
  def substitute(nil, _arguments), do: nil

  def substitute(value, arguments) do
    value
    |> Enum.flat_map(fn
      {:parameter, i} ->
        Enum.at(arguments, i) || [:unknown]

      {kind, values} when kind in [:one_of, :list] ->
        [{kind, each(values, arguments)}]

      {kind, value} when kind in [:element, :called] ->
        [{kind, substitute(value, arguments)}]

      {:of, object, part} ->
        [{:of, substitute(object, arguments), hd(substitute([part], arguments))}]

      {kind, member, passed} ->
        [{kind, member, each(passed, arguments)}]

      {kind, member, passed, class} ->
        [{kind, member, each(passed, arguments), class}]

      part ->
        [part]
    end)
    |> then(&Addresses.join([], &1))
  end

  defp each(values, arguments), do: Enum.map(values, &substitute(&1, arguments))

  # The variable that an `instanceof` right after the instruction tests.
  defp loaded({:load, slot}), do: slot
  defp loaded(_instruction), do: nil

  ## Jumps

  # The state at `pc`: what falls through and what jumps there, joined.
  # After a jump that nothing leads around, such as at an exception
  # handler, the locals stay as they were last.
  defp arrive(state, pc) do
    case {Map.get(state.arriving, pc, []), state.live?} do
      {[], true} -> state
      {[], false} -> %{state | stack: [], live?: true}
      {[first | more], false} -> Enum.reduce(more, Map.merge(state, first), &joined/2)
      {arriving, true} -> Enum.reduce(arriving, state, &joined/2)
    end
    |> Map.put(:live?, true)
  end

  defp leave(state, pc, targets) do
    here = Map.take(state, [:stack, :locals, :heap])

    arriving =
      for t <- Enum.uniq(targets), t > pc, reduce: state.arriving do
        acc -> Map.update(acc, t, [here], &[here | &1])
      end

    %{state | arriving: arriving}
  end

  defp joined(from, state) do
    one = &either(&1, &2, from.heap, state.heap)

    stack =
      if length(from.stack) == length(state.stack),
        do: Enum.zip_with(from.stack, state.stack, one),
        else: []

    %{
      state
      | stack: stack,
        locals: Map.merge(from.locals, state.locals, fn _, a, b -> one.(a, b) end),
        heap: Map.merge(from.heap, state.heap, fn _, a, b -> object(a, b, one) end)
    }
  end

  defp object(same, same, _one), do: same
  defp object({:value, a}, {:value, b}, _one), do: {:value, one_of(a, b)}

  defp object({:array, a}, {:array, b}, one),
    do: {:array, Map.merge(a, b, fn _, x, y -> one.(x, y) end)}

  defp object({:map, a}, {:map, b}, _one), do: {:map, one_of(a, b)}

  defp object(_a, b, _one), do: b

  defp either(same, same, _heap_a, _heap_b), do: same
  defp either(:null, b, _heap_a, _heap_b), do: b
  defp either(a, :null, _heap_a, _heap_b), do: a

  # What an `instanceof` told counts where all that arrives has it.
  defp either({:typed, class, a}, {:typed, class, b}, heap_a, heap_b),
    do: {:typed, class, either(a, b, heap_a, heap_b)}

  defp either({:typed, _class, a}, b, heap_a, heap_b), do: either(a, b, heap_a, heap_b)
  defp either(a, {:typed, _class, b}, heap_a, heap_b), do: either(a, b, heap_a, heap_b)

  defp either(a, b, heap_a, heap_b),
    do: {:value, one_of(parts(%{heap: heap_a}, a), parts(%{heap: heap_b}, b))}

  # What both begin with, then one of the rests, so that a text to which
  # many branches add something does not double with each.
  defp one_of(a, b) do
    {same, a, b} = split(a, b, [])

    options = Enum.sort(Enum.uniq(options(a) ++ options(b)))

    cond do
      match?([_], options) -> same ++ hd(options)
      length(options) > @max_options -> [:unknown]
      true -> same ++ [{:one_of, options}]
    end
  end

  defp split([p | a], [p | b], same), do: split(a, b, [p | same])

  defp split([{:text, s} | a] = whole, [{:text, t} | b] = other, same) do
    cond do
      String.starts_with?(t, s) ->
        split_text(a, String.replace_prefix(t, s, ""), b, s, same)

      String.starts_with?(s, t) ->
        swap(split_text(b, String.replace_prefix(s, t, ""), a, t, same))

      true ->
        {Enum.reverse(same), whole, other}
    end
  end

  defp split(a, b, same), do: {Enum.reverse(same), a, b}

  defp split_text(a, rest, b, text, same),
    do: {Enum.reverse([{:text, text} | same]), a, [{:text, rest} | b]}

  defp swap({same, a, b}), do: {same, b, a}

  defp options([{:one_of, values}]), do: values
  defp options(value), do: [value]

  ## Instructions

  defp step({:instanceof, class}, _pc, s) do
    {_value, tested} = Addresses.pop(s)
    Addresses.push(tested, if(s.loaded, do: {:tested, s.loaded, class}, else: :unknown))
  end

  # `ifeq` leads around the code for an instance, `ifne` leads there.
  defp step({:if, 1, relation, target}, pc, %{stack: [{:tested, slot, class} | rest]} = s) do
    s = %{s | stack: rest}
    known = %{s | locals: Map.update(s.locals, slot, :unknown, &{:typed, class, plain(&1)})}

    if relation == :eq,
      do: %{known | arriving: leave(s, pc, [target]).arriving},
      else: %{s | arriving: leave(known, pc, [target]).arriving}
  end

  defp step({:if, n, _relation, target}, pc, s),
    do: s |> Addresses.pop_n(n) |> elem(1) |> leave(pc, [target])

  # The end of a loop's body falls through, to where the loop ends.
  defp step({:goto, target}, pc, s), do: %{leave(s, pc, [target]) | live?: target <= pc}

  defp step({:switch, default, cases}, pc, s) do
    {_value, s} = Addresses.pop(s)
    %{leave(s, pc, [default | cases]) | live?: false}
  end

  defp step({:return, :value}, _pc, s) do
    {value, s} = Addresses.pop(s)
    %{s | returns: [parts(s, value) | s.returns], live?: false}
  end

  defp step(ending, _pc, s) when ending in [{:return, :void}, :throw], do: %{s | live?: false}

  defp step({:put, field, kind}, _pc, s) do
    {value, s} = Addresses.pop(s)
    {_object, s} = if kind == :static, do: {nil, s}, else: Addresses.pop(s)
    write(s, field, parts(s, value))
  end

  defp step({:lambda, target, kind, descriptor}, _pc, s) do
    {captured, s} = Addresses.pop_n(s, Addresses.arity(descriptor))
    captured = Enum.map(captured, &parts(s, &1))
    # The object of a method that is not static comes first: captured, or
    # (`:unbound`) the first thing the reference is handed.
    {receiver, arguments} =
      cond do
        kind == :static or elem(target, 1) == "<init>" -> {nil, captured}
        captured == [] -> {:unbound, []}
        true -> {hd(captured), tl(captured)}
      end

    n = Map.get(s.seen, {:lambda, target}, 0)
    s = %{s | seen: Map.put(s.seen, {:lambda, target}, n + 1)}
    lambda = %{call: target, arguments: arguments, receiver: receiver, reference: n}
    s |> hand_out(lambda) |> Addresses.allocate({:lambda, lambda})
  end

  defp step({:invoke, {_, name, descriptor} = member, kind}, _pc, s) do
    {args, s} = Addresses.pop_n(s, Addresses.arity(descriptor))
    args = Enum.map(args, &plain/1)
    {object, s} = if kind == :static, do: {nil, s}, else: Addresses.pop(s)
    receiver = plain(object)
    n = Map.get(s.seen, member, 0)

    call = %{
      call: member,
      occurrence: n,
      arguments: args |> Enum.zip(Addresses.types(descriptor)) |> Enum.map(&argument(s, &1)),
      receiver: if(receiver != nil and name != "<init>", do: parts(s, receiver)),
      on: on(object)
    }

    s = %{s | seen: Map.put(s.seen, member, n + 1), calls: [call | s.calls]}
    s = s.gives.(member, n) |> given(member, receiver, args, s) |> on_class(call.on)
    if name == "<init>", do: made(s, member, receiver, call), else: of(s, member, call.receiver)
  end

  defp step({:get, field, :instance} = get, _pc, s) do
    object = List.first(s.stack)
    others = if object == :this, do: s.others, else: [field | s.others]
    of(Addresses.step(get, %{s | others: others}), field, parts(s, object))
  end

  defp step({:new, class}, _pc, s) when class in @collections,
    do: Addresses.allocate(s, {:array, %{}})

  defp step(:array_load, _pc, s) do
    {[array, _index], s} = Addresses.pop_n(s, 2)
    Addresses.push(s, element(s, array))
  end

  defp step({:stack, n, out}, _pc, s) do
    {_values, s} = Addresses.pop_n(s, n)
    if out == 1, do: Addresses.push(s, :unknown), else: s
  end

  defp step({:iinc, slot}, _pc, s), do: %{s | locals: Map.put(s.locals, slot, :unknown)}
  defp step(:null, _pc, s), do: Addresses.push(s, :null)
  defp step({:cast, _class}, _pc, s), do: s

  defp step(:dup_x1, _pc, s) do
    {[b, a], s} = Addresses.pop_n(s, 2)
    s |> Addresses.push(a) |> Addresses.push(b) |> Addresses.push(a)
  end

  defp step(:swap, _pc, s) do
    {[b, a], s} = Addresses.pop_n(s, 2)
    s |> Addresses.push(a) |> Addresses.push(b)
  end

  defp step(forgetting, _pc, s) when forgetting in [:forget, :stop], do: %{s | stack: []}

  defp step(instruction, _pc, s) do
    {used, kept} = Enum.split(s.stack, reads(instruction))
    Addresses.step(instruction, %{s | stack: Enum.map(used, &plain/1) ++ kept})
  end

  # How many values `Addresses.step/2` looks into.
  defp reads({:concat, _recipe, _constants, descriptor}), do: Addresses.arity(descriptor)
  defp reads(:array_store), do: 3
  defp reads(_instruction), do: 0

  ## Calls

  defp given({:first, kind}, _member, _receiver, [first | _], s),
    do: Addresses.push(s, {:value, Addresses.join([{:text, kind}], parts(s, first))})

  defp given(:same, _member, receiver, _args, s), do: Addresses.push(s, receiver)

  defp given(:called, _member, _receiver, [passed | _], s),
    do: Addresses.push(s, {:value, [{:called, parts(s, passed)}]})

  defp given(:of, {_, _, descriptor} = member, receiver, args, s) when receiver != nil do
    arguments = args |> Enum.zip(Addresses.types(descriptor)) |> Enum.map(&argument(s, &1))
    Addresses.push(s, {:value, [{:of, parts(s, receiver), {:result, member, arguments}}]})
  end

  defp given(_unknown, member, receiver, args, s), do: invoke(member, receiver, args, s)

  # The elements that a collection is built from or gets.
  defp invoke({class, name, descriptor}, nil, args, s) when {class, name} in @collecting do
    case {descriptor, args} do
      {"([" <> _, [array]} -> Addresses.push(s, array)
      _ -> Addresses.allocate(s, {:array, args |> Enum.with_index(&{&2, &1}) |> Map.new()})
    end
  end

  defp invoke({class, "<init>", "(Ljava/util/Collection;)V"}, {:ref, ref}, [copied], s)
       when class in @collections,
       do: %{s | heap: Map.put(s.heap, ref, {:value, parts(s, copied)})}

  defp invoke({"java.util." <> _, name, descriptor}, receiver, [_ | _] = args, s)
       when name in ~w(add addAll offer push) and receiver != nil do
    added = if name == "addAll", do: element(s, List.last(args)), else: List.last(args)
    s |> put_in_collection(receiver, added) |> Addresses.push_result(descriptor)
  end

  defp invoke({"java.util." <> _, name, _}, receiver, args, s) when name in @passing,
    do: Addresses.push(s, receiver || hd(args))

  defp invoke({_, name, descriptor} = member, receiver, [passed], s)
       when name in @iterating and receiver != nil do
    element = parts(s, element(s, receiver))

    case lambda(s, passed) do
      {:lambda, %{receiver: :unbound} = lambda} ->
        s |> hand_out(%{lambda | receiver: element}) |> Addresses.push_result(descriptor)

      {:lambda, lambda} ->
        lambda = %{lambda | arguments: lambda.arguments ++ [element]}
        s |> hand_out(lambda) |> Addresses.push_result(descriptor)

      _ ->
        other(member, receiver, [passed], s)
    end
  end

  defp invoke({class, name, _}, receiver, [], s) when {class, name} in @suppliers,
    do: Addresses.push(s, {:value, [{:called, parts(s, receiver)}]})

  defp invoke({"java.util." <> _, "get", "()" <> _}, receiver, [], s),
    do: Addresses.push(s, element(s, receiver))

  defp invoke({"java.util." <> _, name, descriptor} = member, receiver, args, s) do
    if receiver != nil and name <> descriptor =~ @taking,
      do: Addresses.push(s, element(s, receiver)),
      else: other(member, receiver, args, s)
  end

  defp invoke(member, receiver, args, s), do: other(member, receiver, args, s)

  # What `Addresses` knows of the call; else, for a call of the code's own
  # that gives an object, its result.
  defp other({class, _name, descriptor} = member, receiver, args, s) do
    done = Addresses.invoke(s, member, receiver, args)

    with [top | rest] <- done.stack,
         true <- unknown?(top) and descriptor =~ ~r/\)[L\[]/ and not Addresses.platform?(class) do
      arguments =
        args |> Enum.zip(Addresses.types(descriptor)) |> Enum.map(&argument(s, &1))

      %{done | stack: [{:value, [{:result, member, arguments}]} | rest]}
    else
      _ -> done
    end
  end

  # What a call gives on an object that an `instanceof` tells the class of.
  defp on_class(%{stack: [{:value, [{:result, member, arguments}]} | rest]} = s, class)
       when is_binary(class),
       do: %{s | stack: [{:value, [{:result, member, arguments, class}]} | rest]}

  defp on_class(s, _class), do: s

  # What a field or call gives, with the constant of the enum it is of.
  defp of(%{stack: [{:value, [part]} | rest]} = s, {class, _, _}, [_ | _] = object)
       when object != [:unknown] and elem(part, 0) in [:field, :result] do
    if s.enum?.(class) or constant?(s, object),
      do: %{s | stack: [{:value, [{:of, object, part}]} | rest]},
      else: s
  end

  defp of(s, _member, _object), do: s

  defp constant?(s, [{:field, {class, _, descriptor}}]),
    do: Addresses.types("(" <> descriptor <> ")V") == [class] and s.enum?.(class)

  defp constant?(_s, _object), do: false

  defp made(s, {class, _, _} = member, {:ref, ref}, call) do
    if s.enum?.(class),
      do: %{s | heap: Map.put(s.heap, ref, {:value, [{:new, member, call.arguments}]})},
      else: s
  end

  defp made(s, _member, _object, _call), do: s

  defp on({:typed, class, _value}), do: class
  defp on(:this), do: :this
  defp on(_object), do: nil

  defp unknown?(:unknown), do: true
  defp unknown?({:value, [:unknown]}), do: true
  defp unknown?({:value, [{:property, _}]}), do: true
  defp unknown?(_value), do: false

  defp hand_out(s, %{receiver: :unbound}), do: s
  defp hand_out(s, lambda), do: %{s | lambdas: [lambda | s.lambdas]}

  defp write(s, field, value), do: %{s | writes: [{field, value} | s.writes]}

  defp put_in_collection(s, {:value, [{:field, field}]}, added),
    do: write(s, field, [{:list, [parts(s, added)]}])

  defp put_in_collection(s, {:ref, ref}, added) do
    case s.heap[ref] do
      {:array, items} ->
        %{s | heap: Map.put(s.heap, ref, {:array, Map.put(items, map_size(items), added)})}

      _ ->
        s
    end
  end

  defp put_in_collection(s, _receiver, _added), do: s

  ## Values

  defp element(s, collection) do
    case parts(s, collection) do
      [{:list, [value]}] -> {:value, value}
      [:unknown] -> :unknown
      value -> {:value, [{:element, value}]}
    end
  end

  defp argument(s, {value, type}) do
    if type in ~w(boolean byte char short int long float double), do: nil, else: parts(s, value)
  end

  # A value without what an `instanceof` told of it.
  defp plain({:typed, _class, value}), do: value
  defp plain({:tested, _slot, _class}), do: :unknown
  defp plain(value), do: value

  # A value as parts; objects it does not follow are unknown.
  defp parts(s, {:typed, _class, value}), do: parts(s, value)
  defp parts(_s, {:value, parts}), do: parts
  defp parts(_s, {:class, class}), do: [{:class, class}]
  defp parts(_s, {:int, n}), do: [{:text, Integer.to_string(n)}]

  defp parts(s, {:ref, ref}) do
    case s.heap[ref] do
      {:value, parts} -> parts
      {:array, items} -> [{:list, for({_, v} <- Enum.sort(items), do: parts(s, v))}]
      {:lambda, %{receiver: :unbound}} -> [:unknown]
      {:lambda, lambda} -> [{:lambda, lambda.call, lambda.arguments}]
      _ -> [:unknown]
    end
  end

  defp parts(_s, _value), do: [:unknown]

  defp lambda(s, {:ref, ref}), do: s.heap[ref]
  defp lambda(_s, _value), do: nil

  # Every value starts here, so none gets past the bound by more than one
  # instruction's worth.
  defp bound(%{stack: [{:value, parts} | rest]} = s),
    do: if(size(parts) > @max_size, do: %{s | stack: [:unknown | rest]}, else: s)

  defp bound(%{stack: [{:ref, ref} | _]} = s) do
    if size(parts(s, {:ref, ref})) > @max_size,
      do: %{s | heap: Map.put(s.heap, ref, {:value, [:unknown]})},
      else: s
  end

  defp bound(s), do: s

  defp size(parts) when is_list(parts), do: Enum.reduce(parts, 1, &(size(&1) + &2))
  defp size({kind, values}) when kind in [:one_of, :list], do: size(values)
  defp size({kind, value}) when kind in [:element, :called], do: size(value)
  defp size({:of, object, part}), do: size(object) + size(part)
  defp size({kind, _, arguments}) when kind in [:result, :lambda, :new], do: size(arguments)
  defp size({:result, _, arguments, _}), do: size(arguments)
  defp size(_part), do: 1
end
