# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.ControlFlow do
  @moduledoc """
  The control flow of a function of a BEAM file, built from the
  instructions of its code as a graph in the terms of a UML activity, in
  the format of `control_flow` in the specification.

  `build/2` takes the instructions of one function as
  `SdmapBeam.Code.read/3` decodes them and returns JSON-compatible data:

    * `"nodes"`: the steps of the function in the order of the code.
      Kinds:
      * `"initial"` and `"final"`: the start and the end, first and last;
      * `"call"`: a call of the function `"call"` (`t:SdmapBeam.Code.call/0`,
        which the analyzer turns into the key of the function), with
        `"lambda": true` for the creation of an anonymous function; a
        `send` is a call of `erlang:send/2`;
      * `"decision"`: a test of a value, with the `"condition"` that the
        edge with the guard `"true"` stands for (or after a `select_val`,
        the value tested), or `"computed": true`;
      * `"merge"`: where two or more flows join;
      * `"throw"`: a `raise`, or a call of `erlang:error`, `exit`,
        `throw` or `raise`;
      * `"return"`: the end of a path; a call in the last place (a tail
        call) is a call and a return.

      Each node but `initial`, `final` and `merge` has the source `"line"`
      where the file records lines.
    * `"edges"`: the control flow, with a `"guard"` on the edges out of a
      decision: `"true"` and `"false"`, or `"case :ok, :error"` and
      `"default"` after a `select_val` or `select_tuple_arity`.
    * `"regions"`: the code a `try` or `catch` protects, with the
      `"handler"` node and the `"exception"` `"any"`.
    * `"truncated"`: whether the graph was cut after #{500} nodes.

  Built-in functions, moves of values and the building of terms are no
  nodes, nor are calls of a function value (`apply`, `fun.(x)`). Tests in
  a row on the same argument that fail to the same place are one
  decision. Paths that end in a failure the compiler adds when no clause
  matches (`function_clause`, `badmatch`, `case_clause`, `else_clause`
  and the like) are left out: their decisions keep only the other ways.
  The test that Elixir adds to a string interpolation (`is_binary`, else
  `String.Chars.to_string/1`) is a plain call.

  A BEAM file has no names of variables. A condition is named where a
  value is compared with a constant or tested for a type or a pattern,
  with the value as `arg1` (Erlang `Arg1`) where it is the function's
  argument as it came in, and without it otherwise (`== :ok`,
  `is_map`, `{:ok, _}`), in the notation of the module's language. Any
  other condition is `computed`.

  The code is only read. A jump to a label that the function does not
  have gives `{:error, :malformed}`.
  """

  import Bitwise, only: [<<<: 2]

  @max_nodes 500
  @max_text 200
  @max_pattern 8

  @label 1
  @line 153
  @return 19
  @send 20
  @loop_rec 23
  @loop_rec_end 24
  @wait 25
  @wait_timeout 26
  @jump 61
  @catch_op 62
  @catch_end 63
  @move 64
  @select_val 59
  @select_tuple_arity 60
  @try_op 104
  @try_end 105
  @raise 108
  @raw_raise 161
  @trim 136
  @make_fun2 103
  @make_fun3 171
  @get_list 65
  @get_tuple_element 66
  @get_hd 162
  @get_tl 163
  @bifs [10, 11, 185]

  # Calls by label, by import; the tail calls among them.
  @calls [4, 5, 6]
  @calls_ext [7, 8, 78]
  @tail [5, 6, 8, 78]
  @apply_last 113
  @x_clobbering [4, 5, 6, 7, 8, 78, 75, 178, 112, 113, 20]

  # Failures that the compiler adds: badmatch, if_end, case_end,
  # try_case_end, badrecord.
  @implicit [72, 73, 74, 107, 180]

  # Tests that only read their operands.
  @tests [39, 40, 41, 42, 43, 44] ++
           Enum.to_list(45..58) ++ [77, 114, 115, 129, 156, 157, 159]

  @type_tests %{
    45 => "is_integer",
    46 => "is_float",
    47 => "is_number",
    48 => "is_atom",
    49 => "is_pid",
    50 => "is_reference",
    51 => "is_port",
    53 => "is_binary",
    55 => "is_list",
    57 => "is_tuple",
    77 => "is_function",
    114 => "is_boolean",
    129 => "is_bitstring",
    156 => "is_map"
  }

  # The reasons of the errors that the compilers raise when no clause
  # matches.
  @no_clause ~w(function_clause case_clause badmatch if_clause try_clause with_clause else_clause cond_clause)

  @throws [{"erlang", "error"}, {"erlang", "exit"}, {"erlang", "throw"}, {"erlang", "raise"}]

  @typedoc "An instruction: its opcode and operands (`SdmapBeam.Compact.operand/1`)."
  @type instruction :: {pos_integer(), [SdmapBeam.Compact.operand()]}

  @typedoc """
  What `build/2` needs besides the instructions: the atoms, imports and
  label of each anonymous function as tuples by index, the function each
  label belongs to, the line of each line item, the label that the
  function's clauses fail to (before its `func_info`), its first line,
  its arity and the language of the module.
  """
  @type context :: %{
          atoms: tuple(),
          imports: tuple(),
          funs: tuple(),
          labels: %{non_neg_integer() => {String.t(), non_neg_integer()} | nil},
          lines: tuple(),
          clause: non_neg_integer() | nil,
          line: pos_integer() | nil,
          arity: non_neg_integer(),
          language: :elixir | :erlang
        }

  @doc """
  Builds the control flow of a function from its instructions after its
  `func_info`, in the order of the code.
  """
  @spec build([instruction()], context()) :: {:ok, map()} | {:error, :malformed}
  def build(instructions, ctx) do
    {:ok, instructions |> numbered(ctx.lines, Map.get(ctx, :line)) |> graph(ctx)}
  catch
    :malformed -> {:error, :malformed}
  end

  # The instructions with their place and line, without the line
  # instructions.
  defp numbered(instructions, lines, first) do
    {list, _line, _pos} =
      Enum.reduce(instructions, {[], first, 0}, fn
        {@line, [{0, 0}]}, {acc, _line, pos} ->
          {acc, nil, pos}

        {@line, [{0, i}]}, {acc, _line, pos} when i <= tuple_size(lines) ->
          line = elem(lines, i - 1)
          {acc, if(line == 0, do: nil, else: line), pos}

        {@line, _}, _acc ->
          throw(:malformed)

        instruction, {acc, line, pos} ->
          {[{pos, line, instruction} | acc], line, pos + 1}
      end)

    Enum.reverse(list)
  end

  ## Blocks

  # Basic blocks: they begin at labels and after instructions that
  # branch or end a path. Each holds its labels and instructions.
  defp blocks(instructions) do
    {blocks, current} =
      Enum.reduce(instructions, {[], %{labels: [], instrs: []}}, fn
        {_pos, _line, {@label, [{0, label}]}}, {blocks, %{instrs: []} = b} ->
          {blocks, %{b | labels: [label | b.labels]}}

        {_pos, _line, {@label, [{0, label}]}}, {blocks, b} ->
          {[close(b) | blocks], %{labels: [label], instrs: []}}

        {_pos, _line, {@label, _}}, _acc ->
          throw(:malformed)

        {_pos, _line, instruction} = i, {blocks, b} ->
          b = %{b | instrs: [i | b.instrs]}

          if ends_block?(instruction),
            do: {[close(b) | blocks], %{labels: [], instrs: []}},
            else: {blocks, b}
      end)

    blocks =
      if current.instrs == [] and current.labels == [],
        do: blocks,
        else: [close(current) | blocks]

    Enum.reverse(blocks)
  end

  defp close(b), do: %{b | instrs: Enum.reverse(b.instrs)}

  defp ends_block?({op, _}) when op in [@return, @jump, @select_val, @select_tuple_arity],
    do: true

  defp ends_block?({op, _}) when op in [@loop_rec, @loop_rec_end, @wait, @wait_timeout],
    do: true

  defp ends_block?({op, _}) when op in @tail or op in @implicit, do: true
  defp ends_block?({op, _}) when op in [@apply_last, @raise, @raw_raise], do: true
  defp ends_block?(instruction), do: fail_label(instruction) != nil

  # The label a test, or a built-in function in a guard, fails to.
  defp fail_label({op, [{5, label} | _]})
       when label > 0 and op not in [@jump, @loop_rec, @loop_rec_end, @wait, @wait_timeout],
       do: label

  defp fail_label(_instruction), do: nil

  ## The graph

  defp graph(instructions, ctx) do
    blocks = blocks(instructions)
    count = length(blocks)
    at = labels(blocks, ctx)
    regs = registers(blocks, at, ctx)

    blocks =
      blocks
      |> Enum.with_index()
      |> Enum.map(fn {b, i} -> describe(b, i, count, at, Map.get(regs, i, %{}), ctx) end)
      |> List.to_tuple()

    alive = alive(blocks)

    blocks =
      blocks
      |> Tuple.to_list()
      |> Enum.map(&decide(interpolation(&1, blocks), alive, ctx))
      |> combine(ctx)

    blocks = List.to_tuple(blocks)
    succs = for b <- Tuple.to_list(blocks), do: b.succs
    {real, resolved} = resolve(blocks, succs)
    reached = reached(blocks)
    real = real |> Enum.filter(&MapSet.member?(reached, &1)) |> Enum.sort()
    entry = Map.get(resolved, 0)

    %{
      blocks: blocks,
      real: real,
      resolved: resolved,
      entry: entry,
      incoming: incoming(blocks, real, resolved, entry)
    }
    |> emit(instructions)
    |> truncate()
  end

  # The block of each label of the function; the label that its clauses
  # fail to stands for a failure.
  defp labels(blocks, ctx) do
    own =
      for {b, i} <- Enum.with_index(blocks), label <- b.labels, into: %{}, do: {label, i}

    if ctx.clause, do: Map.put(own, ctx.clause, :failure), else: own
  end

  defp target(at, label) do
    case Map.fetch(at, label) do
      {:ok, :failure} -> nil
      {:ok, i} -> i
      :error -> throw(:malformed)
    end
  end

  # A block's nodes ({pos, line, node}), its ways out ({block or nil,
  # guard}), the decision it ends with, and the blocks of the handlers of
  # its `try` and `catch`.
  defp describe(b, i, count, at, regs, ctx) do
    next = if i + 1 < count, do: i + 1, else: nil
    nodes = b.instrs |> Enum.flat_map(&node(&1, ctx)) |> no_clause(b, ctx)
    {last_pos, line, last} = List.last(b.instrs, {nil, nil, nil})
    {pos, _, _} = List.first(b.instrs, {nil, nil, nil})
    handlers = handlers(b, at)

    stop? =
      Enum.any?(nodes, fn {_, _, n} -> n["kind"] in ["return", "throw"] end) or
        Enum.any?(b.instrs, &throws?(&1, ctx))

    exit =
      cond do
        stop? -> :stop
        last == nil -> {:next, next}
        true -> exit(last, line, next, at, regs, ctx)
      end

    %{
      labels: b.labels,
      start: pos,
      last: last_pos,
      nodes: nodes,
      exit: exit,
      handlers: handlers,
      binary_test: match?({53, _}, last),
      succs: []
    }
  end

  # A block that only raises an error that the compiler adds when no
  # clause matches has no node.
  defp no_clause([{_, _, %{"kind" => "throw"}}] = nodes, b, ctx) do
    added? =
      Enum.any?(b.instrs, fn {_, _, {_op, operands}} ->
        Enum.any?(atoms_in(operands), &(atom(ctx, &1) in @no_clause))
      end)

    if added?, do: [], else: nodes
  end

  defp no_clause(nodes, _b, _ctx), do: nodes

  defp atoms_in(operands) do
    Enum.flat_map(operands, fn
      {2, i} when i > 0 -> [i]
      {:list, list} -> atoms_in(list)
      _ -> []
    end)
  end

  defp handlers(b, at) do
    for {_, _, {op, [_y, {5, label}]}} <- b.instrs,
        op in [@try_op, @catch_op],
        t = target(at, label),
        t != nil,
        do: t
  end

  defp throws?({_, _, {op, [_arity, {0, i} | _]}}, ctx) when op in @calls_ext do
    {module, name, _arity} = imported(ctx, i)
    {module, name} in @throws
  end

  defp throws?(_instruction, _ctx), do: false

  defp exit({@jump, [{5, label}]}, _line, _next, at, _regs, _ctx), do: {:next, target(at, label)}

  defp exit({op, [{5, label}]}, _line, _next, at, _regs, _ctx) when op in [@loop_rec_end, @wait],
    do: {:next, target(at, label)}

  defp exit({op, [{5, label} | _]}, line, next, at, _regs, _ctx)
       when op in [@loop_rec, @wait_timeout],
       do: {:test, line, nil, next, target(at, label)}

  defp exit({op, [subject, {5, fail}, {:list, list}]}, line, _next, at, regs, ctx)
       when op in [@select_val, @select_tuple_arity] do
    cases =
      list
      |> pairs()
      |> Enum.map(fn {value, label} -> {case_text(op, value, ctx), target(at, label)} end)

    condition =
      case value(subject, regs, ctx) do
        {:named, text} -> text
        _ -> nil
      end

    {:select, line, condition, cases, target(at, fail)}
  end

  defp exit({op, _}, _line, _next, _at, _regs, _ctx)
       when op in @implicit or op in [@return, @apply_last, @raise, @raw_raise] or op in @tail,
       do: :stop

  defp exit(instruction, line, next, at, regs, ctx) do
    case fail_label(instruction) do
      nil -> {:next, next}
      label -> {:test, line, condition(instruction, regs, ctx), next, target(at, label)}
    end
  end

  defp pairs([value, {5, label} | rest]), do: [{value, label} | pairs(rest)]
  defp pairs([]), do: []
  defp pairs(_list), do: throw(:malformed)

  ## Nodes

  defp node({pos, line, {op, [_arity, {5, label} | rest]}}, ctx) when op in @calls do
    call = %{"kind" => "call", "call" => local(ctx, label, :local)}
    with_tail(op, [{pos, line, call}], rest, pos, line)
  end

  defp node({pos, line, {op, [_arity, {0, i} | _]}}, ctx) when op in @calls_ext do
    case imported(ctx, i) do
      {module, name, _arity} when {module, name} in @throws ->
        [{pos, line, %{"kind" => "throw"}}]

      {module, name, arity} ->
        call = %{"kind" => "call", "call" => {:remote, module, name, arity}}
        with_tail(op, [{pos, line, call}], [], pos, line)
    end
  end

  defp node({pos, line, {op, [{0, i}]}}, ctx) when op == @make_fun2,
    do: [{pos, line, lambda(ctx, i)}]

  defp node({pos, line, {op, [{0, i} | _]}}, ctx) when op == @make_fun3,
    do: [{pos, line, lambda(ctx, i)}]

  defp node({pos, line, {@send, []}}, _ctx),
    do: [{pos, line, %{"kind" => "call", "call" => {:remote, "erlang", "send", 2}}}]

  defp node({pos, line, {@return, []}}, _ctx), do: [{pos, line, %{"kind" => "return"}}]
  defp node({pos, line, {@apply_last, _}}, _ctx), do: [{pos, line, %{"kind" => "return"}}]

  defp node({pos, line, {op, _}}, _ctx) when op in [@raise, @raw_raise],
    do: [{pos, line, %{"kind" => "throw"}}]

  defp node({pos, line, {op, [_fail, {0, i} | _]}}, ctx) when op in @bifs do
    case imported(ctx, i) do
      {"erlang", "raise", _} -> [{pos, line, %{"kind" => "throw"}}]
      _ -> []
    end
  end

  defp node(_instruction, _ctx), do: []

  defp with_tail(op, nodes, _rest, pos, line) when op in @tail,
    do: nodes ++ [{pos, line, %{"kind" => "return"}}]

  defp with_tail(_op, nodes, _rest, _pos, _line), do: nodes

  defp lambda(ctx, i) do
    unless i < tuple_size(ctx.funs), do: throw(:malformed)
    %{"kind" => "call", "call" => local(ctx, elem(ctx.funs, i), :fun), "lambda" => true}
  end

  defp local(ctx, label, kind) do
    case Map.get(ctx.labels, label) do
      {name, arity} -> {kind, name, arity}
      _ -> throw(:malformed)
    end
  end

  defp imported(ctx, i) when i < tuple_size(ctx.imports), do: elem(ctx.imports, i)
  defp imported(_ctx, _i), do: throw(:malformed)

  ## Decisions

  # Blocks that reach a node other than a decision: paths that lead only
  # to failures the compiler adds are left out.
  defp alive(blocks) do
    list = Tuple.to_list(blocks)

    preds =
      for {b, i} <- Enum.with_index(list), t <- ways(b) ++ b.handlers, reduce: %{} do
        acc -> Map.update(acc, t, [i], &[i | &1])
      end

    seeds = for {b, i} <- Enum.with_index(list), b.nodes != [], do: i
    grow(seeds, preds, MapSet.new(seeds))
  end

  defp grow([], _preds, seen), do: seen

  defp grow([i | rest], preds, seen) do
    new = preds |> Map.get(i, []) |> Enum.reject(&MapSet.member?(seen, &1))
    grow(new ++ rest, preds, Enum.reduce(new, seen, &MapSet.put(&2, &1)))
  end

  defp ways(%{exit: {:next, t}}), do: List.wrap(t)
  defp ways(%{exit: {:test, _, _, t, f}}), do: Enum.reject([t, f], &is_nil/1)

  defp ways(%{exit: {:select, _, _, cases, f}}),
    do: Enum.reject([f | Enum.map(cases, &elem(&1, 1))], &is_nil/1)

  defp ways(_block), do: []

  # The ways out of a block to live blocks, and its decision node if more
  # than one is left.
  # Elixir writes `"\#{x}"` as a test `is_binary(x)` that calls
  # `String.Chars.to_string/1` if it fails: that is one call, not a
  # decision the source makes.
  defp interpolation(%{binary_test: true, exit: {:test, _, _, t, f}} = b, blocks)
       when is_integer(f) and f < tuple_size(blocks) do
    case elem(blocks, f) do
      %{
        nodes: [{_, _, %{"call" => {:remote, "Elixir.String.Chars", "to_string", 1}}}],
        exit: {:next, n}
      } ->
        if through(blocks, n, 8) == through(blocks, t, 8), do: %{b | exit: {:next, f}}, else: b

      _ ->
        b
    end
  end

  defp interpolation(b, _blocks), do: b

  # The block a flow reaches through blocks without nodes, a few at most.
  defp through(blocks, i, steps) when is_integer(i) and steps > 0 and i < tuple_size(blocks) do
    case elem(blocks, i) do
      %{nodes: [], exit: {:next, n}} -> through(blocks, n, steps - 1)
      _ -> i
    end
  end

  defp through(_blocks, i, _steps), do: i

  defp decide(b, alive, ctx) do
    live? = &(&1 != nil and MapSet.member?(alive, &1))

    case b.exit do
      {:next, t} ->
        %{b | succs: if(live?.(t), do: [{t, nil}], else: [])}

      {:test, line, condition, t, f} ->
        ways = for {to, guard} <- [{t, "true"}, {f, "false"}], live?.(to), do: {to, guard}
        decision(b, line, condition, ways, ctx)

      {:select, line, condition, cases, f} ->
        ways =
          cases
          |> Enum.filter(fn {_, to} -> live?.(to) end)
          |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
          |> Enum.map(fn {to, values} -> {to, "case " <> Enum.join(values, ", ")} end)

        ways = if live?.(f), do: [{f, "default"} | ways], else: ways
        decision(b, line, condition, ways, ctx)

      :stop ->
        b
    end
  end

  defp decision(b, line, condition, ways, _ctx) do
    case Enum.uniq_by(ways, &elem(&1, 0)) do
      [] ->
        b

      [{to, _}] ->
        %{b | succs: [{to, nil}]}

      _ ->
        node = if condition, do: %{"condition" => condition}, else: %{"computed" => true}
        node = Map.put(node, "kind", "decision")
        %{b | nodes: b.nodes ++ [{b.last, line, node}], succs: ways, exit: {:decision, ways}}
    end
  end

  # Tests in a row that fail to the same place are one decision: a block
  # that only tests, reached only by the way `true` of the decision
  # before it, joins it.
  defp combine(blocks, ctx) do
    tuple = List.to_tuple(blocks)

    blocks
    |> Enum.with_index()
    |> Enum.map(fn {b, i} -> join(b, i, tuple, ctx) end)
  end

  defp join(%{exit: {:decision, [{t, "true"}, {f, "false"}]}} = b, _i, blocks, ctx)
       when t < tuple_size(blocks) do
    case elem(blocks, t) do
      %{labels: [], nodes: [{_, _, next}], exit: {:decision, [{t2, "true"}, {^f, "false"}]}} ->
        {pos, line, node} = List.last(b.nodes)
        node = both(node, next, ctx)
        b = %{b | nodes: List.replace_at(b.nodes, -1, {pos, line, node})}

        join(
          %{
            b
            | succs: [{t2, "true"}, {f, "false"}],
              exit: {:decision, [{t2, "true"}, {f, "false"}]}
          },
          t,
          blocks,
          ctx
        )

      _ ->
        b
    end
  end

  defp join(b, _i, _blocks, _ctx), do: b

  # Two conditions on the same argument join; a type test before a
  # pattern of that type is left out.
  defp both(%{"condition" => a}, %{"condition" => b}, ctx) do
    text = if named?(a) and named?(b), do: joined(a, b, ctx)

    if text != nil and String.length(text) <= @max_text,
      do: %{"kind" => "decision", "condition" => text},
      else: %{"kind" => "decision", "computed" => true}
  end

  defp both(_a, _b, _ctx), do: %{"kind" => "decision", "computed" => true}

  @patterns [{"is_tuple(", "match?({"}, {"is_list(", "match?(["}, {"is_map(", "match?(%{"}]

  defp joined(a, b, ctx) do
    if Enum.any?(@patterns, fn {t, p} ->
         String.starts_with?(a, t) and String.starts_with?(b, p)
       end),
       do: b,
       else: a <> conjunction(ctx) <> b
  end

  defp named?(text), do: Regex.match?(~r/\b[aA]rg\d+\b/, text)

  defp conjunction(%{language: :erlang}), do: " andalso "
  defp conjunction(_ctx), do: " and "

  ## Resolving blocks without nodes

  # As in the jar analyzer: blocks without nodes pass their only way on;
  # a cycle of them keeps its first block, which gets a merge.
  defp resolve(blocks, succs) do
    succs = List.to_tuple(succs)
    count = tuple_size(blocks)

    empty =
      for i <- 0..(count - 1)//1, elem(blocks, i).nodes == [], into: MapSet.new(), do: i

    real = MapSet.difference(MapSet.new(0..(count - 1)//1), empty)

    Enum.reduce(0..(count - 1)//1, {real, %{}}, fn i, acc ->
      if Map.has_key?(elem(acc, 1), i), do: acc, else: walk(i, [], succs, acc)
    end)
  end

  defp walk(i, path, succs, {real, resolved}) do
    cond do
      Map.has_key?(resolved, i) ->
        settle(path, Map.get(resolved, i), {real, resolved})

      MapSet.member?(real, i) ->
        settle([i | path], i, {real, resolved})

      i in path ->
        settle([i | path], i, {MapSet.put(real, i), resolved})

      true ->
        case elem(succs, i) do
          [{next, _}] -> walk(next, [i | path], succs, {real, resolved})
          _ -> settle([i | path], nil, {real, resolved})
        end
    end
  end

  defp settle(path, target, {real, resolved}),
    do: {real, Enum.reduce(path, resolved, &Map.put(&2, &1, target))}

  # The blocks the flow reaches from the start, and the handlers of the
  # `try` and `catch` on its way.
  defp reached(blocks) do
    next = fn i ->
      b = elem(blocks, i)
      Enum.map(b.succs, &elem(&1, 0)) ++ b.handlers
    end

    visit([0], next, MapSet.new([0]))
  end

  defp visit([], _next, seen), do: seen

  defp visit([i | rest], next, seen) do
    new = i |> next.() |> Enum.reject(&MapSet.member?(seen, &1)) |> Enum.uniq()
    visit(new ++ rest, next, Enum.reduce(new, seen, &MapSet.put(&2, &1)))
  end

  defp incoming(blocks, real, resolved, entry) do
    targets =
      for i <- real,
          {t, _guard} <- elem(blocks, i).succs,
          r = Map.get(resolved, t),
          r != nil,
          do: r

    Enum.frequencies([entry | targets])
  end

  ## Output

  defp emit(ctx, instructions) do
    per_block =
      Map.new(ctx.real, fn i ->
        b = elem(ctx.blocks, i)
        join? = Map.get(ctx.incoming, i, 0) >= 2 or b.nodes == []
        merge = {b.start, nil, %{"kind" => "merge"}}
        {i, if(join?, do: [merge | b.nodes], else: b.nodes)}
      end)

    {ids, nodes, _} =
      Enum.reduce(ctx.real, {%{}, [{nil, nil, %{"kind" => "initial"}}], 1}, fn i,
                                                                               {ids, nodes, next} ->
        list = per_block[i]

        {Map.put(ids, i, {next, next + length(list) - 1}), Enum.reverse(list, nodes),
         next + length(list)}
      end)

    nodes = Enum.reverse([{nil, nil, %{"kind" => "final"}} | nodes])
    final = length(nodes) - 1
    ctx = Map.merge(ctx, %{ids: ids, per_block: per_block, final: final})

    edges =
      [edge(0, entry_of(ctx, ctx.entry), nil) | Enum.flat_map(ctx.real, &block_edges(ctx, &1))]
      |> Enum.reject(&is_nil(&1["to"]))
      |> Enum.sort_by(&{&1["from"], &1["to"], &1["guard"] || ""})
      |> Enum.dedup()

    %{
      "nodes" => Enum.map(nodes, &with_line/1),
      "edges" => edges,
      "regions" => regions(instructions, nodes, ctx),
      "truncated" => false
    }
  end

  defp entry_of(_ctx, nil), do: nil

  defp entry_of(ctx, block) do
    case Map.fetch(ctx.ids, block) do
      {:ok, {first, _last}} -> first
      :error -> nil
    end
  end

  defp block_edges(ctx, i) do
    {first, last} = ctx.ids[i]
    inner = for n <- first..(last - 1)//1, do: edge(n, n + 1, nil)
    {_pos, _line, last_node} = List.last(ctx.per_block[i])

    out =
      case last_node["kind"] do
        "return" ->
          [edge(last, ctx.final, nil)]

        "throw" ->
          []

        _ ->
          for {t, guard} <- elem(ctx.blocks, i).succs,
              do: edge(last, entry_of(ctx, Map.get(ctx.resolved, t)), guard)
      end

    inner ++ out
  end

  defp edge(from, to, nil), do: %{"from" => from, "to" => to}
  defp edge(from, to, guard), do: %{"from" => from, "to" => to, "guard" => guard}

  defp with_line({_pos, line, %{"kind" => kind} = node})
       when line != nil and kind not in ["initial", "final", "merge"],
       do: Map.put(node, "line", line)

  defp with_line({_pos, _line, node}), do: node

  # The code between a `try` or `catch` and the last `try_end` of the
  # same register before its handler, with the handler's first node.
  defp regions(instructions, nodes, ctx) do
    positions = for {{pos, _, _}, n} <- Enum.with_index(nodes), pos != nil, do: {pos, n}
    label_pos = for {pos, _, {@label, [{0, l}]}} <- instructions, into: %{}, do: {l, pos}

    at =
      for {b, i} <- Enum.with_index(Tuple.to_list(ctx.blocks)),
          l <- b.labels,
          into: %{},
          do: {l, i}

    for {pos, _, {op, [y, {5, label}]}} <- instructions,
        op in [@try_op, @catch_op],
        handler = entry_of(ctx, Map.get(ctx.resolved, at[label])),
        handler != nil,
        stop = Map.get(label_pos, label, pos),
        stop = last_end(instructions, y, pos, stop),
        covered = for({p, n} <- positions, p > pos and p < stop, do: n) do
      %{"nodes" => Enum.sort(Enum.uniq(covered)), "handler" => handler, "exception" => "any"}
    end
    |> Enum.uniq()
    |> Enum.sort_by(&{&1["handler"], &1["nodes"]})
  end

  defp last_end(instructions, y, from, stop) do
    instructions
    |> Enum.filter(fn {p, _, {op, operands}} ->
      op in [@try_end, @catch_end] and operands == [y] and p > from and p < stop
    end)
    |> List.last()
    |> case do
      nil -> stop
      {p, _, _} -> p
    end
  end

  defp truncate(%{"nodes" => nodes} = graph) when length(nodes) <= @max_nodes, do: graph

  defp truncate(%{"nodes" => nodes, "edges" => edges, "regions" => regions}) do
    kept? = &(&1 < @max_nodes)

    %{
      "nodes" => Enum.take(nodes, @max_nodes),
      "edges" => Enum.filter(edges, &(kept?.(&1["from"]) and kept?.(&1["to"]))),
      "regions" =>
        for r <- regions, kept?.(r["handler"]) do
          %{r | "nodes" => Enum.filter(r["nodes"], kept?)}
        end,
      "truncated" => true
    }
  end

  ## Arguments in registers

  # For each block, the registers that hold an argument of the function
  # as it came in, on every way into the block. A block reached by a way
  # back (a `receive` loop) or only by an exception knows none.
  defp registers(blocks, at, ctx) do
    args = for i <- 0..(ctx.arity - 1)//1, into: %{}, do: {{:x, i}, i + 1}
    count = length(blocks)
    unknown = unknown_entries(blocks, at)

    blocks
    |> Enum.with_index()
    |> Enum.reduce({%{}, %{}}, fn {b, i}, {ins, befores} ->
      state =
        cond do
          MapSet.member?(unknown, i) -> %{}
          i == 0 -> args
          true -> Map.get(ins, i, %{})
        end

      {init, last} = Enum.split(b.instrs, -1)
      before = Enum.reduce(init, state, fn {_, _, instr}, regs -> transfer(instr, regs) end)
      out = Enum.reduce(last, before, fn {_, _, instr}, regs -> transfer(instr, regs) end)

      ins =
        for t <- raw_ways(b, i, count, at), t > i, reduce: ins do
          acc -> Map.update(acc, t, out, &meet(&1, out))
        end

      {ins, Map.put(befores, i, before)}
    end)
    |> elem(1)
  end

  # The blocks that a later block jumps back to (a `receive` loop) and
  # the handlers of exceptions: their registers are not known.
  defp unknown_entries(blocks, at) do
    count = length(blocks)

    for {b, i} <- Enum.with_index(blocks),
        t <- raw_ways(b, i, count, at),
        t <= i,
        into: MapSet.new(handlers_of(blocks, at)),
        do: t
  end

  defp handlers_of(blocks, at), do: Enum.flat_map(blocks, &handlers(&1, at))

  defp meet(a, nil), do: a
  defp meet(a, b), do: Map.filter(a, fn {k, v} -> Map.get(b, k) == v end)

  defp raw_ways(b, i, count, at) do
    case List.last(b.instrs) do
      nil -> if i + 1 < count, do: [i + 1], else: []
      {_, _, last} -> raw_targets(last, i, count, at)
    end
    |> Enum.reject(&is_nil/1)
  end

  defp raw_targets({op, [{5, l}]}, _i, _count, at) when op in [@jump, @loop_rec_end, @wait],
    do: [Map.get(at, l)] |> Enum.reject(&(&1 == :failure))

  defp raw_targets({op, [_s, {5, f}, {:list, list}]}, _i, _count, at)
       when op in [@select_val, @select_tuple_arity],
       do: labels_of([{5, f} | list], at)

  defp raw_targets({op, _} = instr, i, count, at) do
    next =
      if i + 1 < count and
           not (op in @tail or op in @implicit or op in [@return, @apply_last, @raise, @raw_raise]),
         do: [i + 1],
         else: []

    case {instr, fail_label(instr)} do
      {{o, [{5, l} | _]}, _} when o in [@loop_rec, @wait_timeout] ->
        next ++ labels_of([{5, l}], at)

      {_, nil} ->
        next

      {_, l} ->
        next ++ labels_of([{5, l}], at)
    end
  end

  defp labels_of(operands, at) do
    for {5, l} <- operands, t = Map.get(at, l), t != :failure, do: t
  end

  defp transfer({@move, [src, dst]}, regs) do
    case register(dst) do
      nil ->
        regs

      d ->
        case Map.fetch(regs, register(src)) do
          {:ok, arg} -> Map.put(regs, d, arg)
          :error -> Map.delete(regs, d)
        end
    end
  end

  defp transfer({op, operands}, regs)
       when op in [@get_list, @get_tuple_element, @get_hd, @get_tl] do
    [_src | dsts] = operands
    Enum.reduce(dsts, regs, &Map.delete(&2, register(&1)))
  end

  defp transfer({op, _}, regs) when op in @tests or op in [@select_val, @select_tuple_arity],
    do: regs

  defp transfer({@trim, _}, regs), do: Map.filter(regs, fn {{kind, _}, _} -> kind == :x end)

  defp transfer({op, operands}, regs) when op in @x_clobbering do
    regs |> Map.filter(fn {{kind, _}, _} -> kind == :y end) |> forget(operands)
  end

  defp transfer({_op, operands}, regs), do: forget(regs, operands)

  defp forget(regs, operands) do
    Enum.reduce(operands, regs, fn
      {:list, list}, acc -> forget(acc, list)
      operand, acc -> Map.delete(acc, register(operand))
    end)
  end

  defp register({3, n}) when is_integer(n), do: {:x, n}
  defp register({4, n}) when is_integer(n), do: {:y, n}
  defp register({:typed, reg, _type}), do: register(reg)
  defp register(_operand), do: nil

  ## Conditions

  # A value: an argument (`{:named, text}`), a constant
  # (`{:constant, text}`) or not known.
  defp value(operand, regs, ctx) do
    case register(operand) do
      nil ->
        case constant(operand, ctx) do
          nil -> :unknown
          text -> {:constant, text}
        end

      reg ->
        case Map.fetch(regs, reg) do
          {:ok, n} -> {:named, argument(n, ctx)}
          :error -> :unknown
        end
    end
  end

  defp argument(n, %{language: :erlang}), do: "Arg#{n}"
  defp argument(n, _ctx), do: "arg#{n}"

  # Integers up to 15 bits are written in a form that cannot be negative.
  defp constant({2, 0}, _ctx), do: "[]"
  defp constant({2, i}, ctx), do: atom_text(atom(ctx, i), ctx)
  defp constant({1, v}, _ctx) when is_integer(v) and v < 1 <<< 15, do: Integer.to_string(v)
  defp constant(_operand, _ctx), do: nil

  defp atom(ctx, i) when i >= 1 and i <= tuple_size(ctx.atoms), do: elem(ctx.atoms, i - 1)
  defp atom(_ctx, _i), do: throw(:malformed)

  defp case_text(@select_tuple_arity, {0, n}, _ctx) when n <= @max_pattern,
    do: tuple_pattern(n, [])

  defp case_text(@select_val, value, ctx), do: constant(value, ctx) || "…"
  defp case_text(_op, _value, _ctx), do: "…"

  defp tuple_pattern(n, first) do
    "{" <> Enum.join(first ++ List.duplicate("_", n - length(first)), ", ") <> "}"
  end

  @doc false
  @spec atom_text(String.t(), context() | %{language: atom()}) :: String.t()
  def atom_text(name, %{language: :erlang}) do
    if Regex.match?(~r/\A[a-z][a-zA-Z0-9_@]*\z/, name) and name not in reserved(),
      do: name,
      else: "'" <> escape(name, "'") <> "'"
  end

  def atom_text(name, _ctx) do
    cond do
      name in ["nil", "true", "false"] ->
        name

      String.starts_with?(name, "Elixir.") and alias?(name) ->
        String.trim_leading(name, "Elixir.")

      Regex.match?(~r/\A[a-z_][a-zA-Z0-9_@]*[?!]?\z/, name) ->
        ":" <> name

      true ->
        ":\"" <> escape(name, "\"") <> "\""
    end
  end

  defp alias?(name), do: Regex.match?(~r/\AElixir(\.[A-Z][a-zA-Z0-9_]*)+\z/, name)

  defp escape(name, quote) do
    name
    |> String.replace("\\", "\\\\")
    |> String.replace(quote, "\\" <> quote)
    |> String.replace(~r/[^[:print:]]/u, "?")
  end

  defp reserved,
    do:
      ~w(after and andalso band begin bnot bor bsl bsr bxor case catch cond div else end fun if let maybe not of or orelse receive rem try when xor)

  # The condition of a test, or nil if it is computed.
  defp condition({op, [_fail, a, b]}, regs, ctx) when op in 39..44 do
    compare(op, value(a, regs, ctx), value(b, regs, ctx), ctx)
  end

  defp condition({52, [_fail, a]}, regs, ctx),
    do: compare(43, value(a, regs, ctx), {:constant, "[]"}, ctx)

  defp condition({op, [_fail, a]}, regs, ctx) when is_map_key(@type_tests, op),
    do: type_test(@type_tests[op], value(a, regs, ctx))

  defp condition({56, [_fail, a]}, regs, ctx), do: pattern("[_ | _]", value(a, regs, ctx), ctx)

  defp condition({58, [_fail, a, {0, n}]}, regs, ctx) when n <= @max_pattern,
    do: pattern(tuple_pattern(n, []), value(a, regs, ctx), ctx)

  defp condition({159, [_fail, a, {0, n}, {2, tag}]}, regs, ctx)
       when n >= 1 and n <= @max_pattern and tag > 0,
       do: pattern(tuple_pattern(n, [atom_text(atom(ctx, tag), ctx)]), value(a, regs, ctx), ctx)

  defp condition({115, [_fail, a, {0, n}]}, regs, ctx) do
    case value(a, regs, ctx) do
      {:named, text} -> "is_function(#{text}, #{n})"
      _ -> nil
    end
  end

  defp condition({157, [_fail, a, {:list, keys}]}, regs, ctx), do: map_pattern(keys, a, regs, ctx)

  defp condition({158, [_fail, a, {:list, list}]}, regs, ctx) do
    keys = list |> Enum.chunk_every(2) |> Enum.map(&hd/1)
    map_pattern(keys, a, regs, ctx)
  end

  defp condition(_instruction, _regs, _ctx), do: nil

  defp compare(op, {:constant, _} = a, {:named, _} = b, ctx), do: compare(flip(op), b, a, ctx)
  defp compare(op, :unknown, {:constant, _} = b, ctx), do: compare(op, {:subject, ""}, b, ctx)

  defp compare(op, {:constant, _} = a, :unknown, ctx),
    do: compare(flip(op), {:subject, ""}, a, ctx)

  defp compare(op, {kind, a}, {:constant, b}, ctx) when kind in [:named, :subject] do
    String.trim_leading("#{a} #{operator(op, ctx)} #{b}")
  end

  defp compare(_op, _a, _b, _ctx), do: nil

  # The comparison with its operands swapped: is_lt(a, b) is b > a.
  defp flip(39), do: :gt
  defp flip(40), do: :le
  defp flip(op), do: op

  defp operator(op, %{language: :erlang}) do
    %{
      39 => "<",
      40 => ">=",
      :gt => ">",
      :le => "=<",
      41 => "==",
      42 => "/=",
      43 => "=:=",
      44 => "=/="
    }[op]
  end

  defp operator(op, _ctx) do
    %{
      39 => "<",
      40 => ">=",
      :gt => ">",
      :le => "<=",
      41 => "==",
      42 => "!=",
      43 => "==",
      44 => "!="
    }[op]
  end

  defp type_test(name, {:named, text}), do: "#{name}(#{text})"
  defp type_test(name, :unknown), do: name
  defp type_test(_name, _value), do: nil

  defp pattern(p, {:named, text}, %{language: :erlang}), do: "#{p} = #{text}"
  defp pattern(p, {:named, text}, _ctx), do: "match?(#{p}, #{text})"
  defp pattern(p, :unknown, _ctx), do: p
  defp pattern(_p, _value, _ctx), do: nil

  defp map_pattern(keys, a, regs, ctx) do
    names = for {2, i} <- keys, i > 0, do: atom(ctx, i)

    if length(names) == length(keys) and keys != [] and length(keys) <= @max_pattern,
      do: pattern(map_text(names, ctx), value(a, regs, ctx), ctx),
      else: nil
  end

  defp map_text(names, %{language: :erlang} = ctx),
    do: "\#{" <> Enum.map_join(names, ", ", &"#{atom_text(&1, ctx)} := _") <> "}"

  defp map_text(names, ctx) do
    if Enum.all?(names, &Regex.match?(~r/\A[a-z_][a-zA-Z0-9_@]*[?!]?\z/, &1)),
      do: "%{" <> Enum.map_join(names, ", ", &"#{&1}: _") <> "}",
      else: "%{" <> Enum.map_join(names, ", ", &"#{atom_text(&1, ctx)} => _") <> "}"
  end
end
