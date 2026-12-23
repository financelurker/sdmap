# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Words do
  @moduledoc """
  The commands of a command line that a function of a BEAM file tells
  apart: the words of its list of arguments that the code compares with
  constant texts, found by following the instructions of the function
  (`SdmapBeam.Code.program/2`) path by path, without running them.

  `walk/4` starts a function with abstract values for its arguments:
  `argv/0`, the list of words of a command line, or `constant/1`. It
  follows what the code does with them:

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
  next word of the same command. A value that the function computes from
  constants by a call is asked of `evaluate`, so that `strict:
  strict("query")` gives the options where `strict/1` returns a constant
  for `"query"`. The result lists the commands that the function
  compares the last word of, the options parsed for each list of words,
  the calls that pass words on (for the caller to follow), and what the
  function returns, for `evaluate`.

  At most #{20_000} instructions are followed per walk, commands have at
  most #{4} words of at most #{64} bytes each, and at most #{200}
  commands are kept; a walk that stops early has `truncated: true`.
  """

  alias SdmapBeam.Term

  @max_steps 20_000
  @max_words 4
  @max_word_bytes 64
  @max_commands 200
  # The most bits of a part of a word that a match compares or reads.
  @max_bits 8 * @max_word_bytes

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
  @is_nil 52
  @is_nonempty_list 56
  @select_val 59
  @jump 61
  @catch_op 62
  @move 64
  @get_list 65
  @get_tuple_element 66
  @put_list 69
  @call_fun 75
  @try 104
  @apply 112
  @trim 136
  @get_map_elements 158
  @get_hd 162
  @get_tl 163
  @put_tuple2 164
  @bs_start_match3 166
  @bs_get_position 167
  @bs_set_position 168
  @swap 169
  @bs_start_match4 170
  @init_yregs 172
  @call_fun2 178
  @bs_match 182

  # Failures, raises and `apply_last` end a path; tests only read their
  # operands.
  @ends [@func_info, 72, 73, 74, 107, 108, 113, 161, 180]
  @tests Enum.to_list(39..58) ++ [77, 114, 115, 129, 156, 157, 159]
  # After these, every x register holds something new.
  @clobbers [@send, 63, 105, 106, 160, @call_fun, @call_fun2, @apply]

  @parsers ~w(parse parse_head parse! parse_head!)

  @typedoc "What a register holds, as far as the walk follows it."
  @type value :: term()

  @typedoc """
  A call: of a function of the same module, or of a module by its atom
  (`"Elixir.SdmapCli.Query"`).
  """
  @type call :: {:local, String.t(), arity()} | {:remote, String.t(), String.t(), arity()}

  @typedoc "Gives the constant a call returns for constant arguments, if any."
  @type evaluate :: (call(), [Term.t()] -> {:ok, Term.t()} | :error)

  @typedoc "What a walk finds; see the module's documentation."
  @type result :: %{
          commands: [%{words: [String.t()], options: [String.t()]}],
          parsers: [%{words: [String.t()], options: [String.t()]}],
          calls: [%{call: call(), arguments: [value() | nil]}],
          returns: [value() | nil],
          truncated: boolean()
        }

  @doc "The words of a command line, as an argument of `walk/4`."
  @spec argv() :: value()
  def argv, do: {:words, [], :argv, []}

  @doc "A constant (`SdmapBeam.Term`), as an argument of `walk/4`."
  @spec constant(Term.t()) :: value()
  def constant(term), do: {:const, term}

  @doc "The constant a value stands for, if it is one."
  @spec constant_of(value() | nil) :: {:ok, Term.t()} | :error
  def constant_of({:const, term}), do: {:ok, term}
  def constant_of(_value), do: :error

  @doc """
  Walks the function `name/arity` of `program` with `arguments`, one
  value or `nil` for each; `nil` if the module has no such function.
  """
  @spec walk(SdmapBeam.Code.program(), {String.t(), arity()}, [value() | nil], evaluate()) ::
          result() | nil
  def walk(program, {_name, arity} = function, arguments, evaluate)
      when length(arguments) == arity do
    case Map.fetch(program.functions, function) do
      {:ok, code} ->
        code = List.to_tuple(code)

        labels =
          for {{@label, [{0, label}]}, pc} <- code |> Tuple.to_list() |> Enum.with_index(),
              into: %{},
              do: {label, pc}

        ctx = %{program: program, code: code, labels: labels, evaluate: evaluate}

        regs =
          for {value, i} <- Enum.with_index(arguments),
              value != nil,
              into: %{},
              do: {{:x, i}, value}

        state = %{regs: regs, known: %{}, ctxs: %{}}

        acc = %{
          steps: 0,
          seen: MapSet.new(),
          commands: %{},
          parsers: [],
          calls: [],
          returns: [],
          truncated: false
        }

        acc = run([{0, state}], acc, ctx)

        %{
          commands:
            acc.commands
            |> Enum.sort()
            |> Enum.map(fn {words, options} -> %{words: words, options: Enum.sort(options)} end),
          parsers: acc.parsers |> Enum.uniq() |> Enum.sort(),
          calls: acc.calls |> Enum.uniq() |> Enum.sort(),
          returns: Enum.uniq(acc.returns),
          truncated: acc.truncated
        }

      :error ->
        nil
    end
  end

  ## The walk

  defp run([], acc, _ctx), do: acc

  defp run([{pc, state} | queue], acc, ctx) do
    cond do
      acc.steps >= @max_steps ->
        %{acc | truncated: true}

      pc >= tuple_size(ctx.code) ->
        run(queue, acc, ctx)

      # Paths join only at labels, so only there a state seen before stops.
      elem(elem(ctx.code, pc), 0) == @label and MapSet.member?(acc.seen, {pc, state}) ->
        run(queue, acc, ctx)

      true ->
        seen =
          if elem(elem(ctx.code, pc), 0) == @label,
            do: MapSet.put(acc.seen, {pc, state}),
            else: acc.seen

        acc = %{acc | steps: acc.steps + 1, seen: seen}
        {next, acc} = step(elem(ctx.code, pc), pc, state, acc, ctx)
        run(next ++ queue, acc, ctx)
    end
  end

  defp step({@label, _}, pc, state, acc, _ctx), do: {[{pc + 1, state}], acc}

  defp step({@return, _}, _pc, state, acc, ctx),
    do: {[], %{acc | returns: [get(state, {3, 0}, ctx) | acc.returns]}}

  defp step({@jump, [label | _]}, _pc, state, acc, ctx), do: {goto(label, state, ctx), acc}
  defp step({op, _}, _pc, _state, acc, _ctx) when op in @ends, do: {[], acc}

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

  defp step({@bs_start_match3, operands}, pc, state, acc, ctx),
    do: start_match(operands, pc, state, acc, ctx)

  defp step({@bs_start_match4, [fail, live, src, dst]}, pc, state, acc, ctx),
    do: start_match([fail, src, live, dst], pc, state, acc, ctx)

  defp step({@bs_match, operands}, pc, state, acc, ctx),
    do: bs_match(operands, pc, state, acc, ctx)

  defp step({op, [y, label]}, pc, state, acc, ctx) when op in [@try, @catch_op] do
    state = put(state, y, nil)
    {[{pc + 1, state} | goto(label, clear_x(state), ctx)], acc}
  end

  defp step({@get_map_elements, [fail, _src, {:list, pairs}]}, pc, state, acc, ctx) do
    dsts = pairs |> Enum.drop(1) |> Enum.take_every(2)
    {[{pc + 1, Enum.reduce(dsts, state, &put(&2, &1, nil))} | goto(fail, state, ctx)], acc}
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
    {:ok, put(state, dst, if(consts?(values), do: {:const, {:tuple, terms(values)}}))}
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

  defp resolve(value, _state), do: value

  defp split({:words, words, wid, options}),
    do: {{:word, words, wid, options}, {:rest, words, wid, options}}

  defp split({:const, [h | t]}), do: {{:const, h}, {:const, t}}
  defp split(_value), do: {nil, nil}

  defp element({:parsed, words, wid, options}, 1), do: {:words, words, {:pos, wid}, options}

  defp element({:const, {:tuple, items}}, i) when i < length(items),
    do: {:const, Enum.at(items, i)}

  defp element(_value, _i), do: nil

  defp cons({:const, h}, {:const, t}) when is_list(t), do: {:const, [h | t]}
  defp cons(_h, _t), do: nil

  defp consts?(values), do: Enum.all?(values, &match?({:const, _}, &1))
  defp terms(values), do: Enum.map(values, fn {:const, t} -> t end)

  defp words?(value), do: match?({kind, _, _, _} when kind in [:words, :word, :parsed], value)

  ## Comparisons

  defp equal(equal?, [fail, a, b], pc, state, acc, ctx) do
    {va, vb} = {get(state, a, ctx), get(state, b, ctx)}

    case {va, vb} do
      {{:const, x}, {:const, y}} ->
        if x == y == equal?, do: {[{pc + 1, state}], acc}, else: {goto(fail, state, ctx), acc}

      {{:word, _, _, _} = word, {:const, text}} when is_binary(text) ->
        compared(equal?, word, text, fail, pc, state, acc, ctx)

      {{:const, text}, {:word, _, _, _} = word} when is_binary(text) ->
        compared(equal?, word, text, fail, pc, state, acc, ctx)

      {{:words, _, _, _} = words, {:const, texts}} when is_list(texts) ->
        compared(equal?, words, texts, fail, pc, state, acc, ctx)

      {{:const, texts}, {:words, _, _, _} = words} when is_list(texts) ->
        compared(equal?, words, texts, fail, pc, state, acc, ctx)

      _ ->
        {[{pc + 1, state} | goto(fail, state, ctx)], acc}
    end
  end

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
        {[{pc + 1, put(state, dst, {:bits, bin})}], acc}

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

      {:bits, bin} ->
        case Enum.reduce_while(commands, {:ok, bin, state}, &bits_command/2) do
          {:ok, rest, state} -> {[{pc + 1, put(state, c, {:bits, rest})}], acc}
          :fail -> {goto(fail, state, ctx), acc}
        end

      _ ->
        {[{pc + 1, clear_dsts(state, commands)} | goto(fail, state, ctx)], acc}
    end
  end

  defp bs_match(_operands, pc, state, acc, _ctx), do: {[{pc + 1, state}], acc}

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

  defp bits_command(_command, _acc), do: {:halt, :fail}

  defp take(bin, bits) when bits <= bit_size(bin) do
    <<v::size(^bits), rest::bitstring>> = bin
    {v, rest}
  end

  defp take(_bin, _bits), do: nil

  ## Recognized words

  defp recognize({:word, words, wid, options}, text, state, acc) do
    state = %{state | known: Map.put(state.known, wid, text)}
    command = words ++ [text]

    acc =
      if command?(command, text) and map_size(acc.commands) < @max_commands,
        do: %{
          acc
          | commands: Map.update(acc.commands, command, options, &Enum.uniq(&1 ++ options))
        },
        else: acc

    {state, acc}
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
    {result, state, acc} = called(call, args, state, acc, ctx)
    state = put(clear_x(state), {3, 0}, result)

    if tail?,
      do: {[], %{acc | returns: [result | acc.returns]}},
      else: {[{pc + 1, state}], acc}
  end

  defp called({:remote, "Elixir.OptionParser", name, 2}, [words, opts], state, acc, _ctx)
       when name in @parsers do
    case words do
      {:words, prefix, wid, carried} ->
        options = options(opts)

        acc =
          if :any in prefix or options == [],
            do: acc,
            else: %{acc | parsers: [%{words: prefix, options: options} | acc.parsers]}

        {{:parsed, prefix, {:parsed, wid}, Enum.uniq(carried ++ options)}, state, acc}

      _ ->
        {nil, state, acc}
    end
  end

  defp called({:remote, "Elixir.Enum", "member?", 2}, [list, word], state, acc, _ctx),
    do: member(word, list, state, acc)

  defp called({:remote, module, name, 2}, [word, list], state, acc, _ctx)
       when {module, name} in [{"lists", "member"}, {"Elixir.Enum", "__in__"}],
       do: member(word, list, state, acc)

  defp called(nil, _args, state, acc, _ctx), do: {nil, state, acc}

  defp called(call, args, state, acc, ctx) do
    cond do
      Enum.any?(args, &words?/1) ->
        passed = Enum.map(args, &if(words?(&1), do: &1))
        {nil, state, %{acc | calls: [%{call: call, arguments: passed} | acc.calls]}}

      length(args) <= 4 and consts?(args) ->
        case ctx.evaluate.(call, terms(args)) do
          {:ok, term} -> {{:const, term}, state, acc}
          _ -> {nil, state, acc}
        end

      true ->
        {nil, state, acc}
    end
  end

  # Membership of a word in a constant list of texts: each is a word.
  defp member({:word, _, _, _} = word, {:const, texts}, state, acc) when is_list(texts) do
    acc =
      texts
      |> Enum.filter(&is_binary/1)
      |> Enum.reduce(acc, fn text, acc -> elem(recognize(word, text, state, acc), 1) end)

    {nil, state, acc}
  end

  defp member(_word, _list, state, acc), do: {nil, state, acc}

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
