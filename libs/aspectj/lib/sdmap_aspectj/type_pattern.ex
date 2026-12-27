# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.TypePattern do
  @moduledoc """
  AspectJ type patterns, as in `within(..)` and the parts of an
  `execution(..)`: names with `*` and `..`, `+`, arrays, type arguments,
  annotations (`@Service *`, `@Mark(level=2)`), `!`, `&&`, `||` and
  parentheses.

  `parse/1` reads tokens (`tokenize/1`), `print/1` writes a pattern back,
  `prepare/2` readies it for many comparisons, and `match/3` compares it
  with a type (`type/1`).

  A match is `:yes`, `:no`, or `:maybe` where it needs to know more about a
  type than the `lookup` of the caller tells.
  """

  @max_depth 32
  @varargs "…"
  @boxes %{
    "boolean" => "java.lang.Boolean",
    "byte" => "java.lang.Byte",
    "char" => "java.lang.Character",
    "short" => "java.lang.Short",
    "int" => "java.lang.Integer",
    "long" => "java.lang.Long",
    "float" => "java.lang.Float",
    "double" => "java.lang.Double"
  }
  @primitives ["void" | Map.keys(@boxes)]

  @typedoc """
  A pattern as `parse/1` reads it. A `:type` has its name, its type
  arguments (`nil` for none), whether `+` follows, and `""`, `"[]"`
  (repeated) or `"…"` (varargs).
  """
  @type t ::
          {:type, String.t(), [t()] | nil, boolean(), String.t()}
          | {:not, t()}
          | {:and, t(), t()}
          | {:or, t(), t()}
          | {:plus, t()}
          | {:annotated, [annotation()], t()}

  @typedoc "An annotation pattern: whether negated, its type, its values (`{name, op, text}`)."
  @type annotation :: {boolean(), t(), [{String.t(), String.t(), String.t()}]}

  @typedoc "A pattern that `prepare/2` made."
  @type prepared :: tuple()

  @typedoc "A type that `type/1` made."
  @type type :: %{
          binary: String.t(),
          name: String.t(),
          segments: [String.t()],
          arguments: [type()] | nil,
          suffix: String.t()
        }

  @typedoc """
  What a caller knows about a type:

    * `supertypes`: the names of its super types, itself included
    * `complete`: whether these are all (the default)
    * `annotations`: its own annotations (`type` and `values`), or `nil`
    * `final`: whether nothing extends it
    * `interface`: whether it is an interface
    * `methods`: the methods it declares, as `{name, parameters}`, or `nil`
    * `subtypes`: the names of all types below it, or `nil` where there may
      be others
  """
  @type info :: %{
          required(:supertypes) => [String.t()],
          optional(:complete) => boolean(),
          optional(:annotations) => [map()] | nil,
          optional(:final) => boolean(),
          optional(:interface) => boolean(),
          optional(:methods) => [{String.t(), [String.t()]}] | nil,
          optional(:subtypes) => [String.t()] | nil
        }

  @typedoc "An annotation that `annotation/1` made."
  @type known_annotation :: %{
          type: type(),
          values: map(),
          inherited: boolean(),
          sure: boolean()
        }

  @typedoc "Finds what is known about a type by its binary name; `nil` for nothing."
  @type lookup :: (String.t() -> info() | nil)

  @type outcome :: :yes | :maybe | :no

  @typedoc "A name with wildcards that `glob/1` has read."
  @type glob :: :one | String.t() | {String.t(), [String.t()], String.t()}

  ## Tokens

  @typedoc "A token: a word (name with wildcards), a quoted text, or a sign."
  @type token :: {:word, String.t()} | {:text, String.t()} | atom()

  @doc false
  @spec tokenize(String.t()) :: {:ok, [token()]} | {:error, String.t()}
  def tokenize(text), do: tokens(text, [])

  signs = [
    {"&&", :and},
    {"||", :or},
    {"!=", :differs},
    {"!", :not},
    {"(", :open},
    {")", :close},
    {"<", :less},
    {">", :greater},
    {",", :comma},
    {"+", :plus},
    {"[]", :array},
    {"...", :varargs},
    {"?", :any},
    {"=", :equals},
    {"@", :at}
  ]

  defp tokens("", acc), do: {:ok, Enum.reverse(acc)}
  defp tokens(<<c, rest::binary>>, acc) when c in ~c" \t\r\n", do: tokens(rest, acc)

  defp tokens("\"" <> rest, acc) do
    case String.split(rest, "\"", parts: 2) do
      [text, rest] -> tokens(rest, [{:text, text} | acc])
      _ -> {:error, "missing \""}
    end
  end

  for {sign, token} <- signs do
    defp tokens(unquote(sign) <> rest, acc), do: tokens(rest, [unquote(token) | acc])
  end

  defp tokens(text, acc) do
    case Regex.run(~r/\A(?:[\p{L}\p{N}_$*\-]|\.(?!\.\.))+/u, text) do
      [word] ->
        rest = binary_part(text, byte_size(word), byte_size(text) - byte_size(word))
        tokens(rest, [word_token(word) | acc])

      nil ->
        {:error, "unexpected character #{inspect(String.first(text))}"}
    end
  end

  defp word_token("and"), do: :and
  defp word_token("or"), do: :or
  defp word_token("not"), do: :not
  defp word_token(word), do: {:word, word}

  ## Parsing

  @doc """
  Reads a whole text as one pattern.

      iex> SdmapAspectJ.TypePattern.parse("a..*Service+")
      {:ok, {:type, "a..*Service", nil, true, ""}}
      iex> SdmapAspectJ.TypePattern.parse("a.B || ")
      {:error, "unexpected end"}
  """
  @spec parse(String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(text) do
    with {:ok, tokens} <- tokenize(text) do
      case any(tokens, 0) do
        {:ok, pattern, []} -> {:ok, pattern}
        {:ok, _, [token | _]} -> {:error, "unexpected #{describe(token)}"}
        error -> error
      end
    end
  end

  @doc false
  @spec any([token()], non_neg_integer()) :: {:ok, t(), [token()]} | {:error, String.t()}
  def any(tokens, depth) do
    with {:ok, left, rest} <- all(tokens, depth), do: any_rest(left, rest, depth)
  end

  defp any_rest(left, [:or | rest], depth) do
    with {:ok, right, rest} <- all(rest, depth), do: any_rest({:or, left, right}, rest, depth)
  end

  defp any_rest(left, rest, _depth), do: {:ok, left, rest}

  defp all(tokens, depth) do
    with {:ok, left, rest} <- one(tokens, depth), do: all_rest(left, rest, depth)
  end

  defp all_rest(left, [:and | rest], depth) do
    with {:ok, right, rest} <- one(rest, depth), do: all_rest({:and, left, right}, rest, depth)
  end

  defp all_rest(left, rest, _depth), do: {:ok, left, rest}

  @doc false
  @spec one([token()], non_neg_integer()) :: {:ok, t(), [token()]} | {:error, String.t()}
  def one(_tokens, depth) when depth >= @max_depth,
    do: {:error, "nested deeper than #{@max_depth} levels"}

  def one(tokens, depth) do
    case annotations(tokens, depth) do
      {:ok, [], rest} ->
        plain(rest, depth)

      {:ok, annotations, rest} ->
        with {:ok, inner, rest} <- one(rest, depth + 1),
             do: {:ok, {:annotated, annotations, inner}, rest}

      error ->
        error
    end
  end

  defp plain([:not | rest], depth) do
    with {:ok, inner, rest} <- one(rest, depth + 1), do: {:ok, {:not, inner}, rest}
  end

  defp plain([:open | rest], depth) do
    case any(rest, depth + 1) do
      {:ok, inner, [:close | rest]} -> grouped(inner, rest)
      {:ok, _, _} -> {:error, "missing )"}
      error -> error
    end
  end

  defp plain([{:word, word} | rest], depth), do: named(word, rest, depth)
  defp plain([:any | rest], depth), do: bounded(rest, depth)
  defp plain([token | _], _depth), do: {:error, "unexpected #{describe(token)}"}
  defp plain([], _depth), do: {:error, "unexpected end"}

  defp grouped(inner, [:plus | rest]), do: {:ok, {:plus, inner}, rest}
  defp grouped(inner, rest), do: {:ok, inner, rest}

  # `? extends X` stays a text of its own: it matches only itself.
  defp bounded([{:word, bound} | rest], depth) when bound in ["extends", "super"] do
    with {:ok, type, rest} <- one(rest, depth + 1),
         do: {:ok, {:type, "? #{bound} #{print(type)}", nil, false, ""}, rest}
  end

  defp bounded(rest, _depth), do: {:ok, {:type, "?", nil, false, ""}, rest}

  defp named(word, [:less | rest], depth) do
    with {:ok, arguments, rest} <- arguments(rest, depth + 1, []),
         do: {:ok, plus_and_arrays(word, arguments, rest), elem(suffix(rest), 2)}
  end

  defp named(word, rest, _depth),
    do: {:ok, plus_and_arrays(word, nil, rest), elem(suffix(rest), 2)}

  defp plus_and_arrays(word, arguments, rest) do
    {plus, suffix, _} = suffix(rest)
    {:type, word, arguments, plus, suffix}
  end

  defp suffix([:plus | rest]), do: rest |> arrays("") |> Tuple.insert_at(0, true)
  defp suffix(rest), do: rest |> arrays("") |> Tuple.insert_at(0, false)

  defp arrays([:array | rest], acc), do: arrays(rest, acc <> "[]")
  defp arrays([:varargs | rest], acc), do: {acc <> @varargs, rest}
  defp arrays(rest, acc), do: {acc, rest}

  defp arguments(tokens, depth, acc) do
    case any(tokens, depth) do
      {:ok, a, [:comma | rest]} -> arguments(rest, depth, [a | acc])
      {:ok, a, [:greater | rest]} -> {:ok, Enum.reverse([a | acc]), rest}
      {:ok, _, _} -> {:error, "missing >"}
      error -> error
    end
  end

  @doc false
  # Annotation patterns in front of a type or a method: `@A`, `!@A`,
  # `@(A || B)`, `@A(name = value)`.
  @spec annotations([token()], non_neg_integer()) ::
          {:ok, [annotation()], [token()]} | {:error, String.t()}
  def annotations(tokens, depth, acc \\ [])

  def annotations([:not, :at | rest], depth, acc), do: annotation(true, rest, depth, acc)
  def annotations([:at | rest], depth, acc), do: annotation(false, rest, depth, acc)
  def annotations(rest, _depth, acc), do: {:ok, Enum.reverse(acc), rest}

  defp annotation(negated, [{:word, name} | rest], depth, acc) do
    {values, rest} = values(rest)
    annotations(rest, depth, [{negated, {:type, name, nil, false, ""}, values} | acc])
  end

  defp annotation(negated, [:open | _] = tokens, depth, acc) do
    with {:ok, type, rest} <- one(tokens, depth + 1),
         do: annotations(rest, depth, [{negated, type, []} | acc])
  end

  defp annotation(_, _, _, _), do: {:error, "expected a type after @"}

  # The values of an annotation; anything else in parentheses is a type.
  defp values([:open | rest] = tokens) do
    case value(rest, []) do
      {:ok, values, rest} -> {values, rest}
      :error -> {[], tokens}
    end
  end

  defp values(tokens), do: {[], tokens}

  defp value([{:word, name}, op, {kind, text} | rest], acc)
       when op in [:equals, :differs] and kind in [:word, :text],
       do: next_value(rest, [{name, if(op == :equals, do: "=", else: "!="), text} | acc])

  defp value([{:text, text} | rest], acc), do: next_value(rest, [{"value", "=", text} | acc])
  defp value(_, _), do: :error

  defp next_value([:comma | rest], acc), do: value(rest, acc)
  defp next_value([:close | rest], acc), do: {:ok, Enum.reverse(acc), rest}
  defp next_value(_, _), do: :error

  @doc false
  @spec describe(token()) :: String.t()
  def describe({_, text}), do: text
  def describe(:close), do: ")"
  def describe(:open), do: "("
  def describe(token), do: Atom.to_string(token)

  ## Printing

  @doc "Writes a pattern as a text that `parse/1` reads back."
  @spec print(t()) :: String.t()
  def print({:type, name, arguments, plus, suffix}) do
    arguments = if arguments, do: "<#{Enum.map_join(arguments, ", ", &print/1)}>", else: ""
    name <> arguments <> if(plus, do: "+", else: "") <> String.replace(suffix, @varargs, "...")
  end

  def print({:not, a}), do: "!" <> operand(a)
  def print({:and, a, b}), do: "#{left(a, :and)} && #{operand(b)}"
  def print({:or, a, b}), do: "#{left(a, :or)} || #{operand(b)}"
  def print({:plus, a}), do: "(#{print(a)})+"
  def print({:annotated, list, a}), do: "#{print_annotations(list)} #{operand(a)}"

  @doc false
  @spec print_annotations([annotation()]) :: String.t()
  def print_annotations(list), do: Enum.map_join(list, " ", &print_annotation/1)

  defp print_annotation({negated, type, values}) do
    type = if match?({:type, _, nil, false, ""}, type), do: print(type), else: "(#{print(type)})"

    values =
      if values == [],
        do: "",
        else: "(#{Enum.map_join(values, ", ", fn {n, op, v} -> ~s(#{n}#{op}"#{v}") end)})"

    if(negated, do: "!@", else: "@") <> type <> values
  end

  @doc false
  @spec operand(t()) :: String.t()
  def operand({:type, _, _, _, _} = a), do: print(a)
  def operand({:plus, _} = a), do: print(a)
  def operand(a), do: "(" <> print(a) <> ")"

  defp left({op, _, _} = a, op), do: print(a)
  defp left(a, _op), do: operand(a)

  ## Preparing

  @doc """
  Readies a pattern for `match/3`: a name without a package may be a
  primitive, or in `java.lang` or `package`.
  """
  @spec prepare(t(), String.t() | nil) :: prepared()
  def prepare({:type, "*", nil, false, ""}, _package), do: {:any}

  def prepare({:type, name, arguments, plus, suffix}, package) do
    arguments = arguments && Enum.map(arguments, &prepare(&1, package))
    name = dotted(name)
    names = if String.contains?(name, "."), do: [name], else: names(name, package)

    if String.contains?(name, ["*", ".."]),
      do: {:glob, Enum.map(names, &segments(&1, suffix)), arguments, plus},
      else: {:exact, names, suffix, arguments, plus}
  end

  def prepare({:not, a}, package), do: {:not, prepare(a, package)}
  def prepare({:and, a, b}, package), do: {:and, prepare(a, package), prepare(b, package)}
  def prepare({:or, a, b}, package), do: {:or, prepare(a, package), prepare(b, package)}
  def prepare({:plus, a}, package), do: {:plus, prepare(a, package)}

  def prepare({:annotated, list, a}, package),
    do: {:annotated, prepare_annotations(list, package), prepare(a, package)}

  @doc false
  def prepare_annotations(list, package),
    do:
      Enum.map(list, fn {negated, type, values} -> {negated, prepare(type, package), values} end)

  defp names(name, package),
    do: [name, "java.lang." <> name | if(package, do: [package <> "." <> name], else: [])]

  # The segments of a name with wildcards: `:some` for any number of them.
  # A pattern without `[]` may match an array: its `*` stands for them too.
  defp segments(name, suffix) do
    name
    |> String.replace("..", ".\0.")
    |> Kernel.<>(suffix)
    |> String.split(".", trim: true)
    |> Enum.map(&if &1 == "\0", do: :some, else: glob(&1))
  end

  @doc "Reads a name with `*` for any text, for `glob?/2`."
  @spec glob(String.t()) :: glob()
  def glob(text) do
    case String.split(text, "*") do
      [text] -> text
      ["", ""] -> :one
      parts -> {hd(parts), parts |> tl() |> Enum.drop(-1), List.last(parts)}
    end
  end

  @doc "Whether a name is one that `glob/1` has read."
  @spec glob?(glob(), String.t()) :: boolean()
  def glob?(:one, _text), do: true
  def glob?(text, text) when is_binary(text), do: true
  def glob?(glob, _text) when is_binary(glob), do: false

  def glob?({first, between, last}, text) do
    String.starts_with?(text, first) and byte_size(text) >= byte_size(first) + byte_size(last) and
      String.ends_with?(text, last) and
      between?(
        between,
        binary_part(text, byte_size(first), byte_size(text) - byte_size(first) - byte_size(last))
      )
  end

  defp between?([], _text), do: true
  defp between?(["" | rest], text), do: between?(rest, text)

  defp between?([part | rest], text) do
    case String.split(text, part, parts: 2) do
      [_, text] -> between?(rest, text)
      _ -> false
    end
  end

  ## Types

  @doc """
  Reads a type name as the map has it, such as `java.util.List<a.B>[]`.
  `varargs` marks the array of a variable number of arguments.
  """
  @spec type(String.t(), boolean()) :: type()
  def type(text, varargs \\ false) do
    {base, arrays} = split_arrays(text, "")
    {binary, arguments} = split_arguments(base)

    suffix =
      if varargs and arrays != "",
        do: binary_part(arrays, 2, byte_size(arrays) - 2) <> @varargs,
        else: arrays

    name = dotted(binary)

    %{
      binary: binary,
      name: name,
      segments: String.split(name <> suffix, "."),
      arguments: arguments,
      suffix: suffix
    }
  end

  # A nested class as a segment of its own; a `$` that starts a name, as in
  # `com.shop.$Proxy`, belongs to it.
  defp dotted(name) do
    if String.contains?(name, "$"), do: Regex.replace(~r/(?<=[^.])\$/, name, "."), else: name
  end

  defp split_arrays(text, acc) do
    if String.ends_with?(text, "[]"),
      do: split_arrays(binary_part(text, 0, byte_size(text) - 2), acc <> "[]"),
      else: {text, acc}
  end

  defp split_arguments("?" <> _ = text), do: {text, nil}

  # The arguments of the last class; those of an outer one are dropped.
  defp split_arguments(text) do
    if String.contains?(text, "<") do
      {name, last, _depth} =
        for <<c::utf8 <- text>>, reduce: {"", "", 0} do
          {name, last, 0} when c == ?< -> {name, last, 1}
          {name, _last, 0} -> {name <> <<c::utf8>>, "", 0}
          {name, last, 1} when c == ?> -> {name, last, 0}
          {name, last, 1} when c == ?, -> {name, last <> "\0", 1}
          {name, last, d} when c == ?< -> {name, last <> "<", d + 1}
          {name, last, d} when c == ?> -> {name, last <> ">", d - 1}
          {name, last, d} -> {name, last <> <<c::utf8>>, d}
        end

      arguments = for a <- String.split(last, "\0", trim: true), do: type(String.trim(a))
      {name, if(arguments == [], do: nil, else: arguments)}
    else
      {text, nil}
    end
  end

  @doc "The type of an object that holds a value of a primitive type; other types as they are."
  @spec boxed(type()) :: type()
  def boxed(%{suffix: ""} = type) do
    case @boxes[type.name] do
      nil -> type
      box -> type(box)
    end
  end

  def boxed(type), do: type

  @doc "Whether a type is primitive (or `void`)."
  @spec primitive?(type()) :: boolean()
  def primitive?(type), do: type.suffix == "" and type.name in @primitives

  ## Matching

  @doc """
  Whether a type matches a pattern.

      iex> alias SdmapAspectJ.TypePattern
      iex> {:ok, p} = TypePattern.parse("a..*Service && !a.x.*")
      iex> p = TypePattern.prepare(p, nil)
      iex> TypePattern.match(p, TypePattern.type("a.b.OrderService"), fn _ -> nil end)
      :yes
      iex> TypePattern.match(p, TypePattern.type("a.x.OrderService"), fn _ -> nil end)
      :no
  """
  @spec match(prepared(), type(), lookup()) :: outcome()
  def match({:any}, _type, _lookup), do: :yes
  def match({:not, a}, type, lookup), do: a |> match(type, lookup) |> negate()

  def match({:and, a, b}, type, lookup) do
    with left when left != :no <- match(a, type, lookup), do: both(left, match(b, type, lookup))
  end

  def match({:or, a, b}, type, lookup) do
    with left when left != :yes <- match(a, type, lookup),
         do: either(left, match(b, type, lookup))
  end

  def match({:plus, a}, type, lookup), do: below(a, type, lookup)

  def match({:annotated, annotations, a}, type, lookup) do
    with matched when matched != :no <- match(a, type, lookup) do
      both(matched, annotated(annotations, own(annotations_of(type, lookup)), lookup))
    end
  end

  def match({:exact, names, suffix, arguments, plus} = p, type, lookup) do
    cond do
      type.name in names and type.suffix == suffix ->
        type_arguments(arguments, type.arguments, lookup)

      plus and type.suffix == suffix ->
        below(p, type, lookup)

      true ->
        :no
    end
  end

  def match({:glob, alternatives, arguments, plus} = p, type, lookup) do
    cond do
      Enum.any?(alternatives, &segments?(&1, type.segments)) ->
        type_arguments(arguments, type.arguments, lookup)

      plus ->
        below(p, type, lookup)

      true ->
        :no
    end
  end

  # A type pattern asks for the annotations of the type itself.
  defp own(annotations), do: annotations && Enum.reject(annotations, & &1.inherited)

  @doc "The annotations of a type; `nil` where they are not known."
  @spec annotations_of(type(), lookup()) :: [known_annotation()] | nil
  def annotations_of(type, lookup) do
    if primitive?(type) or type.suffix != "" do
      []
    else
      info = lookup.(type.binary)
      info && info[:annotations] && Enum.map(info.annotations, &annotation/1)
    end
  end

  # Whether a super type matches. The type arguments of a super type are
  # not known.
  defp below(pattern, type, lookup) do
    exact = without_plus(pattern)

    if primitive?(type) or type.suffix != "" do
      match(exact, type, lookup)
    else
      info = lookup.(type.binary) || %{supertypes: ["java.lang.Object"], complete: false}
      types = [type | for(s <- info.supertypes, s != type.binary, do: type(s))]
      found = Enum.reduce(types, :no, &either(&2, match(exact, &1, lookup)))
      open? = Map.get(info, :complete, true) == false and not closed?(pattern, lookup)
      if found == :no and open?, do: :maybe, else: found
    end
  end

  # Whether all types below the one that a pattern names are known.
  defp closed?({:exact, names, "", _, _}, lookup),
    do: Enum.any?(names, &match?(%{subtypes: [_ | _]}, lookup.(&1)))

  defp closed?(_pattern, _lookup), do: false

  defp without_plus({:exact, names, suffix, arguments, _}),
    do: {:exact, names, suffix, arguments, false}

  defp without_plus({:glob, alternatives, arguments, _}),
    do: {:glob, alternatives, arguments, false}

  defp without_plus(pattern), do: pattern

  defp type_arguments(nil, _known, _lookup), do: :yes
  defp type_arguments(_patterns, nil, _lookup), do: :no

  defp type_arguments(patterns, types, lookup) do
    if length(patterns) == length(types),
      do: patterns |> Enum.zip(types) |> every(fn {p, t} -> match(p, t, lookup) end),
      else: :no
  end

  # Segments against segments; on a mismatch, the last `:some` takes one
  # more.
  defp segments?(patterns, segments, last \\ nil)
  defp segments?([:some | ps], ss, _last), do: segments?(ps, ss, {ps, ss})
  defp segments?([], [], _last), do: true
  defp segments?([_ | _], [], _last), do: false

  defp segments?([p | ps], [s | ss], last),
    do: if(glob?(p, s), do: segments?(ps, ss, last), else: more(last))

  defp segments?([], _segments, last), do: more(last)

  defp more({ps, [_ | ss]}), do: segments?(ps, ss, {ps, ss})
  defp more(_), do: false

  @doc """
  Reads an annotation as the map has it (`type` and `values`).
  `"inherited"` marks one that the type has from a super class: `true`, or
  `"unknown"` where it is not known whether the annotation is inherited.
  """
  @spec annotation(map()) :: known_annotation()
  def annotation(a) do
    %{
      type: type(a["type"]),
      values: a["values"] || %{},
      inherited: Map.has_key?(a, "inherited"),
      sure: a["inherited"] != "unknown"
    }
  end

  @doc """
  Whether the annotations of a type or method match annotation patterns;
  `nil` for annotations that are not known.
  """
  @spec annotated([tuple()], [known_annotation()] | nil, lookup()) :: outcome()
  def annotated([], _annotations, _lookup), do: :yes
  def annotated(_patterns, nil, _lookup), do: :maybe

  def annotated(patterns, annotations, lookup) do
    every(patterns, fn {negated, type, values} ->
      found = Enum.reduce(annotations, :no, &either(&2, annotation?(type, values, &1, lookup)))
      if negated, do: negate(found), else: found
    end)
  end

  defp annotation?(type, values, a, lookup) do
    own = if a.sure, do: :yes, else: :maybe
    own |> both(match(type, a.type, lookup)) |> both(every(values, &value?(&1, a.values)))
  end

  # A value that the annotation does not give is its default, which is not
  # known here; nor is a value that is no plain text.
  defp value?({name, op, text}, values) do
    case values do
      %{^name => value} when is_binary(value) or is_number(value) or is_boolean(value) ->
        if to_string(value) == text == (op == "="), do: :yes, else: :no

      _ ->
        :maybe
    end
  end

  ## Outcomes

  @doc false
  def every(list, fun) do
    Enum.reduce_while(list, :yes, fn item, acc ->
      case both(acc, fun.(item)) do
        :no -> {:halt, :no}
        acc -> {:cont, acc}
      end
    end)
  end

  @doc false
  def both(:no, _), do: :no
  def both(_, :no), do: :no
  def both(:yes, :yes), do: :yes
  def both(_, _), do: :maybe

  @doc false
  def either(:yes, _), do: :yes
  def either(_, :yes), do: :yes
  def either(:no, :no), do: :no
  def either(_, _), do: :maybe

  @doc false
  def negate(:yes), do: :no
  def negate(:no), do: :yes
  def negate(:maybe), do: :maybe
end
