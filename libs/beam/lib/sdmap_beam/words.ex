# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Words do
  @moduledoc """
  The commands of a command line that the code of a program tells apart,
  and the code that runs each: found by following the instructions of a
  function (`SdmapBeam.Code.program/2`) path by path, without running
  them, and the functions it calls with what it knows.

  `walk/4` starts a function with abstract values for its arguments,
  `argv/0` for the list of words of a command line. It follows what the
  code does with them:

    * the head and tail of the list, and the words that
      `OptionParser.parse/2` (`parse_head/2`, `parse!/2`, `parse_head!/2`)
      leaves after the options, with the options it is given
      (`strict:` and `switches:`, written as `--no-cache` for `no_cache`);
    * comparisons of a word with a constant text: `==`, `===`, a pattern
      on a string (in the code, a match of its bits, also as a decision
      tree over its first bytes), and `Enum.member?/2` or
      `lists:member/2` on a constant list of texts.

  A word compared with a text is a command word, unless it begins with
  `-`; a word compared after it, in the rest of the same list, is the
  next word of the same command. On that path, the word is that text.

  **Following calls.** A call that passes words, or a value holding the
  text of a command word of the path, is followed into the function it
  calls, of the same module or of a module `load` gives; on a path that
  knows a command word, so is a call of a function of the same module.
  The walk goes on after the call once for each value the function
  returns, with the command words it found. A call with constant arguments only is
  followed for the constant it returns, so that `strict:
  strict("query")` gives the options where `strict/1` returns a
  constant for `"query"`. Tuples, maps with constant keys and funs (with
  the values they hold, called by `call_fun`) keep what the walk knows
  of their parts; `Map.merge/2` and `Map.put/3` too.

  **Dispatch.** Where the code compares a text it already knows to be a
  command word of the path, or a value it does not know, with a constant
  text that is a command word of the path, and they are equal (also as a
  pattern on a string or a membership in a list), the function
  dispatches that command. The command runs from the function that all
  places that dispatch it have in common, deepest in the calls. From
  there, its run names for each function the walk followed on the paths
  of the command the calls (and funs made) on these paths: the branch of
  each function that serves the command.

  At most #{20_000} instructions are followed per function, calls are
  followed #{16} deep and #{2_000} times per walk (constant calls
  #{3} deep), at most #{64} results of a call are followed, commands have
  at most #{4} words of at most #{64} bytes each, and at most #{200}
  commands are kept; a walk that stops early has `truncated: true`.
  """

  alias SdmapBeam.Term

  @max_steps 20_000
  @max_depth 16
  @max_walks 2_000
  @max_evaluate 3
  @max_returns 64
  @max_words 4
  @max_word_bytes 64
  @max_commands 200
  # The most bits of a part of a word that a match compares or reads.
  @max_bits 8 * @max_word_bytes
  # The most elements of a tuple or fields of a map, and how deep they
  # nest, that the walk keeps.
  @max_items 32
  @max_nesting 4

  @label 1
  @func_info 2
  # `call` and `call_ext`; the other calls are tail calls.
  @call 4
  @calls [@call, 5, 6]
  @call_ext 7
  @calls_ext [@call_ext, 8, 78]
  @allocs [12, 13, 14, 15, 18]
  @init 17
  @return 19
  @send 20
  @is_eq 41
  @is_ne 42
  @is_eq_exact 43
  @is_ne_exact 44
  @is_integer 45
  @is_atom 48
  @is_nil 52
  @is_binary 53
  @is_list 55
  @is_nonempty_list 56
  @is_tuple 57
  @test_arity 58
  @select_val 59
  @select_tuple_arity 60
  @jump 61
  @catch_op 62
  @move 64
  @get_list 65
  @get_tuple_element 66
  @put_list 69
  @call_fun 75
  @is_function 77
  @try 104
  @apply 112
  @trim 136
  @put_map_assoc 154
  @put_map_exact 155
  @is_map 156
  @has_map_fields 157
  @get_map_elements 158
  @is_tagged_tuple 159
  @get_hd 162
  @get_tl 163
  @put_tuple2 164
  @bs_start_match3 166
  @bs_get_position 167
  @bs_set_position 168
  @swap 169
  @bs_start_match4 170
  @make_fun3 171
  @init_yregs 172
  @call_fun2 178
  @bs_match 182

  # Failures, raises and `apply_last` end a path; tests only read their
  # operands.
  @ends [@func_info, 72, 73, 74, 107, 108, 113, 161, 180]
  @tests Enum.to_list(39..58) ++ [77, 114, 115, 129, 156, 157, 159]
  @kinds [@is_integer, @is_atom, @is_binary, @is_list, @is_tuple, @is_function, @is_map]
  # After these, every x register holds something new.
  @clobbers [@send, 63, 105, 106, 160, @apply]

  @parsers ~w(parse parse_head parse! parse_head!)

  @typedoc "What a register holds, as far as the walk follows it."
  @type value :: term()

  @typedoc "A function of a module, by the module's atom (`\"Elixir.SdmapCli\"`)."
  @type at :: {String.t(), {String.t(), arity()}}

  @typedoc "The code of a module by its atom, if the walk may follow calls into it."
  @type load :: (String.t() -> SdmapBeam.Code.program() | nil)

  @typedoc """
  What a walk finds, each sorted: the commands with the options parsed
  before their words and the function that compares their last word, the
  options parsed after a list of words and where, and where each
  dispatched command runs, with the calls of each function from there on
  its paths.
  """
  @type result :: %{
          commands: [%{words: [String.t()], options: [String.t()], at: at()}],
          parsers: [%{words: [String.t()], options: [String.t()], at: at()}],
          runs: [%{words: [String.t()], at: at(), calls: %{at() => [at()]}}],
          truncated: boolean()
        }

  @doc "The words of a command line, as an argument of `walk/4`."
  @spec argv() :: value()
  def argv, do: {:words, [], :argv, []}

  @doc """
  Walks the function `name/arity` of `program` with `arguments`, one
  value or `nil` for each, and the calls it follows; `nil` if the module
  has no such function.
  """
  @spec walk(SdmapBeam.Code.program(), {String.t(), arity()}, [value() | nil], load()) ::
          result() | nil
  def walk(program, {_name, arity} = function, arguments, load)
      when length(arguments) == arity do
    module = elem(program.atoms, 0)

    shared = %{
      load: load,
      programs: %{module => program},
      memo: %{},
      walks: 0,
      truncated: false,
      commands: %{},
      parsers: MapSet.new(),
      sites: %{},
      edges: %{}
    }

    case follow({module, function}, arguments, %{}, {0, 0, []}, shared) do
      {:none, _shared} -> nil
      {_returns, shared} -> result(shared)
    end
  end

  defp result(shared) do
    runs =
      shared.sites
      |> Enum.group_by(fn {{_at, _pc, words}, _stack} -> words end, &elem(&1, 1))
      |> Enum.map(fn {words, stacks} -> run_of(words, stacks, shared.edges) end)

    %{
      commands:
        for(
          {{words, at}, options} <- Enum.sort(shared.commands),
          do: %{words: words, options: Enum.sort(options), at: at}
        ),
      parsers:
        for(
          {words, options, at} <- Enum.sort(shared.parsers),
          do: %{words: words, options: options, at: at}
        ),
      runs: Enum.sort_by(runs, & &1.words),
      truncated: shared.truncated
    }
  end

  # Where a command runs: the function that the places that dispatch it
  # have in common, deepest in the calls, with the calls that the
  # functions from there make on the paths of the command (and of the
  # commands it extends), each sorted.
  defp run_of(words, stacks, edges) do
    at = stacks |> Enum.reduce(&common/2) |> List.last()

    known =
      Map.get(edges, words, %{})

    calls =
      [at]
      |> reachable(known, MapSet.new([at]))
      |> Map.new(&{&1, known |> Map.get(&1, MapSet.new()) |> Enum.sort()})

    %{words: words, at: at, calls: calls}
  end

  defp common([a | as], [a | bs]), do: [a | common(as, bs)]
  defp common(_as, _bs), do: []

  defp reachable([], _calls, seen), do: seen

  defp reachable([at | rest], calls, seen) do
    next = calls |> Map.get(at, MapSet.new()) |> Enum.reject(&MapSet.member?(seen, &1))
    next = Enum.filter(next, &Map.has_key?(calls, &1))
    reachable(next ++ rest, calls, Enum.reduce(next, seen, &MapSet.put(&2, &1)))
  end

  # Walks `function` of `module` with `arguments` and the command words
  # of the path (`said`, by text): `{returns, shared}` with what each path
  # returns and the command words it knows, `{:unknown, shared}` if the
  # walk is cut or calls itself, `{:none, shared}` if there is no such
  # function. `depth` counts the calls followed and those with constant
  # arguments only.
  defp follow({module, function} = at, arguments, said, depth, shared) do
    key = {at, arguments, said}

    case Map.fetch(shared.memo, key) do
      {:ok, :running} ->
        {:unknown, shared}

      {:ok, returns} ->
        {returns, shared}

      :error when shared.walks >= @max_walks ->
        {:unknown, %{shared | truncated: true}}

      :error ->
        {program, shared} = program(module, shared)
        code = program && Map.get(program.functions, function)

        if code do
          shared = %{shared | walks: shared.walks + 1, memo: Map.put(shared.memo, key, :running)}
          {returns, shared} = walk_code(program, at, code, arguments, said, depth, shared)
          {returns, %{shared | memo: Map.put(shared.memo, key, returns)}}
        else
          {:none, shared}
        end
    end
  end

  defp program(module, shared) do
    case Map.fetch(shared.programs, module) do
      {:ok, program} ->
        {program, shared}

      :error ->
        program = shared.load.(module)
        {program, %{shared | programs: Map.put(shared.programs, module, program)}}
    end
  end

  defp walk_code(program, at, code, arguments, said, {depth, evaluating, stack}, shared) do
    code = List.to_tuple(code)

    labels =
      for {{@label, [{0, label}]}, pc} <- code |> Tuple.to_list() |> Enum.with_index(),
          into: %{},
          do: {label, pc}

    ctx = %{
      program: program,
      at: at,
      code: code,
      labels: labels,
      depth: {depth, evaluating},
      stack: [at | stack]
    }

    regs =
      for {value, i} <- Enum.with_index(arguments),
          value != nil,
          into: %{},
          do: {{:x, i}, value}

    state = %{regs: regs, known: %{}, ctxs: %{}, said: said, match: nil, trail: [], joins: []}

    acc = %{
      at: at,
      steps: 0,
      seen: %{},
      ends: %{},
      pending: %{},
      returns: [],
      shared: shared
    }

    acc = run([{0, state}], acc, ctx)
    returns = acc.returns |> Enum.uniq() |> Enum.sort()
    {returns, acc.shared}
  end

  ## The walk

  defp run([], acc, _ctx), do: acc

  defp run([{pc, state} | queue], acc, ctx) do
    cond do
      acc.steps >= @max_steps ->
        %{acc | shared: %{acc.shared | truncated: true}}

      pc >= tuple_size(ctx.code) ->
        run(queue, acc, ctx)

      # Paths join only at labels, so only there a state seen before stops;
      # the calls it made count where the path it joins ends.
      elem(elem(ctx.code, pc), 0) == @label and Map.has_key?(acc.seen, joined(pc, state)) ->
        run(queue, join(acc.seen[joined(pc, state)], state, acc), ctx)

      true ->
        {state, acc} =
          if elem(elem(ctx.code, pc), 0) == @label do
            id = map_size(acc.seen)
            {%{state | joins: [id | state.joins]}, put_in(acc.seen[joined(pc, state)], id)}
          else
            {state, acc}
          end

        acc = %{acc | steps: acc.steps + 1}
        {next, acc} = step(elem(ctx.code, pc), pc, state, acc, ctx)
        run(next ++ queue, acc, ctx)
    end
  end

  defp step({@label, _}, pc, state, acc, _ctx), do: {[{pc + 1, state}], acc}

  defp step({@return, _}, _pc, state, acc, ctx) do
    acc = state |> site(acc, ctx) |> trailed([state])
    {[], %{acc | returns: [{get(state, {3, 0}, ctx), state.said} | acc.returns]}}
  end

  defp step({@jump, [label | _]}, _pc, state, acc, ctx), do: {goto(label, state, ctx), acc}

  defp step({op, _}, _pc, state, acc, ctx) when op in @ends,
    do: {[], state |> site(acc, ctx) |> trailed([state])}

  defp step({op, operands}, pc, state, acc, ctx) when op in @calls,
    do: local_call(op != @call, operands, pc, state, acc, ctx)

  defp step({op, operands}, pc, state, acc, ctx) when op in @calls_ext,
    do: remote_call(op != @call_ext, operands, pc, state, acc, ctx)

  defp step({op, operands}, pc, state, acc, ctx) when op in [@is_eq, @is_eq_exact],
    do: equal(true, operands, pc, state, acc, ctx)

  defp step({op, operands}, pc, state, acc, ctx) when op in [@is_ne, @is_ne_exact],
    do: equal(false, operands, pc, state, acc, ctx)

  defp step({@is_nil, operands}, pc, state, acc, ctx),
    do: list_test(&(&1 == []), operands, pc, state, acc, ctx)

  defp step({@is_nonempty_list, operands}, pc, state, acc, ctx),
    do: list_test(&match?([_ | _], &1), operands, pc, state, acc, ctx)

  defp step({@select_val, operands}, pc, state, acc, ctx),
    do: select(operands, pc, state, acc, ctx)

  defp step({@select_tuple_arity, [src, fail, {:list, pairs}]}, _pc, state, acc, ctx) do
    cases = for [{0, n}, label] <- Enum.chunk_every(pairs, 2), do: {n, label}

    case kind(get(state, src, ctx)) do
      {:tuple, n} ->
        {_, label} = Enum.find(cases, {n, fail}, &(elem(&1, 0) == n))
        {goto(label, state, ctx), acc}

      _ ->
        {Enum.flat_map([{nil, fail} | cases], &goto(elem(&1, 1), state, ctx)), acc}
    end
  end

  defp step({@bs_start_match3, operands}, pc, state, acc, ctx),
    do: start_match(operands, pc, state, acc, ctx)

  defp step({@bs_start_match4, [fail, live, src, dst]}, pc, state, acc, ctx),
    do: start_match([fail, src, live, dst], pc, state, acc, ctx)

  defp step({@bs_match, operands}, pc, state, acc, ctx),
    do: bs_match(operands, pc, state, acc, ctx)

  defp step({@call_fun, [{0, arity}]}, pc, state, acc, ctx),
    do: fun_call(arity, get(state, {3, arity}, ctx), pc, state, acc, ctx)

  defp step({@call_fun2, [_tag, {0, arity}, fun]}, pc, state, acc, ctx),
    do: fun_call(arity, get(state, fun, ctx), pc, state, acc, ctx)

  defp step({@make_fun3, [{0, index}, dst, {:list, env}]}, pc, state, acc, ctx) do
    {module, _} = ctx.at
    funs = ctx.program.funs

    with true <- index < tuple_size(funs),
         {_name, _arity} = function <- Map.get(ctx.program.labels, elem(funs, index)) do
      fun = {:fun, module, function, limit(Enum.map(env, &get(state, &1, ctx)))}

      acc = site(state, acc, ctx)
      state = trail(state, ctx.at, {module, function})
      {[{pc + 1, put(state, dst, fun)}], acc}
    else
      _ -> {[{pc + 1, put(state, dst, nil)}], acc}
    end
  end

  defp step({op, [fail, a | rest]}, pc, state, acc, ctx)
       when op in @kinds or op in [@test_arity, @is_tagged_tuple] do
    value = get(state, a, ctx)

    case kind_test(op, kind(value), rest, value, state, ctx) do
      true -> {[{pc + 1, state}], acc}
      false -> {goto(fail, state, ctx), acc}
      nil -> {[{pc + 1, state} | goto(fail, state, ctx)], acc}
    end
  end

  defp step({op, [fail, src, {:list, list}]}, pc, state, acc, ctx)
       when op in [@get_map_elements, @has_map_fields] do
    keys = if op == @has_map_fields, do: list, else: Enum.take_every(list, 2)
    dsts = if op == @has_map_fields, do: [], else: list |> Enum.drop(1) |> Enum.take_every(2)
    {map, open?} = fields(get(state, src, ctx))
    keys = Enum.map(keys, &get(state, &1, ctx))
    found = Enum.map(keys, &with({:const, key} <- &1, do: Map.fetch(map, key)))
    got = Enum.reduce(Enum.zip(dsts, found), state, &got/2)

    cond do
      Enum.all?(found, &match?({:ok, _}, &1)) -> {[{pc + 1, got}], acc}
      not open? and Enum.all?(keys, &match?({:const, _}, &1)) -> {goto(fail, state, ctx), acc}
      true -> {[{pc + 1, got} | goto(fail, state, ctx)], acc}
    end
  end

  defp step({op, [y, label]}, pc, state, acc, ctx) when op in [@try, @catch_op] do
    state = put(state, y, nil)
    {[{pc + 1, state} | goto(label, clear_x(state), ctx)], acc}
  end

  defp step({op, operands}, pc, state, acc, ctx) when op in @tests,
    do: {[{pc + 1, state} | Enum.flat_map(labels(operands), &goto(&1, state, ctx))], acc}

  # Any other instruction: registers outside its lists may be written, so
  # they are forgotten (its lists hold sources); its labels are followed.
  defp step({op, operands}, pc, state, acc, ctx) do
    case move(op, operands, state, ctx) do
      {:ok, state} ->
        {[{pc + 1, state}], acc}

      :other ->
        state = operands |> Enum.filter(&register?/1) |> Enum.reduce(state, &put(&2, &1, nil))
        {[{pc + 1, state} | Enum.flat_map(labels(operands), &goto(&1, state, ctx))], acc}
    end
  end

  # Instructions that only move or build values.
  defp move(@move, [src, dst], state, ctx), do: {:ok, put(state, dst, get(state, src, ctx))}

  defp move(@swap, [a, b], state, ctx),
    do: {:ok, state |> put(a, get(state, b, ctx)) |> put(b, get(state, a, ctx))}

  defp move(@get_list, [src, hd, tl], state, ctx) do
    {h, t} = split(get(state, src, ctx))
    {:ok, state |> put(hd, h) |> put(tl, t)}
  end

  defp move(@get_hd, [src, hd], state, ctx),
    do: {:ok, put(state, hd, elem(split(get(state, src, ctx)), 0))}

  defp move(@get_tl, [src, tl], state, ctx),
    do: {:ok, put(state, tl, elem(split(get(state, src, ctx)), 1))}

  defp move(@get_tuple_element, [src, {0, i}, dst], state, ctx),
    do: {:ok, put(state, dst, element(get(state, src, ctx), i))}

  defp move(@put_tuple2, [dst, {:list, elements}], state, ctx) do
    values = Enum.map(elements, &get(state, &1, ctx))

    value =
      if consts?(values), do: {:const, {:tuple, terms(values)}}, else: {:tuple, limit(values)}

    {:ok, put(state, dst, value)}
  end

  defp move(op, [_fail, src, dst, _live, {:list, list}], state, ctx)
       when op in [@put_map_assoc, @put_map_exact] do
    {map, open?} = fields(get(state, src, ctx))

    pairs =
      for [k, v] <- Enum.chunk_every(list, 2), do: {get(state, k, ctx), get(state, v, ctx)}

    value =
      if Enum.all?(pairs, &match?({{:const, _}, _}, &1)),
        do: map_of(Enum.into(pairs, map, fn {{:const, k}, v} -> {k, v} end), open?),
        else: nil

    {:ok, put(state, dst, value)}
  end

  defp move(@put_list, [h, t, dst], state, ctx),
    do: {:ok, put(state, dst, cons(get(state, h, ctx), get(state, t, ctx)))}

  defp move(op, _operands, state, _ctx) when op in @allocs,
    do: {:ok, %{state | regs: Map.reject(state.regs, &match?({{:y, _}, _}, &1))}}

  defp move(@init, [y], state, _ctx), do: {:ok, put(state, y, nil)}

  defp move(@init_yregs, [{:list, ys}], state, _ctx),
    do: {:ok, Enum.reduce(ys, state, &put(&2, &1, nil))}

  defp move(@trim, [{0, n}, _remaining], state, _ctx) do
    regs =
      for {{kind, i}, v} <- state.regs,
          kind == :x or i >= n,
          into: %{},
          do: {{kind, if(kind == :y, do: i - n, else: i)}, v}

    {:ok, %{state | regs: regs}}
  end

  defp move(op, _operands, state, _ctx) when op in @clobbers, do: {:ok, clear_x(state)}

  defp move(@bs_get_position, [c, dst, _live], state, ctx),
    do: {:ok, put(state, dst, position(get(state, c, ctx), state))}

  defp move(@bs_set_position, [c, p], state, ctx),
    do: {:ok, restore(get(state, c, ctx), get(state, p, ctx), state)}

  defp move(_op, _operands, _state, _ctx), do: :other

  defp position({:ctx, id}, state), do: {:position, id, Map.get(state.ctxs, id)}
  defp position(_value, _state), do: nil

  defp restore({:ctx, id}, {:position, id, saved}, state) when saved != nil,
    do: %{state | ctxs: Map.put(state.ctxs, id, saved)}

  defp restore(_ctx, _position, state), do: state

  defp labels(operands) do
    for {5, label} <- List.flatten(Enum.map(operands, &flat/1)), label > 0, do: {5, label}
  end

  defp flat({:list, items}), do: Enum.map(items, &flat/1)
  defp flat(operand), do: operand

  defp goto({5, label}, state, ctx) do
    case Map.fetch(ctx.labels, label) do
      {:ok, pc} -> [{pc, state}]
      :error -> []
    end
  end

  defp goto(_operand, _state, _ctx), do: []

  ## Registers and values

  defp register?({3, _}), do: true
  defp register?({4, _}), do: true
  defp register?({:typed, _, _}), do: true
  defp register?(_operand), do: false

  defp reg({3, n}), do: {:x, n}
  defp reg({4, n}), do: {:y, n}
  defp reg({:typed, r, _type}), do: reg(r)
  defp reg(_operand), do: nil

  defp put(state, operand, value) do
    case reg(operand) do
      nil -> state
      r when value == nil -> %{state | regs: Map.delete(state.regs, r)}
      r -> %{state | regs: Map.put(state.regs, r, value)}
    end
  end

  defp clear_x(state), do: %{state | regs: Map.reject(state.regs, &match?({{:x, _}, _}, &1))}

  defp get(state, operand, ctx) do
    case operand do
      {2, 0} -> {:const, []}
      {2, i} -> atom(ctx, i)
      {tag, n} when tag in [0, 1] and is_integer(n) -> {:const, n}
      {:literal, i} -> literal(ctx, i)
      _ -> state.regs |> Map.get(reg(operand)) |> resolve(state)
    end
  end

  defp atom(ctx, i) do
    atoms = ctx.program.atoms
    if i >= 1 and i <= tuple_size(atoms), do: {:const, {:atom, elem(atoms, i - 1)}}
  end

  defp literal(ctx, i) do
    literals = ctx.program.literals

    with true <- i < tuple_size(literals),
         {:ok, term} <- Term.decode(elem(literals, i)) do
      {:const, term}
    else
      _ -> nil
    end
  end

  # The rest of a list after a word is the words after it: after the
  # word compared with a text, those of a command one word longer.
  defp resolve({:rest, words, wid, options}, state),
    do: {:words, words ++ [Map.get(state.known, wid, :any)], {:tl, wid}, options}

  # A word compared with a text is that text on the path.
  defp resolve({:word, _words, wid, _options} = word, state) do
    case Map.fetch(state.known, wid) do
      {:ok, text} -> {:const, text}
      :error -> word
    end
  end

  defp resolve(value, _state), do: value

  defp split({:words, words, wid, options}),
    do: {{:word, words, wid, options}, {:rest, words, wid, options}}

  defp split({:const, [h | t]}), do: {{:const, h}, {:const, t}}
  defp split(_value), do: {nil, nil}

  defp element({:parsed, words, wid, options}, 1), do: {:words, words, {:pos, wid}, options}

  defp element({:const, {:tuple, items}}, i) when i < length(items),
    do: {:const, Enum.at(items, i)}

  defp element({:tuple, values}, i), do: Enum.at(values, i)
  defp element(_value, _i), do: nil

  # Tuples, maps and funs keep at most so many parts, so deep.
  defp limit(values), do: Enum.map(values, &limit(&1, 1))

  defp limit(_value, depth) when depth > @max_nesting, do: nil

  defp limit({:tuple, values}, depth) when length(values) <= @max_items,
    do: {:tuple, Enum.map(values, &limit(&1, depth + 1))}

  defp limit({:map, map, open?}, depth) when map_size(map) <= @max_items,
    do: {:map, Map.new(map, fn {k, v} -> {k, limit(v, depth + 1)} end), open?}

  defp limit({:fun, module, function, env}, depth) when length(env) <= @max_items,
    do: {:fun, module, function, Enum.map(env, &limit(&1, depth + 1))}

  defp limit({kind, _, _}, _depth) when kind in [:tuple, :map], do: nil
  defp limit({:fun, _, _, _}, _depth), do: nil
  defp limit(value, _depth), do: value

  # The fields of a map as far as they are known, and whether it may have
  # others.
  defp fields({:map, map, open?}), do: {map, open?}

  defp fields({:const, {:map, pairs}}),
    do: {Map.new(pairs, fn {k, v} -> {k, {:const, v}} end), false}

  defp fields(_value), do: {%{}, true}

  defp map_of(map, open?), do: limit({:map, map, open?}, 1)

  defp got({dst, {:ok, value}}, state), do: put(state, dst, value)
  defp got({dst, _}, state), do: put(state, dst, nil)

  # What a type test can tell of a value: its type, a tuple with its size.
  defp kind({:const, term}) do
    case term do
      t when is_binary(t) -> :binary
      t when is_integer(t) -> :integer
      t when is_list(t) -> :list
      {:atom, _} -> :atom
      {:tuple, items} -> {:tuple, length(items)}
      {:map, _} -> :map
      _ -> nil
    end
  end

  defp kind({:tuple, values}), do: {:tuple, length(values)}
  defp kind({:map, _, _}), do: :map
  defp kind({:fun, _, _, _}), do: :fun
  defp kind({:words, _, _, _}), do: :list
  defp kind({:word, _, _, _}), do: :binary
  defp kind({:parsed, _, _, _}), do: {:tuple, 3}
  defp kind(_value), do: nil

  defp kind_test(_op, nil, _rest, _value, _state, _ctx), do: nil
  defp kind_test(@is_integer, kind, _, _, _, _), do: kind == :integer
  defp kind_test(@is_atom, kind, _, _, _, _), do: kind == :atom
  defp kind_test(@is_binary, kind, _, _, _, _), do: kind == :binary
  defp kind_test(@is_list, kind, _, _, _, _), do: kind == :list
  defp kind_test(@is_tuple, kind, _, _, _, _), do: match?({:tuple, _}, kind)
  defp kind_test(@is_function, kind, _, _, _, _), do: kind == :fun
  defp kind_test(@is_map, kind, _, _, _, _), do: kind == :map
  defp kind_test(@test_arity, kind, [{0, n}], _, _, _), do: kind == {:tuple, n}

  defp kind_test(@is_tagged_tuple, kind, [{0, n}, tag], value, state, ctx) do
    with true <- kind == {:tuple, n},
         {:const, first} <- element(value, 0),
         {:const, wanted} <- get(state, tag, ctx) do
      first == wanted
    else
      false -> false
      _ -> nil
    end
  end

  defp kind_test(_op, _kind, _rest, _value, _state, _ctx), do: nil

  defp cons({:const, h}, {:const, t}) when is_list(t), do: {:const, [h | t]}
  defp cons(_h, _t), do: nil

  defp consts?(values), do: Enum.all?(values, &match?({:const, _}, &1))
  defp terms(values), do: Enum.map(values, fn {:const, t} -> t end)

  ## Comparisons

  defp equal(equal?, [fail, a, b], pc, state, acc, ctx) do
    case operands(get(state, a, ctx), get(state, b, ctx)) do
      {:consts, x, y} when x == y ->
        same = marked(state, x, pc, ctx)
        if equal?, do: {[{pc + 1, same}], acc}, else: {goto(fail, same, ctx), acc}

      {:consts, _, _} ->
        if equal?, do: {goto(fail, state, ctx), acc}, else: {[{pc + 1, state}], acc}

      {:word, word, text} ->
        compared(equal?, word, text, fail, pc, state, acc, ctx)

      # A value the walk does not know, compared with a command word of
      # the path: where they are equal, it is that word.
      {:unknown, text} ->
        same = marked(state, text, pc, ctx)
        {next, other} = if equal?, do: {same, state}, else: {state, same}
        {[{pc + 1, next} | goto(fail, other, ctx)], acc}

      nil ->
        {[{pc + 1, state} | goto(fail, state, ctx)], acc}
    end
  end

  # The operands of a comparison: two constants, or a word and a text (a
  # list of words and a list of texts), in either order.
  defp operands({:const, x}, {:const, y}), do: {:consts, x, y}
  defp operands({:const, _} = const, other), do: operands(other, const)

  defp operands({:word, _, _, _} = word, {:const, text}) when is_binary(text),
    do: {:word, word, text}

  defp operands({:words, _, _, _} = words, {:const, texts}) when is_list(texts),
    do: {:word, words, texts}

  defp operands(nil, {:const, text}) when is_binary(text), do: {:unknown, text}
  defp operands(_a, _b), do: nil

  defp compared(equal?, word, text, fail, pc, state, acc, ctx) do
    {same, acc} = recognize(word, text, state, acc)
    {next, other} = if equal?, do: {same, state}, else: {state, same}
    {[{pc + 1, next} | goto(fail, other, ctx)], acc}
  end

  defp list_test(test, [fail, a], pc, state, acc, ctx) do
    case get(state, a, ctx) do
      {:const, term} ->
        if test.(term), do: {[{pc + 1, state}], acc}, else: {goto(fail, state, ctx), acc}

      _ ->
        {[{pc + 1, state} | goto(fail, state, ctx)], acc}
    end
  end

  defp select([src, fail, {:list, pairs}], _pc, state, acc, ctx) do
    cases = for [v, label] <- Enum.chunk_every(pairs, 2), do: {get(state, v, ctx), label}

    case get(state, src, ctx) do
      {:const, term} ->
        {_, label} = Enum.find(cases, {nil, fail}, fn {v, _} -> v == {:const, term} end)
        {goto(label, state, ctx), acc}

      {:segment, id, bits} ->
        {next, acc} = Enum.flat_map_reduce(cases, acc, &segment(&1, &2, id, bits, state, ctx))
        {next ++ goto(fail, state, ctx), acc}

      _ ->
        {Enum.flat_map(cases, fn {_, l} -> goto(l, state, ctx) end) ++ goto(fail, state, ctx),
         acc}
    end
  end

  defp select(_operands, pc, state, acc, _ctx), do: {[{pc + 1, state}], acc}

  # A case of a `select_val` on a segment of a word: its bits.
  defp segment({{:const, v}, label}, acc, id, bits, state, ctx) when is_integer(v) and v >= 0 do
    {state, acc} = filled(state, id, <<v::size(bits)>>, acc)
    {goto(label, state, ctx), acc}
  end

  defp segment({_v, label}, acc, _id, _bits, state, ctx), do: {goto(label, state, ctx), acc}

  ## Matching the bits of a word

  defp start_match([fail, src, _live, dst], pc, state, acc, ctx) do
    case get(state, src, ctx) do
      {:word, _, _, _} = word ->
        ctxs = Map.put(state.ctxs, pc, %{source: word, chunks: [], left: nil})
        {[{pc + 1, put(%{state | ctxs: ctxs}, dst, {:ctx, pc})}], acc}

      {:const, bin} when is_binary(bin) ->
        {[{pc + 1, put(state, dst, {:bits, bin, bin})}], acc}

      {:const, _} ->
        {goto(fail, state, ctx), acc}

      _ ->
        {[{pc + 1, put(state, dst, nil)} | goto(fail, state, ctx)], acc}
    end
  end

  defp bs_match([fail, c, {:list, commands}], pc, state, acc, ctx) do
    commands = commands(commands, ctx)

    case get(state, c, ctx) do
      {:ctx, id} ->
        {state2, ok?} = Enum.reduce(commands, {state, true}, &word_command(&1, &2, id))

        if ok? do
          {state2, acc} = complete(state2, id, acc)
          {[{pc + 1, state2} | goto(fail, state, ctx)], acc}
        else
          {[{pc + 1, clear_dsts(state, commands)} | goto(fail, state, ctx)], acc}
        end

      {:bits, bin, origin} ->
        {bits_match(commands, bin, origin, [fail, c], pc, state, ctx), acc}

      _ ->
        {[{pc + 1, clear_dsts(state, commands)} | goto(fail, state, ctx)], acc}
    end
  end

  defp bs_match(_operands, pc, state, acc, _ctx), do: {[{pc + 1, state}], acc}

  # A match of the bits of a known text.
  defp bits_match(commands, bin, origin, [fail, c], pc, state, ctx) do
    case Enum.reduce_while(commands, {:ok, bin, state}, &bits_command/2) do
      {:ok, rest, matched} ->
        # A text all of whose bits are compared, and no more, is equal.
        origin = if Enum.any?(commands, &partial?/1), do: nil, else: origin
        matched = if rest == <<>> and origin, do: marked(matched, origin, pc, ctx), else: matched
        [{pc + 1, put(matched, c, {:bits, rest, origin})}]

      :fail ->
        goto(fail, state, ctx)

      :unknown ->
        [{pc + 1, clear_dsts(state, commands)} | goto(fail, state, ctx)]
    end
  end

  # The commands of a `bs_match`: a flat list of names and operands.
  defp commands(list, ctx) do
    arity = %{
      "ensure_at_least" => 2,
      "ensure_exactly" => 1,
      "=:=" => 3,
      "integer" => 5,
      "binary" => 5,
      "float" => 5,
      "skip" => 1,
      "get_tail" => 3
    }

    take = fn
      take, [{2, i} | rest], acc ->
        with {:const, {:atom, name}} <- atom(ctx, i),
             n when is_integer(n) <- Map.get(arity, name),
             {args, rest} = Enum.split(rest, n),
             true <- length(args) == n do
          take.(take, rest, [{name, args} | acc])
        else
          _ -> [:unknown]
        end

      _take, [], acc ->
        Enum.reverse(acc)

      _take, _other, _acc ->
        [:unknown]
    end

    take.(take, list, [])
  end

  defp clear_dsts(state, commands) do
    Enum.reduce(commands, state, fn
      {name, args}, state when name in ["integer", "binary", "float", "get_tail"] ->
        put(state, List.last(args), nil)

      _command, state ->
        state
    end)
  end

  defp word_command(_command, {state, false}, _id), do: {state, false}

  defp word_command(command, {state, true}, id) do
    m = state.ctxs[id]

    case command do
      {"ensure_at_least", _} ->
        {state, true}

      {"ensure_exactly", [{0, bits}]} ->
        {set_ctx(state, id, %{m | left: bits}), true}

      {"=:=", [_live, {0, bits}, {0, value}]} when is_integer(value) and bits <= @max_bits ->
        chunk = <<value::size(bits)>>
        {set_ctx(state, id, %{m | chunks: m.chunks ++ [chunk], left: minus(m.left, bits)}), true}

      {"integer", [_live, _flags, {0, size}, {0, unit}, dst]} when size * unit <= @max_bits ->
        bits = size * unit
        m = %{m | chunks: m.chunks ++ [{:pending, bits}], left: minus(m.left, bits)}
        {state |> set_ctx(id, m) |> put(dst, {:segment, id, bits}), true}

      {name, args} when name in ["binary", "float", "get_tail", "skip"] ->
        state = if name == "skip", do: state, else: put(state, List.last(args), nil)
        {set_ctx(state, id, %{m | chunks: m.chunks ++ [:unknown], left: nil}), true}

      _ ->
        {state, false}
    end
  end

  defp minus(nil, _bits), do: nil
  defp minus(left, bits), do: left - bits

  defp set_ctx(state, id, m), do: %{state | ctxs: Map.put(state.ctxs, id, m)}

  # A segment of a word that a `select_val` tells apart.
  defp filled(state, id, chunk, acc) do
    with {:ok, m} <- Map.fetch(state.ctxs, id),
         {before, [{:pending, _} | after_]} <-
           Enum.split_while(m.chunks, &(not match?({:pending, _}, &1))) do
      state = set_ctx(state, id, %{m | chunks: before ++ [chunk | after_]})
      complete(state, id, acc)
    else
      _ -> {state, acc}
    end
  end

  # A word whose bits are all matched, and no more, is the text.
  defp complete(state, id, acc) do
    m = state.ctxs[id]

    with 0 <- m.left,
         true <- Enum.all?(m.chunks, &is_bitstring/1),
         text when is_binary(text) <-
           Enum.reduce(m.chunks, <<>>, &<<&2::bitstring, &1::bitstring>>) do
      recognize(m.source, text, state, acc)
    else
      _ -> {state, acc}
    end
  end

  defp bits_command({"ensure_at_least", [{0, size}, {0, unit}]}, {:ok, bin, _} = acc)
       when unit > 0 do
    if bit_size(bin) >= size and rem(bit_size(bin) - size, unit) == 0,
      do: {:cont, acc},
      else: {:halt, :fail}
  end

  defp bits_command({"ensure_exactly", [{0, size}]}, {:ok, bin, _} = acc),
    do: if(bit_size(bin) == size, do: {:cont, acc}, else: {:halt, :fail})

  defp bits_command({"=:=", [_live, {0, bits}, {0, value}]}, {:ok, bin, state}) do
    case take(bin, bits) do
      {^value, rest} -> {:cont, {:ok, rest, state}}
      _ -> {:halt, :fail}
    end
  end

  defp bits_command({"integer", [_live, _flags, {0, size}, {0, unit}, dst]}, {:ok, bin, state}) do
    case take(bin, size * unit) do
      {v, rest} -> {:cont, {:ok, rest, put(state, dst, {:const, v})}}
      nil -> {:halt, :fail}
    end
  end

  defp bits_command({"skip", [{0, bits}]}, {:ok, bin, state}) do
    case take(bin, bits) do
      {_, rest} -> {:cont, {:ok, rest, state}}
      nil -> {:halt, :fail}
    end
  end

  defp bits_command({"get_tail", [_live, _unit, dst]}, {:ok, bin, state}),
    do: {:cont, {:ok, bin, put(state, dst, {:const, bin})}}

  defp bits_command(_command, _acc), do: {:halt, :unknown}

  defp partial?({name, _}), do: name in ["skip", "get_tail", "binary", "float"]
  defp partial?(_command), do: true

  defp take(bin, bits) when bits <= bit_size(bin) do
    <<v::size(^bits), rest::bitstring>> = bin
    {v, rest}
  end

  defp take(_bin, _bits), do: nil

  ## Recognized words

  defp recognize({:word, words, wid, options}, text, state, acc) do
    state = %{state | known: Map.put(state.known, wid, text)}
    command = words ++ [text]
    shared = acc.shared

    cond do
      not command?(command, text) ->
        {state, acc}

      map_size(shared.commands) >= @max_commands ->
        {state, %{acc | shared: %{shared | truncated: true}}}

      true ->
        key = {command, acc.at}
        commands = Map.update(shared.commands, key, options, &Enum.uniq(&1 ++ options))
        state = %{state | said: Map.put(state.said, text, command)}
        {state, %{acc | shared: %{shared | commands: commands}}}
    end
  end

  # A list of words equal to a constant list of texts: each word in turn.
  defp recognize({:words, words, wid, options}, [text | texts], state, acc)
       when is_binary(text) do
    {state, acc} = recognize({:word, words, wid, options}, text, state, acc)
    recognize({:words, words ++ [text], {:tl, wid}, options}, texts, state, acc)
  end

  defp recognize(_value, _text, state, acc), do: {state, acc}

  defp command?(command, text) do
    :any not in command and length(command) <= @max_words and
      byte_size(text) in 1..@max_word_bytes and not String.starts_with?(text, "-") and
      String.printable?(text) and not String.contains?(text, [" ", "\t", "\n"])
  end

  ## Calls

  defp local_call(tail?, [{0, arity}, {5, label} | _], pc, state, acc, ctx) do
    case Map.get(ctx.program.labels, label) do
      {name, ^arity} -> call({:local, name, arity}, tail?, pc, state, acc, ctx)
      _ -> call(nil, tail?, pc, state, acc, ctx)
    end
  end

  defp local_call(tail?, _operands, pc, state, acc, ctx),
    do: call(nil, tail?, pc, state, acc, ctx)

  defp remote_call(tail?, [{0, arity}, {0, import} | _], pc, state, acc, ctx) do
    imports = ctx.program.imports

    call =
      with true <- import < tuple_size(imports),
           {module, name, ^arity} <- elem(imports, import),
           do: {:remote, module, name, arity},
           else: (_ -> nil)

    call(call, tail?, pc, state, acc, ctx)
  end

  defp remote_call(tail?, _operands, pc, state, acc, ctx),
    do: call(nil, tail?, pc, state, acc, ctx)

  defp call(call, tail?, pc, state, acc, ctx) do
    arity = if call, do: elem(call, tuple_size(call) - 1), else: 0
    args = for i <- 0..(arity - 1)//1, do: get(state, {3, i}, ctx)

    acc = site(state, acc, ctx)
    state = if call, do: trail(state, ctx.at, target(call, ctx)), else: state
    {results, acc} = called(call, args, state, acc, ctx)
    continue(results, tail?, pc, acc)
  end

  # Calling a fun: its function, with the values it holds after the
  # arguments.
  defp fun_call(arity, fun, pc, state, acc, ctx) do
    args = for i <- 0..(arity - 1)//1, do: get(state, {3, i}, ctx)

    case fun do
      {:fun, module, {_, total} = function, env} when arity + length(env) == total ->
        acc = site(state, acc, ctx)
        state = trail(state, ctx.at, {module, function})
        {results, acc} = into({module, function}, args ++ env, state, acc, ctx)
        continue(results, false, pc, acc)

      _ ->
        continue([{nil, state}], false, pc, acc)
    end
  end

  # The paths after a call: one for each value it returns, with what is
  # known on its path; none if it never returns.
  defp continue(results, true, _pc, acc) do
    acc = trailed(acc, Enum.map(results, &elem(&1, 1)))
    {[], %{acc | returns: Enum.map(results, fn {v, st} -> {v, st.said} end) ++ acc.returns}}
  end

  defp continue(results, false, pc, acc),
    do: {for({value, st} <- results, do: {pc + 1, put(clear_x(st), {3, 0}, value)}), acc}

  defp target({:local, name, arity}, ctx), do: {elem(ctx.at, 0), {name, arity}}
  defp target({:remote, module, name, arity}, _ctx), do: {module, {name, arity}}

  # A place where a path dispatched a command, with the functions whose
  # calls led there from the start of the walk.
  defp site(%{match: nil}, acc, _ctx), do: acc

  defp site(%{match: match}, acc, ctx) do
    sites = Map.put_new_lazy(acc.shared.sites, match, fn -> Enum.reverse(ctx.stack) end)
    %{acc | shared: %{acc.shared | sites: sites}}
  end

  # The calls a path makes in a function (its trail), kept when it ends
  # for the command most words long that it knows then. A path that joins
  # another at a label ends where that one ends: its trail is kept for the
  # commands of the paths from there, those that ended and those to come.
  defp trail(state, from, to), do: %{state | trail: [{from, to} | state.trail]}

  defp joined(pc, state), do: {pc, %{state | trail: [], joins: []}}

  defp trailed(acc, states) do
    Enum.reduce(states, acc, fn state, acc ->
      keys = if state.said == %{}, do: [], else: [key(state.said)]
      ended(acc, state, keys)
    end)
  end

  defp join(id, state, acc) do
    acc = %{acc | pending: Map.update(acc.pending, id, [state.trail], &[state.trail | &1])}
    ended(acc, state, Map.get(acc.ends, id, []))
  end

  defp ended(acc, state, keys) do
    acc = Enum.reduce(keys, acc, &kept(&2, &1, state.trail))

    Enum.reduce(state.joins, acc, fn id, acc ->
      pending = Map.get(acc.pending, id, [])
      acc = for key <- keys, trail <- pending, reduce: acc, do: (acc -> kept(acc, key, trail))
      %{acc | ends: Map.update(acc.ends, id, keys, &Enum.uniq(keys ++ &1))}
    end)
  end

  defp kept(acc, key, trail) do
    edges =
      Enum.reduce(trail, acc.shared.edges, fn {from, to}, edges ->
        Map.update(edges, key, %{from => MapSet.new([to])}, fn calls ->
          Map.update(calls, from, MapSet.new([to]), &MapSet.put(&1, to))
        end)
      end)

    %{acc | shared: %{acc.shared | edges: edges}}
  end

  defp key(said), do: said |> Map.values() |> Enum.max_by(&{length(&1), &1})

  # On a path where `text` is a command word, its comparison with an
  # equal constant dispatches the command; of a tuple or list of texts,
  # the longest command among them.
  defp marked(state, term, pc, ctx) do
    case term |> texts(2) |> Enum.map(&Map.get(state.said, &1)) |> Enum.reject(&is_nil/1) do
      [] -> state
      found -> %{state | match: {ctx.at, pc, Enum.max_by(found, &length/1)}}
    end
  end

  defp texts(text, _depth) when is_binary(text), do: [text]
  defp texts(_term, 0), do: []

  defp texts({:tuple, items}, depth),
    do: items |> Enum.take(@max_items) |> Enum.flat_map(&texts(&1, depth - 1))

  defp texts(items, depth) when is_list(items),
    do: items |> Enum.take(@max_items) |> Enum.flat_map(&texts(&1, depth - 1))

  defp texts(_term, _depth), do: []

  defp called({:remote, "Elixir.OptionParser", name, 2}, [words, opts], state, acc, _ctx)
       when name in @parsers do
    case words do
      {:words, prefix, wid, carried} ->
        options = options(opts)

        acc =
          if :any in prefix or options == [],
            do: acc,
            else:
              put_in(
                acc.shared.parsers,
                MapSet.put(acc.shared.parsers, {prefix, options, acc.at})
              )

        {[{{:parsed, prefix, {:parsed, wid}, Enum.uniq(carried ++ options)}, state}], acc}

      _ ->
        {[{nil, state}], acc}
    end
  end

  defp called({:remote, "Elixir.Enum", "member?", 2}, [list, word], state, acc, ctx),
    do: member(word, list, state, acc, ctx)

  defp called({:remote, module, name, 2}, [word, list], state, acc, ctx)
       when {module, name} in [{"lists", "member"}, {"Elixir.Enum", "__in__"}],
       do: member(word, list, state, acc, ctx)

  defp called({:remote, "Elixir.Map", "merge", 2}, [a, b], state, acc, _ctx) do
    {{ma, oa}, {mb, ob}} = {fields(a), fields(b)}
    {[{map_of(Map.merge(ma, mb), oa or ob), state}], acc}
  end

  defp called({:remote, "Elixir.Map", "put", 3}, [map, {:const, key}, value], state, acc, _ctx) do
    {m, open?} = fields(map)
    {[{map_of(Map.put(m, key, value), open?), state}], acc}
  end

  defp called(nil, _args, state, acc, _ctx), do: {[{nil, state}], acc}

  defp called(call, args, state, acc, ctx) do
    {depth, evaluating} = ctx.depth

    cond do
      depth < @max_depth and follow?(call, args, state.said) ->
        into(target(call, ctx), args, state, acc, ctx)

      evaluating < @max_evaluate and length(args) <= 4 and consts?(args) ->
        {evaluated(target(call, ctx), args, state, acc, ctx), acc}

      true ->
        {[{nil, state}], acc}
    end
  end

  # A call is followed where it passes command words, and on a path that
  # knows command words also where it goes to the same module.
  defp follow?({:local, _, _}, _args, said) when said != %{}, do: true
  defp follow?(_call, args, said), do: Enum.any?(args, &carries?(&1, said))

  # Follows a call: the values its function returns, each with the
  # command words known on its path.
  defp into(at, args, state, acc, ctx) do
    {depth, evaluating} = ctx.depth

    {returns, shared} =
      follow(at, limit(args), state.said, {depth + 1, evaluating, ctx.stack}, acc.shared)

    acc = %{acc | shared: shared}

    if returns in [:none, :unknown] do
      {[{nil, state}], acc}
    else
      {returns, acc} = returns |> carried(state.said) |> at_most(acc)
      {Enum.map(returns, fn {v, said} -> {v, %{state | said: said}} end), acc}
    end
  end

  # What a path found matters only where its value holds it: other values
  # go on with the command words of the caller.
  defp carried(returns, said) do
    returns
    |> Enum.map(fn {v, found} ->
      if carries?(v, found), do: {v, found}, else: {v, said}
    end)
    |> Enum.uniq()
  end

  defp at_most(returns, acc) when length(returns) > @max_returns,
    do: {Enum.take(returns, @max_returns), put_in(acc.shared.truncated, true)}

  defp at_most(returns, acc), do: {returns, acc}

  # The constant that a call with constant arguments returns: the one
  # value that every path of its function returns.
  defp evaluated(at, args, state, acc, ctx) do
    {depth, evaluating} = ctx.depth

    case follow(at, args, %{}, {depth, evaluating + 1, ctx.stack}, acc.shared) do
      {[{{:const, _} = value, _said}], _shared} -> [{value, state}]
      _ -> [{nil, state}]
    end
  end

  # Whether a value holds words, or the text of a command word of the
  # path.
  defp carries?({kind, _, _, _}, _said) when kind in [:words, :word, :parsed], do: true
  defp carries?({:const, term}, said), do: said != %{} and said?(term, said, 2)
  defp carries?({:tuple, values}, said), do: Enum.any?(values, &carries?(&1, said))
  defp carries?({:map, map, _}, said), do: Enum.any?(Map.values(map), &carries?(&1, said))
  defp carries?({:fun, _, _, env}, said), do: Enum.any?(env, &carries?(&1, said))
  defp carries?(_value, _said), do: false

  defp said?(text, said, _depth) when is_binary(text), do: Map.has_key?(said, text)
  defp said?(_term, _said, 0), do: false

  defp said?({:tuple, items}, said, depth),
    do: Enum.any?(Enum.take(items, @max_items), &said?(&1, said, depth - 1))

  defp said?({:map, pairs}, said, depth),
    do: Enum.any?(Enum.take(pairs, @max_items), &said?(elem(&1, 1), said, depth - 1))

  defp said?(_term, _said, _depth), do: false

  # Membership of a word in a constant list of texts: each is a word, and
  # on each path where it is in the list, it is one of them. Of a known
  # text: whether it is one, which dispatches a command word.
  defp member({:word, _, _, _} = word, {:const, texts}, state, acc, _ctx) when is_list(texts) do
    {found, acc} =
      texts
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()
      |> Enum.map_reduce(acc, fn text, acc ->
        {state, acc} = recognize(word, text, state, acc)
        {{{:const, {:atom, "true"}}, state}, acc}
      end)

    {[{{:const, {:atom, "false"}}, state} | found], acc}
  end

  defp member({:const, text}, {:const, texts}, state, acc, ctx) when is_list(texts) do
    found? = text in texts
    state = if found?, do: marked(state, text, 0, ctx), else: state
    {[{{:const, {:atom, to_string(found?)}}, state}], acc}
  end

  defp member(_word, _list, state, acc, _ctx), do: {[{nil, state}], acc}

  # The long names of the options given to OptionParser.
  defp options({:const, opts}) when is_list(opts) do
    for {:tuple, [{:atom, kind}, switches]} <- opts,
        kind in ["strict", "switches"],
        is_list(switches),
        {:tuple, [{:atom, name}, _type]} <- switches,
        uniq: true,
        do: "--" <> String.replace(name, "_", "-")
  end

  defp options(_opts), do: []
end
