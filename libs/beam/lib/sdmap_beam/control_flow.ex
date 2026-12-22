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
        call whose module is known only at run time is
        `{:dynamic, name, arity}`;
      * `"send"`: a `send`, or a call of `erlang:send/2,3`;
      * `"receive"`: a `receive` waiting for a message;
      * `"decision"`: a test of a value, with the `"condition"` that the
        edge with the guard `"true"` stands for (or after a `select_val`,
        the value tested), or `"computed": true`;
      * `"merge"`: where two or more flows join;
      * `"throw"`: a `raise`, or a call of `erlang:error`, `exit`,
        `throw` or `raise`; with the `"error"` where it is one the
        compiler adds when no clause or pattern matches
        (`FunctionClauseError`, `MatchError`, … in Elixir; the reason,
        such as `function_clause`, in Erlang);
      * `"return"`: the end of a path; a call in the last place (a tail
        call) is a call and a return.

      Calls, sends and throws have the source `"line"` where the file
      records one for them; the file records none for tests and returns,
      nor for tail calls, except right after a line instruction.
    * `"edges"`: the control flow, with a `"guard"` on the edges out of a
      decision: `"true"` and `"false"`, or `"case :ok, :error"` and
      `"default"` after a `select_val` or `select_tuple_arity`; out of a
      `receive`, `"message"` and `"after 100"` (or `"after …"` where the
      time is not a constant) if it has an `after`. A message that no
      clause matches leads back to the `receive`.
    * `"regions"`: the code a `try` or `catch` protects, with the
      `"handler"` node and the `"exception"` `"any"`.
    * `"truncated"`: whether the graph was cut after #{500} nodes.

  Built-in functions, moves of values and the building of terms are no
  nodes, nor are calls of a function value (`fun.(x)`) and calls of a
  module known only at run time whose function the code does not name in
  the same block (`SdmapBeam.Code`). Tests in
  a row on named values that fail to the same place are one decision.
  The test that Elixir adds to a string interpolation (`is_binary`, else
  `String.Chars.to_string/1`) is a plain call, and the way Elixir adds
  for `x.field` where `x` is no map (`elixir_erl_pass:no_parens_remote/2`)
  is left out.

  A BEAM file has no names of variables. A condition is written in the
  notation of the module's language where a value is compared with a
  constant or another value, or tested for a type or a pattern. It names
  the value where the code shows where it comes from: an argument of the
  function as it came in (`arg1`, Erlang `Arg1`), the message of a
  `receive` (`message`), the result of a call (`MapServer.status(…)`), a
  part of a named value (`arg1.id`, `elem(arg1, 0)`, `hd(arg1)`) or a
  built-in operation on named values (`arg2 * 60`), followed through
  loops; otherwise without it (`== :ok`, `is_map`, `{:ok, _}`). Any other
  condition is `computed`. A condition has at most #{200} characters.

  Calls have `"from"`, what each argument is, a call on a module known
  only at run time `"on"`, its module, and returns `"value"`, what they
  return, as the values that the registers hold there: an argument of the
  function (`%{"parameter" => 0}`), the result of a call or anonymous
  function (`%{"node" => 3}`), a constant (`%{"constant" => ":ok"}`, also
  a literal of atoms and integers in tuples and lists, `"…"` for a string
  or any other literal), a field (`%{"field" => "id", "of" => …}`), a
  tuple the code builds (`%{"tuple" => […]}`, its values in order), any
  other value built or computed from others (`%{"computed" => […]}`), one
  of several by the way taken (`%{"one_of" => […]}`), or `nil`. At most
  #{6} values and #{4} levels; beyond them, `nil`.

  For an analyzer that needs the texts the code works with, such as the
  path of a file, the context may hold `texts`, the module's string
  table: then a string literal is `%{"text" => …}` (a binary, or an
  Erlang string of printable characters), a binary the code builds from
  parts is `%{"concat" => […]}` and a list it builds `%{"list" => […]}`,
  both with their parts in order and `nil` for a part not known. Such
  control flows hold texts and must not go into the map.

  The code is only read. A jump to a label that the function does not
  have gives `{:error, :malformed}`.
  """

  import Bitwise, only: [<<<: 2]

  @max_nodes 500
  @max_text 200
  @max_pattern 8
  @max_depth 6
  @max_set 6
  @max_flow_depth 4
  # Texts (see `texts` in the context): the parts of a binary or list, and
  # the bytes of a text.
  @max_parts 16
  @max_text_bytes 1000

  @label 1
  @line 153
  @return 19
  @send 20
  @loop_rec 23
  @loop_rec_end 24
  @wait 25
  @wait_timeout 26
  @timeout 27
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
  @gc_bifs [124, 125, 152]
  @bif0 9
  @get_map_elements 158
  @put_list 69
  @put_tuple2 164
  @put_map_assoc 154
  @put_map_exact 155
  @bs_create_bin 177
  @swap 169

  # Calls by label, by import; the tail calls among them.
  @calls [4, 5, 6]
  @calls_ext [7, 8, 78]
  @tail [5, 6, 8, 78]
  @apply 112
  @apply_last 113
  @x_clobbering [4, 5, 6, 7, 8, 78, 75, 178, 112, 113, 20]

  # Failures that the compiler adds: badmatch, if_end, case_end,
  # try_case_end, badrecord; the reason each raises.
  @implicit [72, 73, 74, 107, 180]
  @implicit_reasons %{
    72 => "badmatch",
    73 => "if_clause",
    74 => "case_clause",
    107 => "try_clause",
    180 => "badrecord"
  }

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

  # The exceptions Elixir raises for them.
  @elixir_errors %{
    "function_clause" => "FunctionClauseError",
    "case_clause" => "CaseClauseError",
    "badmatch" => "MatchError",
    "try_clause" => "TryClauseError",
    "with_clause" => "WithClauseError",
    "else_clause" => "WithClauseError",
    "cond_clause" => "CondClauseError"
  }

  @throws [{"erlang", "error"}, {"erlang", "exit"}, {"erlang", "throw"}, {"erlang", "raise"}]

  @typedoc "An instruction: its opcode and operands (`SdmapBeam.Compact.operand/1`)."
  @type instruction :: {pos_integer(), [SdmapBeam.Compact.operand()]}

  @typedoc """
  What `build/2` needs besides the instructions: the atoms, imports and
  label of each anonymous function as tuples by index, the function each
  label belongs to, the line of each line item, the label that the
  function's clauses fail to (before its `func_info`), the line of its
  `func_info`, its arity and the language of the module; with them, the
  literals (`SdmapBeam.Literals`), which constants in the data flow are
  written from, and the string table, for an analyzer that needs texts
  (see the module's documentation).
  """
  @type context :: %{
          optional(:literals) => tuple(),
          optional(:texts) => binary(),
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
  # instructions. A line instruction gives the line of the code after it
  # up to the next one, as an error there reports it; the compiler leaves
  # it out where the line stays the same, and before tail calls, which
  # report none: those have a line only right after a line instruction.
  # Tests and returns have no line of their own (see `with_line/1`).
  defp numbered(instructions, lines, first) do
    {list, _line, _pos, _fresh} =
      Enum.reduce(instructions, {[], first, 0, false}, fn
        {@line, [{0, 0}]}, {acc, _line, pos, _fresh} ->
          {acc, nil, pos, true}

        {@line, [{0, i}]}, {acc, _line, pos, _fresh} when i <= tuple_size(lines) ->
          line = elem(lines, i - 1)
          {acc, if(line == 0, do: nil, else: line), pos, true}

        {@line, _}, _acc ->
          throw(:malformed)

        {op, _} = instruction, {acc, line, pos, fresh} ->
          own = if op in @tail and not fresh, do: nil, else: line
          {[{pos, own, instruction} | acc], line, pos + 1, false}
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
    blocks = blocks(instructions) ++ failure(ctx, length(instructions))
    at = labels(blocks)
    raw = List.to_tuple(blocks)
    {regs, uses} = registers(blocks, at, ctx)

    blocks =
      blocks
      |> Enum.with_index()
      |> Enum.map(fn {b, i} -> describe(b, i, raw, at, Map.get(regs, i, %{}), ctx) end)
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
      incoming: incoming(blocks, real, resolved, entry),
      uses: uses,
      context: ctx
    }
    |> emit(instructions)
    |> truncate()
  end

  # The label that the function's clauses fail to (before its
  # `func_info`) is a block of its own at the end that raises
  # `function_clause`.
  defp failure(%{clause: clause}, pos) when is_integer(clause),
    do: [%{labels: [clause], instrs: [], failure: pos}]

  defp failure(_ctx, _pos), do: []

  # The block of each label of the function.
  defp labels(blocks) do
    for {b, i} <- Enum.with_index(blocks), label <- b.labels, into: %{}, do: {label, i}
  end

  defp target(at, label) do
    case Map.fetch(at, label) do
      {:ok, i} -> i
      :error -> throw(:malformed)
    end
  end

  # A block's nodes ({pos, line, node}), its ways out ({block or nil,
  # guard}), the decision it ends with, and the blocks of the handlers of
  # its `try` and `catch`.
  defp describe(%{failure: pos} = b, _i, _raw, _at, _regs, ctx) do
    node = %{"kind" => "throw", "error" => error_name("function_clause", ctx)}

    %{
      labels: b.labels,
      start: pos,
      last: pos,
      nodes: [{pos, nil, node}],
      exit: :stop,
      handlers: [],
      binary_test: false,
      succs: []
    }
  end

  defp describe(b, i, raw, at, regs, ctx) do
    next = if i + 1 < tuple_size(raw), do: i + 1, else: nil
    compiler? = compiler?(b, ctx)
    nodes = if compiler?, do: [], else: block_nodes(b, ctx)
    {last_pos, line, last} = List.last(b.instrs, {nil, nil, nil})
    {pos, _, _} = List.first(b.instrs, {nil, nil, nil})
    handlers = handlers(b, at)

    exit =
      cond do
        compiler? or stops?(b, nodes, ctx) -> :stop
        last == nil -> {:next, next}
        match?({@loop_rec, _}, last) -> receive_exit(last, line, next, raw, at)
        true -> exit(last, line, next, at, regs, ctx)
      end

    nodes =
      if match?({:receive, _, _, _}, exit),
        do: nodes ++ [{last_pos, line, %{"kind" => "receive"}}],
        else: nodes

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

  defp block_nodes(b, ctx),
    do: b.instrs |> Enum.flat_map(&node(&1, ctx)) |> no_clause(b, ctx) |> to_throw()

  defp stops?(b, nodes, ctx) do
    Enum.any?(nodes, fn {_, _, n} -> n["kind"] in ["return", "throw"] end) or
      Enum.any?(b.instrs, &throws?(&1, ctx))
  end

  # A block that only raises an error that the compiler adds when no
  # clause matches raises that error.
  defp no_clause([{pos, line, %{"kind" => "throw"}}] = nodes, b, ctx) do
    reason =
      Enum.find_value(b.instrs, fn {_, _, {_op, operands}} ->
        operands |> atoms_in() |> Enum.map(&atom(ctx, &1)) |> Enum.find(&(&1 in @no_clause))
      end)

    if reason,
      do: [{pos, line, %{"kind" => "throw", "error" => error_name(reason, ctx)}}],
      else: nodes
  end

  defp no_clause(nodes, _b, _ctx), do: nodes

  # Nothing after a throw runs.
  defp to_throw(nodes) do
    case Enum.find_index(nodes, fn {_, _, n} -> n["kind"] == "throw" end) do
      nil -> nodes
      i -> Enum.take(nodes, i + 1)
    end
  end

  defp error_name(reason, %{language: :erlang}), do: reason
  defp error_name(reason, _ctx), do: Map.get(@elixir_errors, reason, reason)

  # Elixir's way for `x.field` where `x` is no map (a call of a function
  # of the module `x`, `elixir_erl_pass:no_parens_remote/2`) is code the
  # compiler adds: the block leads nowhere.
  defp compiler?(b, ctx) do
    Enum.any?(b.instrs, fn
      {_, _, {op, [_arity, {0, i} | _]}} when op in @calls_ext ->
        imported(ctx, i) == {"elixir_erl_pass", "no_parens_remote", 2}

      _ ->
        false
    end)
  end

  # A `receive`: the way on with a message, and the way of its `after`,
  # after the `wait_timeout` that the way without a message leads to.
  defp receive_exit({@loop_rec, [{5, wait} | _]}, line, next, raw, at) do
    w = target(at, wait)

    timeout =
      case List.last(elem(raw, w).instrs) do
        {_, _, {@wait_timeout, [_loop, time]}} when w + 1 < tuple_size(raw) ->
          {w + 1, "after " <> (timeout_text(time) || "…")}

        _ ->
          nil
      end

    {:receive, line, next, timeout}
  end

  defp receive_exit(_instruction, _line, _next, _raw, _at), do: throw(:malformed)

  defp timeout_text({1, v}) when is_integer(v), do: Integer.to_string(v)
  defp timeout_text({0, v}) when is_integer(v), do: Integer.to_string(v)
  defp timeout_text(_time), do: nil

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

  defp exit({@wait_timeout, [{5, label} | _]}, line, next, at, _regs, _ctx),
    do: {:test, line, nil, next, target(at, label)}

  defp exit({op, [subject, {5, fail}, {:list, list}]}, line, _next, at, regs, ctx)
       when op in [@select_val, @select_tuple_arity] do
    cases =
      list
      |> pairs()
      |> Enum.map(fn {value, label} -> {case_text(op, value, ctx), target(at, label)} end)

    condition =
      case value(subject, regs, ctx) do
        {:named, text} -> {:subject, top(text)}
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

      {"erlang", "send", _arity} ->
        with_tail(op, [{pos, line, %{"kind" => "send"}}], [], pos, line)

      {module, name, arity} ->
        call = %{"kind" => "call", "call" => {:remote, module, name, arity}}
        with_tail(op, [{pos, line, call}], [], pos, line)
    end
  end

  defp node({pos, line, {op, [{0, i}]}}, ctx) when op == @make_fun2,
    do: [{pos, line, lambda(ctx, i)}]

  defp node({pos, line, {op, [{0, i} | _]}}, ctx) when op == @make_fun3,
    do: [{pos, line, lambda(ctx, i)}]

  defp node({pos, line, {@send, []}}, _ctx), do: [{pos, line, %{"kind" => "send"}}]

  defp node({pos, line, {op, _}}, ctx) when op in @implicit,
    do: [{pos, line, %{"kind" => "throw", "error" => error_name(@implicit_reasons[op], ctx)}}]

  defp node({pos, line, {@return, []}}, _ctx), do: [{pos, line, %{"kind" => "return"}}]

  defp node({pos, line, {op, [{0, arity} | operands]}}, ctx) when op in [@apply, @apply_last] do
    call =
      case List.last(operands) do
        {:function, i} when is_integer(i) ->
          [{pos, line, %{"kind" => "call", "call" => {:dynamic, atom(ctx, i), arity}}}]

        _ ->
          []
      end

    if op == @apply_last, do: call ++ [{pos, line, %{"kind" => "return"}}], else: call
  end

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

  defp ways(%{exit: {:receive, _, n, timeout}}),
    do: Enum.reject([n, timeout && elem(timeout, 0)], &is_nil/1)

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
        decision(b, line, condition, live([{t, "true"}, {f, "false"}], live?), ctx)

      {:select, line, condition, cases, f} ->
        decision(b, line, condition, select_ways(cases, f, live?), ctx)

      {:receive, _line, n, timeout} ->
        %{b | succs: unguarded(live([{n, "message"}, timeout], live?))}

      :stop ->
        b
    end
  end

  defp live(ways, live?), do: for({to, guard} <- ways, live?.(to), do: {to, guard})

  defp unguarded([{to, _guard}]), do: [{to, nil}]
  defp unguarded(ways), do: ways

  defp select_ways(cases, f, live?) do
    ways =
      cases
      |> Enum.filter(fn {_, to} -> live?.(to) end)
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      |> Enum.map(fn {to, values} -> {to, "case " <> Enum.join(values, ", ")} end)

    if live?.(f), do: [{f, "default"} | ways], else: ways
  end

  defp decision(b, line, condition, ways, _ctx) do
    case Enum.uniq_by(ways, &elem(&1, 0)) do
      [] ->
        b

      [{to, _}] ->
        %{b | succs: [{to, nil}]}

      _ ->
        node =
          case condition do
            {_, text} when byte_size(text) > @max_text * 4 -> %{"computed" => true}
            {:subject, text} -> long(text, %{"condition" => text})
            {:bare, text} -> long(text, %{"condition" => text, "bare" => true})
            nil -> %{"computed" => true}
          end

        node = Map.put(node, "kind", "decision")
        %{b | nodes: b.nodes ++ [{b.last, line, node}], succs: ways, exit: {:decision, ways}}
    end
  end

  defp long(text, node),
    do:
      if(String.length(text) > @max_text,
        do: %{"kind" => "decision", "computed" => true},
        else: node
      )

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

  # Two conditions on values join; a type test before a pattern of that
  # type is left out, also where the value is not named.
  defp both(%{"condition" => a} = x, %{"condition" => b} = y, ctx) do
    case both_text(a, b, x["bare"], y["bare"], ctx) do
      nil -> %{"kind" => "decision", "computed" => true}
      text -> long(text, Map.merge(x, %{"kind" => "decision", "condition" => text}))
    end
  end

  defp both(_a, _b, _ctx), do: %{"kind" => "decision", "computed" => true}

  defp both_text(a, b, nil, nil, ctx), do: joined(a, b, ctx)
  defp both_text(a, b, true, true, _ctx), do: if(pattern_of?(a, b), do: b)
  defp both_text(_a, _b, _bare_a, _bare_b, _ctx), do: nil

  defp pattern_of?(type, pattern) do
    {type, String.first(pattern)} in [{"is_tuple", "{"}, {"is_list", "["}, {"is_map", "%"}]
  end

  @patterns [{"is_tuple(", "match?({"}, {"is_list(", "match?(["}, {"is_map(", "match?(%{"}]

  defp joined(a, b, ctx) do
    if Enum.any?(@patterns, fn {t, p} ->
         String.starts_with?(a, t) and String.starts_with?(b, p)
       end),
       do: b,
       else: a <> conjunction(ctx) <> b
  end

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

    nodes = [{nil, nil, %{"kind" => "final"}} | nodes] |> Enum.reverse() |> with_flow(ctx)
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
       when line != nil and kind in ["call", "send", "throw"],
       do: node |> Map.delete("bare") |> Map.put("line", line)

  defp with_line({_pos, _line, node}), do: Map.delete(node, "bare")

  ## Data flow

  # The arguments of calls (`from`), the module of a call on a module
  # known only at run time (`on`) and what returns return (`value`), as
  # the values the registers prove, with the result of a call or an
  # anonymous function as the number of its node.
  defp with_flow(nodes, %{uses: uses, context: ctx}) do
    index =
      nodes
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn
        {{pos, _, %{"kind" => "call"}}, n}, acc when pos != nil -> Map.put_new(acc, pos, n)
        _, acc -> acc
      end)

    Enum.map(nodes, fn {pos, line, node} ->
      {pos, line, flow_node(node, Map.get(uses, pos), index, ctx)}
    end)
  end

  defp flow_node(%{"kind" => "call"} = node, %{from: from} = use, index, ctx)
       when not is_map_key(node, "lambda") do
    node =
      if from == [],
        do: node,
        else: Map.put(node, "from", Enum.map(from, &flow(&1, index, ctx, 0)))

    case Map.fetch(use, :on) do
      {:ok, on} -> Map.put(node, "on", flow(on, index, ctx, 0))
      :error -> node
    end
  end

  defp flow_node(%{"kind" => "return"} = node, %{returns: value}, index, ctx) do
    case flow(value, index, ctx, 0) do
      nil -> node
      v -> Map.put(node, "value", v)
    end
  end

  defp flow_node(node, _use, _index, _ctx), do: node

  # A value in the terms of the specification, or nil where it is not
  # known; values nested deeper than a few levels are not known either.
  defp flow(_value, _index, _ctx, depth) when depth > @max_flow_depth, do: nil
  defp flow({:arg, n}, _index, _ctx, _depth), do: %{"parameter" => n - 1}

  defp flow({:const, {:literal, i}}, _index, %{texts: _} = ctx, _depth) do
    case literal_term(i, ctx) do
      {:ok, term} -> term_value(term, ctx)
      :error -> %{"constant" => "…"}
    end
  end

  defp flow({:const, {:literal, i}}, _index, ctx, _depth),
    do: %{"constant" => literal_text(i, ctx) || "…"}

  defp flow({:const, {:string, offset, size}}, _index, %{texts: strings}, _depth)
       when offset + size <= byte_size(strings) and size <= @max_text_bytes,
       do: %{"text" => binary_part(strings, offset, size)}

  defp flow({:const, {:string, _, _}}, _index, _ctx, _depth), do: nil

  defp flow({:concat, values}, index, ctx, depth),
    do: %{"concat" => Enum.map(values, &flow(&1, index, ctx, depth + 1))}

  defp flow({:list, values}, index, ctx, depth),
    do: %{"list" => Enum.flat_map(values, &items(&1, index, ctx, depth + 1))}

  defp flow({:const, c}, _index, ctx, _depth), do: %{"constant" => constant(c, ctx) || "…"}

  defp flow({:tuple, values}, index, ctx, depth),
    do: %{"tuple" => Enum.map(values, &flow(&1, index, ctx, depth + 1))}

  defp flow({:call, _kind, _i, pos}, index, _ctx, _depth) do
    case Map.fetch(index, pos) do
      {:ok, n} -> %{"node" => n}
      :error -> nil
    end
  end

  defp flow({:field, v, i}, index, ctx, depth) do
    case flow(v, index, ctx, depth + 1) do
      nil -> nil
      of -> %{"field" => atom(ctx, i), "of" => of}
    end
  end

  defp flow({kind, v, _x}, index, ctx, depth) when kind in [:elem, :hd, :tl],
    do: flows(:computed, [v], index, ctx, depth)

  defp flow({:bif, _i, values}, index, ctx, depth),
    do: flows(:computed, values, index, ctx, depth)

  defp flow({kind, values}, index, ctx, depth) when kind in [:computed, :one_of],
    do: flows(kind, values, index, ctx, depth)

  defp flow(_value, _index, _ctx, _depth), do: nil

  # Values that are computed from others or one of others: sorted, and
  # not known past a few, or where one is not known. Constants alone
  # give no computed value.
  defp flows(kind, values, index, ctx, depth) do
    key = Atom.to_string(kind)

    values =
      values
      |> Enum.map(&flow(&1, index, ctx, depth + 1))
      |> Enum.flat_map(fn
        %{^key => inner} -> inner
        value -> [value]
      end)
      |> Enum.uniq()
      |> Enum.sort()

    cond do
      nil in values -> nil
      length(values) > @max_set -> nil
      kind == :computed and Enum.all?(values, &is_map_key(&1, "constant")) -> nil
      kind == :one_of and length(values) == 1 -> hd(values)
      true -> %{key => values}
    end
  end

  # A literal of atoms, integers, tuples and lists as the language writes
  # it, or nil: a string, a list of integers (which may be one) and any
  # other term have no text.
  defp literal_text(i, ctx) do
    literals = Map.get(ctx, :literals, {})

    with true <- i < tuple_size(literals),
         encoded = elem(literals, i),
         true <- byte_size(encoded) <= @max_text * 4,
         {:ok, term} <- SdmapBeam.Term.decode(encoded),
         text when is_binary(text) <- term_text(term, ctx),
         true <- String.length(text) <= @max_text do
      text
    else
      _ -> nil
    end
  end

  # The items of a list the code builds, with texts: those of a literal
  # list it builds onto.
  defp items({:rest, i}, _index, ctx, _depth) do
    case literal_term(i, ctx) do
      {:ok, [_ | _] = list} when length(list) <= @max_parts ->
        Enum.map(list, &term_value(&1, ctx))

      _ ->
        [nil]
    end
  end

  defp items(value, index, ctx, depth), do: [flow(value, index, ctx, depth)]

  # A literal, for an analyzer that asks for texts.
  defp literal_term(i, ctx) do
    literals = Map.get(ctx, :literals, {})

    with true <- i < tuple_size(literals),
         encoded = elem(literals, i),
         true <- byte_size(encoded) <= @max_text_bytes * 4,
         {:ok, term} <- SdmapBeam.Term.decode(encoded) do
      {:ok, term}
    else
      _ -> :error
    end
  end

  # A literal with texts: a text (a binary of valid UTF-8, or an Erlang
  # string of printable characters), a list with a text in it, or a
  # constant.
  defp term_value(term, ctx) do
    case string(term) do
      {:ok, text} when byte_size(text) <= @max_text_bytes ->
        %{"text" => text}

      {:ok, _text} ->
        nil

      :error when is_list(term) and length(term) <= @max_parts ->
        if Enum.any?(term, &match?({:ok, _}, string(&1))),
          do: %{"list" => Enum.map(term, &term_value(&1, ctx))},
          else: constant_value(term, ctx)

      :error ->
        constant_value(term, ctx)
    end
  end

  defp constant_value(term, ctx) do
    case term_text(term, ctx) do
      text when is_binary(text) and byte_size(text) <= @max_text * 4 -> %{"constant" => text}
      _ -> %{"constant" => "…"}
    end
  end

  defp string(text) when is_binary(text), do: SdmapBeam.Term.text(text)

  defp string([_ | _] = chars) do
    if Enum.all?(chars, &(is_integer(&1) and (&1 in 32..126 or &1 >= 160))),
      do: SdmapBeam.Term.text(chars),
      else: :error
  end

  defp string(_term), do: :error

  defp term_text({:atom, name}, ctx), do: atom_text(name, ctx)
  defp term_text(n, _ctx) when is_integer(n), do: Integer.to_string(n)
  defp term_text({:tuple, items}, ctx), do: terms_text("{", items, "}", ctx)

  defp term_text(items, ctx) when is_list(items),
    do: if(Enum.any?(items, &is_integer/1), do: nil, else: terms_text("[", items, "]", ctx))

  defp term_text(_term, _ctx), do: nil

  defp terms_text(open, items, close, ctx) do
    texts = Enum.map(items, &term_text(&1, ctx))
    if nil in texts, do: nil, else: open <> Enum.join(texts, ", ") <> close
  end

  # After truncation, a value that names a node left out is not known.
  defp cut_flow(node) do
    node
    |> Map.new(fn
      {k, v} when k in ["on", "value"] -> {k, cut(v)}
      {"from", vs} -> {"from", Enum.map(vs, &cut/1)}
      kv -> kv
    end)
    |> Map.reject(fn {k, v} -> k == "value" and v == nil end)
  end

  defp cut(value), do: if(beyond?(value), do: nil, else: value)

  defp beyond?(%{"node" => n}), do: n >= @max_nodes
  defp beyond?(%{"of" => of}), do: beyond?(of)
  defp beyond?(%{"computed" => vs}), do: Enum.any?(vs, &beyond?/1)
  defp beyond?(%{"one_of" => vs}), do: Enum.any?(vs, &beyond?/1)
  defp beyond?(%{"tuple" => vs}), do: Enum.any?(vs, &beyond?/1)
  defp beyond?(%{"concat" => vs}), do: Enum.any?(vs, &beyond?/1)
  defp beyond?(%{"list" => vs}), do: Enum.any?(vs, &beyond?/1)
  defp beyond?(_value), do: false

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
      "nodes" => nodes |> Enum.take(@max_nodes) |> Enum.map(&cut_flow/1),
      "edges" => Enum.filter(edges, &(kept?.(&1["from"]) and kept?.(&1["to"]))),
      "regions" =>
        for r <- regions, kept?.(r["handler"]) do
          %{r | "nodes" => Enum.filter(r["nodes"], kept?)}
        end,
      "truncated" => true
    }
  end

  ## Values in registers

  # For each block, what the registers hold before its last instruction:
  # an argument of the function as it came in (`{:arg, n}`), the message
  # of a `receive`, a constant (`{:const, operand}`), the result of the
  # call or anonymous function at a place (`{:call, kind, i, pos}`), a
  # value the code computes from others, or where ways meet, one of the
  # values they bring (`{:one_of, values}`). Ways back (loops) are
  # followed until nothing changes; the handlers of exceptions know
  # nothing. With it, the uses of the calls and returns by their place
  # (see `use/3`).
  defp registers(blocks, at, ctx) do
    raw = List.to_tuple(blocks)
    args = for i <- 0..(ctx.arity - 1)//1, into: %{}, do: {{:x, i}, {:arg, i + 1}}
    handlers = MapSet.new(handlers_of(blocks, at))
    settle_registers(raw, at, ctx, args, handlers, %{}, 0)
  end

  defp settle_registers(raw, at, ctx, args, handlers, back, round) do
    {befores, back_outs, uses} = register_pass(raw, at, ctx, args, handlers, back)
    next = Map.merge(back_outs, back, fn _t, new, old -> join(new, old) end)

    cond do
      next == back ->
        {befores, uses}

      round < 20 ->
        settle_registers(raw, at, ctx, args, handlers, next, round + 1)

      true ->
        unknown = Map.new(next, fn {t, _} -> {t, %{}} end)
        {befores, _outs, uses} = register_pass(raw, at, ctx, args, handlers, unknown)
        {befores, uses}
    end
  end

  # One pass in the order of the blocks: the state of each block before
  # its last instruction, and the states that ways back carry.
  defp register_pass(raw, at, ctx, args, handlers, back) do
    count = tuple_size(raw)

    0..(count - 1)//1
    |> Enum.reduce({%{}, %{}, %{}, %{}}, fn i, {ins, befores, outs, uses} ->
      b = elem(raw, i)

      state =
        cond do
          MapSet.member?(handlers, i) -> %{}
          i == 0 -> back_in(args, back, i)
          Map.has_key?(ins, i) -> back_in(ins[i], back, i)
          Map.has_key?(back, i) -> back[i]
          true -> nil
        end

      if state == nil,
        do: {ins, befores, outs, uses},
        else: register_block(b, i, state, {ins, befores, outs, uses}, count, at, ctx)
    end)
    |> then(fn {_ins, befores, outs, uses} -> {befores, outs, uses} end)
  end

  defp register_block(b, i, state, {ins, befores, outs, uses}, count, at, ctx) do
    {init, last} = Enum.split(b.instrs, -1)
    {before, uses} = Enum.reduce(init, {state, uses}, &step(&1, &2, ctx))
    {out, uses} = Enum.reduce(last, {before, uses}, &step(&1, &2, ctx))

    {ins, outs} =
      for t <- raw_ways(b, i, count, at, ctx), reduce: {ins, outs} do
        {ins, outs} when t > i -> {Map.update(ins, t, out, &join(&1, out)), outs}
        {ins, outs} -> {ins, Map.update(outs, t, out, &join(&1, out))}
      end

    {ins, Map.put(befores, i, before), outs, uses}
  end

  defp step({pos, _line, instr}, {regs, uses}, ctx) do
    uses =
      case use(instr, pos, regs) do
        nil -> uses
        use -> Map.put(uses, pos, use)
      end

    {transfer(instr, pos, regs, ctx), uses}
  end

  # What a call is given (`from`: the arguments in x0, x1, …; `on`: the
  # module of an `apply`, after them), and what a return or a tail call
  # returns (`returns`).
  defp use({op, [{0, arity}, target | _]}, pos, regs)
       when (op in @calls or op in @calls_ext) and arity <= 255 do
    use = %{from: arguments(regs, arity)}
    if op in @tail, do: Map.put(use, :returns, result(target, pos)), else: use
  end

  defp use({op, [{0, arity} | _]}, pos, regs) when op in [@apply, @apply_last] and arity <= 255 do
    use = %{from: arguments(regs, arity), on: Map.get(regs, {:x, arity})}
    if op == @apply_last, do: Map.put(use, :returns, {:call, :apply, nil, pos}), else: use
  end

  defp use({@return, []}, _pos, regs), do: %{returns: Map.get(regs, {:x, 0})}
  defp use(_instruction, _pos, _regs), do: nil

  defp arguments(regs, arity), do: for(n <- 0..(arity - 1)//1, do: Map.get(regs, {:x, n}))

  defp result({5, label}, pos), do: {:call, :label, label, pos}
  defp result({0, i}, pos), do: {:call, :import, i, pos}
  defp result(_target, _pos), do: nil

  # The state at the head of a loop: the way in joined with the ways back.
  defp back_in(state, back, i), do: join(state, Map.get(back, i))

  defp handlers_of(blocks, at), do: Enum.flat_map(blocks, &handlers(&1, at))

  # Where ways meet, a register keeps a value only if every way brings
  # one: the same, or one of a few by the way taken.
  defp join(a, nil), do: a

  defp join(a, b) do
    for {k, v} <- a,
        w = Map.get(b, k),
        w != nil,
        value = either(v, w),
        value != nil,
        into: %{},
        do: {k, value}
  end

  defp either(v, v), do: v
  defp either(v, w), do: bounded(:one_of, members(v, :one_of) ++ members(w, :one_of))

  defp members({kind, values}, kind) when is_list(values), do: values
  defp members(value, _kind), do: [value]

  defp bounded(kind, values) do
    values = values |> Enum.uniq() |> Enum.sort()

    cond do
      nil in values -> nil
      length(values) > @max_set -> nil
      true -> {kind, values}
    end
  end

  defp raw_ways(%{failure: _}, _i, _count, _at, _ctx), do: []

  defp raw_ways(b, i, count, at, ctx) do
    cond do
      compiler?(b, ctx) -> []
      b.instrs == [] -> if i + 1 < count, do: [i + 1], else: []
      true -> b.instrs |> List.last() |> elem(2) |> raw_targets(i, count, at)
    end
    |> Enum.reject(&is_nil/1)
  end

  defp raw_targets({op, [{5, l}]}, _i, _count, at) when op in [@jump, @loop_rec_end, @wait],
    do: [Map.get(at, l)]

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
    for {5, l} <- operands, t = Map.get(at, l), do: t
  end

  # The results of calls and anonymous functions name their place.
  defp transfer({op, [_arity, target | _] = operands}, pos, regs, _ctx) when op in [4, 7],
    do: regs |> y_only() |> forget(operands) |> put({:x, 0}, result(target, pos))

  defp transfer({@apply, _}, pos, regs, _ctx),
    do: regs |> y_only() |> put({:x, 0}, {:call, :apply, nil, pos})

  defp transfer({@make_fun2, [{0, i}]}, pos, regs, _ctx),
    do: regs |> y_only() |> put({:x, 0}, {:call, :fun, i, pos})

  defp transfer({@make_fun3, [{0, i}, dst | _]}, pos, regs, _ctx),
    do: put(regs, register(dst), {:call, :fun, i, pos})

  defp transfer(instruction, _pos, regs, ctx), do: transfer(instruction, regs, ctx)

  defp transfer({@move, [src, dst]}, regs, _ctx), do: put(regs, register(dst), held(src, regs))

  defp transfer({@swap, [a, b]}, regs, _ctx) do
    {x, y} = {held(a, regs), held(b, regs)}
    regs |> forget([a, b]) |> put(register(a), y) |> put(register(b), x)
  end

  # Terms the code builds: what they are built from; with texts, a list
  # of known length with its items in order.
  defp transfer({@put_list, [head, tail, dst]}, regs, %{texts: _}) do
    value =
      case {held(head, regs), held(tail, regs)} do
        {h, {:const, {2, 0}}} -> {:list, [h]}
        {h, {:const, {:literal, i}}} -> {:list, [h, {:rest, i}]}
        {h, {:list, items}} when length(items) < @max_parts -> {:list, [h | items]}
        _ -> built([head, tail], regs)
      end

    put(regs, register(dst), value)
  end

  defp transfer({@put_list, [head, tail, dst]}, regs, _ctx),
    do: put(regs, register(dst), built([head, tail], regs))

  defp transfer({@put_tuple2, [dst, {:list, elements}]}, regs, _ctx) do
    tuple = if length(elements) <= @max_set, do: {:tuple, Enum.map(elements, &held(&1, regs))}
    put(regs, register(dst), tuple)
  end

  defp transfer({op, [_fail, src, dst, _live, {:list, pairs}]}, regs, _ctx)
       when op in [@put_map_assoc, @put_map_exact] do
    values = pairs |> Enum.drop(1) |> Enum.take_every(2)
    base = if register(src), do: [src], else: []
    regs |> forget([dst]) |> put(register(dst), built(base ++ values, regs))
  end

  defp transfer(
         {@bs_create_bin, [_fail, _alloc, _live, _unit, dst, {:list, segments}]},
         regs,
         %{texts: _} = ctx
       ) do
    parts =
      for [{2, type}, _seg, _unit, _flags, src, size] <- Enum.chunk_every(segments, 6),
          do: segment(atom(ctx, type), src, size, regs)

    value = if length(parts) <= @max_parts, do: {:concat, parts}
    regs |> forget([dst]) |> put(register(dst), value)
  end

  defp transfer(
         {@bs_create_bin, [_fail, _alloc, _live, _unit, dst, {:list, segments}]},
         regs,
         ctx
       ) do
    parts =
      for [{2, type}, _seg, _unit, _flags, src, _size] <- Enum.chunk_every(segments, 6),
          atom(ctx, type) != "string",
          do: src

    regs |> forget([dst]) |> put(register(dst), built(parts, regs))
  end

  defp transfer({@get_tuple_element, [src, {_, n}, dst]}, regs, _ctx) when is_integer(n),
    do: put(regs, register(dst), derived(:elem, src, n, regs))

  defp transfer({@get_list, [src, head, tail]}, regs, _ctx) do
    regs
    |> put(register(head), derived(:hd, src, nil, regs))
    |> put(register(tail), derived(:tl, src, nil, regs))
  end

  defp transfer({@get_hd, [src, dst]}, regs, _ctx),
    do: put(regs, register(dst), derived(:hd, src, nil, regs))

  defp transfer({@get_tl, [src, dst]}, regs, _ctx),
    do: put(regs, register(dst), derived(:tl, src, nil, regs))

  defp transfer({@get_map_elements, [_fail, src, {:list, list}]}, regs, _ctx) do
    list
    |> Enum.chunk_every(2)
    |> Enum.reduce(regs, fn
      [{2, i}, dst], acc when i > 0 -> put(acc, register(dst), derived(:field, src, i, regs))
      [_key, dst], acc -> put(acc, register(dst), nil)
      _, acc -> acc
    end)
  end

  defp transfer({op, _}, regs, _ctx)
       when op in @tests or op in [@select_val, @select_tuple_arity],
       do: regs

  # `trim n`: the first n y registers go, the others move down.
  defp transfer({@trim, [{0, n} | _]}, regs, _ctx) do
    for {{kind, i} = reg, v} <- regs, kind == :x or i >= n, into: %{} do
      if kind == :y, do: {{:y, i - n}, v}, else: {reg, v}
    end
  end

  defp transfer({@loop_rec, _}, regs, _ctx), do: Map.put(regs, {:x, 0}, :message)

  defp transfer({op, _}, regs, _ctx) when op in [@wait, @wait_timeout, @timeout],
    do: y_only(regs)

  defp transfer({op, operands}, regs, _ctx) when op in @x_clobbering,
    do: regs |> y_only() |> forget(operands)

  defp transfer({@bif0, [{0, i}, dst]}, regs, _ctx),
    do: put(regs, register(dst), {:bif, i, []})

  defp transfer({op, [_fail, {0, i} | rest]}, regs, _ctx) when op in @bifs,
    do: bif(regs, i, rest)

  defp transfer({op, [_fail, _live, {0, i} | rest]}, regs, _ctx) when op in @gc_bifs,
    do: bif(regs, i, rest)

  defp transfer({_op, operands}, regs, _ctx), do: forget(regs, operands)

  # A part of a binary the code builds, with texts: a part of the string
  # table, or the value of a register (nil if not known).
  defp segment("string", {_, offset}, {_, size}, _regs)
       when is_integer(offset) and is_integer(size),
       do: {:const, {:string, offset, size}}

  defp segment(type, src, _size, regs) when type in ["binary", "append", "private_append"],
    do: held(src, regs)

  defp segment(_type, _src, _size, _regs), do: nil

  defp y_only(regs), do: Map.filter(regs, fn {{kind, _}, _} -> kind == :y end)

  # A term built from the values of operands, or nil if one is unknown.
  defp built(operands, regs) do
    values = Enum.map(operands, &held(&1, regs))

    if nil in values,
      do: nil,
      else: bounded(:computed, Enum.flat_map(values, &members(&1, :computed)))
  end

  defp bif(_regs, _i, []), do: throw(:malformed)

  defp bif(regs, i, rest) do
    {args, [dst]} = Enum.split(rest, -1)
    values = Enum.map(args, &held(&1, regs))
    value = if nil in values, do: nil, else: {:bif, i, values}
    regs |> forget([dst]) |> put(register(dst), value)
  end

  # A value: `{:arg, n}`, `:message`, `{:const, operand}`, or a value
  # the code computes from others, at most a few levels deep.
  defp put(regs, nil, _value), do: regs
  defp put(regs, reg, nil), do: Map.delete(regs, reg)

  defp put(regs, reg, value) do
    if depth(value, 0) <= @max_depth, do: Map.put(regs, reg, value), else: Map.delete(regs, reg)
  end

  defp depth(_value, d) when d > @max_depth, do: d
  defp depth({:elem, v, _}, d), do: depth(v, d + 1)
  defp depth({:hd, v, _}, d), do: depth(v, d + 1)
  defp depth({:tl, v, _}, d), do: depth(v, d + 1)
  defp depth({:field, v, _}, d), do: depth(v, d + 1)
  defp depth({:bif, _, vs}, d), do: vs |> Enum.map(&depth(&1, d + 1)) |> Enum.max(fn -> d end)

  defp depth({kind, vs}, d) when kind in [:computed, :tuple, :concat, :list],
    do: vs |> Enum.map(&depth(&1, d + 1)) |> Enum.max(fn -> d end)

  defp depth({:one_of, vs}, d), do: vs |> Enum.map(&depth(&1, d)) |> Enum.max(fn -> d end)
  defp depth(_value, d), do: d

  defp derived(kind, src, x, regs) do
    case held(src, regs) do
      nil -> nil
      {:const, _} -> nil
      v -> {kind, v, x}
    end
  end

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

  # What an operand holds, for a register to keep.
  defp held(operand, regs) do
    case register(operand) do
      nil -> if constant_operand?(operand), do: {:const, operand}
      reg -> Map.get(regs, reg)
    end
  end

  defp constant_operand?({2, i}) when is_integer(i), do: true
  defp constant_operand?({1, _v}), do: true
  defp constant_operand?({:literal, i}) when is_integer(i), do: true
  defp constant_operand?(_operand), do: false

  ## Values as text

  # A value as the language writes it, or nil; `(…)` around an operator
  # and its operands.
  defp render({:arg, n}, ctx), do: argument(n, ctx)
  defp render(:message, %{language: :erlang}), do: "Message"
  defp render(:message, _ctx), do: "message"
  defp render({:const, operand}, ctx), do: constant(operand, ctx)

  defp render({:call, :label, label, _pos}, ctx) do
    case Map.get(ctx.labels, label) do
      {name, arity} -> call_text(nil, name, arity, ctx)
      _ -> nil
    end
  end

  defp render({:call, :import, i, _pos}, ctx) do
    {module, name, arity} = imported(ctx, i)
    call_text(module, name, arity, ctx)
  end

  defp render({kind, v, x}, ctx) when kind in [:elem, :hd, :tl, :field] do
    case render(v, ctx) do
      nil -> nil
      text -> part_text(kind, text, x, ctx)
    end
  end

  # Where ways bring different values, the text they agree on.
  defp render({:one_of, values}, ctx) do
    case values |> Enum.map(&render(&1, ctx)) |> Enum.uniq() do
      [text] -> text
      _ -> nil
    end
  end

  defp render({:bif, i, values}, ctx) do
    texts = Enum.map(values, &render(&1, ctx))

    case imported(ctx, i) do
      {"erlang", name, _arity} -> if nil in texts, do: nil, else: bif_text(name, texts, ctx)
      _ -> nil
    end
  end

  defp render(_value, _ctx), do: nil

  defp part_text(:elem, text, n, %{language: :erlang}), do: "element(#{n + 1}, #{top(text)})"
  defp part_text(:elem, text, n, _ctx), do: "elem(#{top(text)}, #{n})"
  defp part_text(kind, text, _x, _ctx) when kind in [:hd, :tl], do: "#{kind}(#{top(text)})"

  defp part_text(:field, text, i, ctx) do
    key = atom(ctx, i)

    cond do
      ctx.language == :erlang -> "maps:get(#{atom_text(key, ctx)}, #{top(text)})"
      identifier?(key, false) -> "#{text}.#{key}"
      true -> "#{text}[#{atom_text(key, ctx)}]"
    end
  end

  # A call as its result: `MapServer.status(…)`, `map_server:status(…)`.
  defp call_text(module, name, arity, ctx) do
    args = if arity == 0, do: "()", else: "(…)"

    cond do
      ctx.language == :erlang and module == nil -> atom_text(name, ctx) <> args
      ctx.language == :erlang -> atom_text(module, ctx) <> ":" <> atom_text(name, ctx) <> args
      not identifier?(name, false) -> nil
      module == nil -> name <> args
      true -> module_text(module, ctx) <> "." <> name <> args
    end
  end

  # A module as Elixir code names it: the last part of an alias.
  defp module_text(module, ctx) do
    case atom_text(module, ctx) do
      ":" <> _ = erlang -> erlang
      alias -> alias |> String.split(".") |> List.last()
    end
  end

  @infix %{
    "+" => "+",
    "-" => "-",
    "*" => "*",
    "/" => "/",
    ">" => ">",
    "<" => "<",
    ">=" => ">=",
    "=<" => "<=",
    "==" => "==",
    "/=" => "!=",
    "=:=" => "===",
    "=/=" => "!==",
    "and" => "and",
    "or" => "or"
  }

  @guard_functions ~w(abs bit_size byte_size hd is_atom is_binary is_bitstring is_boolean is_float
                      is_function is_integer is_list is_map is_number is_pid is_port is_reference
                      is_tuple length map_size node round self tl trunc tuple_size div rem not)

  # A built-in function of the module erlang as the language writes it.
  defp bif_text(name, [a, b], %{language: :erlang})
       when is_map_key(@infix, name) or name in ~w(div rem),
       do: "(#{a} #{name} #{b})"

  defp bif_text(name, [a, b], _ctx) when is_map_key(@infix, name),
    do: "(#{a} #{@infix[name]} #{b})"

  defp bif_text("-", [a], _ctx), do: "(-#{a})"
  defp bif_text("not", [a], _ctx), do: "(not #{a})"

  defp bif_text("element", [n, t], %{language: :elixir}) do
    case Integer.parse(n) do
      {i, ""} when i >= 1 -> "elem(#{top(t)}, #{i - 1})"
      _ -> nil
    end
  end

  defp bif_text("map_get", [k, m], %{language: :elixir}),
    do: "Map.fetch!(#{top(m)}, #{top(k)})"

  defp bif_text("is_map_key", [k, m], %{language: :elixir}),
    do: "is_map_key(#{top(m)}, #{top(k)})"

  defp bif_text(name, args, _ctx)
       when name in @guard_functions or name in ~w(element is_map_key map_get),
       do: name <> "(" <> Enum.map_join(args, ", ", &top/1) <> ")"

  defp bif_text(_name, _args, _ctx), do: nil

  # A text without the parentheses around all of it.
  defp top("(" <> rest = text) do
    inner = String.slice(rest, 0..-2//1)

    if String.ends_with?(text, ")") and balanced?(inner), do: inner, else: text
  end

  defp top(text), do: text

  defp balanced?(text) do
    text
    |> String.graphemes()
    |> Enum.reduce_while(0, fn
      "(", d -> {:cont, d + 1}
      ")", 0 -> {:halt, -1}
      ")", d -> {:cont, d - 1}
      _, d -> {:cont, d}
    end)
    |> Kernel.==(0)
  end

  ## Conditions

  # A value of an operand: named (an argument, the message, a value the
  # code computes: `{:named, text}`), a constant (`{:constant, text}`) or
  # not known.
  defp value(operand, regs, ctx) do
    case held(operand, regs) do
      nil ->
        :unknown

      {:const, c} ->
        case constant(c, ctx) do
          nil -> :unknown
          text -> {:constant, text}
        end

      v ->
        v |> render(ctx) |> named()
    end
  end

  defp named(nil), do: :unknown
  defp named(text), do: if(String.length(text) <= @max_text, do: {:named, text}, else: :unknown)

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
    if erlang_atom?(name) and name not in reserved(),
      do: name,
      else: "'" <> escape(name, "'") <> "'"
  end

  def atom_text(name, _ctx) do
    cond do
      name in ["nil", "true", "false"] ->
        name

      String.starts_with?(name, "Elixir.") and alias?(name) ->
        String.trim_leading(name, "Elixir.")

      identifier?(name, true) ->
        ":" <> name

      true ->
        ":\"" <> escape(name, "\"") <> "\""
    end
  end

  defp alias?("Elixir." <> rest),
    do:
      rest |> String.split(".") |> Enum.all?(&match?(<<c, _::binary>> when c in ?A..?Z, &1)) and
        rest |> String.split(".") |> Enum.all?(&word?(&1, false))

  defp alias?(_name), do: false

  # Names without regular expressions, which Elixir compiles at each use.
  defp identifier?(<<c, rest::binary>>, at?) when c in ?a..?z or c == ?_ do
    case :binary.last(<<c, rest::binary>>) do
      e when e in [??, ?!] -> word?(binary_part(rest, 0, max(byte_size(rest) - 1, 0)), at?)
      _ -> word?(rest, at?)
    end
  end

  defp identifier?(_name, _at?), do: false

  defp erlang_atom?(<<c, rest::binary>>) when c in ?a..?z, do: word?(rest, true)
  defp erlang_atom?(_name), do: false

  defp word?(<<>>, _at?), do: true

  defp word?(<<c, rest::binary>>, at?)
       when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c == ?_ or (at? and c == ?@),
       do: word?(rest, at?)

  defp word?(_text, _at?), do: false

  defp escape(name, quote) do
    name
    |> String.replace("\\", "\\\\")
    |> String.replace(quote, "\\" <> quote)
    |> String.codepoints()
    |> Enum.map_join(&if(String.printable?(&1), do: &1, else: "?"))
  end

  defp reserved,
    do:
      ~w(after and andalso band begin bnot bor bsl bsr bxor case catch cond div else end fun if let maybe not of or orelse receive rem try when xor)

  # The condition of a test: `{:subject, text}` where it names the value
  # it tests, `{:bare, text}` where it does not, or nil if it is computed.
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
      {:named, text} -> {:subject, "is_function(#{top(text)}, #{n})"}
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

  defp compare(op, :unknown, {:constant, b}, ctx),
    do: {:bare, "#{operator(op, ctx)} #{b}"}

  defp compare(op, {:constant, a}, :unknown, ctx),
    do: {:bare, "#{operator(flip(op), ctx)} #{a}"}

  # A test whether a comparison or another test is true is that test.
  defp compare(op, {:named, "(" <> _ = a}, {:constant, "true"}, _ctx) when op in [41, 43],
    do: {:subject, top(a)}

  defp compare(op, {:named, "(" <> _ = a}, {:constant, "true"}, _ctx) when op in [42, 44],
    do: {:subject, "not " <> a}

  defp compare(op, {:named, a}, {kind, b}, ctx) when kind in [:named, :constant],
    do: {:subject, "#{a} #{operator(op, ctx)} #{b}"}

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

  defp type_test(name, {:named, text}), do: {:subject, "#{name}(#{top(text)})"}
  defp type_test(name, :unknown), do: {:bare, name}
  defp type_test(_name, _value), do: nil

  defp pattern(p, {:named, text}, %{language: :erlang}), do: {:subject, "#{p} = #{top(text)}"}
  defp pattern(p, {:named, text}, _ctx), do: {:subject, "match?(#{p}, #{top(text)})"}
  defp pattern(p, :unknown, _ctx), do: {:bare, p}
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
    if Enum.all?(names, &identifier?(&1, true)),
      do: "%{" <> Enum.map_join(names, ", ", &"#{&1}: _") <> "}",
      else: "%{" <> Enum.map_join(names, ", ", &"#{atom_text(&1, ctx)} => _") <> "}"
  end
end
