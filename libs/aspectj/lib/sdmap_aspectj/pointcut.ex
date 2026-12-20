# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.Pointcut do
  @moduledoc """
  AspectJ pointcut expressions, as Spring AOP reads them: `parse/1` reads
  an expression into a tree, `match/3` checks it against the execution of
  a method (a join point), `print/1` writes a tree back.

  Supported designators:

    * `execution(modifiers? annotations? return-type declaring-type?.name(params) throws?)`
    * `within(type)`
    * `@annotation(type)`, `@within(type)`, `@target(type)`
    * `bean(name)`
    * `this(type)`, `target(type)`, `args(params)`, `@args(types)`
    * references to named pointcuts, such as `service()` or
      `com.shop.Pointcuts.audited(audited)`
    * `&&`, `||`, `!` (also `and`, `or`, `not`) and parentheses

  Type patterns use `*` (any part of a name), `..` (any packages) and
  `+` (the type or its sub-types); generics are ignored. A type in
  `@annotation`, `this`, `args` and the like may be the name of a
  parameter of the advice, which `bindings` resolves to its type.

  `match/3` gives `:yes`, `:no`, `:maybe` or `{:unresolved, reason}`:

    * `:maybe` where the outcome depends on the run: `this`, `target`,
      `args`, `@target` and `@args` are checked against the declared
      types only.
    * `{:unresolved, reason}` for what cannot be decided without
      guessing: `cflow`, `cflowbelow` and `if()` depend on the call
      path; `call`, `get`, `set`, `handler`, `initialization` and other
      AspectJ designators are not supported by Spring AOP; a named
      pointcut that `resolve` does not know; and references in a cycle.

  The input is untrusted and only parsed, never executed: an expression
  is at most #{4096} bytes long and nests at most #{32} levels deep.
  """

  @max_length 4096
  @max_depth 32

  @runtime ~w(cflow cflowbelow if)
  @aspectj_only ~w(call get set handler initialization preinitialization staticinitialization
                   adviceexecution withincode lock unlock)
  @primitives ~w(boolean byte char short int long float double void)

  @typedoc "A pointcut, as `parse/1` reads it."
  @type t ::
          {:and, t(), t()}
          | {:or, t(), t()}
          | {:not, t()}
          | {:execution, signature()}
          | {:within, String.t()}
          | {:at_annotation, String.t()}
          | {:at_within, String.t()}
          | {:at_target, String.t()}
          | {:at_args, [String.t()]}
          | {:bean, String.t()}
          | {:this, String.t()}
          | {:target, String.t()}
          | {:args, [String.t()]}
          | {:ref, String.t(), [String.t()]}
          | {:unsupported, String.t()}

  @typedoc "The method pattern of `execution`."
  @type signature :: %{
          annotations: [String.t()],
          modifiers: [String.t()],
          returns: String.t(),
          declaring: String.t() | nil,
          name: String.t(),
          params: [String.t()]
        }

  @typedoc """
  The execution of a method: its class with the names of its super-types
  (the class itself included), name, parameter and return types,
  modifiers, the annotation types of the method and of the class, and the
  bean name, if any. Types are fully qualified, arrays end in `[]`.
  """
  @type join_point :: %{
          class: String.t(),
          supertypes: [String.t()],
          method: String.t(),
          parameters: [String.t()],
          returns: String.t(),
          modifiers: [String.t()],
          annotations: [String.t()],
          class_annotations: [String.t()],
          bean: String.t() | nil
        }

  @typedoc "The outcome of `match/3`."
  @type outcome :: :yes | :no | :maybe | {:unresolved, String.t()}

  @typedoc """
  Options of `match/3`:

    * `bindings`: the parameters of the advice or named pointcut, by
      name, as types
    * `package`: the package of the aspect, for simple type names
    * `resolve`: a function from the name of a named pointcut and its
      number of arguments to `{:ok, pointcut, bindings, package}` or
      `:error`
  """
  @type option ::
          {:bindings, %{String.t() => String.t()}}
          | {:package, String.t()}
          | {:resolve, (String.t(), non_neg_integer() -> {:ok, t(), map(), String.t()} | :error)}

  ## Parsing

  @doc """
  Reads a pointcut expression.

      iex> SdmapAspectJ.Pointcut.parse("execution(* com.shop..*(..)) && !bean(*Admin*)")
      {:ok,
       {:and,
        {:execution,
         %{annotations: [], modifiers: [], returns: "*", declaring: "com.shop..*",
           name: "*", params: [".."]}},
        {:not, {:bean, "*Admin*"}}}}

      iex> SdmapAspectJ.Pointcut.parse("within(com.shop..*) ||")
      {:error, "unexpected end of the expression"}
  """
  @spec parse(String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(text) when is_binary(text) do
    cond do
      byte_size(text) > @max_length -> {:error, "longer than #{@max_length} bytes"}
      not String.valid?(text) -> {:error, "not valid UTF-8"}
      true -> parse_text(text)
    end
  end

  defp parse_text(text) do
    with {:ok, tokens} <- tokenize(text, []),
         {:ok, tree, []} <- parse_or(tokens, 0) do
      {:ok, tree}
    else
      {:ok, _tree, [_ | _]} -> {:error, "unexpected text after the expression"}
      {:error, _} = error -> error
    end
  end

  # Tokens: :and, :or, :not, :open, :close, {:call, name, argument text}.
  defp tokenize(<<>>, acc), do: {:ok, Enum.reverse(acc)}
  defp tokenize(<<c, rest::binary>>, acc) when c in ~c" \t\r\n", do: tokenize(rest, acc)
  defp tokenize("&&" <> rest, acc), do: tokenize(rest, [:and | acc])
  defp tokenize("||" <> rest, acc), do: tokenize(rest, [:or | acc])
  defp tokenize("!" <> rest, acc), do: tokenize(rest, [:not | acc])
  defp tokenize("(" <> rest, acc), do: tokenize(rest, [:open | acc])
  defp tokenize(")" <> rest, acc), do: tokenize(rest, [:close | acc])

  defp tokenize(text, acc) do
    {word, rest} = take_word(text, "")

    cond do
      word == "" ->
        {:error, "unexpected character #{inspect(String.first(text))}"}

      word == "and" ->
        tokenize(rest, [:and | acc])

      word == "or" ->
        tokenize(rest, [:or | acc])

      word == "not" ->
        tokenize(rest, [:not | acc])

      true ->
        call(word, String.trim_leading(rest), acc)
    end
  end

  defp call(word, "(" <> after_open, acc) do
    with {:ok, inner, rest} <- balanced(after_open, 1, "") do
      tokenize(rest, [{:call, word, String.trim(inner)} | acc])
    end
  end

  defp call(word, _rest, _acc), do: {:error, "expected ( after #{word}"}

  defp take_word(<<c, rest::binary>>, acc)
       when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in ~c"_$.@*",
       do: take_word(rest, <<acc::binary, c>>)

  defp take_word(rest, acc), do: {acc, rest}

  defp balanced(<<>>, _depth, _acc), do: {:error, "missing )"}
  defp balanced(")" <> rest, 1, acc), do: {:ok, acc, rest}

  defp balanced(")" <> rest, depth, acc), do: balanced(rest, depth - 1, acc <> ")")

  defp balanced("(" <> _rest, depth, _acc) when depth >= @max_depth,
    do: {:error, "nested deeper than #{@max_depth} levels"}

  defp balanced("(" <> rest, depth, acc), do: balanced(rest, depth + 1, acc <> "(")

  defp balanced(<<c::utf8, rest::binary>>, depth, acc),
    do: balanced(rest, depth, <<acc::binary, c::utf8>>)

  defp parse_or(tokens, depth) do
    with {:ok, left, rest} <- parse_and(tokens, depth) do
      parse_or_rest(left, rest, depth)
    end
  end

  defp parse_or_rest(left, [:or | rest], depth) do
    with {:ok, right, rest} <- parse_and(rest, depth),
         do: parse_or_rest({:or, left, right}, rest, depth)
  end

  defp parse_or_rest(left, rest, _depth), do: {:ok, left, rest}

  defp parse_and(tokens, depth) do
    with {:ok, left, rest} <- parse_unary(tokens, depth) do
      parse_and_rest(left, rest, depth)
    end
  end

  defp parse_and_rest(left, [:and | rest], depth) do
    with {:ok, right, rest} <- parse_unary(rest, depth),
         do: parse_and_rest({:and, left, right}, rest, depth)
  end

  defp parse_and_rest(left, rest, _depth), do: {:ok, left, rest}

  defp parse_unary(_tokens, depth) when depth >= @max_depth,
    do: {:error, "nested deeper than #{@max_depth} levels"}

  defp parse_unary([:not | rest], depth) do
    with {:ok, inner, rest} <- parse_unary(rest, depth + 1), do: {:ok, {:not, inner}, rest}
  end

  defp parse_unary([:open | rest], depth) do
    case parse_or(rest, depth + 1) do
      {:ok, inner, [:close | rest]} -> {:ok, inner, rest}
      {:ok, _inner, _rest} -> {:error, "missing )"}
      error -> error
    end
  end

  defp parse_unary([{:call, name, text} | rest], _depth) do
    with {:ok, primitive} <- primitive(name, text), do: {:ok, primitive, rest}
  end

  defp parse_unary([], _depth), do: {:error, "unexpected end of the expression"}
  defp parse_unary([token | _], _depth), do: {:error, "unexpected #{describe(token)}"}

  defp describe(:close), do: ")"
  defp describe(token), do: Atom.to_string(token)

  defp primitive("execution", text), do: signature(text)
  defp primitive("within", text), do: type_argument(:within, text)
  defp primitive("@annotation", text), do: type_argument(:at_annotation, text)
  defp primitive("@within", text), do: type_argument(:at_within, text)
  defp primitive("@target", text), do: type_argument(:at_target, text)
  defp primitive("this", text), do: type_argument(:this, text)
  defp primitive("target", text), do: type_argument(:target, text)
  defp primitive("bean", text), do: type_argument(:bean, text)
  defp primitive("args", text), do: {:ok, {:args, list(text)}}
  defp primitive("@args", text), do: {:ok, {:at_args, list(text)}}

  defp primitive(name, _text) when name in @runtime or name in @aspectj_only,
    do: {:ok, {:unsupported, name}}

  defp primitive("@" <> _ = name, _text), do: {:ok, {:unsupported, name}}

  defp primitive(name, text) do
    if String.contains?(name, "*") or String.ends_with?(name, "."),
      do: {:error, "unknown designator #{name}"},
      else: {:ok, {:ref, name, list(text)}}
  end

  defp type_argument(tag, text) do
    if text == "" or String.contains?(text, ","),
      do: {:error, "#{tag_name(tag)} takes one type"},
      else: {:ok, {tag, text}}
  end

  defp tag_name(tag), do: tag |> Atom.to_string() |> String.replace("at_", "@")

  # A list separated by commas at the top level; empty for "".
  defp list(""), do: []

  defp list(text) do
    text
    |> split_top(",")
    |> Enum.map(&String.trim/1)
  end

  defp split_top(text, sep) do
    {parts, current, _depth} =
      text
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn
        c, {parts, current, 0} when c == sep -> {[current | parts], "", 0}
        c, {parts, current, d} when c in ["(", "<"] -> {parts, current <> c, d + 1}
        c, {parts, current, d} when c in [")", ">"] -> {parts, current <> c, max(d - 1, 0)}
        c, {parts, current, d} -> {parts, current <> c, d}
      end)

    Enum.reverse([current | parts])
  end

  # execution(annotations? modifiers? return-type declaring.name(params) throws?)
  defp signature(text) do
    text = text |> strip_throws() |> String.trim()

    with {:ok, head, params} <- split_params(text),
         [_ | _] = words <- String.split(head),
         {annotations, words} = Enum.split_while(words, &String.starts_with?(&1, "@")),
         {modifiers, words} = Enum.split_while(words, &modifier?/1),
         [returns, qualified] <- words do
      {declaring, name} = split_name(qualified)

      {:ok,
       {:execution,
        %{
          annotations: Enum.map(annotations, &String.trim_leading(&1, "@")),
          modifiers: modifiers,
          returns: returns,
          declaring: declaring,
          name: name,
          params: list(params)
        }}}
    else
      {:error, _} = error -> error
      _ -> {:error, "cannot read the method pattern #{inspect(text)}"}
    end
  end

  defp strip_throws(text) do
    case String.split(text, ~r/\)\s+throws\s/, parts: 2) do
      [head, _throws] -> head <> ")"
      [text] -> text
    end
  end

  defp split_params(text) do
    if String.ends_with?(text, ")") do
      case :binary.match(text, "(") do
        {i, 1} ->
          head = binary_part(text, 0, i)
          params = binary_part(text, i + 1, byte_size(text) - i - 2)
          {:ok, String.trim(head), params}

        :nomatch ->
          {:error, "missing parameters in #{inspect(text)}"}
      end
    else
      {:error, "missing parameters in #{inspect(text)}"}
    end
  end

  defp modifier?(word),
    do:
      String.trim_leading(word, "!") in ~w(public protected private static final synchronized native abstract)

  # "com.shop..*Service.find*" → {"com.shop..*Service", "find*"};
  # "com.shop..*" → {"com.shop..*", "*"}; "find*" → {nil, "find*"}.
  defp split_name(qualified) do
    case :binary.matches(qualified, ".") do
      [] ->
        {nil, qualified}

      matches ->
        {i, 1} = List.last(matches)
        declaring = binary_part(qualified, 0, i)
        name = binary_part(qualified, i + 1, byte_size(qualified) - i - 1)

        if String.ends_with?(declaring, "."),
          do: {declaring <> "." <> name, "*"},
          else: {declaring, name}
    end
  end

  ## Printing

  @doc """
  Writes a pointcut as an expression that `parse/1` reads back.

      iex> {:ok, p} = SdmapAspectJ.Pointcut.parse("within(a.b..*)&&(bean(x)||!this(a.B))")
      iex> SdmapAspectJ.Pointcut.print(p)
      "within(a.b..*) && (bean(x) || !this(a.B))"
  """
  @spec print(t()) :: String.t()
  def print({:and, a, b}), do: "#{group(a, :and)} && #{right(b, :and)}"
  def print({:or, a, b}), do: "#{group(a, :or)} || #{right(b, :or)}"
  def print({:not, a}), do: "!" <> group(a, :not)
  def print({:execution, s}), do: "execution(#{print_signature(s)})"
  def print({:args, list}), do: "args(#{Enum.join(list, ", ")})"
  def print({:at_args, list}), do: "@args(#{Enum.join(list, ", ")})"
  def print({:ref, name, args}), do: "#{name}(#{Enum.join(args, ", ")})"
  def print({:unsupported, name}), do: "#{name}()"
  def print({tag, text}), do: "#{tag_name(tag)}(#{text})"

  # Operators group from the left: a right operand of the same operator
  # needs parentheses.
  defp right({op, _, _} = p, op), do: "(" <> print(p) <> ")"
  defp right(p, parent), do: group(p, parent)

  defp group({op, _, _} = p, parent) when op in [:and, :or] and op != parent,
    do: "(" <> print(p) <> ")"

  defp group({op, _, _} = p, :not) when op in [:and, :or], do: "(" <> print(p) <> ")"
  defp group(p, _parent), do: print(p)

  defp print_signature(s) do
    qualified =
      cond do
        s.declaring == nil -> s.name
        s.name == "*" and String.ends_with?(s.declaring, "..*") -> s.declaring
        true -> s.declaring <> "." <> s.name
      end

    (Enum.map(s.annotations, &("@" <> &1)) ++
       s.modifiers ++ [s.returns, "#{qualified}(#{Enum.join(s.params, ", ")})"])
    |> Enum.join(" ")
  end

  ## Matching

  @doc """
  Whether the pointcut selects the execution of a method (see
  `t:join_point/0` and `t:option/0`).

      iex> {:ok, p} = SdmapAspectJ.Pointcut.parse("execution(public * com.shop..*Service.*(..))")
      iex> jp = %{class: "com.shop.order.OrderService", supertypes: ["com.shop.order.OrderService"],
      ...>   method: "place", parameters: ["java.lang.String"], returns: "void",
      ...>   modifiers: ["public"], annotations: [], class_annotations: [], bean: "orderService"}
      iex> SdmapAspectJ.Pointcut.match(p, jp)
      :yes
      iex> {:ok, q} = SdmapAspectJ.Pointcut.parse("args(String) && cflow(execution(* *(..)))")
      iex> SdmapAspectJ.Pointcut.match(q, jp)
      {:unresolved, "cflow"}
  """
  @spec match(t(), join_point(), [option()]) :: outcome()
  def match(pointcut, join_point, opts \\ []) do
    ctx = %{
      jp: join_point,
      bindings: Keyword.get(opts, :bindings, %{}),
      package: Keyword.get(opts, :package),
      resolve: Keyword.get(opts, :resolve, fn _, _ -> :error end),
      stack: []
    }

    eval(pointcut, ctx)
  end

  defp eval({:and, a, b}, ctx), do: both(eval(a, ctx), eval(b, ctx))
  defp eval({:or, a, b}, ctx), do: either(eval(a, ctx), eval(b, ctx))
  defp eval({:not, a}, ctx), do: negate(eval(a, ctx))
  defp eval({:execution, s}, ctx), do: execution(s, ctx)
  defp eval({:within, t}, ctx), do: yes_no(type?(t, ctx.jp.class, ctx))
  defp eval({:at_annotation, t}, ctx), do: yes_no(annotated?(t, ctx.jp.annotations, ctx))
  defp eval({:at_within, t}, ctx), do: yes_no(annotated?(t, ctx.jp.class_annotations, ctx))
  defp eval({:bean, name}, ctx), do: yes_no(ctx.jp.bean != nil and glob?(name, ctx.jp.bean))

  defp eval({:at_target, t}, ctx),
    do: maybe_no(annotated?(t, ctx.jp.class_annotations, ctx))

  defp eval({tag, t}, ctx) when tag in [:this, :target],
    do: maybe_no(Enum.any?(ctx.jp.supertypes, &type?(t, &1, ctx)))

  defp eval({:args, patterns}, ctx), do: maybe_no(params?(patterns, ctx.jp.parameters, ctx))

  defp eval({:at_args, patterns}, ctx),
    do: maybe_no(params?(Enum.map(patterns, &at_args_pattern/1), ctx.jp.parameters, ctx))

  defp eval({:unsupported, name}, _ctx), do: {:unresolved, name}
  defp eval({:ref, name, args}, ctx), do: reference(name, args, ctx)

  defp at_args_pattern(".."), do: ".."
  defp at_args_pattern(_), do: "*"

  defp reference(name, args, ctx) do
    cond do
      name in ctx.stack ->
        {:unresolved, "cycle via #{name}"}

      length(ctx.stack) >= @max_depth ->
        {:unresolved, "named pointcuts nested deeper than #{@max_depth} levels"}

      true ->
        case ctx.resolve.(name, length(args)) do
          {:ok, pointcut, bindings, package} ->
            eval(pointcut, %{
              ctx
              | bindings: bindings,
                package: package,
                stack: [name | ctx.stack]
            })

          :error ->
            {:unresolved, "unknown pointcut #{name}"}
        end
    end
  end

  defp both(:no, _), do: :no
  defp both(_, :no), do: :no
  defp both({:unresolved, _} = u, _), do: u
  defp both(_, {:unresolved, _} = u), do: u
  defp both(:yes, :yes), do: :yes
  defp both(_, _), do: :maybe

  defp either(:yes, _), do: :yes
  defp either(_, :yes), do: :yes
  defp either({:unresolved, _} = u, _), do: u
  defp either(_, {:unresolved, _} = u), do: u
  defp either(:no, :no), do: :no
  defp either(_, _), do: :maybe

  defp negate(:yes), do: :no
  defp negate(:no), do: :yes
  defp negate(other), do: other

  defp yes_no(true), do: :yes
  defp yes_no(false), do: :no

  defp maybe_no(true), do: :maybe
  defp maybe_no(false), do: :no

  # The class must match the declaring type; if only a super-type does,
  # the method may be one that the super-type declares: :maybe.
  defp execution(s, ctx) do
    cond do
      not method?(s, ctx) -> :no
      s.declaring == nil or type?(s.declaring, ctx.jp.class, ctx) -> :yes
      Enum.any?(ctx.jp.supertypes, &type?(s.declaring, &1, ctx)) -> :maybe
      true -> :no
    end
  end

  defp method?(s, ctx) do
    jp = ctx.jp

    Enum.all?(s.annotations, &annotated?(&1, jp.annotations, ctx)) and
      Enum.all?(s.modifiers, &modifier_holds?(&1, jp.modifiers)) and
      type?(s.returns, jp.returns, ctx) and
      glob?(s.name, jp.method) and
      params?(s.params, jp.parameters, ctx)
  end

  defp modifier_holds?("!" <> m, modifiers), do: m not in modifiers
  defp modifier_holds?(m, modifiers), do: m in modifiers

  defp annotated?(pattern, annotations, ctx) do
    type = Map.get(ctx.bindings, pattern, pattern)
    Enum.any?(annotations, &type?(type, &1, ctx))
  end

  # Parameter patterns against parameter types, with ".." for any number.
  defp params?([], [], _ctx), do: true
  defp params?([".." | rest], types, ctx), do: any_suffix?(rest, types, ctx)
  defp params?([_ | _], [], _ctx), do: false
  defp params?([], [_ | _], _ctx), do: false

  defp params?([p | rest], [t | types], ctx),
    do: type?(Map.get(ctx.bindings, p, p), t, ctx) and params?(rest, types, ctx)

  defp any_suffix?(patterns, [], ctx), do: params?(patterns, [], ctx)

  defp any_suffix?(patterns, [_ | rest] = types, ctx),
    do: params?(patterns, types, ctx) or any_suffix?(patterns, rest, ctx)

  # A type pattern against a type name.
  defp type?(pattern, type, ctx) do
    pattern = pattern |> strip_generics() |> String.replace("...", "[]")

    cond do
      pattern == "*" ->
        true

      String.ends_with?(pattern, "+") ->
        base = String.trim_trailing(pattern, "+")
        # Only the class of the join point has known super-types.
        types = if type == ctx.jp.class, do: ctx.jp.supertypes, else: [type]
        Enum.any?(types, &type?(base, &1, ctx))

      String.ends_with?(pattern, "[]") != String.ends_with?(type, "[]") ->
        false

      String.ends_with?(pattern, "[]") ->
        type?(String.trim_trailing(pattern, "[]"), String.trim_trailing(type, "[]"), ctx)

      not String.contains?(pattern, ".") and not String.contains?(pattern, "*") ->
        simple?(pattern, type, ctx)

      true ->
        qualified?(String.split(pattern, "."), String.split(type, "."))
    end
  end

  defp strip_generics(pattern) do
    case String.split(pattern, "<", parts: 2) do
      [base, _] -> base
      [base] -> base
    end
  end

  defp simple?(name, type, ctx) do
    type == name or type == "java.lang." <> name or
      (ctx.package != nil and type == ctx.package <> "." <> name) or
      (name in @primitives and type == name)
  end

  # Segments of a qualified pattern; an empty segment (from "..") stands
  # for any number of segments.
  defp qualified?([], []), do: true
  defp qualified?([""], _rest), do: true
  defp qualified?(["" | ps], segments), do: any_tail?(ps, segments)
  defp qualified?([_ | _], []), do: false
  defp qualified?([], [_ | _]), do: false
  defp qualified?([p | ps], [s | ss]), do: glob?(p, s) and qualified?(ps, ss)

  defp any_tail?(ps, []), do: qualified?(ps, [])
  defp any_tail?(ps, [_ | rest] = segments), do: qualified?(ps, segments) or any_tail?(ps, rest)

  # A glob with `*` for any characters.
  defp glob?(pattern, text), do: glob_chars(String.to_charlist(pattern), String.to_charlist(text))

  defp glob_chars([], []), do: true
  defp glob_chars([?*], _), do: true
  defp glob_chars([?* | ps], text), do: glob_star(ps, text)
  defp glob_chars([p | ps], [p | ts]), do: glob_chars(ps, ts)
  defp glob_chars(_, _), do: false

  defp glob_star(ps, []), do: glob_chars(ps, [])
  defp glob_star(ps, [_ | rest] = text), do: glob_chars(ps, text) or glob_star(ps, rest)
end
