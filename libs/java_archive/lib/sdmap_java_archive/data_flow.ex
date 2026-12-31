# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.DataFlow do
  @moduledoc """
  Where the values that a method's calls get come from: for each call, the
  object it is made on and each argument, as far as the bytecode proves it.

      OrderSummary.builder().orderId(order.getId()).total(total(order))

  gives `orderId(…)` the result of `builder()` as its object and the result
  of `getId()` as its argument, whose object is the parameter `order`.

  `SdmapJavaArchive.ControlFlow` runs it on the basic blocks of a method,
  with the instructions as `SdmapJavaArchive.Paths` reads them
  (`t:SdmapJavaArchive.Paths.instruction/0`). It simulates the operand stack
  and the local variables forward through the blocks and joins them where
  flows meet, until nothing changes. A value is:

    * `{:parameter, i}` (from 0) or `:this`;
    * `{:result, pc}`: what the call, `new` or lambda at `pc` gives;
    * `{:constant, text}`: an `int` number, `null`, a string as Java
      writes it (`"open"`, cut after 200 characters), or `…` for any other
      constant; `{:class, name}`: a class constant (`Order.class`);
      `{:static, class, name}`: a static field, such as an enum
      constant;
    * `{:field, {name, class}, of}`: a field read from the value `of`, with
      the class that the instruction names;
    * `{:computed, inputs}`: computed from the values `inputs` (sorted),
      such as an array the code fills with them and hands on at once
      (`List.of(a, b, …)`, varargs); an element of an array in a variable
      is one of those that the code filled it with, if nothing else gets or
      changes the array;
    * `{:one_of, values}` (sorted): one of these, by the path taken;
    * `:unknown`: anything the simulation does not follow.

  An instruction it does not model makes values unknown; it never guesses.
  Sets of values are bounded, and so is the number of rounds; past that the
  method has no data flow. The bytecode is only read.
  """

  @max_set 6
  @max_ways 32
  @max_rounds 40
  @max_depth 4

  @typedoc "A value, as described in the module documentation."
  @type value ::
          {:parameter, non_neg_integer()}
          | :this
          | {:result, non_neg_integer()}
          | {:constant, String.t()}
          | {:class, String.t()}
          | {:static, String.t(), String.t()}
          | {:field, {String.t(), String.t()}, value()}
          | {:computed, [value()]}
          | {:one_of, [value()]}
          | :unknown

  @typedoc """
  What a call is given: its object (nil for a static call) and its
  arguments, and the class that the code casts its result to; or, for a return of a value, the value it returns, and for
  a store to a field, the value it stores, with the field if it is static.
  For a read of or a store to a field of an object, that `object`; for a
  conditional jump, a switch or `equals`, the values that it `tests`, where a field that was read
  is the result of the read: it may hold another value since.
  """
  @type use ::
          %{:on => value() | nil, :from => [value()], optional(:cast) => String.t()}
          | %{
              :returns => value(),
              optional(:static) => {String.t(), String.t()},
              optional(:object) => value()
            }
          | %{object: value()}
          | %{:tests => [value()], optional(:on) => value() | nil, optional(:from) => [value()]}
          | %{loaded: value()}

  @typedoc """
  The blocks of a method: for each, the pcs of its instructions, the indexes
  of the blocks it may go on to, and the handlers of exceptions (`caught`)
  that guard some of it: the index of the handler's block, and the pcs from
  which on and before which it does.
  """
  @type block :: %{
          pcs: [non_neg_integer()],
          next: [non_neg_integer()],
          caught: [{non_neg_integer(), non_neg_integer(), non_neg_integer()}]
        }

  @doc """
  The uses of the calls in `blocks` by the pc of the call; a constructor's
  is filed under the pc of its `new`, the values that a lambda or method
  reference captures under its pc as arguments, and what a return of a
  value returns, a store to a field stores and a jump tests under its pc,
  as the object whose field is read or stored to. `code` maps each pc to its
  instruction, and
  `descriptor` and `static?` give the parameters' slots. The loads of a
  variable at the pcs `loads` get the value they push.
  """
  @spec uses([block()], map(), String.t(), boolean(), MapSet.t()) ::
          %{non_neg_integer() => use()}
  def uses(blocks, code, descriptor, static?, loads \\ MapSet.new())
  def uses([], _code, _descriptor, _static?, _loads), do: %{}

  def uses(blocks, code, descriptor, static?, loads) do
    blocks = List.to_tuple(blocks)

    entry = %{
      locals: parameters(descriptor, static?),
      stack: [],
      arrays?: true,
      reads?: false,
      loads: loads
    }

    uses = uses(blocks, code, entry)

    # An array in a variable that other code may change is unknown.
    {uses, entry} =
      if uses[:array] && uses[:changed] do
        entry = %{entry | arrays?: false}
        {uses(blocks, code, entry), entry}
      else
        {uses, entry}
      end

    uses
    |> Map.drop([:array, :changed])
    |> tested(fn -> uses(blocks, code, %{entry | reads?: true}) end)
  end

  # The uses with the values of jumps by the reads that gave them (`reads`).
  defp tested(uses, reads) do
    tests = for {_pc, %{tests: tests}} <- uses, do: tests
    # A field of an object that is not known is not known either, but the read is.
    hidden? = Enum.any?(tests, &(:unknown in &1)) and Enum.any?(uses, &unknown_object?/1)

    if hidden? or Enum.any?(tests, &field?/1) do
      for {pc, %{tests: tests}} <- reads.(), use = uses[pc], into: uses do
        {pc, %{use | tests: tests}}
      end
    else
      uses
    end
  end

  defp unknown_object?({_pc, %{object: of} = use}), do: of == :unknown and map_size(use) == 1
  defp unknown_object?(_use), do: false

  defp field?(values) do
    Enum.any?(values, fn
      {:field, _named, _of} -> true
      {:one_of, values} -> field?(values)
      _ -> false
    end)
  end

  defp uses(blocks, code, entry) do
    case settle(blocks, code, %{0 => entry}, %{}, 0) do
      {:ok, states} ->
        Enum.reduce(states, %{}, fn {i, state}, acc ->
          {_out, uses} = run(elem(blocks, i).pcs, code, state, acc)
          uses
        end)

      :error ->
        %{}
    end
  end

  # Rounds of the blocks in order until no state at a block's start changes.
  # `seen` has the state that each block ran from last: from the same one, it
  # tells nothing new.
  defp settle(blocks, code, states, seen, round)
  defp settle(_blocks, _code, _states, _seen, round) when round > @max_rounds, do: :error

  defp settle(blocks, code, states, seen, round) do
    {new, seen_now} =
      Enum.reduce(0..(tuple_size(blocks) - 1), {states, seen}, fn i, {acc, seen} ->
        case acc do
          %{^i => state} when not is_map_key(seen, i) or :erlang.map_get(i, seen) != state ->
            {flow_out(acc, elem(blocks, i), state, code), Map.put(seen, i, state)}

          _ ->
            {acc, seen}
        end
      end)

    if new == states, do: {:ok, new}, else: settle(blocks, code, new, seen_now, round + 1)
  end

  defp flow_out(states, %{caught: []} = block, state, code) do
    {out, _uses} = run(block.pcs, code, state, %{})
    if out, do: flow_into(states, block.next, out), else: states
  end

  defp flow_out(states, block, state, code) do
    {steps, {out, _stored}} =
      Enum.map_reduce(block.pcs, {state, :none}, fn pc, {s, stored} ->
        {{pc, s, stored}, {s && elem(run([pc], code, s, %{}), 0), stored(code[pc])}}
      end)

    states = Enum.reduce(block.caught, states, &flow_to_handler(&2, &1, steps))
    if out, do: flow_into(states, block.next, out), else: states
  end

  # The variable that an instruction sets.
  defp stored({{kind, slot}, _next}) when kind in [:store, :iinc], do: {:slot, slot}
  defp stored(_instruction), do: :none

  # An exception may leave a block before each of the instructions that the
  # handler guards: with the variables of the first, and with each that is set
  # since. Only these are joined, so a long block costs one step for each.
  defp flow_to_handler(states, {handler, start, stop}, steps) do
    case for({pc, s, _} = step <- steps, s != nil and pc >= start and pc < stop, do: step) do
      [] ->
        states

      [{_pc, first, _stored} | rest] ->
        states = flow_into(states, [handler], %{first | stack: [:unknown]})

        Map.update!(states, handler, fn at ->
          %{at | locals: Enum.reduce(rest, at.locals, &join_stored/2)}
        end)
    end
  end

  defp join_stored({_pc, s, {:slot, slot}}, locals),
    do: Map.put(locals, slot, join(Map.get(locals, slot, :unknown), s.locals[slot]))

  defp join_stored(_step, locals), do: locals

  defp flow_into(states, next, out) do
    Enum.reduce(next, states, fn t, acc -> Map.update(acc, t, out, &join_state(&1, out)) end)
  end

  defp join_state(a, b) do
    locals =
      Map.new(Map.keys(a.locals) ++ Map.keys(b.locals), fn k ->
        {k, join(Map.get(a.locals, k, :unknown), Map.get(b.locals, k, :unknown))}
      end)

    stack =
      if length(a.stack) == length(b.stack) and :forgotten not in a.stack and
           :forgotten not in b.stack,
         do: Enum.zip_with(a.stack, b.stack, &join/2),
         else: [:forgotten]

    %{a | locals: locals, stack: stack}
  end

  defp join(v, v), do: v
  defp join(:unknown, _), do: :unknown
  defp join(_, :unknown), do: :unknown
  defp join({:array, _}, _), do: :unknown
  defp join(_, {:array, _}), do: :unknown
  defp join({:kept, _}, _), do: :unknown
  defp join(_, {:kept, _}), do: :unknown
  defp join(a, b), do: deep(bounded(:one_of, members(a, :one_of) ++ members(b, :one_of)), 0)

  defp members({kind, values}, kind), do: values
  defp members(value, _kind), do: [value]

  defp bounded(kind, values) do
    values = values |> Enum.uniq() |> Enum.sort()
    max = if kind == :one_of, do: @max_ways, else: @max_set

    cond do
      :unknown in values -> :unknown
      length(values) > max -> :unknown
      true -> {kind, values}
    end
  end

  # Runs the instructions at `pcs` from `state`; the state at the end (nil
  # after a jsr or ret), and the uses of calls added to `uses`.
  defp run(pcs, code, state, uses) do
    Enum.reduce_while(pcs, {state, uses}, fn pc, {s, u} ->
      case Map.get(code, pc) do
        {:stop, _} -> {:halt, {nil, u}}
        {instr, _next} -> {:cont, step(instr, pc, s, u)}
        nil -> {:cont, {forget(s), u}}
      end
    end)
  end

  defp step({:load, slot}, pc, s, u) do
    v = Map.get(s.locals, slot, :unknown)
    {push(s, v), if(pc in s.loads, do: Map.put(u, pc, %{loaded: given(few(v))}), else: u)}
  end

  # An array that a variable keeps still tells its elements, as long as
  # nothing else gets or changes it (`:changed`).
  defp step({:store, slot}, _pc, %{arrays?: true, stack: [{:array, values} | rest]} = s, u) do
    locals = Map.put(s.locals, slot, {:kept, values})
    {%{s | locals: locals, stack: rest}, Map.put(u, :array, true)}
  end

  defp step({:store, slot}, _pc, s, u) do
    {v, s} = pop(s)
    v = if match?({:kept, _}, v), do: v, else: kept(v)
    {%{s | locals: Map.put(s.locals, slot, v)}, u}
  end

  defp step({:iinc, slot}, _pc, s, u) do
    v = computed([few(Map.get(s.locals, slot, :unknown))])
    {%{s | locals: Map.put(s.locals, slot, v)}, u}
  end

  defp step({:string, text}, _pc, s, u),
    do: {push(s, {:constant, SdmapJavaArchive.ClassFile.string_literal(text)}), u}

  defp step({:int, n}, _pc, s, u), do: {push(s, {:constant, Integer.to_string(n)}), u}
  defp step(:null, _pc, s, u), do: {push(s, {:constant, "null"}), u}
  defp step({:class, name}, _pc, s, u), do: {push(s, {:class, name}), u}
  # Another constant (long, float, double), not read.
  defp step(:push, _pc, s, u), do: {push(s, {:constant, "…"}), u}

  defp step({:get, {class, name, _}, :static}, _pc, s, u),
    do: {push(s, {:static, class, name}), u}

  defp step({:get, {class, name, _}, :instance}, pc, s, u) do
    {of, s} = pop(s)
    value = if s.reads?, do: {:result, pc}, else: {:field, {name, class}, of}
    {push(s, value), Map.put(u, pc, %{object: given(of)})}
  end

  # A store to a field, filed like a return of the value.
  defp step({:put, {class, name, _}, :static}, pc, s, u) do
    {value, s} = pop(s)
    use = %{returns: given(value), static: {class, name}}
    {s, u |> Map.put(pc, use) |> handed([value])}
  end

  defp step({:put, _, :instance}, pc, s, u) do
    {value, s} = pop(s)
    {object, s} = pop(s)
    {s, u |> Map.put(pc, %{returns: given(value), object: given(object)}) |> handed([value])}
  end

  defp step({:invoke, {_, name, descriptor}, kind}, pc, s, u) do
    {args, s} = pop_many(s, params(descriptor))
    u = handed(u, args)
    args = Enum.map(args, &given/1)
    {on, s} = if kind == :static, do: {nil, s}, else: pop(s)

    case {name, on} do
      {"<init>", {:result, at}} -> {s, Map.put(u, at, %{on: nil, from: args})}
      {"<init>", _} -> {s, Map.put(u, pc, %{on: nil, from: args})}
      {"equals", _} -> {push_result(s, descriptor, pc), Map.put(u, pc, equals(on, args))}
      _ -> {push_result(s, descriptor, pc), Map.put(u, pc, %{on: on, from: args})}
    end
  end

  defp step({:concat, _recipe, _constants, descriptor}, _pc, s, u) do
    {args, s} = pop_many(s, params(descriptor))
    {push(s, computed(args)), u}
  end

  defp step({:indy, descriptor}, pc, s, u) do
    {captured, s} = pop_many(s, params(descriptor))
    u = handed(u, captured)

    {push_result(s, descriptor, pc),
     Map.put(u, pc, %{on: nil, from: Enum.map(captured, &given/1)})}
  end

  defp step({:new, _class}, pc, s, u), do: {push(s, {:result, pc}), u}

  # A cast tells the class of a result.
  defp step({:cast, class}, _pc, %{stack: [{:result, at} | _]} = s, u) when is_map_key(u, at),
    do: {s, Map.update!(u, at, &Map.put(&1, :cast, class))}

  defp step({:cast, _class}, _pc, s, u), do: {s, u}

  defp step(:dup, _pc, s, u) do
    {v, s} = pop(s)
    {s |> push(v) |> push(v), u}
  end

  defp step(:dup_x1, _pc, s, u) do
    {a, s} = pop(s)
    {b, s} = pop(s)
    {s |> push(a) |> push(b) |> push(a), u}
  end

  defp step(:swap, _pc, s, u) do
    {a, s} = pop(s)
    {b, s} = pop(s)
    {s |> push(a) |> push(b), u}
  end

  # The result of a call that the code leaves alone.
  defp step(:pop, _pc, %{stack: [{:result, at} | _]} = s, u) when is_map_key(u, at),
    do: {elem(pop(s), 1), Map.update!(u, at, &Map.put(&1, :dropped, true))}

  defp step(:pop, _pc, s, u), do: {elem(pop(s), 1), u}

  defp step(:new_array, _pc, s, u), do: {s |> pop() |> elem(1) |> push({:array, []}), u}

  # `anewarray`, then `dup`, the index, the value and `aastore` for each
  # element: the array below the one stored into is the same.
  defp step({:stack, 3, 0}, _pc, %{stack: [v, _, {:array, vs} = a, a | rest]} = s, u) do
    array = if length(vs) < @max_set, do: {:array, [given(v) | vs]}, else: :unknown
    {%{s | stack: [array | rest]}, u}
  end

  defp step({:stack, 3, 0}, _pc, s, u),
    do: {s |> pop_many(3) |> elem(1), Map.put(u, :changed, true)}

  # An element of an array.
  defp step({:stack, 2, 1}, _pc, %{stack: [_, {:kept, [_ | _] = values} | rest]} = s, u) do
    [first | others] = values
    {%{s | stack: [Enum.reduce(others, first, &join(&2, &1)) | rest]}, u}
  end

  defp step({:stack, n, out}, _pc, s, u) do
    {args, s} = pop_many(s, n)
    {if(out == 1, do: push(s, computed(args)), else: s), u}
  end

  defp step({:if, n, _, _}, pc, s, u) do
    {values, rest} = pop_many(s, n)
    values = if match?([{:one_of, _} | _], s.stack) and n == 1, do: [hd(s.stack)], else: values
    {rest, Map.put(u, pc, %{tests: Enum.map(values, &given/1)})}
  end

  defp step({:switch, _, _}, pc, s, u) do
    {value, s} = pop(s)
    {s, Map.put(u, pc, %{tests: [given(value)]})}
  end

  defp step({:return, :value}, pc, s, u) do
    {value, s} = pop(s)
    {%{s | stack: []}, Map.put(u, pc, %{returns: given(value)})}
  end

  defp step({:return, _}, _pc, s, u), do: {%{s | stack: []}, u}
  # A throw, filed like a return of what it throws.
  defp step(:throw, pc, s, u) do
    {value, s} = pop(s)
    {%{s | stack: []}, Map.put(u, pc, %{returns: given(value)})}
  end

  # A test of the type, filed like a return of what it tests.
  defp step(:instanceof, pc, s, u) do
    {value, s} = pop(s)
    {push(s, computed([value])), Map.put(u, pc, %{returns: given(value)})}
  end

  defp step({:goto, _}, _pc, s, u), do: {s, u}
  defp step(_other, _pc, s, u), do: {forget(s), u}

  # It asks for the same of two values as a jump may do.
  defp equals(nil, args), do: %{on: nil, from: args, tests: args}
  defp equals(on, args), do: %{on: on, from: args, tests: [given(on) | args]}

  defp push_result(s, descriptor, pc),
    do: if(String.ends_with?(descriptor, ")V"), do: s, else: push(s, {:result, pc}))

  # An array handed on right after the code filled it is computed from its
  # elements; one kept in a variable may change, so it is unknown.
  defp given({:array, values}), do: computed(values)
  defp given({:kept, _}), do: :unknown
  defp given(value), do: value

  defp kept({kind, _}) when kind in [:array, :kept], do: :unknown
  defp kept(value), do: value

  # Code that gets an array may change it.
  defp handed(u, values),
    do: if(Enum.any?(values, &match?({:kept, _}, &1)), do: Map.put(u, :changed, true), else: u)

  # A value computed from others keeps them as its inputs; constants alone
  # give an unknown number, not a made-up one.
  defp computed(inputs) do
    inputs = Enum.flat_map(inputs, &members(kept(&1), :computed))

    if Enum.all?(inputs, &(match?({:constant, _}, &1) or match?({:class, _}, &1))),
      do: :unknown,
      else: bounded(:computed, inputs)
  end

  defp forget(s), do: %{s | stack: [:forgotten]}

  defp push(s, v), do: %{s | stack: [deep(v, 0) | s.stack]}

  # A value nested deeper than a few levels (a loop that walks a list, a
  # sum built up in a loop) is unknown, so that the rounds come to an end.
  defp deep(_v, depth) when depth > @max_depth, do: :unknown

  defp deep({:field, _named, of} = v, depth),
    do: if(deep(of, depth + 1) == :unknown, do: :unknown, else: v)

  defp deep({kind, values} = v, depth) when kind in [:computed, :one_of] and is_list(values),
    do: if(Enum.any?(values, &(deep(&1, depth + 1) == :unknown)), do: :unknown, else: v)

  defp deep(v, _depth), do: v

  defp pop(%{stack: [:forgotten]} = s), do: {:unknown, s}
  defp pop(%{stack: [v | rest]} = s), do: {few(v), %{s | stack: rest}}
  defp pop(s), do: {:unknown, s}

  # Only a test of a value for `null` gets more: code that follows values through
  # several calls would meet each way of one with each of the next.
  defp few({:one_of, values}) when length(values) > @max_set, do: :unknown
  defp few(value), do: value

  # The top `n` values, the deepest first.
  defp pop_many(s, n) do
    Enum.reduce(1..n//1, {[], s}, fn _, {acc, s} ->
      {v, s} = pop(s)
      {[v | acc], s}
    end)
  end

  defp params(descriptor) do
    case SdmapJavaArchive.Descriptor.method(descriptor) do
      {:ok, {params, _}} -> length(params)
      :error -> 0
    end
  end

  # The slots of the parameters at the start: `this` in slot 0 of an
  # instance method; `long` and `double` take two slots.
  defp parameters(descriptor, static?) do
    first = if static?, do: %{}, else: %{0 => :this}

    case SdmapJavaArchive.Descriptor.method(descriptor) do
      {:ok, {params, _}} ->
        params
        |> Enum.with_index()
        |> Enum.reduce({first, if(static?, do: 0, else: 1)}, fn {type, i}, {acc, slot} ->
          {Map.put(acc, slot, {:parameter, i}),
           slot + if(type in ["long", "double"], do: 2, else: 1)}
        end)
        |> elem(0)

      :error ->
        first
    end
  end
end
