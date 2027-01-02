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
        `"lambda": true` and `"kept": true` for the creation of an
        anonymous function, since the function that creates it only hands
        it on; a call whose module is known only at run time is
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
        call) is a call and a return. A return has the `"text"` of what
        it returns where a condition could write it (`:ok`, `read(…)`,
        `arg1.color == "always"`, `div(arg1 + arg2, 2)`).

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
  for `x.field` where `x` is no map (`elixir_erl_pass:no_parens_remote/2`,
  or the same code in place before Elixir 1.17)
  is left out.

  A BEAM file has no names of variables. A condition is written in the
  notation of the module's language where a value is compared with a
  constant or another value, or tested for a type or a pattern. Constants
  are written as the language writes them, strings included (`"always"`,
  `%{a: 1}`, `1.5`, Erlang `<<"always">>`); a pattern is a tuple, a list,
  a map with keys of any constants (`%{"kind" => _}`) or the bytes at the
  start of a binary (`"--" <> _`, `<<_, "-", _::binary>>`, Erlang
  `<<"--", _/binary>>`). It names the value where the code shows where it
  comes from: an argument of the function as it came in (by its name from
  the source code, or else `arg1`, Erlang `Arg1`), the message of a `receive` (`message`), the result of a call
  (`MapServer.status(arg1)`), a part of a named value (`arg1.id`,
  `arg1["kind"]`, `elem(arg1, 0)`, `hd(arg1)`) or a built-in operation on
  named values (`arg2 * 60`), followed through loops; otherwise without it
  (`== :ok`, `is_map`, `{:ok, _}`). Tests in a row keep the parts that
  have a text and write `…` for the others (`match?({:ok, _}, arg1) and
  …`). Any other condition is `computed`. A condition has at most #{200}
  characters; a longer one is cut and ends in `…`.

  Calls have `"from"`, what each argument is, a call on a module known
  only at run time `"on"`, its module, and returns `"value"`, what they
  return, as the values that the registers hold there: an argument of the
  function (`%{"parameter" => 0}`), the result of a call or anonymous
  function (`%{"node" => 3}`), a constant as a condition writes it
  (`%{"constant" => ":ok"}`, `"\"always\""`, `"[1, 2]"`, `"…"` for a
  literal too large to read), a field (`%{"field" => "id", "of" => …}`), a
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

  @max_nodes 500
  @max_text 200
  @max_pattern 8
  @max_depth 6
  @max_set 6
  @max_flow_depth 4
  @max_nested 3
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
  @timeout 22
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
  @bs_start_match3 166
  @bs_start_match4 170
  @bs_match 182
  @bs_match_string 132
  @bs_get_position 167
  @bs_set_position 168
  @bs_get_integer2 117
  @bs_get_binary2 119
  @bs_skip_bits2 120
  @bs_test_tail2 121
  @swap 169
  @build_stacktrace 160
  @is_any_native_record 186
  @is_native_record 187
  @get_record_elements 188
  @put_record 189
  @is_record_accessible 190
  @get_record_field 191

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
           Enum.to_list(45..58) ++
           [77, 114, 115, 129, 156, 157, 159] ++
           [@is_any_native_record, @is_native_record, @is_record_accessible]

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
    156 => "is_map",
    @is_any_native_record => "is_record"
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
  (see the module's documentation), and the names of the parameters as far
  as the source code gives them. `given` and
  `nested` are its own: the uses of the calls, and how many calls the text
  of one stands in.
  """
  @type context :: %{
          optional(:literals) => tuple(),
          optional(:strings) => binary(),
          optional(:texts) => binary(),
          optional(:names) => tuple(),
          optional(:given) => map(),
          optional(:nested) => non_neg_integer(),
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
    ctx = Map.merge(ctx, %{given: uses, nested: 0})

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
    compiler? = compiler?(b, i, raw, at, ctx)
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
  # compiler adds: the block leads nowhere. Before Elixir 1.17, the code is
  # in place: if `x` is an atom other than `nil`, `true` and `false`, it
  # applies the function of that module, else it raises `{:badkey, _, x}`.
  defp compiler?(b, i, raw, at, ctx) do
    Enum.any?(b.instrs, fn
      {_, _, {op, [_arity, {0, i} | _]}} when op in @calls_ext ->
        imported(ctx, i) == {"elixir_erl_pass", "no_parens_remote", 2}

      {_, _, {48, [{5, error}, x]}} when i + 2 < tuple_size(raw) and ctx.language == :elixir ->
        no_parens?(elem(raw, i + 1).instrs, register(x), error, ctx) and
          error |> then(&elem(raw, target(at, &1)).instrs) |> badkey?(ctx)

      _ ->
        false
    end)
  end

  defp no_parens?([{_, _, {@select_val, [y, _apply, {:list, list}]}}], x, error, ctx) do
    atoms = for [{2, a}, {5, ^error}] when a > 0 <- Enum.chunk_every(list, 2), do: atom(ctx, a)
    register(y) == x and length(list) == 6 and Enum.sort(atoms) == ["false", "nil", "true"]
  end

  defp no_parens?(_instrs, _x, _error, _ctx), do: false

  defp badkey?(instrs, ctx) do
    Enum.any?(instrs, fn {_, _, {_op, operands}} ->
      Enum.any?(atoms_in(operands), &(atom(ctx, &1) == "badkey"))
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

  # A switch on a part of a binary tests the binary: its cases are
  # patterns, such as `"/" <> _`.
  defp exit({op, [subject, {5, fail}, {:list, list}]}, line, _next, at, regs, ctx)
       when op in [@select_val, @select_tuple_arity] do
    {case_text, named} = select(op, subject, regs, ctx)

    cases =
      list
      |> pairs()
      |> Enum.map(fn {value, label} -> {case_text.(value), target(at, label)} end)

    condition =
      case named do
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

  # How a switch writes its cases, and the value it tests.
  defp select(@select_val, subject, regs, ctx) do
    case held(subject, regs) do
      {:segment, src, before, bits} ->
        named = if src, do: named(src, ctx), else: :unknown
        {&(segment_case(before, &1, bits, ctx) || "…"), named}

      _ ->
        {&case_text(@select_val, &1, ctx), value(subject, regs, ctx)}
    end
  end

  defp select(op, subject, regs, ctx), do: {&case_text(op, &1, ctx), value(subject, regs, ctx)}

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

    %{
      "kind" => "call",
      "call" => local(ctx, elem(ctx.funs, i), :fun),
      "lambda" => true,
      "kept" => true
    }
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
            {:subject, text} -> %{"condition" => shorten(text)}
            {:bare, text} -> %{"condition" => shorten(text), "bare" => true}
            nil -> %{"computed" => true}
          end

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

  # Two conditions on values join; a type test before a pattern of that
  # type is left out, also where the value is not named. A part without a
  # name or computed is `…` beside a part with a name; only two such parts
  # are computed together.
  defp both(x, y, ctx) do
    case {part(x), part(y)} do
      {{:subject, a}, {:subject, b}} -> joined_node(joined(a, b, ctx), nil)
      {{:bare, a}, {:bare, b}} -> if pattern_of?(a, b), do: joined_node(b, true), else: computed()
      {{:subject, a}, _} -> joined_node(a <> conjunction(ctx) <> "…", nil)
      {_, {:subject, b}} -> joined_node("…" <> conjunction(ctx) <> b, nil)
      _ -> computed()
    end
  end

  defp part(%{"condition" => c, "bare" => true}), do: {:bare, c}
  defp part(%{"condition" => c}), do: {:subject, c}
  defp part(_node), do: nil

  defp joined_node(text, bare) do
    node = %{"kind" => "decision", "condition" => shorten(text)}
    if bare, do: Map.put(node, "bare", true), else: node
  end

  defp computed, do: %{"kind" => "decision", "computed" => true}

  defp pattern_of?(type, pattern) do
    {type, String.first(pattern)} in [{"is_tuple", "{"}, {"is_list", "["}, {"is_map", "%"}]
  end

  @patterns [
    {"is_tuple(", "match?({"},
    {"is_list(", "match?(["},
    {"is_map(", "match?(%{"},
    {"is_bitstring(", "match?(\""},
    {"is_bitstring(", "match?(<<"}
  ]

  # Erlang writes a match as `Pattern = Value`.
  @erlang_patterns [
    {"is_tuple(", "{"},
    {"is_list(", "["},
    {"is_map(", "\#{"},
    {"is_bitstring(", "<<"},
    {"is_record(", "#"}
  ]

  defp joined(a, a, _ctx), do: a

  defp joined(a, b, ctx) do
    patterns = if ctx.language == :erlang, do: @erlang_patterns, else: @patterns

    if Enum.any?(patterns, fn {t, p} ->
         String.starts_with?(a, t) and String.starts_with?(b, p)
       end),
       do: b,
       else: a <> conjunction(ctx) <> b
  end

  defp conjunction(%{language: :erlang}), do: " andalso "
  defp conjunction(_ctx), do: " and "

  ## Binaries

  # A match context: the value it reads (nil if not known) and the parts
  # matched so far, each `{:lit, bytes}`, `{:int, value, bits}`, an
  # integer `{:any, bits}`, a binary `{:bytes, n}` or `:unknown` (a size
  # known only at run time).
  defp start_match({:match, _, _} = context), do: context
  defp start_match(value), do: {:match, value, []}

  # What a binary instruction matches: the value read, the parts matched
  # after it, whether the binary may go on (`:binary`) or ends (`:none`)
  # and what the registers it writes hold.
  defp matched({@bs_match, [_fail, context, {:list, commands}]}, regs, ctx) do
    with {:match, src, parts} <- held(context, regs),
         {:ok, commands} <- bs_commands(commands, ctx, []) do
      {parts, tail, dsts} =
        Enum.reduce(commands, {parts, :binary, []}, fn command, acc ->
          bs_command(command, src, acc)
        end)

      bounded_match(src, parts, tail, dsts)
    else
      _ -> nil
    end
  end

  defp matched({@bs_match_string, [_fail, context, {_, bits}, {_, offset}]}, regs, ctx) do
    strings = Map.get(ctx, :strings, "")

    part =
      if is_integer(bits) and is_integer(offset) and rem(bits, 8) == 0 and
           offset + div(bits, 8) <= byte_size(strings) and div(bits, 8) <= @max_text_bytes,
         do: {:lit, binary_part(strings, offset, div(bits, 8))},
         else: :unknown

    extended(context, regs, &bounded_match(&1, &2 ++ [part], :binary, []))
  end

  # Compilers before Erlang/OTP 26 match the rest of a binary as one of
  # the size `all`, an atom.
  defp matched({@bs_get_binary2, [_fail, context, _live, {2, _all}, {0, 8}, _, dst]}, regs, _ctx),
    do: extended(context, regs, &bounded_match(&1, &2, :binary, [{dst, nil}]))

  defp matched({op, [_fail, context, _live, size, unit, _flags, dst]}, regs, _ctx)
       when op in [@bs_get_integer2, @bs_get_binary2] do
    extended(context, regs, fn src, parts ->
      bits = bits(size, unit)

      {part, value} =
        if op == @bs_get_integer2,
          do: {any(bits), bits && {:segment, src, parts, bits}},
          else: {bytes(bits), nil}

      bounded_match(src, parts ++ [part], :binary, [{dst, value}])
    end)
  end

  defp matched({@bs_skip_bits2, [_fail, context, size, unit, _flags]}, regs, _ctx),
    do: extended(context, regs, &bounded_match(&1, &2 ++ [any(bits(size, unit))], :binary, []))

  defp matched({@bs_test_tail2, [_fail, context, {_, bits}]}, regs, _ctx) when is_integer(bits) do
    extended(context, regs, fn src, parts ->
      parts = if bits == 0, do: parts, else: parts ++ [any(bits)]
      bounded_match(src, parts, :none, [])
    end)
  end

  defp matched(_instruction, _regs, _ctx), do: nil

  # What `fun` makes of the value and parts of the match context that
  # `context` holds, or nil if it holds none.
  defp extended(context, regs, fun) do
    case held(context, regs) do
      {:match, src, parts} -> fun.(src, parts)
      _ -> nil
    end
  end

  defp bounded_match(src, parts, tail, dsts) do
    if length(parts) <= @max_parts, do: {:ok, {src, parts, tail, dsts}}
  end

  # The commands of a `bs_match`: a name and its operands each.
  defp bs_commands([], _ctx, acc), do: {:ok, Enum.reverse(acc)}

  defp bs_commands([{2, i} | rest], ctx, acc) when i > 0 do
    case {atom(ctx, i), rest} do
      {"ensure_at_least", [size, unit | rest]} ->
        bs_commands(rest, ctx, [{:ensure, size, unit} | acc])

      {"ensure_exactly", [size | rest]} ->
        bs_commands(rest, ctx, [{:exactly, size} | acc])

      {"integer", [_live, _flags, size, unit, dst | rest]} ->
        bs_commands(rest, ctx, [{:integer, bits(size, unit), dst} | acc])

      {"binary", [_live, _flags, size, unit, dst | rest]} ->
        bs_commands(rest, ctx, [{:binary, bits(size, unit), dst} | acc])

      {"skip", [size | rest]} ->
        bs_commands(rest, ctx, [{:skip, bits(size, {0, 1})} | acc])

      {"get_tail", [_live, _unit, dst | rest]} ->
        bs_commands(rest, ctx, [{:tail, dst} | acc])

      {"=:=", [_live, size, value | rest]} ->
        bs_commands(rest, ctx, [{:equal, bits(size, {0, 1}), value} | acc])

      _ ->
        :error
    end
  end

  defp bs_commands(_commands, _ctx, _acc), do: :error

  defp bs_command({:ensure, _size, _unit}, _src, acc), do: acc

  defp bs_command({:exactly, _size}, _src, {parts, _tail, dsts}), do: {parts, :none, dsts}

  defp bs_command({:integer, bits, dst}, src, {parts, tail, dsts}),
    do: {parts ++ [any(bits)], tail, dsts ++ [{dst, bits && {:segment, src, parts, bits}}]}

  defp bs_command({:binary, bits, dst}, _src, {parts, tail, dsts}),
    do: {parts ++ [bytes(bits)], tail, dsts ++ [{dst, nil}]}

  defp bs_command({:skip, bits}, _src, {parts, tail, dsts}),
    do: {parts ++ [any(bits)], tail, dsts}

  defp bs_command({:tail, dst}, _src, {parts, _tail, dsts}),
    do: {parts, :binary, dsts ++ [{dst, nil}]}

  defp bs_command({:equal, bits, {tag, v}}, _src, {parts, tail, dsts})
       when tag in [0, 1] and is_integer(bits) and is_integer(v),
       do: {parts ++ [literal_part(v, bits)], tail, dsts}

  defp bs_command({:equal, _bits, _value}, _src, {parts, tail, dsts}),
    do: {parts ++ [:unknown], tail, dsts}

  # The size of a part, or nil if a register holds it.
  defp bits({tag, size}, {0, unit}) when tag in [0, 1] and is_integer(size) and size >= 0,
    do: size * unit

  defp bits(_size, _unit), do: nil

  defp any(nil), do: :unknown
  defp any(bits), do: {:any, bits}

  defp bytes(bits) when is_integer(bits) and rem(bits, 8) == 0, do: {:bytes, div(bits, 8)}
  defp bytes(bits), do: any(bits)

  defp literal_part(v, bits) when v >= 0 and rem(bits, 8) == 0 and bits <= 8 * @max_text_bytes,
    do: {:lit, <<v::size(bits)>>}

  defp literal_part(v, bits), do: {:int, v, bits}

  # The test of a part of a binary against a value: a pattern of the
  # binary.
  defp segment_test(op, src, before, v, bits, ctx) do
    case binary_pattern(before ++ [literal_part(v, bits)], :binary, src, ctx) do
      {:subject, text} when op in [42, 44] -> {:subject, "not " <> text}
      {:bare, _} when op in [42, 44] -> nil
      condition -> condition
    end
  end

  defp segment_case(before, {1, v}, bits, ctx) when is_integer(v),
    do: pattern_text(before ++ [literal_part(v, bits)], :binary, ctx)

  defp segment_case(_before, _value, _bits, _ctx), do: nil

  defp binary_pattern(parts, tail, src, ctx) do
    named = if src, do: named(src, ctx), else: :unknown
    pattern(pattern_text(parts, tail, ctx), named, ctx)
  end

  # A pattern of a binary as the language writes it: `"ab" <> _` or
  # `<<_, "b", _::binary>>`, in Erlang `<<"ab", _/binary>>`.
  defp pattern_text(parts, tail, ctx) do
    parts = merged(parts)

    case {parts, tail, ctx.language} do
      {[{:lit, bytes}], tail, :elixir} when is_binary(bytes) ->
        case {quoted(bytes, ctx), tail} do
          {nil, _} -> segments_text(parts, tail, ctx)
          {text, :binary} -> text <> " <> _"
          {text, :none} -> text
        end

      _ ->
        segments_text(parts, tail, ctx)
    end
  end

  defp segments_text(parts, tail, ctx),
    do: "<<" <> Enum.map_join(parts ++ tail_part(tail), ", ", &segment_text(&1, ctx)) <> ">>"

  defp merged([{:lit, a}, {:lit, b} | rest]), do: merged([{:lit, a <> b} | rest])
  defp merged([part | rest]), do: [part | merged(rest)]
  defp merged([]), do: []

  defp tail_part(:none), do: []
  defp tail_part(tail), do: [{:tail, tail}]

  defp segment_text({:lit, bytes}, ctx) do
    case quoted(bytes, ctx) do
      nil -> Enum.map_join(:binary.bin_to_list(bytes), ", ", &Integer.to_string/1)
      text -> text
    end
  end

  defp segment_text({:int, v, bits}, %{language: :erlang}), do: "#{v}:#{bits}"
  defp segment_text({:int, v, bits}, _ctx), do: "#{v}::size(#{bits})"
  defp segment_text({:any, 8}, _ctx), do: "_"
  defp segment_text({:any, bits}, %{language: :erlang}), do: "_:#{bits}"
  defp segment_text({:any, bits}, _ctx), do: "_::size(#{bits})"
  defp segment_text({:bytes, n}, %{language: :erlang}), do: "_:#{n}/binary"
  defp segment_text({:bytes, n}, _ctx), do: "_::binary-size(#{n})"
  defp segment_text(:unknown, _ctx), do: "…"
  defp segment_text({:tail, :binary}, %{language: :erlang}), do: "_/binary"
  defp segment_text({:tail, :binary}, _ctx), do: "_::binary"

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

  # A return also has the text of its value where the code shows how it is
  # computed from named values, such as `arg1.color == "always"`.
  defp flow_node(%{"kind" => "return"} = node, %{returns: value}, index, ctx) do
    node =
      case flow(value, index, ctx, 0) do
        nil -> node
        v -> Map.put(node, "value", v)
      end

    case value && render(value, ctx) do
      text when is_binary(text) -> Map.put(node, "text", shorten(top(text)))
      _ -> node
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

  defp flow({:record_field, v, {_id, {2, i}}}, index, ctx, depth) when i > 0,
    do: flow({:field, v, i}, index, ctx, depth)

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

  # A literal as the language writes it, cut after #{@max_text}
  # characters, or nil for one that is too large or has no text.
  defp literal_text(i, ctx) do
    literals = Map.get(ctx, :literals, {})

    with true <- i < tuple_size(literals),
         encoded = elem(literals, i),
         true <- byte_size(encoded) <= @max_text_bytes * 4,
         {:ok, term} <- SdmapBeam.Term.decode(encoded),
         text when is_binary(text) <- term_text(term, ctx) do
      shorten(text)
    else
      _ -> nil
    end
  end

  # A text of at most #{@max_text} characters, ending in `…` where it is cut.
  defp shorten(text) do
    if String.length(text) > @max_text,
      do: String.slice(text, 0, @max_text - 1) <> "…",
      else: text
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
  defp term_text({:float, f}, _ctx) when is_float(f), do: :erlang.float_to_binary(f, [:short])
  defp term_text({:tuple, items}, ctx), do: terms_text("{", items, "}", ctx)
  defp term_text({:map, pairs}, ctx), do: map_literal(pairs, ctx)
  defp term_text(binary, ctx) when is_binary(binary), do: binary_text(binary, ctx)
  defp term_text([], _ctx), do: "[]"

  defp term_text(items, ctx) when is_list(items) do
    cond do
      not proper?(items) -> nil
      chars?(items) -> chars_text(items, ctx)
      ctx.language == :elixir and keywords?(items) -> keywords_text(items, ctx)
      true -> terms_text("[", items, "]", ctx)
    end
  end

  defp term_text(_term, _ctx), do: nil

  defp terms_text(open, items, close, ctx) do
    texts = Enum.map(items, &term_text(&1, ctx))
    if nil in texts, do: nil, else: open <> Enum.join(texts, ", ") <> close
  end

  defp proper?([_ | tail]), do: proper?(tail)
  defp proper?(tail), do: tail == []

  # A list of printable characters is a string in Erlang (`"abc"`) and a
  # charlist in Elixir (`~c"abc"`).
  defp chars?(items),
    do: Enum.all?(items, &(is_integer(&1) and (&1 in 32..126 or &1 in 160..0x10FFFF)))

  defp chars_text(chars, ctx) do
    with text when is_binary(text) <- :unicode.characters_to_binary(chars),
         quoted when is_binary(quoted) <- quoted(text, ctx) do
      if ctx.language == :erlang, do: quoted, else: "~c" <> quoted
    else
      _ -> terms_text("[", chars, "]", ctx)
    end
  end

  defp keywords?(items) do
    Enum.all?(items, fn
      {:tuple, [{:atom, key}, _value]} -> identifier?(key, true)
      _ -> false
    end)
  end

  defp keywords_text(items, ctx) do
    texts = for {:tuple, [{:atom, key}, value]} <- items, do: {key, term_text(value, ctx)}

    if Enum.any?(texts, &(elem(&1, 1) == nil)),
      do: nil,
      else: "[" <> Enum.map_join(texts, ", ", fn {k, v} -> "#{k}: #{v}" end) <> "]"
  end

  defp map_literal(pairs, ctx) do
    texts = for {k, v} <- pairs, do: {k, term_text(k, ctx), term_text(v, ctx)}

    cond do
      Enum.any?(texts, fn {_, k, v} -> k == nil or v == nil end) ->
        nil

      ctx.language == :erlang ->
        "\#{" <> Enum.map_join(texts, ", ", fn {_, k, v} -> "#{k} => #{v}" end) <> "}"

      Enum.all?(texts, fn {k, _, _} -> match?({:atom, n} when is_binary(n), k) end) and
          Enum.all?(texts, fn {{:atom, n}, _, _} -> identifier?(n, true) end) ->
        "%{" <> Enum.map_join(texts, ", ", fn {{:atom, n}, _, v} -> "#{n}: #{v}" end) <> "}"

      true ->
        "%{" <> Enum.map_join(texts, ", ", fn {_, k, v} -> "#{k} => #{v}" end) <> "}"
    end
  end

  # A binary of printable text as a string (`"abc"`, in Erlang
  # `<<"abc">>`), any other one not.
  defp binary_text(binary, ctx) do
    case quoted(binary, ctx) do
      nil -> nil
      text when ctx.language == :erlang -> "<<" <> text <> ">>"
      text -> text
    end
  end

  # A text between double quotes, with backslash and quote escaped and
  # `\n`, `\t` and `\r` as such; nil for one that is no valid UTF-8 or
  # holds other characters that are not printable.
  defp quoted(text, ctx) do
    with true <- String.valid?(text),
         codepoints = String.codepoints(text),
         true <- Enum.all?(codepoints, &printable?/1) do
      escaped =
        Enum.map_join(codepoints, fn
          "\\" -> "\\\\"
          "\"" -> "\\\""
          "\n" -> "\\n"
          "\t" -> "\\t"
          "\r" -> "\\r"
          c -> c
        end)

      escaped =
        if ctx.language == :erlang, do: escaped, else: String.replace(escaped, "\#{", "\\\#{")

      "\"" <> escaped <> "\""
    else
      _ -> nil
    end
  end

  defp printable?(c) when c in ["\n", "\t", "\r"], do: true
  defp printable?(<<cp::utf8>> = c), do: cp >= 0x20 and cp != 0x7F and String.printable?(c)
  defp printable?(_c), do: false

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
    0..(tuple_size(raw) - 1)//1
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
        else: register_block(b, i, state, {ins, befores, outs, uses}, raw, at, ctx)
    end)
    |> then(fn {_ins, befores, outs, uses} -> {befores, outs, uses} end)
  end

  defp register_block(b, i, state, {ins, befores, outs, uses}, raw, at, ctx) do
    {init, last} = Enum.split(b.instrs, -1)
    {before, uses} = Enum.reduce(init, {state, uses}, &step(&1, &2, ctx))
    {out, uses} = Enum.reduce(last, {before, uses}, &step(&1, &2, ctx))

    {ins, outs} =
      for t <- raw_ways(b, i, raw, at, ctx), reduce: {ins, outs} do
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

  defp raw_ways(%{failure: _}, _i, _raw, _at, _ctx), do: []

  defp raw_ways(b, i, raw, at, ctx) do
    count = tuple_size(raw)

    cond do
      compiler?(b, i, raw, at, ctx) -> []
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
      [key, dst], acc -> put(acc, register(dst), derived(:key, src, key, regs))
      _, acc -> acc
    end)
  end

  defp transfer({@get_record_elements, [_fail, src, {:list, list}]}, regs, _ctx) do
    for [field, dst] <- Enum.chunk_every(list, 2), reduce: regs do
      acc -> put(acc, register(dst), derived(:record_field, src, {nil, field}, regs))
    end
  end

  defp transfer({@get_record_field, [_fail, src, id, field, dst]}, regs, _ctx),
    do: put(regs, register(dst), derived(:record_field, src, {id, field}, regs))

  defp transfer({@put_record, [_fail, _id, src, dst, _live, {:list, pairs}]}, regs, _ctx) do
    values = pairs |> Enum.drop(1) |> Enum.take_every(2)
    base = if register(src), do: [src], else: []
    regs |> forget([dst]) |> put(register(dst), built(base ++ values, regs))
  end

  # It makes the trace in the register that held what it is made from.
  defp transfer({@build_stacktrace, []}, regs, _ctx), do: Map.delete(regs, {:x, 0})

  defp transfer({op, [_fail, src, _live, dst]}, regs, _ctx) when op == @bs_start_match3,
    do: regs |> forget([dst]) |> put(register(dst), start_match(held(src, regs)))

  defp transfer({@bs_start_match4, [_fail, _live, src, dst]}, regs, _ctx),
    do: regs |> forget([dst]) |> put(register(dst), start_match(held(src, regs)))

  defp transfer({@bs_get_position, [context, dst, _live]}, regs, _ctx),
    do: put(regs, register(dst), held(context, regs))

  defp transfer({@bs_set_position, [context, position]}, regs, _ctx),
    do: put(regs, register(context), held(position, regs))

  defp transfer({op, operands} = instruction, regs, ctx)
       when op in [
              @bs_match,
              @bs_match_string,
              @bs_get_integer2,
              @bs_get_binary2,
              @bs_skip_bits2,
              @bs_test_tail2
            ] do
    case matched(instruction, regs, ctx) do
      {:ok, {src, parts, _tail, dsts}} ->
        regs = put(regs, register(Enum.at(operands, 1)), {:match, src, parts})

        Enum.reduce(dsts, regs, fn {dst, value}, acc ->
          acc |> forget([dst]) |> put(register(dst), value)
        end)

      nil ->
        forget(regs, operands)
    end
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
  defp depth({:key, v, _}, d), do: depth(v, d + 1)
  defp depth({:record_field, v, _}, d), do: depth(v, d + 1)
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

  defp render({:call, :label, label, pos}, ctx) do
    case Map.get(ctx.labels, label) do
      {name, arity} -> call_text(nil, name, arguments_text(pos, arity, ctx), ctx)
      _ -> nil
    end
  end

  defp render({:call, :import, i, pos}, ctx) do
    {module, name, arity} = imported(ctx, i)
    call_text(module, name, arguments_text(pos, arity, ctx), ctx)
  end

  defp render({kind, v, x}, ctx) when kind in [:elem, :hd, :tl, :field, :key, :record_field] do
    case render(v, ctx) do
      nil -> nil
      text -> part_text(kind, text, x, ctx)
    end
  end

  defp render({:tuple, values}, ctx),
    do: "{" <> Enum.map_join(values, ", ", &top(render(&1, ctx) || "…")) <> "}"

  # Where ways bring different values, the text they agree on: of calls of
  # one function, that without the arguments.
  defp render({:one_of, values} = value, ctx) do
    case values |> Enum.map(&render(&1, ctx)) |> Enum.uniq() do
      [text] -> text
      _ when ctx.given != %{} -> render(value, %{ctx | given: %{}})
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

  defp part_text(:key, text, key, ctx) do
    case {constant(key, ctx), ctx.language} do
      {nil, _} -> nil
      {key, :erlang} -> "maps:get(#{key}, #{top(text)})"
      {key, _} -> "#{text}[#{key}]"
    end
  end

  defp part_text(:record_field, text, {id, {2, i}}, ctx) when i > 0,
    do: "#{text}##{record_name(id, ctx)}.#{atom_text(atom(ctx, i), ctx)}"

  defp part_text(:record_field, _text, _field, _ctx), do: nil

  defp part_text(:field, text, i, ctx) do
    key = atom(ctx, i)

    cond do
      ctx.language == :erlang -> "maps:get(#{atom_text(key, ctx)}, #{top(text)})"
      identifier?(key, false) -> "#{text}.#{key}"
      true -> "#{text}[#{atom_text(key, ctx)}]"
    end
  end

  # A native record as Erlang names it: `circle`, `shape:circle` for one of
  # another module, `_` for any.
  defp record_name({2, i}, ctx) when i > 0, do: atom_text(atom(ctx, i), ctx)

  defp record_name({:literal, i}, ctx) do
    case literal_term(i, ctx) do
      {:ok, {:tuple, [{:atom, module}, {:atom, name}]}} -> record_name(module, name, ctx)
      _ -> "_"
    end
  end

  defp record_name(_id, _ctx), do: "_"

  defp record_name(module, name, ctx) do
    if module == atom(ctx, 1),
      do: atom_text(name, ctx),
      else: atom_text(module, ctx) <> ":" <> atom_text(name, ctx)
  end

  # The arguments of the call at a place, `…` for one without a text and for
  # all of them where they are long, nested deeper than a few calls, or
  # `given` is empty. In a loop, a call may get its own result.
  defp arguments_text(_pos, 0, _ctx), do: "()"

  defp arguments_text(pos, _arity, ctx) do
    case ctx do
      %{given: %{^pos => %{from: from}}, nested: nested} when nested < @max_nested ->
        ctx = %{ctx | nested: nested + 1}
        texts = Enum.map(from, &top(render(&1, ctx) || "…"))
        text = texts |> SdmapSpec.ConfigValue.hide_secrets() |> Enum.join(", ")
        if String.length(text) <= @max_text, do: "(" <> text <> ")", else: "(…)"

      _ ->
        "(…)"
    end
  end

  # A call as its result: `MapServer.status(arg1)`, `map_server:status(Arg1)`.
  defp call_text(module, name, args, ctx) do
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
    "=:=" => "==",
    "=/=" => "!=",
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

  defp bif_text("is_record", args, %{language: :erlang}),
    do: "is_record(" <> Enum.map_join(args, ", ", &top/1) <> ")"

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
        named(v, ctx)
    end
  end

  # A long text names calls without their arguments.
  defp named(value, ctx) do
    text = render(value, ctx)

    cond do
      text == nil -> :unknown
      String.length(text) <= @max_text -> {:named, text}
      ctx.given != %{} -> named(value, %{ctx | given: %{}})
      true -> :unknown
    end
  end

  defp argument(n, %{names: names}) when n <= tuple_size(names) and elem(names, n - 1) != nil,
    do: elem(names, n - 1)

  defp argument(n, %{language: :erlang}), do: "Arg#{n}"
  defp argument(n, _ctx), do: "arg#{n}"

  defp constant({2, 0}, _ctx), do: "[]"
  defp constant({2, i}, ctx), do: atom_text(atom(ctx, i), ctx)
  defp constant({1, v}, _ctx) when is_integer(v), do: Integer.to_string(v)
  defp constant({:literal, i}, ctx) when is_integer(i), do: literal_text(i, ctx)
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
  defp condition({op, [_fail, a, b]}, regs, ctx) when op in 41..44 do
    case {held(a, regs), held(b, regs)} do
      {{:segment, src, before, bits}, {:const, {1, v}}} ->
        segment_test(op, src, before, v, bits, ctx)

      {{:const, {1, v}}, {:segment, src, before, bits}} ->
        segment_test(op, src, before, v, bits, ctx)

      _ ->
        compare(op, value(a, regs, ctx), value(b, regs, ctx), ctx)
    end
  end

  defp condition({op, [_fail, a, b]}, regs, ctx) when op in [39, 40] do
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

  defp condition({@is_native_record, [_fail, a, {2, module}, {2, name}]}, regs, ctx)
       when module > 0 and name > 0 do
    record = record_name(atom(ctx, module), atom(ctx, name), ctx)
    pattern("##{record}{}", value(a, regs, ctx), ctx)
  end

  defp condition({@is_record_accessible, [_fail, a, _scope]}, regs, ctx),
    do: pattern("#_{}", value(a, regs, ctx), ctx)

  defp condition({@get_record_elements, [_fail, a, {:list, list}]}, regs, ctx),
    do: record_pattern(nil, list |> Enum.take_every(2), value(a, regs, ctx), ctx)

  defp condition({@get_record_field, [_fail, a, id, field, _dst]}, regs, ctx),
    do: record_pattern(id, [field], value(a, regs, ctx), ctx)

  defp condition({@bs_start_match3, [_fail, src, _live, _dst]}, regs, ctx),
    do: type_test("is_bitstring", value(src, regs, ctx))

  defp condition({@bs_start_match4, [_fail, _live, src, _dst]}, regs, ctx),
    do: type_test("is_bitstring", value(src, regs, ctx))

  defp condition({op, _} = instruction, regs, ctx)
       when op in [
              @bs_match,
              @bs_match_string,
              @bs_get_integer2,
              @bs_get_binary2,
              @bs_skip_bits2,
              @bs_test_tail2
            ] do
    case matched(instruction, regs, ctx) do
      {:ok, {src, parts, tail, _dsts}} -> binary_pattern(parts, tail, src, ctx)
      nil -> nil
    end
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
    texts = Enum.map(keys, &key_text(&1, ctx))

    if keys != [] and length(keys) <= @max_pattern and nil not in texts,
      do: pattern(map_text(texts, ctx), value(a, regs, ctx), ctx),
      else: nil
  end

  defp record_pattern(id, fields, value, ctx) do
    if length(fields) <= @max_pattern and Enum.all?(fields, &match?({2, i} when i > 0, &1)) do
      fields =
        Enum.map_join(fields, ", ", fn {2, i} -> atom_text(atom(ctx, i), ctx) <> " = _" end)

      pattern("##{record_name(id, ctx)}{#{fields}}", value, ctx)
    end
  end

  # A key of a map: an atom by its name, any other constant by its text.
  defp key_text({2, i}, ctx) when i > 0, do: {:atom, atom(ctx, i)}
  defp key_text(key, ctx), do: constant(key, ctx)

  defp map_text(keys, %{language: :erlang} = ctx),
    do: "\#{" <> Enum.map_join(keys, ", ", &"#{key_name(&1, ctx)} := _") <> "}"

  defp map_text(keys, ctx) do
    if Enum.all?(keys, &match?({:atom, name} when is_binary(name), &1)) and
         Enum.all?(keys, fn {:atom, name} -> identifier?(name, true) end),
       do: "%{" <> Enum.map_join(keys, ", ", fn {:atom, name} -> "#{name}: _" end) <> "}",
       else: "%{" <> Enum.map_join(keys, ", ", &"#{key_name(&1, ctx)} => _") <> "}"
  end

  defp key_name({:atom, name}, ctx), do: atom_text(name, ctx)
  defp key_name(text, _ctx), do: text
end
