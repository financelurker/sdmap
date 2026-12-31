# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Switches do
  @moduledoc """
  The switches that javac takes apart, put together again as the source
  has them: `case "one"` instead of a search by `hashCode()` and
  `equals()`, `case RED` instead of an `ordinal()`, `case Circle` instead
  of the number of a type pattern.

  `read/3` works on the instructions of one method, before
  `SdmapJavaArchive.ControlFlow` makes a graph of them. What javac added
  becomes `:nothing`, and a switch gets its labels and the value it is on.
  Code that does not have exactly the shapes of javac stays as it is. The
  names of an enum's constants are in other classes: `name/1` puts them in
  once all classes are read.

  Where the source has no `default` because the cases are complete, javac
  adds one that throws (`MatchException`), and a handler that wraps what
  the accessor of a record throws. Both are left out.
  """

  alias SdmapJavaArchive.{ClassFile, ControlFlow}

  @hash {:call, {"java.lang.String", "hashCode", "()I"}, :instance}
  @equals {:call, {"java.lang.String", "equals", "(Ljava/lang/Object;)Z"}, :instance}
  @null_check {:call,
               {"java.util.Objects", "requireNonNull", "(Ljava/lang/Object;)Ljava/lang/Object;"},
               :static}
  @no_match "java.lang.MatchException"
  # What javac threw before Java 21.
  @no_match_before "java.lang.IncompatibleClassChangeError"
  @map "$SwitchMap$"

  @typep code :: [{non_neg_integer(), ControlFlow.instruction()}]

  @doc """
  The instructions and the exception table with the switches put together.
  `class` is the class of the method, `locals` its local variables.
  """
  @spec read({code(), [ControlFlow.handler()]}, String.t() | nil, [ControlFlow.local()]) ::
          {code(), [ControlFlow.handler()]}
  def read({instructions, handlers}, class, locals) do
    if Enum.any?(instructions, &added?/1) do
      ctx = %{class: class, locals: locals, jumps: jumps(instructions)}
      instructions |> scan([], ctx) |> without_match(handlers)
    else
      {instructions, handlers}
    end
  end

  defp added?({_pc, {:switch, _, _}}), do: true
  defp added?({_pc, {:new, @no_match}}), do: true
  defp added?(_instruction), do: false

  defp jumps(instructions) do
    for {_, i} <- instructions, t <- ControlFlow.targets(i), into: MapSet.new(), do: t
  end

  defp scan([], done, _ctx), do: Enum.reverse(done)

  defp scan([{pc, {:switch, default, cases}} = switch | rest], done, ctx) do
    {done, switch, rest} =
      text(done, switch, rest) || type(done, switch, rest, ctx) || enum(done, switch, rest, ctx) ||
        {done, {pc, {:switch, default, cases |> written(default) |> characters(done, ctx)}}, rest}

    scan(rest, [switch | done], ctx)
  end

  defp scan([instruction | rest], done, ctx), do: scan(rest, [instruction | done], ctx)

  ## Texts

  # t = value; i = -1; switch (t.hashCode()) { … if (t.equals("a")) i = 0; … }
  # switch (i) { … }
  defp text([hash, load, start, minus, store | before], {pc, {:switch, default, _}}, rest) do
    with {_, @hash} <- hash,
         {_, {:load, value}} <- load,
         {_, {:store, index}} <- start,
         {_, {:const, "-1", _}} <- minus,
         {_, {:store, ^value}} <- store,
         {:ok, texts, search, {_, {:switch, default, cases}}, rest} <-
           search(rest, {value, index, default}, %{}, []) do
      {search ++ nothing([hash, load, start, minus, store]) ++ before,
       {pc, {:switch, default, cases |> labelled(texts) |> written(default)}}, rest}
    else
      _ -> nil
    end
  end

  defp text(_done, _switch, _rest), do: nil

  # The comparisons up to the second switch: the text of each number.
  defp search([{pc, {:load, i}} = load, {_, {:switch, _, _}} = switch | rest], at, texts, done)
       when at == {elem(at, 0), i, pc},
       do: {:ok, texts, nothing([switch, load]) ++ done, switch, rest}

  defp search(
         [
           {_, {:load, value}},
           {_, {:const, text, "Ljava/lang/String;"}},
           {_, @equals},
           {_, {:if, :zero, :eq, _}},
           {_, {:const, number, "I"}},
           {_, {:store, index}} | rest
         ] = code,
         {value, index, default} = at,
         texts,
         done
       ) do
    texts = Map.put(texts, number, text)
    here = code |> Enum.take(6) |> Enum.reverse() |> nothing()

    case rest do
      [{_, {:goto, ^default}} = goto | rest] ->
        search(rest, at, texts, nothing([goto]) ++ here ++ done)

      _ ->
        search(rest, at, texts, here ++ done)
    end
  end

  defp search(_code, _at, _texts, _done), do: nil

  ## Type patterns

  # t = value; i = 0; switch (typeSwitch(t, i)) { … }, where a case whose
  # `when` fails goes back with the number of the next one.
  defp type(
         [
           {_, {:type_switch, labels}} = call,
           {_, {:load, index}} = load,
           {_, {:load, value}} = loaded,
           {_, {:store, index}} = start,
           {_, {:const, "0", _}} = zero,
           {store, {:store, value}} = stored | before
         ],
         {pc, {:switch, default, cases}},
         rest,
         ctx
       ) do
    {checks, before} = null_check(before)
    names = labels |> Enum.with_index() |> Map.new(fn {l, i} -> {Integer.to_string(i), l} end)
    names = Map.put(names, "-1", "null")
    at = [store | Enum.map(checks, &elem(&1, 0))]
    on = if Enum.any?(at, &(&1 in ctx.jumps)), do: [], else: before

    {nothing([call, load]) ++ [loaded, start, zero, stored | nothing(checks)] ++ before,
     {pc, {:switch, default, cases |> labelled(names) |> written(default), on}}, rest}
  end

  defp type(_done, _switch, _rest, _ctx), do: nil

  # dup, requireNonNull, pop
  defp null_check([{_, :other} = pop, {_, @null_check} = check, {_, :other} = dup | before]),
    do: {[pop, check, dup], before}

  defp null_check(before), do: {[], before}

  ## Enums

  # switch (Outer$1.$SwitchMap$Color[value.ordinal()]) { … }, or on the
  # ordinal() itself for an enum of the same source file.
  defp enum(
         [{_, :array_load} = load, {_, {:call, {enum, "ordinal", "()I"}, _}} = call | before],
         {pc, {:switch, default, cases}},
         rest,
         _ctx
       ) do
    case Enum.split_while(before, &(not map?(&1))) do
      {value, [{_, {:get_static, {map, _, _}}} = get | before]} ->
        {nothing([load, call]) ++ value ++ nothing([get]) ++ before,
         {pc, {:switch, default, cases, value, {enum, map}}}, rest}

      _ ->
        nil
    end
  end

  defp enum(
         [{_, {:call, {enum, "ordinal", "()I"}, _}} = call | before],
         {pc, {:switch, default, cases}},
         rest,
         %{class: class}
       )
       when is_binary(class) do
    if outermost(enum) == outermost(class),
      do:
        {nothing([call]) ++ before,
         {pc, {:switch, default, written(cases, default), before, {enum, nil}}}, rest}
  end

  defp enum(_done, _switch, _rest, _ctx), do: nil

  defp map?({_, {:get_static, {_, @map <> _, _}}}), do: true
  defp map?(_instruction), do: false

  defp outermost(class), do: class |> String.split("$", parts: 2) |> hd()

  ## Characters

  defp characters(cases, [value | _], ctx) do
    if char?(value, ctx.locals) and Enum.all?(cases, fn {c, _} -> character(c) != nil end),
      do: for({c, target} <- cases, do: {{c, character(c)}, target}),
      else: cases
  end

  defp characters(cases, [], _ctx), do: cases

  defp char?({pc, {:load, slot}}, locals),
    do: match?({_, "C"}, ControlFlow.local(locals, slot, pc))

  defp char?({_, {:call, {_, _, descriptor}, _}}, _), do: String.ends_with?(descriptor, ")C")
  defp char?({_, {get, {_, _, "C"}}}, _locals) when get in [:get, :get_static], do: true
  defp char?(_instruction, _locals), do: false

  @doc "A character as Java writes it (`'a'`), `nil` for one that is not plain."
  @spec character(integer()) :: String.t() | nil
  def character(c) when c in [?', ?\\], do: <<?', ?\\, c, ?'>>
  def character(?\n), do: "'\\n'"
  def character(?\r), do: "'\\r'"
  def character(?\t), do: "'\\t'"
  def character(c) when c in 32..126, do: <<?', c, ?'>>
  def character(_c), do: nil

  ## What javac adds for complete cases

  defp without_match(instructions, handlers) do
    throws = throws(instructions, %{})
    {wrapping, handlers} = Enum.split_with(handlers, &(throws[elem(&1, 2)] == :wraps))

    instructions =
      Enum.map(instructions, fn {pc, instruction} ->
        {pc, without_default(instruction, throws)}
      end)

    kept = jumps(instructions)

    gone =
      for({pc, :throws} <- throws, pc not in kept, do: pc) ++ Enum.map(wrapping, &elem(&1, 2))

    {without(instructions, MapSet.new(gone), false), handlers}
  end

  # Where the code only throws that no case matches, and where a handler
  # only wraps what it caught in that.
  defp throws([], found), do: found

  defp throws([{pc, instruction} | rest] = code, found) do
    kind =
      case instruction do
        {:new, class} when class in [@no_match, @no_match_before] -> throws(code)
        {:store, _} -> wraps(code)
        _ -> nil
      end

    throws(rest, if(kind, do: Map.put(found, pc, kind), else: found))
  end

  defp throws(code) do
    case for({_, i} <- Enum.take(code, 6), do: i) do
      [{:new, c}, :other, {:const, "null", _}, {:const, "null", _}, {:call, {c, _, _}, _}, :throw] ->
        :throws

      [{:new, c}, :other, {:call, {c, "<init>", "()V"}, _}, :throw | _] ->
        :throws

      _ ->
        nil
    end
  end

  defp wraps(code) do
    case for({_, i} <- Enum.take(code, 8), do: i) do
      [
        {:store, e},
        {:new, @no_match},
        :other,
        {:load, e},
        {:call, {_, "toString", _}, _},
        {:load, e},
        {:call, {@no_match, _, _}, _},
        :throw
      ] ->
        :wraps

      _ ->
        nil
    end
  end

  defp without_default(switch, throws) when elem(switch, 0) == :switch do
    if throws[elem(switch, 1)] == :throws, do: put_elem(switch, 1, nil), else: switch
  end

  defp without_default(instruction, _throws), do: instruction

  # The code without what runs from the places in `gone` to the next throw.
  defp without([], _gone, _inside?), do: []

  defp without([{pc, instruction} = here | rest], gone, inside?) do
    if inside? or pc in gone,
      do: [{pc, :nothing} | without(rest, gone, instruction != :throw)],
      else: [here | without(rest, gone, false)]
  end

  defp nothing(instructions), do: for({pc, _} <- instructions, do: {pc, :nothing})

  # The cases that the source has: a table of numbers fills its gaps with
  # the way of `default`.
  defp written(cases, default),
    do: Enum.reject(cases, fn {label, target} -> is_integer(label) and target == default end)

  defp labelled(cases, labels) do
    for {number, target} <- cases do
      case labels[Integer.to_string(number)] do
        nil -> {number, target}
        label -> {{number, label}, target}
      end
    end
  end

  ## The names of enum constants

  @doc """
  The classes with the names of the constants in the cases of a switch on
  an enum, where the classes have them.
  """
  @spec name([ClassFile.t()]) :: [ClassFile.t()]
  def name(classes) do
    by_name = Map.new(classes, &{&1.name, &1})

    for class <- classes do
      %{class | methods: Enum.map(class.methods, &named(&1, by_name))}
    end
  end

  defp named(%{control_flow: %{"nodes" => nodes, "edges" => edges} = flow} = method, classes) do
    names =
      for {%{"enum" => enum}, i} <- Enum.with_index(nodes),
          into: %{},
          do: {i, constants(enum, classes)}

    if names == %{} do
      method
    else
      fields =
        for {i, names} <- names, {number, name} <- names, into: %{} do
          {enum, _map} = Enum.at(nodes, i)["enum"]
          {"#{enum}##{number}", "#{enum}##{name}"}
        end

      nodes = Enum.map(nodes, &(&1 |> Map.delete("enum") |> with_fields(fields)))

      edges =
        edges
        |> Enum.map(&(&1 |> named_case(names[&1["from"]]) |> with_fields(fields)))
        |> Enum.sort_by(&{&1["from"], &1["to"], &1["guard"] || ""})

      %{method | control_flow: %{flow | "nodes" => nodes, "edges" => edges}}
    end
  end

  defp named(method, _classes), do: method

  defp named_case(%{"guard" => "case " <> numbers} = edge, %{} = names) do
    labels = numbers |> String.split(", ") |> Enum.map_join(", ", &Map.get(names, &1, &1))
    %{edge | "guard" => "case " <> labels}
  end

  defp named_case(edge, _names), do: edge

  # What is asked of a value (`when`), with the constants by their names, or nothing if
  # one of them has none. No field is named like a number.
  defp with_fields(%{"when" => %{} = asked} = at, fields) do
    case named_answers(asked, fields) do
      nil -> Map.delete(at, "when")
      asked -> %{at | "when" => asked}
    end
  end

  defp with_fields(%{"when" => asked} = at, fields),
    do: %{at | "when" => for(q <- asked, named = named_answers(q, fields), do: named)}

  defp with_fields(%{"by_way" => ways} = at, fields),
    do: %{at | "by_way" => Enum.map(ways, &with_fields(&1, fields))}

  defp with_fields(at, _fields), do: at

  defp named_answers(question, fields) do
    how = if is_map_key(question, "in"), do: "in", else: "not_in"
    named = Enum.map(question[how], &named_answer(&1, fields))
    if %{"static" => nil} not in named, do: %{question | how => named}
  end

  defp named_answer(%{"static" => field} = answer, fields),
    do: if(field =~ ~r/#\d/, do: %{"static" => fields[field]}, else: answer)

  defp named_answer(answer, _fields), do: answer

  # The constants by their number: the order of the enum's fields, or that
  # in which the class of the map numbers them, from 1.
  defp constants({enum, nil}, classes) do
    case classes[enum] do
      nil -> %{}
      class -> numbered(for(f <- class.fields, "enum" in f.access, do: f.name), 0)
    end
  end

  defp constants({enum, map}, classes) do
    initializers = for c <- List.wrap(classes[map]), m <- c.methods, m.name == "<clinit>", do: m

    names =
      for %{control_flow: %{"nodes" => nodes}} <- initializers,
          %{"method" => key, "on" => %{"static" => constant}} <- nodes,
          key == enum <> "#ordinal()I",
          do: constant |> String.split("#") |> List.last()

    numbered(names, 1)
  end

  defp numbered(names, first) do
    names |> Enum.with_index(first) |> Map.new(fn {name, i} -> {Integer.to_string(i), name} end)
  end
end
