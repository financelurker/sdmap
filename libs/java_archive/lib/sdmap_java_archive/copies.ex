# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Copies do
  @moduledoc """
  Finds where a method's code copies a value from one object into another:
  a value read by a getter call or a field read, then passed, as it is or
  through one conversion, to a setter call, a field write or a constructor.

      target.setName(source.getName());
      target.total = source.total;
      new Dto(source.getId(), String.valueOf(source.getCreated()));

  `ClassFile.parse/2` runs it with the option `copies: true`, on the
  instructions of a method (see `t:instruction/0`). It simulates the operand
  stack in one pass, in bytecode order, without following jumps, and it is
  conservative: an instruction it does not model forgets the stack, so a
  copy is only reported where the instructions between the read and the
  write are ones it knows. Local variables keep what was stored in them, so
  that `String n = source.getName(); target.setName(n);` is a copy too.

  The copies name calls and fields as the bytecode does; which of them are
  accessors of which field (`ClassFile`'s `property`), and which field a
  constructor stores each parameter in (`t:parameter_field/0`), is for the
  caller to resolve across classes.
  """

  @max_copies 1_000

  @typedoc "A method or field as class, name and descriptor."
  @type member :: {String.t(), String.t(), String.t()}

  @typedoc """
  An instruction as the scan reads it: loads and stores of local variables
  (any type), field reads and writes, calls with their kind, `new`, `dup`,
  casts (`checkcast` and conversions between primitive types, `:cast`), instructions that push a value it does not follow
  (`:push`), and every other instruction (`:other`), which forgets the
  stack.
  """
  @type instruction ::
          {:load, non_neg_integer()}
          | {:store, non_neg_integer()}
          | {:get, member()}
          | {:put, member()}
          | {:invoke, member(), :static | :special | :virtual | :interface}
          | {:new, String.t()}
          | :dup
          | :cast
          | :push
          | :other

  @typedoc """
  Where a copied value comes from: a call of a method without parameters
  on an object (a getter, if the method is an accessor) or a field read.
  """
  @type source :: {:call, member()} | {:field, member()}

  @typedoc """
  Where a copied value goes: a call of an instance method with one
  parameter and no result (a setter, if the method is an accessor), a
  field write, or the parameter at `index` (from 0) of a constructor.
  """
  @type sink :: {:call, member()} | {:field, member()} | {:argument, member(), non_neg_integer()}

  @typedoc """
  A copy: from `source` to `sink`, through `via`, the one call that
  converts the value on the way (an instance method without parameters
  called on it, or a static method with it as the only parameter), or
  `nil`.
  """
  @type copy :: %{from: source(), to: sink(), via: member() | nil}

  @typedoc """
  A parameter (by index, from 0) that the method stores, as it is, in a
  field of its own class on `this`: what a constructor does with its
  parameters, such as the canonical constructor of a record.
  """
  @type parameter_field :: {non_neg_integer(), String.t()}

  @doc """
  The copies in a method's instructions, in the order of their first
  occurrence, without repeats and at most #{@max_copies}, and the
  parameters it stores in fields of `class` on `this`, sorted.

  `class` is the method's class, `descriptor` its descriptor and `static?`
  whether it is static.
  """
  @spec scan([instruction()], String.t(), String.t(), boolean()) ::
          {[copy()], [parameter_field()]}
  def scan(instructions, class, descriptor, static?) do
    state = %{
      stack: [],
      locals: parameters(descriptor, static?),
      class: class,
      copies: [],
      seen: MapSet.new(),
      parameter_fields: []
    }

    state = Enum.reduce(instructions, state, &step/2)

    {Enum.reverse(state.copies), state.parameter_fields |> Enum.uniq() |> Enum.sort()}
  end

  # The values in the slots of the parameters at the start: `this` in slot
  # 0 of an instance method, and each parameter by index; `long` and
  # `double` take two slots.
  defp parameters(descriptor, static?) do
    first = if static?, do: %{}, else: %{0 => :this}
    start = if static?, do: 0, else: 1

    descriptor
    |> parameter_count_slots()
    |> Enum.with_index()
    |> Enum.reduce({first, start}, fn {size, index}, {acc, slot} ->
      {Map.put(acc, slot, {:parameter, index}), slot + size}
    end)
    |> elem(0)
  end

  defp step({:load, slot}, state), do: push(state, Map.get(state.locals, slot, :unknown))

  defp step({:store, slot}, state) do
    {value, state} = pop(state)
    %{state | locals: Map.put(state.locals, slot, value)}
  end

  defp step({:get, field}, state) do
    {_object, state} = pop(state)
    push(state, {:read, {:field, field}, nil})
  end

  defp step({:put, {owner, name, _} = field}, state) do
    {value, state} = pop(state)
    {object, state} = pop(state)

    case value do
      {:read, from, via} ->
        copy(state, from, {:field, field}, via)

      {:parameter, index} when object == :this and owner == state.class ->
        %{state | parameter_fields: [{index, name} | state.parameter_fields]}

      _ ->
        state
    end
  end

  defp step({:invoke, {_, name, descriptor} = method, kind}, state) do
    count = length(parameter_count_slots(descriptor))
    {arguments, state} = pop_many(state, count)
    {receiver, state} = if kind == :static, do: {nil, state}, else: pop(state)
    result = if String.ends_with?(descriptor, ")V"), do: :void, else: :value
    static = if kind == :static, do: :static, else: :instance
    invoked(state, {name, static, result}, method, arguments, receiver)
  end

  defp step({:new, _class}, state), do: push(state, :new)

  defp step(:dup, state) do
    {value, state} = pop(state)
    state |> push(value) |> push(value)
  end

  defp step(:cast, state), do: state
  defp step(:push, state), do: push(state, :unknown)
  defp step(:other, state), do: %{state | stack: []}

  # A constructor: each argument read from an object is a copy.
  defp invoked(state, {"<init>", _, _}, method, arguments, _receiver) do
    arguments
    |> Enum.with_index()
    |> Enum.reduce(state, fn
      {{:read, from, via}, index}, acc -> copy(acc, from, {:argument, method, index}, via)
      _, acc -> acc
    end)
  end

  # A possible setter.
  defp invoked(state, {_, :instance, :void}, method, [{:read, from, via}], _receiver),
    do: copy(state, from, {:call, method}, via)

  defp invoked(state, {_, _, :void}, _method, _arguments, _receiver), do: state

  # A possible getter, or a conversion of a value read before.
  defp invoked(state, {_, :instance, :value}, method, [], receiver) do
    case receiver do
      {:read, from, nil} -> push(state, {:read, from, method})
      {:read, _from, _via} -> push(state, :unknown)
      _ -> push(state, {:read, {:call, method}, nil})
    end
  end

  # A static conversion of a value read before.
  defp invoked(state, {_, :static, :value}, method, [{:read, from, nil}], _receiver),
    do: push(state, {:read, from, method})

  defp invoked(state, _shape, _method, _arguments, _receiver), do: push(state, :unknown)

  defp push(state, value), do: %{state | stack: [value | state.stack]}

  # An empty stack after a forgotten one gives values nothing is known of.
  defp pop(%{stack: [value | rest]} = state), do: {value, %{state | stack: rest}}
  defp pop(state), do: {:unknown, state}

  # The top `n` values, the deepest first (the order of the parameters).
  defp pop_many(state, n) do
    {values, state} =
      Enum.reduce(List.duplicate(nil, n), {[], state}, fn _, {acc, s} ->
        {value, s} = pop(s)
        {[value | acc], s}
      end)

    {values, state}
  end

  defp copy(state, from, to, via) do
    entry = %{from: from, to: to, via: via}

    if MapSet.member?(state.seen, entry) or MapSet.size(state.seen) >= @max_copies,
      do: state,
      else: %{state | copies: [entry | state.copies], seen: MapSet.put(state.seen, entry)}
  end

  # The number of slots of each parameter of a method descriptor: 2 for
  # `long` and `double`, else 1.
  defp parameter_count_slots("(" <> rest), do: slots(rest, [])
  defp parameter_count_slots(_), do: []

  defp slots(")" <> _, acc), do: Enum.reverse(acc)
  defp slots(<<c, rest::binary>>, acc) when c in ~c"JD", do: slots(rest, [2 | acc])
  defp slots(<<c, rest::binary>>, acc) when c in ~c"BCFISZ", do: slots(rest, [1 | acc])
  defp slots("[" <> rest, acc), do: rest |> array_element() |> slots([1 | acc])

  defp slots("L" <> rest, acc) do
    case String.split(rest, ";", parts: 2) do
      [_name, rest] -> slots(rest, [1 | acc])
      _ -> Enum.reverse(acc)
    end
  end

  defp slots(_, acc), do: Enum.reverse(acc)

  # The rest of a descriptor after an array's element type.
  defp array_element("[" <> rest), do: array_element(rest)

  defp array_element("L" <> rest) do
    case String.split(rest, ";", parts: 2) do
      [_name, rest] -> rest
      _ -> ""
    end
  end

  defp array_element(<<_c, rest::binary>>), do: rest
  defp array_element(""), do: ""
end
