# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ControlFlow do
  @moduledoc """
  The control flow of a method, built from its decoded bytecode as a graph
  in the terms of a UML activity.

  `build/5` takes the instructions that `SdmapJavaArchive.ClassFile` decodes
  from a method's `Code`, with its exception table, line numbers and local
  variable names, and returns JSON-compatible data:

    * `"nodes"`: the steps of the method, numbered by their place in the
      list, in bytecode order. Kinds:
      * `"initial"` and `"final"`: the start and end of the activity,
        first and last;
      * `"call"`: a call of the method `"method"` (its map key), with
        `"lambda": true` for the body of a lambda or method reference
        (with the values a lambda captures as `"from"`, and the object a
        method reference is bound to as `"on"`),
        `"standard_library": true` for a method of the Java platform (a
        package below `java`), `"plain_result": true` where another node
        uses a result that is a primitive value, its wrapper, a `String`
        or a `Class`, and
        `"arguments"` when it is given number constants or class literals
        (`buffer(100)`, `onErrorResume(TimeoutException.class, …)`): one
        entry per parameter, the constant's text or `null`; and `"this":
        true` for a call on the object that runs the method (`this`) in
        an instance method that never stores to that variable, where the
        bytecode loads it right before the call's arguments;
        `"dropped": true` where the code leaves alone the stream or publisher that
        the call gives;
        `"constructor": true` for a constructor called outside a `new`
        (`super(…)`, `this(…)`) or referred to (`Item::new`); and
        `"indirect": true` for a call by reflection, which runs a method
        chosen at run time;
      * `"create"`: a `new` of `"class"`, with `"method"`, the constructor,
        when the call of the constructor follows in the same block;
      * `"read"` and `"write"`: a `getfield` or `putfield` of the field
        `"field"` of `"class"`, with the object that has the field as
        `"of"` where the data flow proves it; a write has the `"value"` it
        stores, as a return has;
      * `"decision"`: a branch, with the `"condition"` that the edge with
        the guard `"true"` stands for, or `"computed": true` when the
        bytecode computes it in a way that is not named here, and
        `"for_each"` at the head of a loop over the elements of an
        `Iterable`, an `Iterator`, an `Enumeration` or an array (see
        `loops/3`);
      * `"merge"`: where two or more flows join, such as the head of a loop;
      * `"update"`: the named local `"variables"` (sorted) that a branch
        of a decision changes when it has no other step, such as the body
        of a loop that only adds up (`total += x; i++`), so that the
        branch keeps a place of its own;
      * `"throw"` and `"return"`; a return of a value has the `"value"`
        it returns, where the data flow proves it (as `"on"` and `"from"`
        of calls).

      Each node but `initial`, `final` and `merge` has the source `"line"`
      if the class file has line numbers.
    * `"edges"`: the control flow, `"from"` and `"to"` node numbers, with a
      `"guard"` on the edges out of a decision: `"true"` and `"false"`, or
      `"case 1, 2"` and `"default"` for a switch. Where a decision asks
      whether a value is `null` or a constant that a static field holds
      (`status == Status.NEW`), both edges say with `"when"` what holds on
      them: the value (`"tests"`) and what it is there, one of `"in"` or
      none of `"not_in"`. A value that came from a field names the node that
      read it, as the field may hold another one since. Whether the static
      field is final, see `SdmapJavaArchive.Constants`;
    * `"same_as"` and `"throws_if"` of a call that gives what an `Optional`
      holds (`orElseThrow`): the value that it hands on, and, as `"when"`
      of an edge, for which value it throws instead. An empty `Optional`
      counts as `null`;
    * `"text"` of a return: the condition, where that is what it returns;
    * `"cast"` of a call, if any: the class that the code casts its result
      to, for `SdmapJavaArchive.Implied`;
    * `"static_writes"`, if any: the stores to static fields, which are no
      nodes, each with its `"class"`, `"field"` and `"value"`;
    * `"statics"`, if any: the static fields of other classes that the
      code reads or writes (`"field"`: class name, `#`, field name), each
      with the `"node"` that does it or is the first behind it, for
      `SdmapJavaArchive.Implied`;
    * `"thrown"`, if any: the `"value"` that each `throw` (its number is
      `"node"`) throws, where the data flow proves it. It is for
      `SdmapJavaArchive.Endings`, which leads a throw to its handlers, and
      for who asks which exceptions come out of a method;
    * `"tested"`, if any: the decisions (`"node"`) on `instanceof` of an
      object that the method creates (`"created"`), with the `"class"` that
      they test and the guard of the way where it is one (`"yes"`), for
      `SdmapJavaArchive.Endings` too;
    * `"regions"`: the protected ranges of the exception table, as UML
      interruptible regions: the `"nodes"` in the range, the `"handler"`
      node where the handler starts, and the `"exception"` it catches
      (`"any"` for `finally`).
    * `"cleanups"`, if any: the code that javac copied to each way out of a
      `try` (see `SdmapJavaArchive.Cleanups`), each with the nodes of its
      `"copies"`. A graph that was cut has none;
    * `"truncated"`: whether the graph was cut at 5,000 nodes.
    * `"unused"` of a lambda, for `SdmapJar.Lambdas`: the variable that gets it is never
      read again (see `SdmapJavaArchive.Overwritten`);
    * `"woven"` of a node, for `SdmapJar.Woven`: the `places` of `flow` that
      it stands for, each as `[pc, at?]`: whether it is the instruction
      there, or the first step behind it.
    * `"plain_parameters"`: the parameters (from `0`) of a primitive type,
      its wrapper, `String` or `Class` that the method hands to calls or
      makes calls on, if any.

  Arithmetic, local variables, constants and static fields are no nodes:
  blocks of only those are passed through, but for the updates above. A decision's condition is named
  when the values it compares come from calls, fields, named local
  variables, arrays, constants and what the code computes of them (`owner == null`,
  `isNew()`, `count > 0`, `i++ < counts.length`, `x instanceof Owner`). Conditions are written as the source most likely
  states them: javac jumps over the `then` part when the condition fails,
  so the condition is the negation of the jump's, and the flow that falls
  through has the guard `"true"`. A string constant appears as Java writes
  it (`"open"`), cut after 200 characters (`"…"` where it holds characters
  that are not printable), and a condition is cut in the same way.

  The bytecode is only read. Jump targets and exception ranges that do not
  fall on instructions throw `{:class_file, :invalid_bytecode}`, which
  `SdmapJavaArchive.ClassFile.parse/2` turns into an error.
  """

  alias SdmapJavaArchive.{Cleanups, Fetched, Overwritten, SourceLines, Switches}
  alias SdmapSpec.ConfigValue

  # The types whose values hold no other object.
  @plain ~w(boolean byte char short int long float double java.lang.Boolean java.lang.Byte
            java.lang.Character java.lang.Short java.lang.Integer java.lang.Long
            java.lang.Float java.lang.Double java.lang.String java.lang.Class)

  @max_nodes 5_000
  @max_text 200
  @max_operand_depth 8
  @null {:constant, "null"}
  @zero {:constant, "0"}

  # The calls that give what an `Optional` holds, or throw where it is empty.
  @unwrapping ["java.util.Optional#orElseThrow(", "java.util.Optional#get("]

  @typedoc "A field or method reference: class (dotted), name, descriptor."
  @type ref :: {String.t(), String.t(), String.t()}

  @typedoc "How two values are compared by a conditional jump."
  @type relation :: :eq | :ne | :lt | :ge | :gt | :le

  @typedoc """
  A switch: where `default` leads (nil if there is none), and each case,
  with its label if that is not the number (see
  `SdmapJavaArchive.Switches`). Then, where the switch is not on the value
  right before it, the instructions that end with the value, last first,
  and for an enum its class and the class that numbers its constants.
  """
  @type switch ::
          {:switch, non_neg_integer() | nil, [{case_label(), non_neg_integer()}]}
          | {:switch, non_neg_integer() | nil, [{case_label(), non_neg_integer()}], list()}
          | {:switch, non_neg_integer() | nil, [{case_label(), non_neg_integer()}], list(),
             {String.t(), String.t() | nil}}
  @type case_label :: integer() | {integer(), String.t()}

  @typedoc "A decoded instruction, reduced to what the control flow needs."
  @type instruction ::
          {:call, ref(), :static | :instance}
          | {:lambda, [ref()], non_neg_integer() | nil}
          | {:new, String.t()}
          | {:get, ref()}
          | {:put, ref()}
          | {:get_static, ref()}
          | {:put_static, ref()}
          | :throw
          | :return
          | {:if, :zero | :null | :compare, relation(), non_neg_integer()}
          | {:goto, non_neg_integer()}
          | switch()
          | {:type_switch, [String.t() | nil]}
          | {:binary, String.t()}
          | :nothing
          | :ret
          | {:const, String.t(), String.t()}
          | {:load, non_neg_integer()}
          | {:store, non_neg_integer()}
          | {:iinc, non_neg_integer(), integer()}
          | :compare
          | {:compare, :lt | :gt}
          | :negate
          | {:convert, String.t() | :J | :F | :D}
          | {:cast, String.t()}
          | :array_load
          | {:instanceof, String.t()}
          | :array_length
          | :other

  @typedoc """
  What `SdmapJavaArchive.DataFlow` needs to tell where the values of calls
  come from: the instructions by pc as `SdmapJavaArchive.Paths` reads them,
  the method's descriptor and whether it is static; and the method's class,
  and the instructions whose nodes get `"woven"` (`places`).
  """
  @type flow :: %{
          required(:code) => map(),
          required(:descriptor) => String.t(),
          required(:static) => boolean(),
          optional(:class) => String.t(),
          optional(:places) => [non_neg_integer()]
        }

  @typedoc "An entry of the exception table: start, end, handler, caught class or nil."
  @type handler ::
          {non_neg_integer(), non_neg_integer(), non_neg_integer(), String.t() | nil}

  @typedoc "An entry of the local variable table: start, length, name, descriptor, slot."
  @type local ::
          {non_neg_integer(), non_neg_integer(), String.t(), String.t(), non_neg_integer()}

  @doc """
  Builds the control flow graph of a method from its instructions in
  bytecode order (`{pc, instruction}`), the size of its code, its exception
  table, its line numbers (`{start_pc, line}`) and its local variables,
  and whether it is an instance method (`this?`).
  """
  @spec build(
          [{non_neg_integer(), instruction()}],
          non_neg_integer(),
          [handler()],
          [{non_neg_integer(), non_neg_integer()}],
          [local()],
          boolean(),
          flow() | nil
        ) :: map()
  def build(instructions, code_size, handlers, lines, locals, this? \\ false, flow \\ nil) do
    pcs = MapSet.new(instructions, &elem(&1, 0))
    validate(instructions, code_size, handlers, pcs)
    unused = Overwritten.read(instructions, handlers)
    {cleanups, instructions} = Cleanups.read(instructions, handlers)
    {instructions, handlers} = Switches.read({instructions, handlers}, flow[:class], locals)

    blocks = blocks(instructions, handlers)
    block_at = Map.new(Enum.with_index(blocks), fn {b, i} -> {b.start, i} end)
    this? = this? and not Enum.any?(instructions, &match?({_, {:store, 0}}, &1))
    succs = Enum.map(Enum.with_index(blocks), fn {b, i} -> successors(b, i, blocks, block_at) end)
    locals = %{slots: Enum.group_by(locals, &elem(&1, 4)), class: flow[:class], held: %{}}
    unnamed = for {pc, {:load, slot}} <- instructions, named_at(locals, slot, pc) == nil, do: pc
    uses = data_flow(flow, blocks, succs, handlers, block_at, unnamed)
    {values, uses} = Map.split(uses, unnamed)
    locals = %{locals | held: held(values, blocks, locals, flow[:descriptor])}
    blocks = blocks |> Enum.map(&with_nodes(&1, locals, this?)) |> loops(instructions, locals)

    {blocks, succs} =
      blocks |> updates(succs, locals, flow[:class]) |> without_values(succs, number?(flow))

    {real, resolved} = resolve(blocks, succs)
    entry = Map.get(resolved, 0)

    %{
      blocks: List.to_tuple(blocks),
      succs: List.to_tuple(succs),
      real: real |> Enum.sort(),
      resolved: resolved,
      entry: entry,
      incoming: incoming(succs, real, resolved, entry, starts(handlers, block_at)),
      block_at: block_at,
      lines: SourceLines.new(lines),
      unused: unused,
      uses: uses,
      code: if(flow, do: flow.code, else: %{})
    }
    |> graph(handlers, cleanups, flow || %{})
    |> truncate()
    |> plain_parameters(flow)
  end

  # How many flows reach each real block: from the start and from the
  # ways out of real blocks. An exception is one more flow into a handler
  # (`starts` has their blocks) that is the head of a loop.
  defp incoming(succs, real, resolved, entry, starts) do
    targets =
      for {ways, i} <- Enum.with_index(succs),
          MapSet.member?(real, i),
          {t, _guard} <- ways,
          r = Map.get(resolved, t),
          r != nil,
          do: {i, r}

    heads = for {i, r} <- targets, i >= r, into: MapSet.new(), do: r
    handled = for b <- starts, r = resolved[b], r in heads, uniq: true, do: r
    Enum.frequencies([entry | handled] ++ Enum.map(targets, &elem(&1, 1)))
  end

  defp starts(handlers, block_at), do: for({_, _, h, _} <- handlers, do: block_at[h])

  ## Checks

  defp validate(instructions, code_size, handlers, pcs) do
    for {_pc, instr} <- instructions, t <- targets(instr) do
      unless MapSet.member?(pcs, t), do: fail()
    end

    for {start, stop, handler, _} <- handlers do
      unless MapSet.member?(pcs, start) and MapSet.member?(pcs, handler) and start < stop and
               (stop == code_size or MapSet.member?(pcs, stop)),
             do: fail()
    end

    :ok
  end

  @doc "Where an instruction jumps to."
  @spec targets(instruction()) :: [non_neg_integer()]
  def targets({:if, _, _, t}), do: [t]
  def targets({:goto, t}), do: [t]

  def targets(switch) when is_tuple(switch) and elem(switch, 0) == :switch,
    do: List.wrap(elem(switch, 1)) ++ Enum.map(elem(switch, 2), &elem(&1, 1))

  def targets(_), do: []

  defp fail, do: throw({:class_file, :invalid_bytecode})

  ## Basic blocks

  defp blocks([], _handlers), do: []

  defp blocks(instructions, handlers) do
    after_jump =
      instructions
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.flat_map(fn [{_, a}, {next, _}] -> if ends_block?(a), do: [next], else: [] end)

    leaders =
      MapSet.new(
        [0 | after_jump] ++
          Enum.flat_map(instructions, fn {_, i} -> targets(i) end) ++
          Enum.map(handlers, &elem(&1, 2))
      )

    instructions
    |> Enum.chunk_while(
      [],
      fn {pc, _} = i, acc ->
        if acc != [] and MapSet.member?(leaders, pc),
          do: {:cont, Enum.reverse(acc), [i]},
          else: {:cont, [i | acc]}
      end,
      fn acc -> {:cont, Enum.reverse(acc), []} end
    )
    |> Enum.map(fn [{start, _} | _] = instrs -> %{start: start, instrs: instrs} end)
  end

  defp ends_block?({:if, _, _, _}), do: true
  defp ends_block?({:goto, _}), do: true
  defp ends_block?(i) when is_tuple(i) and elem(i, 0) == :switch, do: true
  defp ends_block?(i) when i in [:throw, :return, :ret], do: true
  defp ends_block?(_), do: false

  # The nodes of a block: {pc, node}. A `new` takes the constructor that is
  # called after it in the same block.
  defp with_nodes(block, locals, this?) do
    {nodes, _pending, _before} =
      Enum.reduce(block.instrs, {[], %{}, []}, fn {pc, instr} = here, {nodes, pending, before} ->
        {nodes, pending} = node(instr, pc, before, nodes, pending, locals)
        nodes = if this?, do: on_this(instr, pc, before, nodes, locals), else: nodes
        {nodes, pending, [here | before]}
      end)

    Map.put(block, :nodes, Enum.reverse(nodes))
  end

  defp node({:call, {class, "<init>", _} = ref, _}, pc, _before, nodes, pending, _locals) do
    case Map.get(pending, class, []) do
      [index | rest] ->
        nodes = List.update_at(nodes, length(nodes) - 1 - index, &put_constructor(&1, ref))
        {nodes, Map.put(pending, class, rest)}

      [] ->
        {[{pc, call(ref)} | nodes], pending}
    end
  end

  defp node({:call, ref, _}, pc, before, nodes, pending, locals) do
    node = ref |> call() |> indirect() |> with_arguments(ref, before, locals)
    {[{pc, node} | nodes], pending}
  end

  defp node({:lambda, refs, _captured}, pc, _before, nodes, pending, _locals) do
    lambdas =
      for ref <- Enum.reverse(refs),
          do: {pc, ref |> call() |> indirect() |> Map.put("lambda", true)}

    {lambdas ++ nodes, pending}
  end

  defp node({:new, class}, pc, _before, nodes, pending, _locals) do
    index = length(nodes)

    {[{pc, %{"kind" => "create", "class" => class}} | nodes],
     Map.update(pending, class, [index], &[index | &1])}
  end

  defp node({:get, {class, name, _}}, pc, _before, nodes, pending, _locals),
    do: {[{pc, %{"kind" => "read", "class" => class, "field" => name}} | nodes], pending}

  defp node({:put, {class, name, _}}, pc, _before, nodes, pending, _locals),
    do: {[{pc, %{"kind" => "write", "class" => class, "field" => name}} | nodes], pending}

  defp node(:throw, pc, _before, nodes, pending, _locals),
    do: {[{pc, %{"kind" => "throw"}} | nodes], pending}

  defp node(:return, pc, _before, nodes, pending, _locals),
    do: {[{pc, %{"kind" => "return"}} | nodes], pending}

  defp node({:if, _, _, _} = jump, pc, before, nodes, pending, locals),
    do: {[{pc, decision(condition(jump, before, locals))} | nodes], pending}

  defp node({:switch, _, _}, pc, before, nodes, pending, locals),
    do: {[{pc, decision(receiver(before, locals))} | nodes], pending}

  defp node({:switch, _, _, on}, pc, _before, nodes, pending, locals),
    do: {[{pc, decision(receiver(on, locals))} | nodes], pending}

  defp node({:switch, _, _, on, enum}, pc, _before, nodes, pending, locals),
    do: {[{pc, on |> receiver(locals) |> decision() |> Map.put("enum", enum)} | nodes], pending}

  defp node(_instr, _pc, _before, nodes, pending, _locals), do: {nodes, pending}

  ## Loops over elements

  @iterators ~w(Ljava/util/Iterator; Ljava/util/ListIterator; Ljava/util/Enumeration;)
  @has_next ~w(hasNext hasMoreElements)
  @next ~w(next nextElement)

  # Marks the decision at the head of a loop over elements with
  # `"for_each"`: the loop variable's `"variable"` name and `"element"`
  # type, and what it goes `"over"`, each where the bytecode names it.
  # Two shapes, as javac writes for-each and the loops written by hand
  # like it: `hasNext()` on an iterator that a call (`iterator()`,
  # `listIterator()`, `elements()`) stored, with `next()` first in the
  # loop's body; or a counter compared with the length of an array, with
  # the array's element first in the body.
  defp loops(blocks, instructions, locals) do
    sources = iterator_sources(instructions, locals)
    lengths = array_lengths(instructions, locals)
    indexed = Enum.with_index(blocks)

    Enum.map(indexed, fn {block, i} ->
      body = Enum.at(blocks, i + 1)

      case loop_over(block.instrs, sources, lengths) do
        {:ok, over} when body != nil -> put_for_each(block, for_each(over, body, locals))
        _ -> block
      end
    end)
  end

  defp loop_over(instrs, sources, lengths) do
    case Enum.reverse(instrs) do
      [{_, {:if, :zero, :eq, _}}, {_, {:call, {_, name, "()Z"}, :instance}}, {_, {:load, it}} | _]
      when name in @has_next ->
        Map.fetch(sources, it)

      [{_, {:if, :compare, :ge, _}}, {_, {:load, len}}, {_, {:load, _counter}} | _] ->
        Map.fetch(lengths, len)

      _ ->
        :error
    end
  end

  # The variables that hold an iterator, each with what the iterator
  # goes over (nil if not named).
  defp iterator_sources(instructions, locals) do
    code = List.to_tuple(instructions)

    for i <- 0..(tuple_size(code) - 2)//1,
        {_, {:call, {_, _, descriptor}, :instance}} <- [elem(code, i)],
        {_, {:store, slot}} <- [elem(code, i + 1)],
        Enum.any?(@iterators, &String.ends_with?(descriptor, ")" <> &1)),
        into: %{},
        do: {slot, receiver(before(code, i), locals)}
  end

  # The variables that hold the length of an array that a loop goes over,
  # each with the array (nil if not named): javac copies the array into a
  # variable, then stores its length.
  defp array_lengths(instructions, locals) do
    code = List.to_tuple(instructions)

    for i <- 1..(tuple_size(code) - 4)//1,
        {_, {:store, copy}} <- [elem(code, i)],
        {_, {:load, ^copy}} <- [elem(code, i + 1)],
        {_, :array_length} <- [elem(code, i + 2)],
        {_, {:store, len}} <- [elem(code, i + 3)],
        into: %{},
        do: {len, receiver(before(code, i), locals)}
  end

  # The instructions before the one at `i`, the last first.
  defp before(code, i), do: for(j <- (i - 1)..0//-1, do: elem(code, j))

  # What a value on top of the stack is, from the instructions before it.
  defp receiver(before, locals) do
    case operand(before, locals, 0) do
      {:ok, text, _type, _rest} -> text
      :error -> nil
    end
  end

  # The loop variable: stored first in the body, before any other call
  # than `next()`.
  defp for_each(over, body, locals) do
    var =
      body.instrs
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.take_while(fn [{_, i}, _] -> not other_call?(i) end)
      |> Enum.find_value(fn
        [{_, {:store, slot}}, {next_pc, _}] -> named_at(locals, slot, next_pc)
        _ -> nil
      end)

    [{"over", over} | variable(var)]
    |> Enum.reject(fn {_k, v} -> v == nil end)
    |> Map.new()
  end

  defp variable({name, type}) do
    element =
      case SdmapJavaArchive.Descriptor.field(type) do
        {:ok, t} -> t
        :error -> nil
      end

    [{"variable", name}, {"element", element}]
  end

  defp variable(nil), do: []

  defp other_call?({:call, {_, name, _}, _}), do: name not in @next
  defp other_call?({:lambda, _, _}), do: true
  defp other_call?(_), do: false

  defp put_for_each(block, for_each) do
    nodes =
      Enum.map(block.nodes, fn
        {pc, %{"kind" => "decision"} = node} -> {pc, Map.put(node, "for_each", for_each)}
        other -> other
      end)

    %{block | nodes: nodes}
  end

  # Marks the call just added if its object is `this`: slot 0, loaded
  # right before its arguments.
  defp on_this(
         {:call, {_, name, descriptor}, :instance},
         pc,
         before,
         [{pc, node} | nodes],
         locals
       )
       when name != "<init>" do
    with {:ok, {params, _}} <- SdmapJavaArchive.Descriptor.method(descriptor),
         {:ok, _, [{_, {:load, 0}} | _]} <- operands(before, length(params), locals, 1) do
      [{pc, Map.put(node, "this", true)} | nodes]
    else
      _ -> [{pc, node} | nodes]
    end
  end

  defp on_this(_instr, _pc, _before, nodes, _locals), do: nodes

  # A method of an array of primitives (such as `clone()`) has no class
  # name; arrays inherit their methods from Object.
  defp call({nil, name, descriptor}), do: call({"java.lang.Object", name, descriptor})

  defp call({class, name, descriptor}) do
    node = %{"kind" => "call", "method" => class <> "#" <> name <> descriptor}

    node =
      if String.starts_with?(class, "java."),
        do: Map.put(node, "standard_library", true),
        else: node

    if name == "<init>", do: Map.put(node, "constructor", true), else: node
  end

  # The calls of the JDK that run a method chosen at run time.
  @reflection [
    "java.lang.reflect.Method#invoke(",
    "java.lang.reflect.Constructor#newInstance(",
    "java.lang.reflect.Proxy#newProxyInstance(",
    "java.lang.invoke.MethodHandle#invoke"
  ]

  defp indirect(%{"method" => key} = node) do
    if String.starts_with?(key, @reflection), do: Map.put(node, "indirect", true), else: node
  end

  # The constant arguments of a call, if it has any: for each parameter
  # in order, the number, string or class literal it is given, or nil.
  defp with_arguments(node, {_class, _name, descriptor}, before, locals) do
    with {:ok, {[_ | _] = params, _}} <- SdmapJavaArchive.Descriptor.method(descriptor),
         args = constants(before, length(params), locals, []),
         true <- Enum.any?(args, &(&1 != nil)) do
      Map.put(node, "arguments", args)
    else
      _ -> node
    end
  end

  # The constants among the values pushed last, the last parameter first.
  # A value that is no constant is skipped where `operand/4` can read it;
  # where it cannot, the parameters before it count as unknown.
  defp constants(_before, 0, _locals, acc), do: acc

  defp constants([{_, {:const, text, type}} | rest], n, locals, acc)
       when type != "null",
       do: constants(rest, n - 1, locals, [text | acc])

  # A lambda or method reference, made from the values it captures.
  defp constants([{_, {:lambda, _refs, captured}} | rest], n, locals, acc)
       when is_integer(captured) do
    case operands(rest, captured, locals, 1) do
      {:ok, _, rest} -> constants(rest, n - 1, locals, [nil | acc])
      :error -> List.duplicate(nil, n) ++ acc
    end
  end

  defp constants(before, n, locals, acc) do
    case operand(before, locals, 0) do
      {:ok, _, _, rest} -> constants(rest, n - 1, locals, [nil | acc])
      :error -> List.duplicate(nil, n) ++ acc
    end
  end

  defp put_constructor({pc, node}, {class, name, descriptor}),
    do: {pc, Map.put(node, "method", class <> "#" <> name <> descriptor)}

  # Nothing but `…` tells nothing.
  @unknown ~r/\A[…!=<>() ]*\z/u

  defp decision(text) when is_binary(text) do
    if text =~ @unknown, do: decision(nil), else: named_decision(text)
  end

  defp decision(_), do: %{"kind" => "decision", "computed" => true}

  defp named_decision(text) do
    text =
      if String.length(text) > @max_text,
        do: String.slice(text, 0, @max_text - 1) <> "…",
        else: text

    %{"kind" => "decision", "condition" => text}
  end

  ## Updates

  # An update node in each block without nodes that a decision leads to,
  # where the branch would otherwise vanish: its flow reaches the decision
  # again (the body of a loop) or the same step as another branch of it.
  # It names the local variables the block stores to, and the static fields
  # of other classes than `class`: a store to one may initialize that class.
  # The variable of a loop over elements is named by its decision already.
  defp updates(blocks, succs, locals, class) do
    {_real, resolved} = resolve(blocks, succs)

    vanishing =
      for {{b, ways}, d} <- Enum.with_index(Enum.zip(blocks, succs)),
          {_, %{"kind" => "decision"} = decision} <- [List.last(b.nodes)],
          targets = Enum.map(ways, fn {t, _} -> resolved[t] end),
          {t, _guard} <- ways,
          resolved[t] != nil,
          resolved[t] == d or Enum.count(targets, &(&1 == resolved[t])) > 1,
          reduce: %{},
          do: (acc ->
                 Map.update(acc, t, loop_variables(decision), &(&1 ++ loop_variables(decision))))

    starts = blocks |> Enum.drop(1) |> Enum.map(& &1.start) |> Kernel.++([nil])

    blocks
    |> Enum.zip(starts)
    |> Enum.with_index()
    |> Enum.map(fn {{b, after_pc}, i} ->
      with true <- b.nodes == [] and Map.has_key?(vanishing, i),
           [_ | _] = names <- assigned(b.instrs, after_pc, locals, class) -- vanishing[i] do
        {pc, _} = hd(b.instrs)
        %{b | nodes: [{pc, %{"kind" => "update", "variables" => names}}]}
      else
        _ -> b
      end
    end)
  end

  defp loop_variables(%{"for_each" => %{"variable" => name}}), do: [name]
  defp loop_variables(_decision), do: []

  # The names of what a block stores to (see `updates/4`), sorted. A
  # store's variable starts at the next instruction.
  defp assigned(instrs, after_pc, locals, class) do
    nexts = instrs |> Enum.drop(1) |> Enum.map(&elem(&1, 0)) |> Kernel.++([after_pc])

    instrs
    |> Enum.zip(nexts)
    |> Enum.flat_map(fn
      {{_pc, {:store, slot}}, next} when next != nil ->
        [named_at(locals, slot, next)]

      {{pc, {:iinc, slot, _by}}, _next} ->
        [named_at(locals, slot, pc)]

      {{_pc, {:put_static, {of, name, _}}}, _next} when of != class ->
        [{SdmapJavaArchive.Descriptor.simple_name(of) <> "." <> name}]

      _ ->
        []
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
    |> Enum.sort()
  end

  ## Successors

  # {block index or nil, guard} for each way out of a block.
  defp successors(block, index, blocks, block_at) do
    next = if index + 1 < length(blocks), do: index + 1, else: nil
    {_pc, last} = List.last(block.instrs)

    case last do
      {:if, _, _, t} -> [{next, "true"}, {block_at[t], "false"}]
      {:goto, t} -> [{block_at[t], nil}]
      i when is_tuple(i) and elem(i, 0) == :switch -> switch_edges(i, block_at)
      i when i in [:throw, :return, :ret] -> []
      _ -> [{next, nil}]
    end
    |> Enum.reject(fn {t, _} -> is_nil(t) end)
  end

  defp switch_edges(switch, block_at) do
    default = elem(switch, 1)

    by_target =
      switch
      |> elem(2)
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      |> Enum.map(fn {t, labels} ->
        {block_at[t], labels |> Enum.sort_by(&number/1) |> case_guard()}
      end)

    if default, do: [{block_at[default], "default"} | by_target], else: by_target
  end

  defp case_guard(labels), do: "case " <> Enum.map_join(labels, ", ", &label/1)

  defp number({number, _label}), do: number
  defp number(number), do: number

  defp label({_number, label}), do: label
  defp label(number), do: Integer.to_string(number)

  # A condition whose ways only put `true` or `false` on the stack and
  # join again is no decision: the code computes a value (`x = a() && b()`),
  # it does not branch. A return of just that value has it as its text.
  defp without_values(blocks, succs, number?) do
    {_real, resolved} = resolve(blocks, succs)

    ctx = %{
      blocks: List.to_tuple(blocks),
      succs: List.to_tuple(succs),
      resolved: resolved,
      number?: number?
    }

    values = for {b, i} <- Enum.with_index(blocks), value?(b, i, ctx), into: %{}, do: {i, true}

    if values == %{} do
      {blocks, succs}
    else
      texts = Map.new(values, fn {i, true} -> returned(i, ctx) end)

      {blocks, succs} =
        blocks
        |> Enum.zip(succs)
        |> Enum.with_index(&if(values[&2], do: joined(&1), else: with_text(&1, texts[&2])))
        |> Enum.unzip()

      without_values(blocks, succs, number?)
    end
  end

  # Whether the method returns another value than `true` or `false`, so that
  # a return of 1 or 0 is one of numbers.
  defp number?(%{descriptor: descriptor}), do: not String.ends_with?(descriptor, ")Z")
  defp number?(nil), do: false

  defp joined({block, [{to, _guard} | _]}),
    do: {%{block | nodes: Enum.drop(block.nodes, -1)}, [{to, nil}]}

  defp with_text({%{nodes: [{pc, return}]} = block, ways}, text) when is_binary(text),
    do: {%{block | nodes: [{pc, Map.put(return, "text", text)}]}, ways}

  defp with_text(block, _text), do: block

  # The return block that only the two ways of the condition lead to, with
  # the condition.
  defp returned(i, ctx) do
    with {_, %{"condition" => condition}} <- List.last(elem(ctx.blocks, i).nodes),
         [{yes, "true"}, {no, "false"}] <- elem(ctx.succs, i),
         [{_, {:const, "1", _}} | _] <- elem(ctx.blocks, yes).instrs,
         [{to, nil}] <- elem(ctx.succs, yes),
         [{^to, nil}] <- elem(ctx.succs, no),
         %{nodes: [{_, %{"kind" => "return"}}]} <- elem(ctx.blocks, to),
         [{^i, ^yes}, {^i, ^no}, {^yes, ^to}, {^no, ^to}] <- into([yes, no, to], ctx.succs) do
      {to, condition}
    else
      _ -> {nil, nil}
    end
  end

  # The ways into some blocks, sorted.
  defp into(blocks, succs) do
    for {ways, i} <- succs |> Tuple.to_list() |> Enum.with_index(),
        {t, _guard} <- ways,
        t in blocks,
        do: {i, t}
  end

  defp value?(%{nodes: [_ | _]} = block, i, ctx) do
    with {_, {:if, _, _, _}} <- List.last(block.instrs),
         [{t, _}, {f, _}] <- elem(ctx.succs, i),
         to when to != nil and to != i <- ctx.resolved[t],
         ^to <- ctx.resolved[f],
         false <-
           ctx.number? and match?(%{nodes: [{_, %{"kind" => "return"}}]}, elem(ctx.blocks, to)) do
      {yes, no} = {passed(t, to, ctx.succs), passed(f, to, ctx.succs)}
      truth?(yes -- no, ctx.blocks) and truth?(no -- yes, ctx.blocks)
    else
      _ -> false
    end
  end

  defp value?(_block, _i, _ctx), do: false

  # The blocks without nodes from `i` to the real one.
  defp passed(to, to, _succs), do: []

  defp passed(i, to, succs) do
    [{next, _}] = elem(succs, i)
    [i | passed(next, to, succs)]
  end

  # Whether blocks end with one that only pushes `true` or `false`.
  defp truth?([], _blocks), do: false

  defp truth?(passed, blocks) do
    case elem(blocks, List.last(passed)).instrs do
      [{_, {:const, value, "I"}} | rest] when value in ["0", "1"] ->
        match?([], rest) or match?([{_, {:goto, _}}], rest)

      _ ->
        false
    end
  end

  # Blocks without nodes pass their only successor through. `real` holds
  # the blocks that keep a place in the graph; `resolved` maps each block to
  # the real block its flow reaches, if any. A cycle of empty blocks (an
  # endless loop of arithmetic) keeps its first block as a real one.
  defp resolve(blocks, succs) do
    succs = List.to_tuple(succs)
    empty = for {b, i} <- Enum.with_index(blocks), b.nodes == [], into: MapSet.new(), do: i
    count = length(blocks)

    {real, resolved} =
      Enum.reduce(
        0..(count - 1)//1,
        {MapSet.new(0..(count - 1)//1) |> MapSet.difference(empty), %{}},
        fn i, acc ->
          follow(i, succs, empty, acc)
        end
      )

    {real, resolved}
  end

  defp follow(i, succs, empty, {real, resolved}) do
    if Map.has_key?(resolved, i),
      do: {real, resolved},
      else: walk(i, [], succs, empty, {real, resolved})
  end

  defp walk(i, path, succs, empty, {real, resolved}) do
    cond do
      Map.has_key?(resolved, i) ->
        settle(path, Map.get(resolved, i), {real, resolved})

      MapSet.member?(real, i) ->
        settle([i | path], i, {real, resolved})

      i in path ->
        # A cycle of empty blocks: this one becomes real (it gets a merge).
        settle([i | path], i, {MapSet.put(real, i), resolved})

      true ->
        case elem(succs, i) do
          [{next, _}] -> walk(next, [i | path], succs, empty, {real, resolved})
          _ -> settle([i | path], nil, {real, resolved})
        end
    end
  end

  defp settle(path, target, {real, resolved}),
    do: {real, Enum.reduce(path, resolved, &Map.put(&2, &1, target))}

  ## The graph

  defp graph(ctx, handlers, cleanups, flow) do
    # Node lists per real block, a merge first where flows join.
    per_block =
      Map.new(ctx.real, fn i ->
        b = elem(ctx.blocks, i)
        join? = Map.get(ctx.incoming, i, 0) >= 2 or b.nodes == []
        {i, if(join?, do: [{b.start, %{"kind" => "merge"}} | b.nodes], else: b.nodes)}
      end)

    {ids, nodes, _} =
      Enum.reduce(ctx.real, {%{}, [{nil, %{"kind" => "initial"}}], 1}, fn i, {ids, nodes, next} ->
        list = per_block[i]

        {Map.put(ids, i, {next, next + length(list) - 1}), Enum.reverse(list, nodes),
         next + length(list)}
      end)

    nodes = Enum.reverse([{nil, %{"kind" => "final"}} | nodes])
    nodes = nodes |> with_uses(ctx.uses) |> plain_results()
    final = length(nodes) - 1

    ctx =
      Map.merge(ctx, %{ids: ids, per_block: per_block, final: final, index: node_index(nodes)})

    edges =
      [edge(0, entry_of(ctx, ctx.entry), nil) | Enum.flat_map(ctx.real, &block_edges(ctx, &1))]
      |> Enum.reject(&is_nil(&1["to"]))
      |> Enum.sort_by(&{&1["from"], &1["to"], &1["guard"] || ""})
      |> Enum.dedup()

    woven = woven(flow[:places] || [], ctx)

    %{
      "nodes" =>
        for {{pc, n}, i} <- Enum.with_index(nodes) do
          n = with_line(n, pc, ctx.lines)
          n = if n["lambda"] && pc in ctx.unused, do: Map.put(n, "unused", true), else: n
          if at = woven[i], do: Map.put(n, "woven", Enum.sort(at)), else: n
        end,
      "edges" => edges,
      "regions" => regions(handlers, nodes, ctx),
      "truncated" => false
    }
    |> with_static(ctx.uses, node_index(nodes))
    |> with_statics(flow[:class], ctx)
    |> with_thrown(nodes, ctx.uses)
    |> with_tested(nodes, ctx)
    |> with_cleanups(nodes, cleanups)
  end

  # The places by the number of the node that stands for each: the one of
  # its instruction, or the first behind it.
  defp woven([], _ctx), do: %{}

  defp woven(places, ctx) do
    starts = ctx.block_at |> Enum.sort(:desc)

    {found, _before} =
      Enum.reduce(starts, {[], Enum.sort(places, :desc)}, fn {start, i}, {found, open} ->
        {inside, open} = Enum.split_while(open, &(&1 >= start))
        {in_block(inside, i, ctx) ++ found, open}
      end)

    Enum.group_by(found, &elem(&1, 0), &elem(&1, 1))
  end

  defp in_block([], _i, _ctx), do: []

  defp in_block(places, i, ctx) do
    nodes =
      case ctx.ids do
        %{^i => {first, _last}} ->
          for {{pc, %{"kind" => kind}}, n} <- Enum.with_index(ctx.per_block[i], first),
              kind != "merge",
              do: {place(kind, pc), 0, n}

        _ ->
          []
      end

    behind =
      case elem(ctx.succs, i) do
        [{next, _guard} | _] -> entry_of(ctx, ctx.resolved[next])
        [] -> nil
      end

    # From the last on, a place behind the node of its instruction.
    (nodes ++ for(pc <- places, do: {pc, -1, nil}))
    |> Enum.sort(:desc)
    |> Enum.reduce({[], {nil, behind}}, fn
      {pc, 0, n}, {found, _next} -> {found, {pc, n}}
      {_pc, -1, nil}, {found, {_at, nil}} -> {found, {nil, nil}}
      {pc, -1, nil}, {found, {at, n} = next} -> {[{n, [pc, at == pc]} | found], next}
    end)
    |> elem(0)
  end

  # An update stands for its whole block: every place there is before `:end`.
  defp place("update", _pc), do: :end
  defp place(_kind, pc), do: pc

  # The nodes of the copies of each cleanup, where at least two have any.
  defp with_cleanups(graph, nodes, cleanups) do
    numbered = nodes |> Enum.map(&elem(&1, 0)) |> numbered()

    cleanups =
      for ranges <- cleanups,
          copies = for(range <- ranges, [_ | _] = c <- [covered(numbered, [range])], do: c),
          match?([_, _ | _], copies),
          do: %{"copies" => copies}

    if cleanups == [], do: graph, else: Map.put(graph, "cleanups", Enum.sort(cleanups))
  end

  ## Data flow

  defp data_flow(nil, _blocks, _succs, _handlers, _block_at, _unnamed), do: %{}

  # With the values that the loads at the pcs `unnamed` push.
  defp data_flow(flow, blocks, succs, handlers, block_at, unnamed) do
    blocks
    |> Enum.zip(succs)
    |> Enum.map(fn {b, ways} ->
      pcs = for {pc, i} <- b.instrs, i != :nothing, do: pc

      caught =
        for {start, stop, h, _} <- handlers,
            Enum.any?(pcs, &(&1 >= start and &1 < stop)),
            do: {block_at[h], start, stop}

      %{pcs: pcs, next: ways |> Enum.map(&elem(&1, 0)) |> Enum.uniq(), caught: Enum.uniq(caught)}
    end)
    |> SdmapJavaArchive.DataFlow.uses(
      flow.code,
      flow.descriptor,
      flow.static,
      MapSet.new(unnamed)
    )
  end

  # The object (`on`) and arguments (`from`) of calls and constructors,
  # and the `value` of returns, as values whose results name nodes by
  # their number.
  defp with_uses(nodes, uses) when uses == %{}, do: nodes

  defp with_uses(nodes, uses) do
    index = node_index(nodes)
    Enum.map(nodes, fn {pc, n} -> {pc, with_use(n, Map.get(uses, pc), index)} end)
  end

  # The number of the node that gives the result of the call or the read of a
  # field at each pc.
  defp node_index(nodes) do
    for {{pc, %{"kind" => kind}}, i} <- Enum.with_index(nodes),
        kind in ["call", "create", "read"],
        reduce: %{},
        do: (acc -> Map.put_new(acc, pc, i))
  end

  # The stores to static fields, with `nil` for a value that the data flow
  # does not know.
  defp with_static(graph, uses, index) do
    static =
      for {_pc, %{static: {class, name}, returns: value}} <- Enum.sort_by(uses, &elem(&1, 0)),
          do: %{"class" => class, "field" => name, "value" => value(value, index)}

    if static == [], do: graph, else: Map.put(graph, "static_writes", static)
  end

  # The static fields of other classes that the code reads or writes: each
  # may initialize its class. Those of the JDK have no code to show.
  defp with_statics(graph, class, ctx) do
    statics =
      for {b, i} <- ctx.blocks |> Tuple.to_list() |> Enum.with_index(),
          fields = foreign(b.instrs, class),
          fields != [],
          names = Map.new(fields),
          {node, [pc, _at?]} <- fields |> Enum.map(&elem(&1, 0)) |> in_block(i, ctx),
          uniq: true,
          do: %{"node" => node, "field" => names[pc]}

    if statics == [], do: graph, else: Map.put(graph, "statics", Enum.sort(statics))
  end

  defp foreign([], _class), do: []

  defp foreign([{pc, {kind, {of, name, _}}} | rest], class)
       when kind in [:get_static, :put_static] and of != class do
    if String.starts_with?(of, "java."),
      do: foreign(rest, class),
      else: [{pc, of <> "#" <> name} | foreign(rest, class)]
  end

  defp foreign([_ | rest], class), do: foreign(rest, class)

  defp with_tested(graph, nodes, ctx) do
    tests =
      for b <- Tuple.to_list(ctx.blocks),
          {pc, {:if, :zero, rel, _}} <- [List.last(b.instrs)],
          {at, {:instanceof, class}} when class != nil <- [Enum.at(b.instrs, -2)],
          %{returns: value} <- [ctx.uses[at]],
          into: %{},
          do: {pc, {value, class, if(rel == :eq, do: "true", else: "false")}}

    index = if tests == %{}, do: %{}, else: node_index(nodes)

    tested =
      for {{pc, %{"kind" => "decision"}}, i} when is_map_key(tests, pc) <- Enum.with_index(nodes),
          {value, class, yes} = tests[pc],
          %{"node" => n} <- [value(value, index)],
          {_, %{"kind" => "create", "class" => created}} <- [Enum.at(nodes, n)],
          do: %{"node" => i, "created" => created, "class" => class, "yes" => yes}

    if tested == [], do: graph, else: Map.put(graph, "tested", tested)
  end

  # What the throws throw, where the data flow knows it.
  defp with_thrown(graph, nodes, uses) do
    index = node_index(nodes)

    thrown =
      for {{pc, %{"kind" => "throw"}}, i} <- Enum.with_index(nodes),
          %{returns: value} <- [uses[pc]],
          value = value(value, index),
          do: %{"node" => i, "value" => value}

    if thrown == [], do: graph, else: Map.put(graph, "thrown", thrown)
  end

  # Marks the calls that return a plain value (`plain_result`) where
  # another node uses their result; a store to a field is not such a use.
  defp plain_results(nodes) do
    used =
      for {_, n} <- nodes,
          n["kind"] != "write",
          i <- used([n["on"], n["from"], n["value"]], "node"),
          into: MapSet.new(),
          do: i

    nodes
    |> Enum.with_index()
    |> Enum.map(fn
      {{pc, %{"kind" => "call", "method" => key} = n}, i} when not is_map_key(n, "lambda") ->
        if MapSet.member?(used, i) and plain?(key),
          do: {pc, Map.put(n, "plain_result", true)},
          else: {pc, n}

      {node, _i} ->
        node
    end)
  end

  # The numbers that values name: of nodes or of parameters.
  defp used(%{} = value, kind) when is_map_key(value, kind), do: [value[kind]]
  defp used(%{} = value, kind), do: value |> Map.values() |> used(kind)
  defp used(values, kind) when is_list(values), do: Enum.flat_map(values, &used(&1, kind))
  defp used(_value, _kind), do: []

  defp plain?(key) do
    [_class, descriptor] = String.split(key, "(", parts: 2)

    match?(
      {:ok, {_, type}} when type in @plain,
      SdmapJavaArchive.Descriptor.method("(" <> descriptor)
    )
  end

  # The parameters of a plain type that calls are made on or given.
  defp plain_parameters(graph, nil), do: graph

  defp plain_parameters(graph, flow) do
    given =
      for n <- graph["nodes"], i <- used([n["on"], n["from"]], "parameter"), uniq: true, do: i

    with [_ | _] <- given,
         {:ok, {types, _}} <- SdmapJavaArchive.Descriptor.method(flow.descriptor),
         [_ | _] = plain <- Enum.filter(given, &(Enum.at(types, &1) in @plain)) do
      Map.put(graph, "plain_parameters", Enum.sort(plain))
    else
      _ -> graph
    end
  end

  defp with_use(%{"kind" => kind} = n, %{on: on, from: from} = use, index)
       when kind in ["call", "create"] and not is_map_key(n, "lambda") do
    n = if cast = use[:cast], do: Map.put(n, "cast", cast), else: n
    n = if on == nil, do: n, else: Map.put(n, "on", value(on, index))
    n = if from == [], do: n, else: Map.put(n, "from", Enum.map(from, &value(&1, index)))
    n = if use[:dropped] && Fetched.lazy?(n["method"]), do: Map.put(n, "dropped", true), else: n
    unwrapping(n)
  end

  # A lambda's body gets the values it captures as its first arguments
  # (after `this`, if it is an instance method); a reference to a method
  # that captures one value is bound to it: the call is made on that
  # object.
  defp with_use(%{"kind" => "call", "lambda" => true, "method" => key} = n, %{from: from}, index)
       when from != [] do
    values = Enum.map(from, &value(&1, index))

    cond do
      String.contains?(key, "#<init>(") -> n
      String.contains?(key, "#lambda$") -> Map.put(n, "from", values)
      values == [%{"this" => true}] -> n |> Map.put("on", hd(values)) |> Map.put("this", true)
      match?([on] when on != nil, values) -> Map.put(n, "on", hd(values))
      true -> n
    end
  end

  defp with_use(%{"kind" => kind} = n, use, index) when kind in ["return", "read", "write"] do
    for {key, name} <- [returns: "value", object: "of"],
        value = value(use[key], index),
        into: n,
        do: {name, value}
  end

  defp with_use(n, _use, _index), do: n

  # An `Optional` in a field may be another one than when it was read.
  defp unwrapping(%{"on" => %{"field" => _}} = n), do: n

  defp unwrapping(%{"method" => key, "on" => %{} = on} = n) do
    if String.starts_with?(key, @unwrapping),
      do:
        Map.merge(n, %{
          "same_as" => on,
          "throws_if" => %{"tests" => on, "in" => [value(@null, %{})]}
        }),
      else: n
  end

  defp unwrapping(n), do: n

  defp value({:parameter, i}, _index), do: %{"parameter" => i}
  defp value(:this, _index), do: %{"this" => true}
  defp value({:constant, text}, _index), do: %{"constant" => text}
  defp value({:class, name}, _index), do: %{"constant" => "…", "class" => name}
  defp value({:static, class, name}, _index), do: %{"static" => class <> "#" <> name}

  defp value({:field, {name, class}, of}, index),
    do: %{"field" => name, "of" => value(of, index), "in" => class}

  defp value({:computed, vs}, index), do: %{"computed" => Enum.map(vs, &value(&1, index))}
  defp value({:one_of, vs}, index), do: %{"one_of" => Enum.map(vs, &value(&1, index))}

  defp value({:result, pc}, index) do
    case Map.fetch(index, pc) do
      {:ok, i} -> %{"node" => i}
      :error -> nil
    end
  end

  defp value(_unknown, _index), do: nil

  defp entry_of(_ctx, nil), do: nil
  defp entry_of(ctx, block), do: elem(ctx.ids[block], 0)

  # The edges inside a block and out of its last node.
  defp block_edges(ctx, i) do
    {first, last} = ctx.ids[i]
    inner = for n <- first..(last - 1)//1, do: edge(n, n + 1, nil)
    {_pc, last_node} = List.last(ctx.per_block[i])

    out =
      case last_node["kind"] do
        "return" ->
          [edge(last, ctx.final, nil)]

        "throw" ->
          []

        _ ->
          asked = asked(List.last(elem(ctx.blocks, i).instrs), ctx)

          for {t, guard} <- elem(ctx.succs, i) do
            last
            |> edge(entry_of(ctx, Map.get(ctx.resolved, t)), guard)
            |> Map.merge(asked[guard] || %{})
          end
      end

    inner ++ out
  end

  # What holds on the ways out of a decision, by their guards.
  defp asked({pc, last}, ctx) do
    case constant(last, pc, ctx) do
      nil -> decided({pc, last}, ctx)
      asked -> asked
    end
  end

  # What holds on the ways out of a jump that asks whether a value is `null`
  # or a constant in a static field, by their guards. The flow that falls
  # through has the guard `"true"`.
  defp constant({:if, kind, rel, _}, pc, ctx) when kind != :zero and rel in [:eq, :ne] do
    with %{tests: tests} <- ctx.uses[pc],
         {tested, constant} <- against(kind, tests),
         %{} = tested <- value(tested, ctx.index) do
      ways("when", tested, value(constant, ctx.index), rel)
    else
      _ -> nil
    end
  end

  defp constant(_last, _pc, _ctx), do: nil

  # The flow that jumps has the guard `"false"`.
  defp ways(key, tested, constant, rel) do
    is = %{key => %{"tests" => tested, "in" => [constant]}}
    is_not = %{key => %{"tests" => tested, "not_in" => [constant]}}

    if rel == :eq,
      do: %{"true" => is_not, "false" => is},
      else: %{"true" => is, "false" => is_not}
  end

  # The same for a parameter, or a field of `this`, that is compared with a number, a truth
  # value, a text, or, by `equals`, with a constant: which way a value goes that a caller gives.
  defp decided({pc, {:if, kind, rel, _}}, ctx) when kind != :null and rel in [:eq, :ne] do
    with %{tests: tests} <- ctx.uses[pc],
         {tested, constant, rel} <- compared(kind, tests, rel, ctx),
         true <- given?(tested, ctx.uses),
         %{} = tested <- value(tested, ctx.index) do
      ways("given", tested, value(constant, ctx.index), rel)
    else
      _ -> %{}
    end
  end

  defp decided({pc, switch}, ctx) when elem(switch, 0) == :switch and elem(switch, 2) != [] do
    with %{tests: [tested]} when tuple_size(switch) != 4 <- ctx.uses[pc],
         true <- given?(tested, ctx.uses),
         %{} = tested <- value(tested, ctx.index) do
      constants = &for(label <- &1, do: %{"constant" => case_constant(label)})
      cases = switch |> elem(2) |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))

      other = %{
        "tests" => tested,
        "not_in" => constants.(Enum.map(elem(switch, 2), &elem(&1, 0)))
      }

      for {_target, labels} <- cases, into: %{"default" => %{"given" => other}} do
        labels = Enum.sort_by(labels, &number/1)
        {case_guard(labels), %{"given" => %{"tests" => tested, "in" => constants.(labels)}}}
      end
    else
      _ -> %{}
    end
  end

  defp decided(_last, _ctx), do: %{}

  # What is compared, with which constant, and how: a truth value with 0, or by `equals`.
  defp compared(:zero, [{:result, at} = tested], rel, ctx) do
    with {{:invoke, {_, "equals", "(Ljava/lang/Object;)Z"}, _kind}, _next} <- ctx.code[at],
         %{on: on, from: [from]} <- ctx.uses[at],
         {tested, constant} <- with_constant(on, from) do
      # `equals` gives 0 where they are not the same.
      {tested, constant, if(rel == :eq, do: :ne, else: :eq)}
    else
      _ -> {tested, @zero, rel}
    end
  end

  defp compared(:zero, [tested], rel, _ctx), do: {tested, @zero, rel}

  defp compared(:compare, [one, other], rel, _ctx) do
    with {tested, constant} <- with_constant(one, other), do: {tested, constant, rel}
  end

  defp compared(_kind, _tests, _rel, _ctx), do: nil

  defp with_constant(tested, {kind, _} = constant) when kind in [:constant, :class],
    do: {tested, constant}

  defp with_constant(tested, {:static, _, _} = constant), do: {tested, constant}
  defp with_constant({:constant, _} = constant, tested), do: {tested, constant}
  defp with_constant({:static, _, _} = constant, tested), do: {tested, constant}
  defp with_constant(_one, _other), do: nil

  # A parameter, or what the code reads from a field of `this`.
  defp given?({:parameter, _}, _uses), do: true
  defp given?({:field, _, :this}, _uses), do: true
  defp given?({:result, at}, uses), do: match?(%{^at => %{object: :this}}, uses)
  defp given?(_value, _uses), do: false

  # A character is a number for the code.
  defp case_constant({_number, "\"" <> _ = text}), do: text
  defp case_constant({number, _label}), do: Integer.to_string(number)
  defp case_constant(number), do: Integer.to_string(number)

  defp against(:null, [tested]), do: named(tested, @null)
  defp against(:compare, [tested, {:static, _, _} = constant]), do: named(tested, constant)
  defp against(:compare, [{:static, _, _} = constant, tested]), do: named(tested, constant)
  defp against(_kind, _tests), do: nil

  # Only a value that the code gets from somewhere is asked for.
  defp named({kind, _}, _constant) when kind in [:constant, :class, :computed], do: nil
  defp named({:static, _, _}, {:static, _, _}), do: nil
  defp named(tested, constant), do: {tested, constant}

  defp edge(from, to, nil), do: %{"from" => from, "to" => to}
  defp edge(from, to, guard), do: %{"from" => from, "to" => to, "guard" => guard}

  defp with_line(%{"kind" => kind} = node, pc, lines)
       when kind not in ["initial", "final", "merge"] do
    case SourceLines.at(lines, pc) do
      nil -> node
      line -> Map.put(node, "line", line)
    end
  end

  defp with_line(node, _pc, _lines), do: node

  defp regions(handlers, nodes, ctx) do
    numbered = nodes |> Enum.map(&elem(&1, 0)) |> numbered()
    kinds = nodes |> Enum.map(fn {_pc, node} -> node["kind"] end) |> List.to_tuple()
    key = fn {_, _, h, type} -> {h, type || "any"} end
    ranges = Enum.group_by(handlers, key, fn {s, e, _, _} -> {s, e} end)

    # In the order of the exception table, in which Java looks for a handler.
    handlers
    |> Enum.map(key)
    |> Enum.uniq()
    |> Enum.flat_map(fn {h, type} = at ->
      case entry_of(ctx, Map.get(ctx.resolved, ctx.block_at[h])) do
        nil ->
          []

        handler ->
          numbered
          |> covered(ranges[at])
          |> region({handler, type}, {numbered, ranges[at], kinds})
      end
    end)
  end

  # `synchronized` round code that is no node only throws again.
  defp region([], {handler, _type}, {_numbered, _ranges, kinds})
       when elem(kinds, handler) == "throw",
       do: []

  defp region([], at, protected), do: [region(returned(protected), at)]
  defp region(nodes, at, _protected), do: [region(nodes, at)]

  defp region(nodes, {handler, type}),
    do: %{"nodes" => nodes, "handler" => handler, "exception" => type}

  # The returns right behind ranges without nodes: `return a[i]` in a `try`
  # is protected while it works out its value, and the range ends before it.
  defp returned({numbered, ranges, kinds}) do
    behind = for {_start, stop} <- ranges, do: {stop, stop + 1}
    numbered |> covered(behind) |> Enum.filter(&(elem(kinds, &1) == "return"))
  end

  # The places of the nodes in the code, each with the number of its node.
  defp numbered(pcs) do
    numbered = for {pc, n} <- Enum.with_index(pcs), pc != nil, do: {pc, n}
    numbered |> Enum.sort() |> List.to_tuple()
  end

  # The nodes in the ranges, looked up by their places.
  defp covered(numbered, ranges) do
    size = tuple_size(numbered)

    for {start, stop} <- ranges,
        i <- first(numbered, start, 0, size)..(first(numbered, stop, 0, size) - 1)//1 do
      numbered |> elem(i) |> elem(1)
    end
    |> Enum.sort()
    |> Enum.dedup()
  end

  # The first node at this place or after it, between two of them.
  defp first(_numbered, _pc, low, low), do: low

  defp first(numbered, pc, low, high) do
    middle = div(low + high, 2)

    if elem(elem(numbered, middle), 0) < pc,
      do: first(numbered, pc, middle + 1, high),
      else: first(numbered, pc, low, middle)
  end

  defp truncate(%{"nodes" => nodes} = graph) when length(nodes) <= @max_nodes, do: graph

  defp truncate(%{"nodes" => nodes, "edges" => edges, "regions" => regions}) do
    keep = @max_nodes
    kept? = &(&1 < keep)

    %{
      "nodes" => nodes |> Enum.take(keep) |> Enum.map(&cut_refs(&1, keep)),
      "edges" =>
        for(
          e <- edges,
          kept?.(e["from"]) and kept?.(e["to"]),
          do: e |> cut_asked("when", keep) |> cut_asked("given", keep)
        ),
      "regions" =>
        for r <- regions, kept?.(r["handler"]) do
          %{r | "nodes" => Enum.filter(r["nodes"], kept?)}
        end,
      "truncated" => true
    }
  end

  defp cut_refs(node, keep) do
    node
    |> Map.new(fn
      {k, v} when k in ["on", "value", "of", "same_as"] -> {k, cut_value(v, keep)}
      {"from", vs} -> {"from", Enum.map(vs, &cut_value(&1, keep))}
      kv -> kv
    end)
    |> cut_asked("throws_if", keep)
  end

  # What is asked of a value that a cut node gives is left out.
  defp cut_asked(at, key, keep) do
    case at do
      %{^key => %{"tests" => tested}} ->
        if cut_value(tested, keep) == tested, do: at, else: Map.delete(at, key)

      _ ->
        at
    end
  end

  defp cut_value(%{"node" => i}, keep) when i >= keep, do: nil
  defp cut_value(%{"of" => of} = v, keep), do: %{v | "of" => cut_value(of, keep)}

  defp cut_value(%{"computed" => vs}, keep),
    do: %{"computed" => Enum.map(vs, &cut_value(&1, keep))}

  defp cut_value(%{"one_of" => vs}, keep), do: %{"one_of" => Enum.map(vs, &cut_value(&1, keep))}
  defp cut_value(v, _keep), do: v

  ## Conditions

  @negate %{eq: :ne, ne: :eq, lt: :ge, ge: :lt, gt: :le, le: :gt}
  @converted %{
    "I" => "int",
    "J" => "long",
    "F" => "float",
    "D" => "double",
    "B" => "byte",
    "C" => "char",
    "S" => "short"
  }
  @symbol %{eq: "==", ne: "!=", lt: "<", ge: ">=", gt: ">", le: "<="}

  # The condition under which the flow falls through the jump, or nil.
  defp condition({:if, :zero, rel, _}, [{_, :compare} | before], locals) do
    with {:ok, b, _, rest} <- operand(before, locals, 0),
         {:ok, a, _, _} <- operand(rest, locals, 0),
         do: compare(a, rel, b),
         else: (_ -> nil)
  end

  # With NaN, `!(a < b)` is true and `a >= b` is not.
  defp condition({:if, :zero, rel, _}, [{_, {:compare, nan}} | before], locals) do
    with {:ok, b, _, rest} <- operand(before, locals, 0),
         {:ok, a, _, _} <- operand(rest, locals, 0) do
      if rel in [:eq, :ne] or rel in jumps(nan),
        do: compare(a, rel, b),
        else: "!(" <> compare(a, @negate[rel], b) <> ")"
    else
      _ -> nil
    end
  end

  defp condition({:if, :zero, _, _}, [{_, {:instanceof, nil}} | _], _locals), do: nil

  defp condition({:if, :zero, rel, _}, [{_, {:instanceof, class}} | before], locals)
       when rel in [:eq, :ne] do
    case operand(before, locals, 0) do
      {:ok, a, _, _} ->
        text = a <> " instanceof " <> simple(class)
        if rel == :eq, do: text, else: "!(" <> text <> ")"

      :error ->
        nil
    end
  end

  defp condition({:if, :zero, rel, _}, before, locals) do
    case operand(before, locals, 0) do
      # A truth value or a number.
      {:ok, _, "?", _} -> nil
      {:ok, a, "Z", _} when rel == :eq -> a
      {:ok, a, "Z", _} when rel == :ne -> "!" <> grouped(a)
      {:ok, a, _, _} -> compare(a, rel, "0")
      :error -> nil
    end
  end

  defp condition({:if, :null, rel, _}, before, locals) do
    case operand(before, locals, 0) do
      {:ok, a, _, _} -> compare(a, rel, "null")
      :error -> nil
    end
  end

  defp condition({:if, :compare, rel, _}, before, locals) do
    with {:ok, b, type_b, rest} <- operand(before, locals, 0),
         {:ok, a, type_a, _} <- operand(rest, locals, 0),
         do: compare(as(stored(a, b, locals), type_b), rel, as(b, type_a)),
         else: (_ -> nil)
  end

  # Two calls that read the same are two results: the first one was stored
  # in a variable without a name.
  defp stored(a, a, %{held: held}) when held != %{},
    do: if(String.contains?(a, "("), do: "…", else: a)

  defp stored(a, _b, _locals), do: a

  # The relations that hold where NaN makes the first number count so.
  defp jumps(:lt), do: [:lt, :le]
  defp jumps(:gt), do: [:gt, :ge]

  # A constant as the type that it is compared with has it.
  defp as("0", "Z"), do: "false"
  defp as("1", "Z"), do: "true"
  # `x == (y | z)`, as Java compares before it combines.
  defp as(text, "Z"), do: grouped(text)

  defp as(text, "C") do
    case Integer.parse(text) do
      {c, ""} -> Switches.character(c) || text
      _ -> text
    end
  end

  defp as(text, _type), do: text

  defp compare(a, rel, b), do: a <> " " <> @symbol[@negate[rel]] <> " " <> b

  # The value on top of the stack, from the instructions before (last
  # first): {:ok, text, type descriptor, the instructions before it}.
  # What is not known is `…`: a local variable without a name in the class
  # file, unless `held/4` tells what it holds.
  defp operand(_before, _locals, depth) when depth > @max_operand_depth, do: :error

  defp operand([{_, :nothing} | rest], locals, depth),
    do: operand(rest, locals, depth)

  defp operand([{_, {:binary, sign}} | before], locals, depth) do
    with {:ok, b, type_b, middle} <- operand(before, locals, depth + 1),
         {:ok, a, type, rest} <- operand(middle, locals, depth + 1) do
      cast = if cast?(before, middle, sign), do: widened(middle), else: ""
      text = cast <> grouped(a) <> " " <> sign <> " " <> grouped(b)
      # Java compares before it combines bits.
      bits? = sign in ["&", "|", "^"] and type != "Z"
      type = if type == "?", do: type_b, else: type
      {:ok, if(bits?, do: "(" <> text <> ")", else: text), computed(type), rest}
    end
  end

  defp operand([{_, :negate} | before], locals, depth) do
    with {:ok, a, type, rest} <- operand(before, locals, depth + 1),
         do: {:ok, "-" <> negated(widened(before) <> a), computed(type), rest}
  end

  defp operand([{_, {:convert, type}} | rest], locals, depth) when is_atom(type) do
    with {:ok, a, _, rest} <- operand(rest, locals, depth),
         do: {:ok, a, Atom.to_string(type), rest}
  end

  defp operand([{_, {:convert, type}} | rest], locals, depth) do
    with {:ok, a, _, rest} <- operand(rest, locals, depth + 1),
         do: {:ok, "(" <> @converted[type] <> ") " <> grouped(a), type, rest}
  end

  # What the code does with a value of the class shows the cast.
  defp operand([{_, {:cast, _}} | rest], locals, depth),
    do: operand(rest, locals, depth)

  defp operand([{_, :array_load} | rest], locals, depth) do
    with {:ok, i, _, rest} <- operand(rest, locals, depth + 1),
         {:ok, array, type, rest} <- operand(rest, locals, depth + 1),
         do:
           {:ok, lasting("#{array}[#{i}]", :element, locals),
            String.replace_prefix(type, "[", ""), rest}
  end

  # `i++`: the value of a variable before it changes.
  defp operand([{_, {:iinc, slot, by}}, {_, {:load, slot}} = load | rest], locals, depth)
       when by in [1, -1] do
    with {:ok, i, type, rest} <- operand([load | rest], locals, depth),
         do: {:ok, lasting(i <> if(by == 1, do: "++", else: "--"), :update, locals), type, rest}
  end

  # An update on the way, as in `x[++i]`.
  defp operand([{_, {:iinc, _, _}} | rest], locals, depth),
    do: operand(rest, locals, depth)

  # `(n = read())`: a copy of a value (`dup`) stored in a variable.
  defp operand([{pc, {:store, slot}}, {_, :other} | rest], locals, depth) do
    with {:ok, value, type, rest} <- operand(rest, locals, depth + 1) do
      # The variable has its name from the next instruction on.
      length =
        cond do
          slot < 4 -> 1
          slot < 256 -> 2
          true -> 4
        end

      case named_at(locals, slot, pc + length) do
        {name, type} when not is_map_key(locals, :lasting) ->
          {:ok, "(#{name} = #{value})", type, rest}

        _ ->
          {:ok, value, type, rest}
      end
    end
  end

  defp operand([{_, {:const, text, type}} | rest], _locals, _depth),
    do: {:ok, text, type, rest}

  defp operand([{pc, {:load, slot}} = load | rest], locals, depth) do
    case named_at(locals, slot, pc) do
      {name, type} -> {:ok, if(changes?(locals, slot, pc), do: "…", else: name), type, rest}
      nil -> unnamed(load, rest, locals, depth)
    end
  end

  defp operand([{_, :array_length} | rest], locals, depth) do
    with {:ok, array, _, rest} <- operand(rest, locals, depth + 1),
         do: {:ok, array <> ".length", "I", rest}
  end

  defp operand([{_, {:get_static, {class, name, type}}} | rest], locals, _depth),
    do: {:ok, lasting(static(class, locals) <> name, name, locals), type, rest}

  defp operand([{_, {:get, {_, name, type}}} | rest], locals, depth) do
    with {:ok, of, _, rest} <- operand(rest, locals, depth + 1),
         do: {:ok, lasting(on(of) <> name, name, locals), type, rest}
  end

  defp operand([{_, {:call, {class, "<init>", descriptor}, _}} | rest], locals, depth) do
    with {:ok, {params, _}} <- SdmapJavaArchive.Descriptor.method(descriptor),
         {:ok, args, [{_, :other}, {_, {:new, ^class}} | rest]} <-
           operands(rest, length(params), locals, depth + 1),
         do: {:ok, "new " <> simple(class) <> arguments(args, params), "L", rest},
         else: (_ -> :error)
  end

  # The source leaves out that Java wraps a plain value or takes it out.
  @wrappers ~w(Boolean Byte Character Short Integer Long Float Double)
  @values ~w(booleanValue byteValue charValue shortValue intValue longValue floatValue doubleValue)

  defp operand(
         [
           {_, {:call, {"java.lang." <> class, "valueOf", <<?(, type, ")L", _::binary>>}, _}}
           | rest
         ],
         locals,
         depth
       )
       when class in @wrappers do
    with {:ok, text, _, rest} <- operand(rest, locals, depth),
         do: {:ok, constant(text, <<type>>), "L", rest}
  end

  defp operand(
         [{_, {:call, {"java.lang." <> class, name, <<"()", type::binary>>}, _}} | rest],
         locals,
         depth
       )
       when class in @wrappers and name in @values do
    with {:ok, text, _, rest} <- operand(rest, locals, depth), do: {:ok, text, type, rest}
  end

  defp operand([{_, {:call, {class, name, descriptor}, kind}} | rest], locals, depth) do
    with {:ok, {params, _}} <- SdmapJavaArchive.Descriptor.method(descriptor) do
      of = if kind == :instance, do: 1, else: 0

      # Where the code chooses an argument on the way, nothing before is read.
      {text, rest} =
        case operands(rest, length(params) + of, locals, depth + 1) do
          {:ok, texts, rest} when of == 1 ->
            [on | texts] = ConfigValue.hide_secrets(texts)
            {on(on) <> name <> arguments(texts, params), rest}

          {:ok, texts, rest} ->
            texts = ConfigValue.hide_secrets(texts)
            {static(class, locals) <> name <> arguments(texts, params), rest}

          :error ->
            {if(of == 1, do: "", else: static(class, locals)) <> name <> "(…)", :unread}
        end

      {:ok, text, return_type(descriptor), rest}
    end
  end

  # The body of a lambda is no part of the text; a reference to a method is.
  defp operand([{_, {:lambda, refs, captured}} | rest], locals, depth)
       when is_integer(captured) do
    with {:ok, _, rest} <- operands(rest, captured, locals, depth + 1),
         do: {:ok, reference(refs), "L", rest}
  end

  defp operand(_before, _locals, _depth), do: :error

  defp reference([{class, name, _descriptor}]) when is_binary(class) do
    if String.contains?(name, ["$", "<"]), do: "…", else: simple(class) <> "::" <> name
  end

  defp reference(_refs), do: "…"

  # What a variable without a name holds: what the code stores right
  # before (`getOwner() instanceof Person p`), or see `held/4`.
  defp unnamed({_pc, {:load, slot}}, [{_, {:store, slot}} | rest] = before, locals, depth) do
    with :error <- operand(rest, locals, depth + 1), do: {:ok, "…", "?", before}
  end

  defp unnamed({pc, _load}, rest, locals, _depth) do
    {text, type} = Map.get(locals.held, pc, {"…", "?"})
    {:ok, text, type, rest}
  end

  # The texts of the last `n` values, in order.
  defp operands(rest, n, locals, depth, acc \\ [])
  defp operands(rest, 0, _locals, _depth, acc), do: {:ok, acc, rest}

  defp operands(rest, n, locals, depth, acc) do
    with {:ok, text, _, rest} <- operand(rest, locals, depth),
         do: operands(rest, n - 1, locals, depth, [text | acc])
  end

  @types %{"boolean" => "Z", "char" => "C"}

  defp arguments(texts, params) do
    args = Enum.zip_with(texts, params, &constant(&1, @types[&2]))
    "(" <> Enum.join(args, ", ") <> ")"
  end

  # A constant as the type that the code gives it to has it.
  defp constant(text, "Z") when text in ["0", "1"], do: as(text, "Z")
  defp constant(text, "C"), do: as(text, "C")
  defp constant(text, _type), do: text

  # The object before a field or method, as the source leaves out `this`.
  defp on("this"), do: ""
  defp on("this$" <> _ = outer) when byte_size(outer) < 8, do: ""
  defp on("new " <> _ = text), do: text <> "."
  defp on(text), do: grouped(text) <> "."

  # The class before a static field or method of another class.
  defp static(class, %{class: own}) when nil in [class, own] or class == own, do: ""
  defp static(class, _locals), do: simple(class) <> "."

  # What the loads of variables without a name push, by pc, as the text and
  # type of a value that stays the same: `this`, a parameter as it came in
  # (`arg1`), a constant, or the result of a call. Where the method changes
  # what such a call reads, that is `…`.
  defp held(values, _blocks, _locals, _descriptor) when values == %{}, do: %{}

  defp held(values, blocks, locals, descriptor) do
    calls = for {_, %{loaded: {:result, pc}}} <- values, into: MapSet.new(), do: pc

    before =
      for %{instrs: instrs} <- blocks, reduce: %{} do
        acc ->
          instrs
          |> Enum.reduce({[], acc}, fn {pc, _} = i, {before, acc} ->
            before = [i | before]
            {before, if(pc in calls, do: Map.put(acc, pc, before), else: acc)}
          end)
          |> elem(1)
      end

    types = descriptor |> parameter_types() |> List.to_tuple()

    stores =
      for %{instrs: instrs} <- blocks,
          {pc, i} <- instrs,
          of = stored_to(i),
          reduce: %{},
          do: (acc -> Map.update(acc, of, [pc], &[pc | &1]))

    for {pc, %{loaded: value}} <- Enum.sort_by(values, &elem(&1, 0)), reduce: %{} do
      held ->
        locals = Map.merge(locals, %{held: held, lasting: stores})

        case holds(value, before, types, locals) do
          {text, _type} = holds when text != "…" and byte_size(text) <= @max_text ->
            Map.put(held, pc, holds)

          _ ->
            held
        end
    end
  end

  # The slot or the name of the field that an instruction stores to.
  defp stored_to({:store, slot}), do: slot
  defp stored_to({:iinc, slot, _by}), do: slot
  defp stored_to({put, {_class, name, _type}}) when put in [:put, :put_static], do: name
  defp stored_to(_instruction), do: nil

  defp holds(:this, _before, _types, _locals), do: {"this", "L"}

  defp holds({:parameter, i}, _before, types, _locals) when i < tuple_size(types),
    do: {"arg#{i + 1}", elem(types, i)}

  defp holds({:constant, text}, _before, _types, _locals) when text != "null", do: {text, "?"}
  defp holds({:class, name}, _before, _types, _locals), do: {simple(name) <> ".class", "L"}

  defp holds({:result, pc}, before, _types, locals) when is_map_key(before, pc) do
    with [{_, {:call, _, _}} | _] <- before[pc],
         {:ok, text, type, _} <- operand(before[pc], locals, 0),
         do: {text, type},
         else: (_ -> {"…", "?"})
  end

  defp holds(_value, _before, _types, _locals), do: {"…", "?"}

  # The descriptors of the parameters.
  defp parameter_types(descriptor) do
    ~r/\[*(?:L[^;]*;|[BCDFIJSZ])/
    |> Regex.scan(descriptor |> String.split(")") |> hd())
    |> List.flatten()
  end

  # Whether a variable gets another value after the code that `held/4` reads.
  defp changes?(%{lasting: stores, slots: slots}, slot, pc) do
    Enum.any?(slots[slot], fn {start, len, _name, _type, _slot} ->
      pc >= start and pc <= start + len and
        Enum.any?(Map.get(stores, slot, []), &(&1 >= start and &1 < start + len))
    end)
  end

  defp changes?(_locals, _slot, _pc), do: false

  # The same for an element of an array, an update of a variable, or a field.
  defp lasting(text, of, %{lasting: stores}),
    do: if(is_atom(of) or is_map_key(stores, of), do: "…", else: text)

  defp lasting(text, _of, _locals), do: text

  defp return_type(descriptor), do: descriptor |> String.split(")") |> List.last()

  # Whether the source casts the first of two numbers, as in `(double) i / j`:
  # Java converts one of the two by itself, never both, and none to shift it.
  defp cast?(_b, _a, sign) when sign in ["<<", ">>", ">>>"], do: true
  defp cast?([{_, {:convert, type}} | _], [{_, {:convert, type}} | _], _sign), do: true
  defp cast?(_b, _a, _sign), do: false

  # The cast to the wider type that made a number, if one did.
  defp widened([{_, {:convert, type}} | _]) when is_atom(type),
    do: "(" <> @converted[Atom.to_string(type)] <> ") "

  defp widened(_before), do: ""

  # Java computes with small numbers as `int`.
  defp computed(type) when type in ["B", "C", "S"], do: "I"
  defp computed(type), do: type

  # `-(-i)`, as `--i` is another value.
  defp negated("-" <> _ = text), do: "(" <> text <> ")"
  defp negated(text), do: grouped(text)

  # A computed value inside another one, in parentheses, unless it stands
  # in some already.
  defp grouped(text), do: if(open?(text), do: "(" <> text <> ")", else: text)

  defp open?(text) do
    case Regex.replace(~r/\([^()\[\]]*\)|\[[^()\[\]]*\]/, text, "") do
      ^text -> String.contains?(text, " ")
      left -> open?(left)
    end
  end

  defp named_at(%{slots: slots}, slot, pc), do: slots |> Map.get(slot, []) |> local(slot, pc)

  @doc "The name and type of the variable in a slot at an instruction, if known."
  @spec local([local()], non_neg_integer(), non_neg_integer()) :: {String.t(), String.t()} | nil
  def local(locals, slot, pc) do
    Enum.find_value(locals, fn {start, len, name, type, s} ->
      if s == slot and pc >= start and pc <= start + len, do: {name, type}
    end)
  end

  defp simple(class), do: class |> String.split([".", "$"]) |> List.last()
end
