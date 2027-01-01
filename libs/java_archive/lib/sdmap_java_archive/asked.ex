# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Asked do
  @moduledoc """
  What the code of a method asks of values, however it is written: what holds of a value
  on each way out of a branch (`ways/3`), and what a `return` that several ways lead to
  returns on which of them (`returned/5`).

      status == PAID      PAID.equals(status)      switch (status) { case PAID: … }

  all ask whether `status` is `PAID`. A question is `{value, how, answers}`, with the
  values of `SdmapJavaArchive.DataFlow`: the value is one of the answers (`:in`) or none of
  them (`:not_in`).
  Whether a static field is a constant, only its class tells (`SdmapJavaArchive.Constants`).
  """

  alias SdmapJavaArchive.{ControlFlow, DataFlow, Descriptor}

  @type question :: {DataFlow.value(), :in | :not_in, [answer()]}

  @typedoc """
  A value, one that `equals` finds the same, what the field or method (`name()`) of
  each constant of a class holds, or the classes of the objects of a type.
  """
  @type answer ::
          DataFlow.value()
          | {:equal, DataFlow.value()}
          | {:each, String.t(), String.t()}
          | {:instance_of, String.t()}

  @typedoc "The instructions of the method by pc, its uses of values and its descriptor."
  @type method :: %{
          code: %{non_neg_integer() => ControlFlow.instruction()},
          uses: %{non_neg_integer() => DataFlow.use()},
          descriptor: String.t() | nil
        }

  @yes {:constant, "1"}
  @no {:constant, "0"}
  @whole ~w(I S B)
  @objects ~w(Ljava/lang/Integer; Ljava/lang/Long; Ljava/lang/Short; Ljava/lang/Byte;)
  @max_ways 8
  @max_asked 8
  # More answers than these say little, and there may be thousands.
  @max_answers 32

  @doc """
  What holds on the ways out of a block that ends with a branch, by their guards; nothing
  if that is not known. The flow that falls through a jump has the guard `"true"`.
  """
  @spec ways([{non_neg_integer(), ControlFlow.instruction()}], [String.t()], method()) ::
          %{String.t() => question() | nil}
  def ways(instructions, guards, method) do
    case List.last(instructions) do
      {pc, {:if, kind, rel, _}} when rel in [:eq, :ne] ->
        jump(kind, rel, pc, method)

      {pc, switch} when elem(switch, 0) == :switch ->
        switch(switch, pc, guards, method)

      _ ->
        %{}
    end
  end

  defp jump(kind, rel, pc, method) do
    with %{tests: tests} <- method.uses[pc],
         {_, _, _} = question <- question(kind, tests, method) do
      other = if kind == :same, do: unlike(question, method), else: opposite(question)

      if rel == :eq,
        do: %{"true" => other, "false" => question},
        else: %{"true" => question, "false" => other}
    else
      _ -> %{}
    end
  end

  @doc """
  For which constants that a caller gives a parameter, or a field of `this`, a jump goes
  each way, by the guards. It also asks for a class, for the type of the object in a
  parameter (`instanceof`), or by the `equals` of any object, which does not tell what the
  code knows of the value from then on (`ways/3`).
  """
  @spec given([{non_neg_integer(), ControlFlow.instruction()}], method()) ::
          %{String.t() => question()}
  def given(instructions, method) do
    with {pc, {:if, kind, rel, _}} when kind != :null and rel in [:eq, :ne] <-
           List.last(instructions),
         %{tests: tests} <- method.uses[pc],
         {_, _, _} = question <-
           opposite(typed(Enum.at(instructions, -2), method)) || decided(kind, tests, method) do
      if rel == :eq,
        do: %{"true" => opposite(question), "false" => question},
        else: %{"true" => question, "false" => opposite(question)}
    else
      _ -> %{}
    end
  end

  # What holds where the `instanceof` of a parameter is true.
  defp typed({pc, {:instanceof, class}}, method) when class not in [nil, "java.lang.Object"] do
    case method.uses[pc] do
      %{returns: {:parameter, _} = value} -> {{:class_of, value}, :in, [{:instance_of, class}]}
      _ -> nil
    end
  end

  defp typed(_instruction, _method), do: nil

  defp decided(:zero, [{:result, pc} = value], method) do
    case {method.code[pc], method.uses[pc]} do
      {{:call, _, _}, %{tests: [one, other]}} ->
        :same |> decided([one, other], method) |> opposite()

      _ ->
        from_caller(value, @no, method)
    end
  end

  defp decided(:zero, [value], method), do: from_caller(value, @no, method)

  defp decided(_kind, [one, other], method),
    do: from_caller(one, other, method) || from_caller(other, one, method)

  defp from_caller(value, constant, method) do
    if (constant?(constant) or match?({:class, _}, constant)) and from_caller?(value, method),
      do: {value, :in, [constant]}
  end

  defp from_caller?({:parameter, _}, _method), do: true
  defp from_caller?({:field, _, :this}, _method), do: true
  defp from_caller?({:result, pc}, method), do: match?(%{object: :this}, method.uses[pc])
  defp from_caller?(_value, _method), do: false

  # What holds where the jump finds its values the same.
  defp question(:null, [value], _method), do: one_of(value, {:constant, "null"})

  defp question(kind, [one, other], method) when kind in [:compare, :same],
    do: same(one, other, method)

  defp question(:zero, [value], method) do
    case type(value, method) do
      "Z" -> value |> truth(method) |> opposite()
      type when type in @whole -> one_of(value, {:constant, "0"})
      _ -> nil
    end
  end

  defp question(_kind, _tests, _method), do: nil

  # Where `==` finds two objects, they may still be equal, such as two texts. Only a constant
  # of an enum is the one object with its value, and `null` is none.
  defp unlike({_, _, [{:constant, "null"}]} = question, _method), do: opposite(question)

  defp unlike({value, :in, [{:static, _, _} = constant]}, method) do
    if own?(constant, type(value, method)),
      do: {value, :not_in, [constant]},
      else: {value, :not_in, [{:equal, constant}]}
  end

  defp unlike(_question, _method), do: nil

  # What holds where a boolean is true, a `1` in the code. What other methods of the JDK answer tells nothing.
  defp truth({:result, pc} = value, method) do
    case {method.code[pc], method.uses[pc]} do
      {{:call, _, _}, %{tests: [one, other]}} -> equal(one, other, method)
      {{:call, {"java." <> _, _, _}, _}, _} -> nil
      _ -> one_of(value, @yes)
    end
  end

  defp truth(value, _method), do: one_of(value, @yes)

  # `equals` is the same as `==` only for constants of an enum, texts and numbers.
  defp equal(one, other, method) do
    types = for value <- [one, other], do: type(value, method)
    if comparable?(types, [one, other]), do: one |> same(other, method) |> equal()
  end

  # Of other objects with a constant in a static field, their own `equals` decides.
  defp equal({value, how, [{:static, _, _} = constant]}), do: {value, how, [{:equal, constant}]}
  defp equal(question), do: question

  defp comparable?([type, type], values) when is_binary(type),
    do: type in ["Ljava/lang/String;" | @objects] or Enum.any?(values, &own?(&1, type))

  defp comparable?(_types, _values), do: false

  # Whether it is in a static field of its own type, as the constants of an enum are.
  defp own?({:static, class, _}, type) when is_binary(type),
    do: Descriptor.field(type) == {:ok, class}

  defp own?(_value, _type), do: false

  defp same(one, other, method) do
    case Enum.find([other, one], &constant?/1) || Enum.find([other, one], &held?(&1, method)) do
      nil -> nil
      ^other -> one_of(one, other)
      ^one -> one_of(other, one)
    end
  end

  defp constant?({:constant, text}), do: text != "…"
  defp constant?(value), do: match?({:static, _, _}, value)

  # What a constant holds, or an object that may be one: by a field or a method, or in an
  # object for a number.
  defp held?({:field, _, of}, _method), do: constant_or_given?(of)

  defp held?({:result, pc}, method) do
    case {method.uses[pc], method.code[pc]} do
      {%{on: nil, from: [value]}, {:call, {"java.lang." <> _, "valueOf", _}, _}} ->
        held?(value, method)

      {%{on: of, from: []}, _} ->
        constant_or_given?(of)

      {%{object: of}, _} ->
        constant_or_given?(of)

      _ ->
        false
    end
  end

  defp held?(_value, _method), do: false

  defp constant_or_given?(of), do: match?({:static, _, _}, of) or match?({:parameter, _}, of)

  defp one_of(value, answer), do: if(asked?(value), do: {value, :in, [answer]})

  # Only a value that the code gets from somewhere is asked for.
  defp asked?({kind, _}) when kind in [:constant, :class, :computed], do: false
  defp asked?(value), do: value != :unknown and not match?({:static, _, _}, value)

  defp opposite({value, :in, answers}), do: {value, :not_in, answers}
  defp opposite({value, :not_in, answers}), do: {value, :in, answers}
  defp opposite(nil), do: nil

  # The type of a value, by its descriptor.
  defp type({:result, pc}, method) do
    case method.code[pc] do
      {:call, {_, _, descriptor}, _} -> descriptor |> String.split(")") |> List.last()
      {:get, {_, _, descriptor}} -> descriptor
      _ -> nil
    end
  end

  defp type({:parameter, i}, %{descriptor: descriptor}) when is_binary(descriptor) do
    ~r/\[*(?:L[^;]*;|[A-Z])/ |> Regex.scan(parameters(descriptor)) |> Enum.at(i, [nil]) |> hd()
  end

  defp type({:static, class, _name}, _method), do: "L" <> String.replace(class, ".", "/") <> ";"
  defp type({:constant, <<?", _::binary>>}, _method), do: "Ljava/lang/String;"
  defp type(_value, _method), do: nil

  defp parameters(descriptor),
    do: descriptor |> String.split(")") |> hd() |> String.trim_leading("(")

  ## Switches

  defp switch(switch, pc, guards, method) do
    with {value, answer} <- switched(switch, pc, method), true <- asked?(value) do
      cases =
        for "case " <> labels = guard <- guards,
            into: %{},
            do: {guard, labels |> String.split(", ") |> Enum.map(answer)}

      other = {value, :not_in, cases |> Map.values() |> Enum.concat()}
      Map.new(guards, &{&1, if(cases[&1], do: {value, :in, cases[&1]}, else: other)})
    else
      _ -> %{}
    end
  end

  # The value of a switch and what its labels stand for: for an enum, the number of the
  # constant until `SdmapJavaArchive.Switches.name/1`.
  defp switched(switch, pc, method) do
    answer =
      case switch do
        {:switch, _, _, _, {enum, _}} -> &{:static, enum, &1}
        {:switch, _, [{{_, "\"" <> _}, _} | _]} -> &{:constant, &1}
        {:switch, _, [{number, _} | _]} when is_integer(number) -> &{:constant, &1}
        _ -> nil
      end

    with %{tests: [value]} <- method.uses[pc], true <- answer != nil, do: {value, answer}
  end

  ## Returns

  @doc """
  What the returns that several ways lead to return, by their pc: each value with the
  questions that hold where it is returned, and `:cut` if a bound left some out; or, where a loop looks for the constant of a class
  that holds a value, `{:each, class}` for each of them, with what holds of it. Where a loop begins, nothing is known.
  `blocks` have their instructions, `succs` their ways, and `caught` are the blocks where handlers start.
  """
  @spec returned(
          [map()],
          [[{non_neg_integer(), String.t() | nil}]],
          [non_neg_integer()],
          method()
        ) ::
          %{non_neg_integer() => [{DataFlow.value() | {:each, String.t()}, [question() | :cut]}]}
  def returned(blocks, succs, caught, method) do
    code = blocks |> Enum.zip(succs) |> Enum.with_index()

    returns =
      for {%{instrs: instructions}, i} <- Enum.with_index(blocks),
          {pc, :return} <- [List.last(instructions)],
          %{returns: value} <- [method.uses[pc]],
          do: {i, pc, value, length(instructions) == 1}

    equal =
      for {_, pc, {:result, at} = value, _} <- returns,
          match?(%{tests: _}, method.uses[at]),
          {_, _, _} = question <- [truth(value, method)],
          into: %{},
          do: {pc, [{@no, [opposite(question)]}, {@yes, [question]}]}

    typed =
      for %{instrs: instructions} <- blocks,
          {pc, :return} <- [List.last(instructions)],
          {_, _, _} = question <- [typed(Enum.at(instructions, -2), method)],
          into: equal,
          do: {pc, [{@no, [opposite(question)]}, {@yes, [question]}]}

    joined =
      for {i, pc, value, true} <- returns, not match?({:result, _}, value), into: %{}, do: {i, pc}

    ways = if joined == %{}, do: %{}, else: by_way(code, caught, method, joined)
    code |> found(method) |> Map.merge(typed) |> Map.merge(ways)
  end

  # `for (Code c : values()) if (c.value == number) return c;`: the variable that a branch
  # has just compared by what it holds is returned.
  defp found(code, method) do
    returns =
      for {{%{instrs: [{_, {:load, slot}}, {pc, :return}]}, _}, i} <- code,
          into: %{},
          do: {i, {slot, pc}}

    ways =
      for {{block, ways}, _} <- code,
          {to, guard} <- ways,
          at = returns[to],
          do: {at, guard, block}

    for {{slot, pc}, into} <- Enum.group_by(ways, &elem(&1, 0), &Tuple.delete_at(&1, 0)),
        [{class, question}] <- [into |> Enum.map(&compared(&1, slot, method)) |> Enum.uniq()],
        into: %{},
        do: {pc, [{{:each, class}, [question]}]}
  end

  # From the last store on, the variable is the same.
  defp compared({guard, %{instrs: instructions}}, slot, method) do
    instructions =
      instructions
      |> Enum.chunk_by(&match?({_, {:store, ^slot}}, &1))
      |> List.last()

    held =
      instructions
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.find_value(fn
        [{_, {:load, ^slot}}, {pc, {:get, {class, name, _}}}] ->
          {pc, class, name}

        [{_, {:load, ^slot}}, {pc, {:call, {class, name, "()" <> _}, _}}] ->
          {pc, class, name <> "()"}

        _ ->
          nil
      end)

    with {at, class, name} <- held,
         {pc, {:if, kind, rel, _}} <- List.last(instructions),
         true <- {rel, guard} in [{:eq, "false"}, {:ne, "true"}] or kind == :zero,
         [_, _] = values <- sides(kind, rel, guard, pc, method),
         [value] <- values -- [{:result, at}],
         true <- asked?(value) do
      {class, {value, :in, [{:each, class, name}]}}
    else
      _ -> nil
    end
  end

  # The two values that are the same on this way.
  defp sides(kind, _rel, _guard, pc, method) when kind in [:compare, :same],
    do: method.uses[pc][:tests]

  defp sides(:zero, rel, guard, pc, method) do
    with true <- {rel, guard} in [{:eq, "true"}, {:ne, "false"}],
         %{tests: [{:result, at}]} <- method.uses[pc],
         {{:call, _, _}, %{tests: [_, _] = values}} <- {method.code[at], method.uses[at]},
         true <- comparable?(Enum.map(values, &type(&1, method)), []),
         do: values,
         else: (_ -> nil)
  end

  defp sides(_kind, _rel, _guard, _pc, _method), do: nil

  # What holds at the start of each block, by the ways there.
  defp by_way(code, caught, method, returns) do
    heads = for {{_, ways}, i} <- code, {to, _} <- ways, to <= i, do: to
    open = Map.new([0 | caught] ++ heads, &{&1, [%{}]})

    {_, found} =
      Enum.reduce(code, {open, []}, fn {_, i} = at, {known, _} = so_far ->
        if here = known[i], do: onwards(at, here, returns, method, so_far), else: so_far
      end)

    for {pc, all} <- Enum.group_by(found, &elem(&1, 0), &elem(&1, 1)),
        values = by_value(all),
        Enum.any?(values, fn {value, asked} -> value != :unknown and asked != [] end),
        into: %{},
        do: {pc, values}
  end

  # What holds behind a block, for what holds at its start.
  defp onwards({{block, ways}, _i}, here, returns, method, so_far) do
    asked = ways(block.instrs, Enum.map(ways, &elem(&1, 1)), method)

    for {to, guard} <- ways, reduce: so_far do
      {known, found} ->
        now = Enum.map(here, &together(&1, asked[guard]))
        pc = returns[to]
        found = if pc, do: [{pc, {pushed(block), now}} | found], else: found
        {Map.update(known, to, now, &few(&1 ++ now)), found}
    end
  end

  defp by_value(all) do
    for {value, ways} <- Enum.group_by(all, &elem(&1, 0), &elem(&1, 1)),
        known <- ways |> Enum.concat() |> Enum.reject(&never?/1) |> few() do
      asked = for {asked, {how, answers}} <- known, do: {asked, how, answers}
      {value, Enum.sort(asked) ++ for({:cut, true} <- known, do: :cut)}
    end
    |> Enum.sort()
  end

  # A way that asks for two values of the same.
  defp never?(known), do: Enum.any?(known, &match?({_, {:in, []}}, &1))

  # Of more ways than these, only what holds on all of them. Where nothing holds on one,
  # the others tell nothing.
  defp few(ways) do
    ways = Enum.uniq(ways)

    cond do
      %{} in ways -> [%{}]
      %{cut: true} in ways -> [%{cut: true}]
      length(ways) > @max_ways -> [ways |> Enum.reduce(&either/2) |> Map.put(:cut, true)]
      true -> ways
    end
  end

  # What a block leaves for the return behind it.
  defp pushed(%{instrs: instructions}) do
    case instructions |> Enum.reject(&match?({_, {:goto, _}}, &1)) |> List.last() do
      {_, {:const, text, _}} -> {:constant, text}
      {_, {:get_static, {class, name, _}}} -> {:static, class, name}
      {pc, {:call, _, _}} -> {:result, pc}
      _ -> :unknown
    end
  end

  defp together(known, nil), do: known
  # Which of several values it was, the next question may see otherwise.
  defp together(known, {{:one_of, _}, _, _}), do: known

  defp together(known, {value, how, answers}) do
    case {known[value], {how, answers}} do
      {{:in, one}, {:in, other}} -> one_of_both(known, value, one, other)
      {{:in, one}, {:not_in, other}} -> Map.put(known, value, {:in, without(one, other)})
      {{:not_in, one}, {:in, other}} -> Map.put(known, value, {:in, without(other, one)})
      {{:not_in, one}, {:not_in, other}} -> put(known, value, {:not_in, Enum.uniq(one ++ other)})
      {_, now} -> put(known, value, now)
    end
  end

  # What is one of these and one of those is one of these that may be the same as one of
  # those: `2` and `PAID.code` may be. Whether two constants are, their class tells
  # (`SdmapJavaArchive.Constants`), so the way asks that too.
  defp one_of_both(known, value, one, other) do
    {these, those} = {alike(one, other), alike(other, one)}
    known = Map.put(known, value, {:in, Enum.min_by([these, those], &length/1)})
    constants = Enum.map(these ++ those, &plain/1)

    if these != [] and Enum.uniq(constants) == constants and Enum.all?(constants, &constant?/1),
      do: put(known, {:one_of, these}, {:in, those}),
      else: known
  end

  defp alike(some, others) do
    for answer <- some, Enum.any?(others, &(not different?(answer, &1))) do
      if plain(answer) in others, do: plain(answer), else: answer
    end
  end

  # Whether no value is both, whatever the classes of the constants say.
  defp different?({:constant, one}, {:constant, other}), do: one != other
  defp different?(_one, _other), do: false

  # Nothing is a constant without being equal to it.
  defp without(answers, others), do: answers -- (others ++ for({:equal, c} <- others, do: c))

  defp plain({:equal, constant}), do: constant
  defp plain(answer), do: answer

  # Only what holds on both ways.
  defp either(one, other) do
    for {value, a} <- one, b = other[value], reduce: %{} do
      known ->
        case {a, b} do
          {same, same} -> Map.put(known, value, same)
          {{:in, a}, {:in, b}} -> put(known, value, {:in, Enum.uniq(a ++ b)})
          {{:in, a}, {:not_in, b}} -> put(known, value, {:not_in, unlike_all(b, a)})
          {{:not_in, a}, {:in, b}} -> put(known, value, {:not_in, unlike_all(a, b)})
          {{:not_in, a}, {:not_in, b}} -> put(known, value, {:not_in, a -- (a -- b)})
          _ -> known
        end
    end
  end

  defp unlike_all(answers, others),
    do: Enum.filter(answers, fn a -> Enum.all?(others, &different?(a, &1)) end)

  defp put(known, value, {_, []}), do: Map.delete(known, value)

  defp put(known, value, {_, answers}) when length(answers) > @max_answers,
    do: known |> Map.delete(value) |> Map.put(:cut, true)

  defp put(known, value, _asked)
       when map_size(known) >= @max_asked and not is_map_key(known, value),
       do: Map.put(known, :cut, true)

  defp put(known, value, asked), do: Map.put(known, value, asked)
end
