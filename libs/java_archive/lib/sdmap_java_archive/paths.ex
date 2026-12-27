# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Paths do
  @moduledoc """
  Follows the paths through a method's bytecode and reports what it
  returns on each of them, and the calls of some methods on the way.

      if (result.hasErrors()) {
          return "owners/createOrUpdateOwnerForm";
      }
      model.addAttribute("owner", owner);
      return "redirect:/owners/" + owner.getId();

  gives two returns: the text `owners/createOrUpdateOwnerForm` under the
  condition `hasErrors()` is true, and `redirect:/owners/` followed by an
  unknown part under the condition it is false; and the call of
  `addAttribute` with the text `owner` and a value of the parameter's type.

  `SdmapJavaArchive.ClassFile.parse/2` runs it with the option `paths`,
  which names the methods whose calls are of interest (class and method
  name). Like `SdmapJavaArchive.Addresses`, it simulates the operand stack,
  the local variables and the objects the method creates, but it follows
  jumps: each branch is a path of its own, and so is the exception handler
  of a protected call. A call of a method of the same class on `this`, or
  of a static one, is followed into that method, up to
  three levels deep, so that a helper that returns the view counts.
  A value it cannot follow is unknown; an instruction whose effect on the
  stack depends on the size of its values forgets the stack.

  A path state that was already seen at a jump target is not followed
  again, which ends loops. A budget of steps and results keeps a method
  with very many paths in check; past it, `truncated` is `true` and the
  results so far are kept.

  The bytecode is only read, never run. Results are sorted and without
  repeats, so that they do not depend on the order of the paths.
  """

  alias SdmapJavaArchive.{Addresses, Descriptor}

  @max_inline 3
  @max_steps 50_000
  @max_results 500

  @typedoc "A method or field as class, name and descriptor."
  @type member :: {String.t(), String.t(), String.t()}

  @typedoc """
  An instruction, at a byte offset (`pc`) of the code: loads and stores of
  local variables (`:iinc` makes one unknown), constants, field reads and
  writes, calls by kind, string concatenation by `invokedynamic` (as in
  `t:SdmapJavaArchive.Addresses.instruction/0`), other `invokedynamic`,
  `new`, `checkcast`, `anewarray`, stack operations, other instructions as the number
  of values they take from and put on the stack, conditional jumps with
  the values they take and their relation to zero (`nil` for a
  comparison of two values or with null), `goto`, switches, returns,
  `athrow`, and `:stop` for `jsr`/`ret`.
  """
  @type instruction ::
          {:load, non_neg_integer()}
          | {:store, non_neg_integer()}
          | {:iinc, non_neg_integer()}
          | {:string, String.t()}
          | {:int, integer()}
          | :null
          | :push
          | {:class, String.t()}
          | {:get, member(), :static | :instance}
          | {:put, member(), :static | :instance}
          | {:invoke, member(), :static | :special | :virtual | :interface}
          | {:concat, String.t(), [term()], String.t()}
          | {:indy, String.t()}
          | {:new, String.t()}
          | {:cast, String.t()}
          | :dup
          | :dup_x1
          | :swap
          | :pop
          | :forget
          | :new_array
          | :instanceof
          | {:stack, non_neg_integer(), non_neg_integer()}
          | {:if, 1 | 2, :eq | :ne | nil, non_neg_integer()}
          | {:goto, non_neg_integer()}
          | {:switch, non_neg_integer(), [non_neg_integer()]}
          | {:return, :value | :void}
          | :throw
          | :stop

  @typedoc """
  The code of a method: each instruction by its pc with the pc of the
  next, the exception table (`{start, end, handler, class}`, class nil
  for `finally`), the line numbers (`{start_pc, line}`), its descriptor
  and whether it is static.
  """
  @type code :: %{
          code: %{non_neg_integer() => {instruction(), non_neg_integer()}},
          handlers: [{non_neg_integer(), non_neg_integer(), non_neg_integer(), String.t() | nil}],
          lines: [{non_neg_integer(), pos_integer()}],
          descriptor: String.t(),
          static: boolean()
        }

  @typedoc """
  What is known of a value: its static `type` (a class name, `int` and
  the like, or nil), its `text` if it is a string the scan could follow
  (parts as in `t:SdmapJavaArchive.Addresses.value/0`), the `parameter` of
  the method it is (from 0), and for an object the method created, its
  `object`: the class, the arguments of its constructor and the calls of
  the methods asked for on it, in order.
  """
  @type value :: %{
          optional(:type) => String.t() | nil,
          optional(:text) => Addresses.value(),
          optional(:parameter) => non_neg_integer(),
          optional(:object) => %{
            class: String.t(),
            arguments: [value()] | nil,
            calls: [%{name: String.t(), arguments: [value()]}]
          }
        }

  @typedoc """
  A return: the value, the source line, the `steps` on the way in their
  order, and the class of the exception whose handler the path ran
  through (nil if none). A step is a `{:condition, call, taken}`, a call
  whose boolean result decided a branch and whether the path takes it as
  true, or a `{:call, call}` of a method asked for. Each step is listed
  once, where the path first reaches it.
  """
  @type return_site :: %{
          value: value() | nil,
          line: pos_integer() | nil,
          steps: [{:condition, member(), boolean()} | {:call, member()}],
          caught: String.t() | nil
        }

  @typedoc """
  A call of a method asked for: the value it is called on (nil for a
  static method or a constructor), its arguments, and the source line in
  the method (for a call inside a followed method, the line of the call
  that led there).
  """
  @type call_site :: %{
          call: member(),
          receiver: value() | nil,
          arguments: [value()],
          line: pos_integer() | nil
        }

  @typedoc "The returns and calls of a method, and whether the budget cut the scan."
  @type t :: %{returns: [return_site()], calls: [call_site()], truncated: boolean()}

  @doc """
  Follows the paths of the method `key` (name and descriptor) of `class`,
  whose code and that of the class's other methods `methods` holds;
  `targets` are the methods (class and method name) whose calls to report.
  """
  @spec scan(
          %{{String.t(), String.t()} => code()},
          String.t(),
          {String.t(), String.t()},
          MapSet.t({String.t(), String.t()})
        ) :: t()
  def scan(methods, class, key, targets) do
    %{descriptor: descriptor, static: static?} = methods[key]

    frame = %{
      key: key,
      pc: 0,
      stack: [],
      locals: parameters(class, descriptor, static?, &%{type: &1, parameter: &2})
    }

    state = %{frames: [frame], heap: %{}, next: 0, steps: [], caught: nil}

    ctx = %{
      methods: methods,
      class: class,
      targets: targets,
      lines: methods[key].lines,
      handlers: methods[key].handlers
    }

    acc = %{returns: [], calls: [], steps: 0, seen: MapSet.new(), truncated: false}
    acc = run([state], ctx, acc)

    %{
      returns: acc.returns |> Enum.uniq() |> Enum.sort() |> Enum.take(@max_results),
      calls: acc.calls |> Enum.uniq() |> Enum.sort() |> Enum.take(@max_results),
      truncated: acc.truncated
    }
  end

  # The local variables at the start of a method: `this`, then each
  # parameter (`long` and `double` take two slots).
  defp parameters(class, descriptor, static?, param) do
    first = if static?, do: %{}, else: %{0 => %{type: class, this: true}}
    start = if static?, do: 0, else: 1

    descriptor
    |> parameter_types()
    |> Enum.with_index()
    |> Enum.reduce({first, start}, fn {type, i}, {acc, slot} ->
      {Map.put(acc, slot, param.(type, i)), slot + width(type)}
    end)
    |> elem(0)
  end

  defp width(type) when type in ["long", "double"], do: 2
  defp width(_type), do: 1

  ## The worklist

  defp run([], _ctx, acc), do: acc

  defp run([state | rest], ctx, acc) do
    if acc.steps >= @max_steps or length(acc.returns) >= @max_results do
      %{acc | truncated: true}
    else
      {next, acc} = step(state, ctx, %{acc | steps: acc.steps + 1})
      run(next ++ rest, ctx, acc)
    end
  end

  # One instruction of the top frame: the states that follow it.
  defp step(%{frames: [frame | _]} = state, ctx, acc) do
    case Map.fetch(ctx.methods[frame.key].code, frame.pc) do
      {:ok, {instr, next}} ->
        {states, acc} = execute(instr, next, state, ctx, acc)
        {handlers, acc} = handler_paths(instr, state, ctx, acc)
        {states ++ handlers, acc}

      :error ->
        {[], acc}
    end
  end

  # A call in a protected range of the method itself may throw into its
  # handler: a path of its own, with the exception on the stack.
  defp handler_paths({:invoke, _, _}, %{frames: [frame]} = state, ctx, acc) do
    ctx.handlers
    |> Enum.filter(fn {from, to, _, class} ->
      class != nil and frame.pc >= from and frame.pc < to
    end)
    |> Enum.uniq_by(&elem(&1, 2))
    |> Enum.reduce({[], acc}, fn {_, _, handler, class}, {states, acc} ->
      s = %{
        state
        | frames: [%{frame | pc: handler, stack: [%{type: class}]}],
          caught: state.caught || class
      }

      visit(s, states, acc)
    end)
  end

  defp handler_paths(_instr, _state, _ctx, acc), do: {[], acc}

  # A state at a jump target, unless it was seen there before.
  defp visit(state, states, acc) do
    if MapSet.member?(acc.seen, state),
      do: {states, acc},
      else: {[state | states], %{acc | seen: MapSet.put(acc.seen, state)}}
  end

  ## Instructions

  defp execute({:load, slot}, next, state, _ctx, acc),
    do: go(state, next, &push(&1, Map.get(&1.locals, slot, %{})), acc)

  defp execute({:store, slot}, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn f ->
        {v, f} = pop(f)
        %{f | locals: Map.put(f.locals, slot, v)}
      end,
      acc
    )
  end

  defp execute({:iinc, slot}, next, state, _ctx, acc),
    do: go(state, next, &%{&1 | locals: Map.put(&1.locals, slot, %{type: "int"})}, acc)

  defp execute({:string, text}, next, state, _ctx, acc),
    do: go(state, next, &push(&1, %{type: "java.lang.String", text: [{:text, text}]}), acc)

  defp execute({:int, _n}, next, state, _ctx, acc),
    do: go(state, next, &push(&1, %{type: "int"}), acc)

  defp execute(:null, next, state, _ctx, acc), do: go(state, next, &push(&1, %{null: true}), acc)
  defp execute({:class, _}, next, state, ctx, acc), do: execute(:push, next, state, ctx, acc)
  defp execute(:push, next, state, _ctx, acc), do: go(state, next, &push(&1, %{}), acc)

  defp execute({:get, {_, _, d} = field, kind}, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn f ->
        f = if kind == :instance, do: elem(pop(f), 1), else: f
        push(f, field_value(field, d))
      end,
      acc
    )
  end

  defp execute({:put, _field, kind}, next, state, _ctx, acc),
    do: go(state, next, &drop(&1, if(kind == :instance, do: 2, else: 1)), acc)

  defp execute({:concat, recipe, constants, descriptor}, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn f ->
        {args, f} = pop_n(f, arity(descriptor))
        push(f, %{type: "java.lang.String", text: concat(recipe, constants, args)})
      end,
      acc
    )
  end

  defp execute({:indy, descriptor}, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn f ->
        {_args, f} = pop_n(f, arity(descriptor))
        push_result(f, descriptor, nil)
      end,
      acc
    )
  end

  defp execute({:new, class}, next, %{frames: [f | fs]} = state, _ctx, acc) do
    ref = state.next
    object = %{class: class, arguments: nil, calls: []}
    f = push(%{f | pc: next}, %{type: class, ref: ref})

    {[%{state | frames: [f | fs], heap: Map.put(state.heap, ref, object), next: ref + 1}], acc}
  end

  defp execute({:cast, class}, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn f ->
        {v, f} = pop(f)
        push(f, Map.put(v, :type, class))
      end,
      acc
    )
  end

  defp execute(:dup, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn
        %{stack: [top | _]} = f -> push(f, top)
        f -> forget(f)
      end,
      acc
    )
  end

  defp execute(:dup_x1, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn
        %{stack: [a, b | rest]} = f -> %{f | stack: [a, b, a | rest]}
        f -> forget(f)
      end,
      acc
    )
  end

  defp execute(:swap, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn
        %{stack: [a, b | rest]} = f -> %{f | stack: [b, a | rest]}
        f -> forget(f)
      end,
      acc
    )
  end

  defp execute(:pop, next, state, _ctx, acc), do: go(state, next, &drop(&1, 1), acc)
  defp execute(:forget, next, state, _ctx, acc), do: go(state, next, &forget/1, acc)

  defp execute(one, next, state, ctx, acc) when one in [:new_array, :instanceof],
    do: execute({:stack, 1, 1}, next, state, ctx, acc)

  defp execute({:stack, pops, pushes}, next, state, _ctx, acc) do
    go(
      state,
      next,
      fn f ->
        f = drop(f, pops)
        Enum.reduce(1..pushes//1, f, fn _, f -> push(f, %{}) end)
      end,
      acc
    )
  end

  defp execute({:invoke, member, kind}, next, state, ctx, acc),
    do: invoke(member, kind, next, state, ctx, acc)

  defp execute({:if, pops, relation, target}, next, %{frames: [f | fs]} = state, _ctx, acc) do
    {values, f} = pop_n(f, pops)

    {jump, fall} =
      case {values, relation} do
        {[%{check: member}], :eq} -> {{:condition, member, false}, {:condition, member, true}}
        {[%{check: member}], :ne} -> {{:condition, member, true}, {:condition, member, false}}
        _ -> {nil, nil}
      end

    taken = %{state | frames: [%{f | pc: target} | fs], steps: add(state.steps, jump)}
    through = %{state | frames: [%{f | pc: next} | fs], steps: add(state.steps, fall)}

    {states, acc} = visit(taken, [], acc)
    {[through | states], acc}
  end

  defp execute({:goto, target}, _next, %{frames: [f | fs]} = state, _ctx, acc),
    do: visit(%{state | frames: [%{f | pc: target} | fs]}, [], acc)

  defp execute({:switch, default, targets}, _next, %{frames: [f | fs]} = state, _ctx, acc) do
    {_, f} = pop(f)

    [default | targets]
    |> Enum.uniq()
    |> Enum.reverse()
    |> Enum.reduce({[], acc}, fn t, {states, acc} ->
      visit(%{state | frames: [%{f | pc: t} | fs]}, states, acc)
    end)
  end

  defp execute({:return, kind}, _next, %{frames: [f | callers]} = state, ctx, acc) do
    {value, _} = if kind == :value, do: pop(f), else: {nil, f}

    case callers do
      [caller | rest] ->
        {_, after_call} = ctx.methods[caller.key].code[caller.pc]
        caller = if kind == :value, do: push(caller, value), else: caller
        {[%{state | frames: [%{caller | pc: after_call} | rest]}], acc}

      [] ->
        site = %{
          value: if(value, do: output(value, state.heap)),
          line: line(ctx.lines, f.pc),
          steps: Enum.reverse(state.steps),
          caught: state.caught
        }

        {[], %{acc | returns: [site | acc.returns]}}
    end
  end

  defp execute(instr, _next, _state, _ctx, acc) when instr in [:throw, :stop], do: {[], acc}

  # Each step once, so that the states of a loop repeat.
  defp add(steps, nil), do: steps
  defp add(steps, step), do: if(step in steps, do: steps, else: [step | steps])

  # Applies `fun` to the top frame and moves it to `next`.
  defp go(%{frames: [f | fs]} = state, next, fun, acc),
    do: {[%{state | frames: [%{fun.(f) | pc: next} | fs]}], acc}

  ## Calls

  defp invoke({class, name, descriptor} = member, kind, next, state, ctx, acc) do
    [f | fs] = state.frames
    {args, f} = pop_n(f, arity(descriptor))
    {receiver, f} = if kind == :static, do: {nil, f}, else: pop(f)
    target? = MapSet.member?(ctx.targets, {class, name})

    acc =
      if target?,
        do: %{acc | calls: [call_site(member, receiver, args, state, ctx) | acc.calls]},
        else: acc

    state = %{state | heap: on_object(state.heap, member, receiver, args, target?)}

    state = if target?, do: %{state | steps: add(state.steps, {:call, member})}, else: state

    case inline(member, kind, receiver, args, state, ctx) do
      {:ok, frame} ->
        {[%{state | frames: [frame, f | fs]}], acc}

      :no ->
        f = push_result(%{f | pc: next}, descriptor, member)
        {[%{state | frames: [f | fs]}], acc}
    end
  end

  defp call_site(member, receiver, args, state, ctx) do
    bottom = List.last(state.frames)

    %{
      call: member,
      receiver: if(receiver, do: output(receiver, state.heap)),
      arguments: Enum.map(args, &output(&1, state.heap)),
      line: line(ctx.lines, bottom.pc)
    }
  end

  # A constructor gives an object its arguments; a call asked for on it is
  # recorded with the object.
  defp on_object(heap, {_, "<init>", _}, %{ref: ref}, args, _target?) do
    case heap do
      %{^ref => object} -> Map.put(heap, ref, %{object | arguments: args})
      _ -> heap
    end
  end

  defp on_object(heap, {_, name, _}, %{ref: ref}, args, true) do
    case heap do
      %{^ref => object} ->
        call = %{name: name, arguments: args}

        if call in object.calls,
          do: heap,
          else: Map.put(heap, ref, %{object | calls: object.calls ++ [call]})

      _ ->
        heap
    end
  end

  defp on_object(heap, _member, _receiver, _args, _target?), do: heap

  # Follows a call into a method of the same class, called on `this` or
  # static, with code, not deeper than @max_inline and not recursive.
  defp inline({class, name, descriptor}, kind, receiver, args, state, ctx) do
    key = {name, descriptor}

    with true <- class == ctx.class and name != "<init>",
         true <- kind == :static or match?(%{this: true}, receiver),
         %{static: static?} <- ctx.methods[key],
         true <- static? == (kind == :static),
         true <- length(state.frames) <= @max_inline,
         false <- Enum.any?(state.frames, &(&1.key == key)) do
      first = if static?, do: %{}, else: %{0 => receiver}
      start = if static?, do: 0, else: 1

      {locals, _} =
        descriptor
        |> parameter_types()
        |> Enum.zip(args)
        |> Enum.reduce({first, start}, fn {type, v}, {acc, slot} ->
          {Map.put(acc, slot, v), slot + width(type)}
        end)

      {:ok, %{key: key, pc: 0, stack: [], locals: locals}}
    else
      _ -> :no
    end
  end

  defp push_result(f, descriptor, member) do
    case return_type(descriptor) do
      "void" -> f
      "boolean" when member != nil -> push(f, %{type: "boolean", check: member})
      type -> push(f, %{type: type})
    end
  end

  ## Values

  defp field_value({_, _, d} = field, _descriptor) do
    type = field_type(d)

    if type == "java.lang.String",
      do: %{type: type, text: [{:field, field}]},
      else: %{type: type}
  end

  defp concat(recipe, constants, args) do
    texts = Enum.map(args, &text_of/1)

    {parts, _, _} =
      recipe
      |> String.codepoints()
      |> Enum.reduce({[], texts, constants}, fn
        "\u0001", {acc, [a | as], cs} -> {Addresses.join(acc, a), as, cs}
        "\u0002", {acc, as, [c | cs]} -> {Addresses.join(acc, constant_text(c)), as, cs}
        char, {acc, as, cs} -> {Addresses.join(acc, [{:text, char}]), as, cs}
      end)

    parts
  end

  defp text_of(%{text: text}), do: text

  defp text_of(%{parameter: i, type: "java.lang.String"}), do: [{:parameter, i}]
  defp text_of(_value), do: [:unknown]

  defp constant_text(text) when is_binary(text), do: [{:text, text}]
  defp constant_text(n) when is_integer(n), do: [{:text, Integer.to_string(n)}]
  defp constant_text(_other), do: [:unknown]

  # A value as reported: what is known of it, with the object it refers
  # to (one level: objects in its arguments are their types).
  defp output(value, heap, depth \\ 0) do
    base =
      value
      |> Map.take([:type, :text, :parameter])
      |> Enum.reject(fn {_, v} -> is_nil(v) end)
      |> Map.new()

    case value do
      %{ref: ref} when is_map_key(heap, ref) and depth == 0 ->
        object = heap[ref]

        Map.put(base, :object, %{
          class: object.class,
          arguments: if(object.arguments, do: Enum.map(object.arguments, &output(&1, heap, 1))),
          calls:
            Enum.map(object.calls, fn c ->
              %{name: c.name, arguments: Enum.map(c.arguments, &output(&1, heap, 1))}
            end)
        })

      _ ->
        base
    end
  end

  ## Frames

  defp push(f, value), do: %{f | stack: [value | f.stack]}

  defp pop(%{stack: [top | rest]} = f), do: {top, %{f | stack: rest}}
  defp pop(f), do: {%{}, f}

  defp drop(f, 0), do: f
  defp drop(f, n), do: f |> pop() |> elem(1) |> drop(n - 1)

  # The last n values, first argument first.
  defp pop_n(f, n) do
    Enum.reduce(1..n//1, {[], f}, fn _, {acc, f} ->
      {v, f} = pop(f)
      {[v | acc], f}
    end)
  end

  defp forget(f), do: %{f | stack: []}

  defp line(lines, pc) do
    lines
    |> Enum.filter(fn {start, _} -> start <= pc end)
    |> Enum.max_by(&elem(&1, 0), fn -> nil end)
    |> case do
      nil -> nil
      {_, line} -> line
    end
  end

  ## Descriptors

  defp parameter_types(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {params, _}} -> params
      :error -> []
    end
  end

  defp arity(descriptor), do: length(parameter_types(descriptor))

  defp return_type(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {_, returns}} -> returns
      :error -> nil
    end
  end

  defp field_type(descriptor) do
    case Descriptor.field(descriptor) do
      {:ok, type} -> type
      :error -> nil
    end
  end
end
