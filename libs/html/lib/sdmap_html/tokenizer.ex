# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.Tokenizer do
  @moduledoc """
  A tolerant tokenizer of HTML, following the tokenization chapter of the
  WHATWG HTML standard.

  It is a pull tokenizer: `next/1` returns one token at a time, and the
  tree builder (`SdmapHtml.TreeBuilder`) switches it to the text states of
  `<script>`, `<style>`, `<textarea>` and the like (`switch/3`) and tells
  it whether it is in SVG or MathML (`foreign/2`), where `<![CDATA[`
  sections are text.

  Every input yields tokens: a problem is a diagnostic named after the
  standard's parse error, and tokenizing goes on as the standard says.
  Characters are read from the original bytes (`SdmapHtml.Encoding.next/2`),
  so the positions of tokens are byte offsets of the file. `\\r\\n` and
  `\\r` become `\\n`, as in the standard's preprocessing of the input
  stream.

  Tokens:

    * `{:start_tag, name, attributes, self_closing, position}`
    * `{:end_tag, name, position}`
    * `{:text, text, position, length}`
    * `{:comment, text, position}`
    * `{:doctype, name, public_id, system_id, position}`
    * `:eof`

  A position is `{line, column, offset}`. Names are in lower case;
  attributes are `SdmapHtml.Attribute` structs, in source order, without
  repeats.
  """

  alias SdmapHtml.{Attribute, Diagnostic, Encoding, Entities}

  @typedoc "Where a token starts: line and column from 1, byte offset from 0."
  @type position :: {pos_integer(), pos_integer(), non_neg_integer()}

  @typedoc "A token."
  @type token ::
          {:start_tag, String.t(), [Attribute.t()], boolean(), position()}
          | {:end_tag, String.t(), position()}
          | {:text, String.t(), position(), non_neg_integer()}
          | {:comment, String.t(), position()}
          | {:doctype, String.t() | nil, String.t() | nil, String.t() | nil, position()}
          | :eof

  @typedoc "The state the next token is read in."
  @type state :: :data | :rcdata | :rawtext | :script_data | :plaintext

  @typep cursor ::
           {Encoding.name(), binary(), non_neg_integer(), pos_integer(), pos_integer()}

  @enforce_keys [:cursor, :max_attributes, :max_character_references, :max_diagnostics]
  defstruct [
    :cursor,
    :max_attributes,
    :max_character_references,
    :max_diagnostics,
    :last_tag,
    state: :data,
    foreign: false,
    references: 0,
    diagnostics: [],
    diagnostic_count: 0
  ]

  @typedoc "The tokenizer."
  @type t :: %__MODULE__{
          cursor: cursor(),
          max_attributes: pos_integer(),
          max_character_references: non_neg_integer(),
          max_diagnostics: non_neg_integer(),
          last_tag: String.t() | nil,
          state: state(),
          foreign: boolean(),
          references: non_neg_integer(),
          diagnostics: [Diagnostic.t()],
          diagnostic_count: non_neg_integer()
        }

  @space [?\t, ?\n, ?\f, ?\s]
  @detail_bytes 64

  @doc """
  A tokenizer for `bytes` in `encoding`, whose first byte is at `offset`
  of the file (after a byte order mark). Options: `:max_attributes` (per
  tag), `:max_character_references` (per document) and
  `:max_diagnostics`.
  """
  @spec new(binary(), Encoding.name(), non_neg_integer(), keyword()) :: t()
  def new(bytes, encoding, offset, opts) do
    %__MODULE__{
      cursor: {encoding, bytes, offset, 1, 1},
      max_attributes: Keyword.fetch!(opts, :max_attributes),
      max_character_references: Keyword.fetch!(opts, :max_character_references),
      max_diagnostics: Keyword.fetch!(opts, :max_diagnostics)
    }
  end

  @doc """
  Switches to the state of the content of a raw text element: `:rcdata`
  (`textarea`, `title`), `:rawtext` (`style` and others), `:script_data`
  or `:plaintext`. `tag` is the element's name, whose end tag ends the
  state.
  """
  @spec switch(t(), state(), String.t()) :: t()
  def switch(t, state, tag), do: %{t | state: state, last_tag: tag}

  @doc "Tells the tokenizer whether the current element is SVG or MathML."
  @spec foreign(t(), boolean()) :: t()
  def foreign(t, foreign?), do: %{t | foreign: foreign?}

  @doc "The current position."
  @spec position(t()) :: position()
  def position(%{cursor: cursor}), do: pos(cursor)

  @doc """
  Adds a diagnostic. Past `:max_diagnostics`, one `:too_many_diagnostics`
  stands for the rest.
  """
  @spec report(t(), atom(), position(), String.t() | nil) :: t()
  def report(t, code, {line, column, _}, detail \\ nil) do
    cond do
      t.diagnostic_count < t.max_diagnostics ->
        d = %Diagnostic{code: code, line: line, column: column, detail: cut(detail)}
        %{t | diagnostics: [d | t.diagnostics], diagnostic_count: t.diagnostic_count + 1}

      t.diagnostic_count == t.max_diagnostics ->
        d = %Diagnostic{code: :too_many_diagnostics, line: line, column: column}
        %{t | diagnostics: [d | t.diagnostics], diagnostic_count: t.diagnostic_count + 1}

      true ->
        t
    end
  end

  defp cut(nil), do: nil
  defp cut(detail) when byte_size(detail) <= @detail_bytes, do: detail
  defp cut(detail), do: detail |> binary_part(0, @detail_bytes) |> trim_partial()

  # Drops an incomplete UTF-8 sequence at the end of a cut text.
  defp trim_partial(bin) do
    if String.valid?(bin), do: bin, else: trim_partial(binary_part(bin, 0, byte_size(bin) - 1))
  end

  @doc "Reads the next token."
  @spec next(t()) :: {token(), t()}
  def next(%{state: :data, cursor: c} = t), do: data(c, t, [], c)
  def next(%{state: :plaintext, cursor: c} = t), do: plaintext(c, t, [], c)
  def next(%{state: :rcdata, cursor: c} = t), do: raw(c, t, [], c, :rcdata)
  def next(%{state: :rawtext, cursor: c} = t), do: raw(c, t, [], c, :rawtext)
  def next(%{state: :script_data, cursor: c} = t), do: raw(c, t, [], c, :none)

  # Reading characters

  defp read({"utf-8", <<c, rest::binary>>, off, line, col}) when c < 0x80 and c not in [?\r, ?\n],
    do: {c, {"utf-8", rest, off + 1, line, col + 1}}

  defp read({enc, rest, off, line, col}) do
    case Encoding.next(enc, rest) do
      :eof -> :eof
      {?\r, w, rest} -> after_cr(enc, rest, off + w, line)
      {?\n, w, rest} -> {?\n, {enc, rest, off + w, line + 1, 1}}
      {:invalid, w, rest} -> {0xFFFD, {enc, rest, off + w, line, col + 1}}
      {c, w, rest} -> {c, {enc, rest, off + w, line, col + 1}}
    end
  end

  defp after_cr(enc, rest, off, line) do
    case Encoding.next(enc, rest) do
      {?\n, w, rest} -> {?\n, {enc, rest, off + w, line + 1, 1}}
      _ -> {?\n, {enc, rest, off, line + 1, 1}}
    end
  end

  defp pos({_, _, off, line, col}), do: {line, col, off}
  defp off({_, _, off, _, _}), do: off

  # Matches `string` (ASCII) at the cursor, ignoring ASCII case if `ci`.
  defp match(c, <<>>, _), do: {:ok, c}

  defp match(c, <<x, rest::binary>>, ci) do
    case read(c) do
      {^x, c1} -> match(c1, rest, ci)
      {y, c1} when ci and y in ?A..?Z and y + 32 == x -> match(c1, rest, ci)
      _ -> :error
    end
  end

  defp lower(c) when c in ?A..?Z, do: c + 32
  defp lower(c), do: c

  defp letter?(c), do: c in ?a..?z or c in ?A..?Z
  defp alnum?(c), do: letter?(c) or c in ?0..?9

  defp string(acc), do: acc |> Enum.reverse() |> List.to_string()

  defp text_token(acc, start, c, t),
    do: {{:text, string(acc), pos(start), off(c) - off(start)}, %{t | cursor: c}}

  defp eof(c, t), do: {:eof, %{t | cursor: c}}

  # Data state

  defp data(c, t, acc, start), do: data_char(read(c), c, t, acc, start)

  defp data_char(:eof, c, t, [], _), do: eof(c, t)
  defp data_char(:eof, c, t, acc, start), do: text_token(acc, start, c, t)

  defp data_char({?<, c1}, c, t, acc, start) do
    cond do
      not markup_start?(c1) -> data(c1, t, [?< | acc], start)
      acc == [] -> tag_open(c1, t, pos(c))
      true -> text_token(acc, start, c, t)
    end
  end

  defp data_char({?&, c1}, c, t, acc, start) do
    {chars, c2, t} = reference(c1, t, :data, pos(c))
    data(c2, t, [chars | acc], start)
  end

  defp data_char({0, c1}, c, t, acc, start),
    do: data(c1, report(t, :unexpected_null_character, pos(c)), acc, start)

  defp data_char({ch, c1}, _, t, acc, start), do: data(c1, t, [ch | acc], start)

  defp markup_start?(c) do
    case read(c) do
      {ch, _} -> letter?(ch) or ch in [?/, ?!, ??]
      :eof -> false
    end
  end

  defp plaintext(c, t, acc, start) do
    case read(c) do
      :eof when acc == [] ->
        eof(c, t)

      :eof ->
        text_token(acc, start, c, t)

      {0, c1} ->
        plaintext(c1, report(t, :unexpected_null_character, pos(c)), [0xFFFD | acc], start)

      {ch, c1} ->
        plaintext(c1, t, [ch | acc], start)
    end
  end

  # RCDATA, RAWTEXT and script data: text up to the end tag of the
  # element. `mode` is `:rcdata`, `:rawtext`, or for script data the
  # state of its escapes: `:none`, `:escaped` (in `<!--`), `:double`
  # (in `<!--<script>`).

  defp raw(c, t, acc, start, mode), do: raw_char(read(c), c, t, acc, start, mode)

  defp raw_char(:eof, c, t, [], _, _), do: eof(c, %{t | state: :data})
  defp raw_char(:eof, c, t, acc, start, _), do: text_token(acc, start, c, %{t | state: :data})

  defp raw_char({?<, c1}, c, t, acc, start, mode) do
    cond do
      mode != :double and end_tag?(c1, t.last_tag) ->
        t = %{t | state: :data, cursor: c}
        if acc == [], do: next(t), else: text_token(acc, start, c, t)

      mode == :none ->
        script_open(c1, t, [?< | acc], start)

      mode in [:escaped, :double] ->
        script_escape(c1, t, [?< | acc], start, mode)

      true ->
        raw(c1, t, [?< | acc], start, mode)
    end
  end

  defp raw_char({?&, c1}, c, t, acc, start, :rcdata) do
    {chars, c2, t} = reference(c1, t, :data, pos(c))
    raw(c2, t, [chars | acc], start, :rcdata)
  end

  defp raw_char({?-, c1}, _, t, acc, start, mode) when mode in [:escaped, :double] do
    case match(c1, "->", false) do
      {:ok, c2} -> raw(c2, t, [?>, ?-, ?- | acc], start, :none)
      :error -> raw(c1, t, [?- | acc], start, mode)
    end
  end

  defp raw_char({0, c1}, c, t, acc, start, mode),
    do: raw(c1, report(t, :unexpected_null_character, pos(c)), [0xFFFD | acc], start, mode)

  defp raw_char({ch, c1}, _, t, acc, start, mode), do: raw(c1, t, [ch | acc], start, mode)

  # After `<` in script data: `<!--` starts an escaped part.
  defp script_open(c, t, acc, start) do
    case match(c, "!--", false) do
      {:ok, c1} -> raw(c1, t, [?-, ?-, ?! | acc], start, :escaped)
      :error -> raw(c, t, acc, start, :none)
    end
  end

  # After `<` in an escaped part: `<script` starts a double escaped part,
  # `</script` in one ends it.
  defp script_escape(c, t, acc, start, :escaped) do
    case delimited(c, "script") do
      {:ok, c1, text} -> raw(c1, t, Enum.reverse(String.to_charlist(text)) ++ acc, start, :double)
      :error -> raw(c, t, acc, start, :escaped)
    end
  end

  defp script_escape(c, t, acc, start, :double) do
    with {:ok, c1} <- match(c, "/", false),
         {:ok, c2, text} <- delimited(c1, "script") do
      raw(c2, t, Enum.reverse(String.to_charlist(text)) ++ [?/ | acc], start, :escaped)
    else
      :error -> raw(c, t, acc, start, :double)
    end
  end

  # `name` in any case, followed by a space, `/` or `>` (not consumed).
  defp delimited(c, name) do
    with {:ok, c1} <- match(c, name, true),
         {ch, _} when ch in [?\t, ?\n, ?\f, ?\s, ?/, ?>] <- read(c1) do
      {:ok, c1, read_text(c, off(c1) - off(c))}
    else
      _ -> :error
    end
  end

  defp read_text({_, rest, _, _, _}, n), do: binary_part(rest, 0, n)

  # `</` and the name of the open element, followed by a space, `/` or `>`.
  defp end_tag?(_, nil), do: false

  defp end_tag?(c, name) do
    case match(c, "/", false) do
      {:ok, c1} -> delimited(c1, name) != :error
      :error -> false
    end
  end

  # Tags

  defp tag_open(c, t, at) do
    case read(c) do
      {?!, c1} ->
        markup_declaration(c1, t, at)

      {?/, c1} ->
        end_tag_open(c1, t, at)

      {??, _} ->
        bogus_comment(c, report(t, :unexpected_question_mark_instead_of_tag_name, at), [], at)

      {_, _} ->
        tag_name(c, t, new_tag(:start, at), [])
    end
  end

  defp end_tag_open(c, t, at) do
    case read(c) do
      {?>, c1} ->
        next(%{report(t, :missing_end_tag_name, at) | cursor: c1})

      :eof ->
        {{:text, "</", at, off(c) - elem(at, 2)},
         %{report(t, :eof_before_tag_name, at) | cursor: c}}

      {ch, _} ->
        if letter?(ch),
          do: tag_name(c, t, new_tag(:end, at), []),
          else: bogus_comment(c, report(t, :invalid_first_character_of_tag_name, at), [], at)
    end
  end

  defp new_tag(kind, at),
    do: %{
      kind: kind,
      name: nil,
      at: at,
      attributes: [],
      names: MapSet.new(),
      self_closing: false,
      full: false
    }

  defp tag_name(c, t, tag, acc) do
    case read(c) do
      :eof -> eof(c, report(t, :eof_in_tag, tag.at))
      {ch, c1} when ch in @space -> before_attribute(c1, t, %{tag | name: string(acc)})
      {?/, c1} -> self_closing(c1, t, %{tag | name: string(acc)})
      {?>, c1} -> emit(c1, t, %{tag | name: string(acc)})
      {0, c1} -> tag_name(c1, report(t, :unexpected_null_character, pos(c)), tag, [0xFFFD | acc])
      {ch, c1} -> tag_name(c1, t, tag, [lower(ch) | acc])
    end
  end

  defp before_attribute(c, t, tag) do
    case read(c) do
      {ch, c1} when ch in @space ->
        before_attribute(c1, t, tag)

      {?=, c1} ->
        attribute_name(
          c1,
          report(t, :unexpected_equals_sign_before_attribute_name, pos(c)),
          tag,
          [?=],
          c
        )

      {ch, _} when ch in [?/, ?>] ->
        after_attribute_name(c, t, tag, nil)

      :eof ->
        after_attribute_name(c, t, tag, nil)

      {_, _} ->
        attribute_name(c, t, tag, [], c)
    end
  end

  # `attr` is `{name, name cursor}` of the attribute being read.
  defp attribute_name(c, t, tag, acc, at) do
    case read(c) do
      {ch, _} when ch in [?\t, ?\n, ?\f, ?\s, ?/, ?>] ->
        after_attribute_name(c, t, tag, {string(acc), at})

      :eof ->
        after_attribute_name(c, t, tag, {string(acc), at})

      {?=, c1} ->
        before_value(c1, t, tag, {string(acc), at})

      {0, c1} ->
        attribute_name(c1, report(t, :unexpected_null_character, pos(c)), tag, [0xFFFD | acc], at)

      {ch, c1} when ch in [?", ?', ?<] ->
        attribute_name(
          c1,
          report(t, :unexpected_character_in_attribute_name, pos(c)),
          tag,
          [ch | acc],
          at
        )

      {ch, c1} ->
        attribute_name(c1, t, tag, [lower(ch) | acc], at)
    end
  end

  defp after_attribute_name(c, t, tag, attr) do
    case read(c) do
      {ch, c1} when ch in @space ->
        after_attribute_name(c1, t, tag, attr)

      {?/, c1} ->
        commit(t, tag, attr, "", nil, 0) |> then(fn {t, tag} -> self_closing(c1, t, tag) end)

      {?=, c1} when attr != nil ->
        before_value(c1, t, tag, attr)

      {?>, c1} ->
        commit(t, tag, attr, "", nil, 0) |> then(fn {t, tag} -> emit(c1, t, tag) end)

      :eof ->
        eof(c, report(t, :eof_in_tag, tag.at))

      {_, _} ->
        commit(t, tag, attr, "", nil, 0)
        |> then(fn {t, tag} -> attribute_name(c, t, tag, [], c) end)
    end
  end

  defp before_value(c, t, tag, attr) do
    case read(c) do
      {ch, c1} when ch in @space ->
        before_value(c1, t, tag, attr)

      {q, c1} when q in [?", ?'] ->
        quoted(c1, t, tag, attr, q, [], c1)

      {?>, c1} ->
        commit(report(t, :missing_attribute_value, pos(c)), tag, attr, "", nil, 0)
        |> then(fn {t, tag} -> emit(c1, t, tag) end)

      _ ->
        unquoted(c, t, tag, attr, [], c)
    end
  end

  defp quoted(c, t, tag, attr, q, acc, vstart) do
    case read(c) do
      {^q, c1} ->
        {t, tag} = commit(t, tag, attr, string(acc), off(vstart), off(c) - off(vstart))
        after_quoted(c1, t, tag)

      {?&, c1} ->
        {chars, c2, t} = reference(c1, t, :attribute, pos(c))
        quoted(c2, t, tag, attr, q, [chars | acc], vstart)

      {0, c1} ->
        quoted(
          c1,
          report(t, :unexpected_null_character, pos(c)),
          tag,
          attr,
          q,
          [0xFFFD | acc],
          vstart
        )

      :eof ->
        eof(c, report(t, :eof_in_tag, tag.at))

      {ch, c1} ->
        quoted(c1, t, tag, attr, q, [ch | acc], vstart)
    end
  end

  defp unquoted(c, t, tag, attr, acc, vstart) do
    case read(c) do
      {ch, c1} when ch in @space ->
        {t, tag} = commit(t, tag, attr, string(acc), off(vstart), off(c) - off(vstart))
        before_attribute(c1, t, tag)

      {?>, c1} ->
        {t, tag} = commit(t, tag, attr, string(acc), off(vstart), off(c) - off(vstart))
        emit(c1, t, tag)

      {?&, c1} ->
        {chars, c2, t} = reference(c1, t, :attribute, pos(c))
        unquoted(c2, t, tag, attr, [chars | acc], vstart)

      {0, c1} ->
        unquoted(
          c1,
          report(t, :unexpected_null_character, pos(c)),
          tag,
          attr,
          [0xFFFD | acc],
          vstart
        )

      {ch, c1} when ch in [?", ?', ?<, ?=, ?`] ->
        t = report(t, :unexpected_character_in_unquoted_attribute_value, pos(c))
        unquoted(c1, t, tag, attr, [ch | acc], vstart)

      :eof ->
        eof(c, report(t, :eof_in_tag, tag.at))

      {ch, c1} ->
        unquoted(c1, t, tag, attr, [ch | acc], vstart)
    end
  end

  defp after_quoted(c, t, tag) do
    case read(c) do
      {ch, c1} when ch in @space -> before_attribute(c1, t, tag)
      {?/, c1} -> self_closing(c1, t, tag)
      {?>, c1} -> emit(c1, t, tag)
      :eof -> eof(c, report(t, :eof_in_tag, tag.at))
      _ -> before_attribute(c, report(t, :missing_whitespace_between_attributes, pos(c)), tag)
    end
  end

  defp self_closing(c, t, tag) do
    case read(c) do
      {?>, c1} -> emit(c1, t, %{tag | self_closing: true})
      :eof -> eof(c, report(t, :eof_in_tag, tag.at))
      _ -> before_attribute(c, report(t, :unexpected_solidus_in_tag, pos(c)), tag)
    end
  end

  # Adds a finished attribute to the tag, unless its name is a repeat or
  # the tag has reached the limit.
  defp commit(t, tag, nil, _, _, _), do: {t, tag}

  defp commit(t, tag, {name, at}, value, voff, vlen) do
    {line, col, offset} = pos(at)

    cond do
      MapSet.member?(tag.names, name) ->
        {report(t, :duplicate_attribute, pos(at), name), tag}

      MapSet.size(tag.names) >= t.max_attributes ->
        t = if tag.full, do: t, else: report(t, :attribute_limit_exceeded, pos(at), tag.name)
        {t, %{tag | full: true}}

      true ->
        a = %Attribute{
          name: name,
          value: value,
          line: line,
          column: col,
          offset: offset,
          value_offset: voff,
          value_length: vlen
        }

        {t, %{tag | attributes: [a | tag.attributes], names: MapSet.put(tag.names, name)}}
    end
  end

  defp emit(c, t, %{kind: :start} = tag) do
    token = {:start_tag, tag.name, Enum.reverse(tag.attributes), tag.self_closing, tag.at}
    {token, %{t | cursor: c}}
  end

  defp emit(c, t, %{kind: :end} = tag) do
    t =
      if tag.attributes != [], do: report(t, :end_tag_with_attributes, tag.at, tag.name), else: t

    t =
      if tag.self_closing,
        do: report(t, :end_tag_with_trailing_solidus, tag.at, tag.name),
        else: t

    {{:end_tag, tag.name, tag.at}, %{t | cursor: c}}
  end

  # Comments, DOCTYPE, CDATA

  defp markup_declaration(c, t, at) do
    with :error <- match(c, "--", false) |> on_ok(&comment(&1, t, at)),
         :error <- match(c, "doctype", true) |> on_ok(&doctype(&1, t, at)),
         :error <- match(c, "[CDATA[", false) |> on_ok(&cdata(&1, c, t, at)) do
      bogus_comment(c, report(t, :incorrectly_opened_comment, at), [], at)
    end
  end

  defp on_ok({:ok, c}, fun), do: fun.(c)
  defp on_ok(:error, _), do: :error

  defp comment(c, t, at) do
    case match(c, ">", false) do
      {:ok, c1} ->
        {{:comment, "", at}, %{report(t, :abrupt_closing_of_empty_comment, at) | cursor: c1}}

      :error ->
        case match(c, "->", false) do
          {:ok, c1} ->
            {{:comment, "", at}, %{report(t, :abrupt_closing_of_empty_comment, at) | cursor: c1}}

          :error ->
            comment_text(c, t, [], at)
        end
    end
  end

  defp comment_text(c, t, acc, at) do
    case read(c) do
      {?-, c1} ->
        comment_dash(c1, t, acc, at)

      {0, c1} ->
        comment_text(c1, report(t, :unexpected_null_character, pos(c)), [0xFFFD | acc], at)

      {ch, c1} ->
        comment_text(c1, t, [ch | acc], at)

      :eof ->
        {{:comment, string(acc), at}, %{report(t, :eof_in_comment, at) | cursor: c}}
    end
  end

  defp comment_dash(c, t, acc, at) do
    with :error <-
           match(c, "->", false) |> on_ok(&{{:comment, string(acc), at}, %{t | cursor: &1}}),
         :error <-
           match(c, "-!>", false)
           |> on_ok(
             &{{:comment, string(acc), at},
              %{report(t, :incorrectly_closed_comment, at) | cursor: &1}}
           ) do
      comment_text(c, t, [?- | acc], at)
    end
  end

  defp bogus_comment(c, t, acc, at) do
    case read(c) do
      {?>, c1} ->
        {{:comment, string(acc), at}, %{t | cursor: c1}}

      {0, c1} ->
        bogus_comment(c1, report(t, :unexpected_null_character, pos(c)), [0xFFFD | acc], at)

      {ch, c1} ->
        bogus_comment(c1, t, [ch | acc], at)

      :eof ->
        {{:comment, string(acc), at}, %{t | cursor: c}}
    end
  end

  defp cdata(c, before, t, at) do
    if t.foreign do
      cdata_text(c, t, [], c)
    else
      bogus_comment(before, report(t, :cdata_in_html_content, at), [], at)
    end
  end

  defp cdata_text(c, t, acc, start) do
    case match(c, "]]>", false) do
      {:ok, c1} ->
        {{:text, string(acc), pos(start), off(c) - off(start)}, %{t | cursor: c1}}

      :error ->
        case read(c) do
          {ch, c1} -> cdata_text(c1, t, [ch | acc], start)
          :eof -> text_token(acc, start, c, report(t, :eof_in_cdata, pos(start)))
        end
    end
  end

  defp doctype(c, t, at) do
    c = skip_space(c)

    case read(c) do
      {?>, c1} ->
        {{:doctype, nil, nil, nil, at}, %{report(t, :missing_doctype_name, at) | cursor: c1}}

      :eof ->
        {{:doctype, nil, nil, nil, at}, %{report(t, :eof_in_doctype, at) | cursor: c}}

      _ ->
        doctype_name(c, t, [], at)
    end
  end

  defp doctype_name(c, t, acc, at) do
    case read(c) do
      {ch, _} when ch in [?\t, ?\n, ?\f, ?\s, ?>] ->
        doctype_ids(skip_space(c), t, string(acc), at)

      :eof ->
        {{:doctype, string(acc), nil, nil, at}, %{report(t, :eof_in_doctype, at) | cursor: c}}

      {0, c1} ->
        doctype_name(c1, t, [0xFFFD | acc], at)

      {ch, c1} ->
        doctype_name(c1, t, [lower(ch) | acc], at)
    end
  end

  defp doctype_ids(c, t, name, at) do
    with :error <-
           match(c, ">", false) |> on_ok(&{{:doctype, name, nil, nil, at}, %{t | cursor: &1}}),
         :error <- match(c, "public", true) |> on_ok(&doctype_public(&1, t, name, at)),
         :error <- match(c, "system", true) |> on_ok(&doctype_system(&1, t, name, nil, at)) do
      case read(c) do
        :eof ->
          {{:doctype, name, nil, nil, at}, %{report(t, :eof_in_doctype, at) | cursor: c}}

        _ ->
          bogus_doctype(
            c,
            report(t, :invalid_character_sequence_after_doctype_name, at),
            {name, nil, nil},
            at
          )
      end
    end
  end

  defp doctype_public(c, t, name, at) do
    case doctype_id(skip_space(c)) do
      {:ok, public, c1} ->
        c1 = skip_space(c1)

        case doctype_id(c1) do
          {:ok, system, c2} -> bogus_doctype(c2, t, {name, public, system}, at)
          :none -> bogus_doctype(c1, t, {name, public, nil}, at)
        end

      :none ->
        bogus_doctype(
          c,
          report(t, :missing_quote_before_doctype_public_identifier, at),
          {name, nil, nil},
          at
        )
    end
  end

  defp doctype_system(c, t, name, public, at) do
    case doctype_id(skip_space(c)) do
      {:ok, system, c1} ->
        bogus_doctype(c1, t, {name, public, system}, at)

      :none ->
        bogus_doctype(
          c,
          report(t, :missing_quote_before_doctype_system_identifier, at),
          {name, public, nil},
          at
        )
    end
  end

  # A quoted identifier; `>` or the end of the input also end it.
  defp doctype_id(c) do
    case read(c) do
      {q, c1} when q in [?", ?'] -> doctype_id(c1, q, [])
      _ -> :none
    end
  end

  defp doctype_id(c, q, acc) do
    case read(c) do
      {^q, c1} -> {:ok, string(acc), c1}
      {?>, _} -> {:ok, string(acc), c}
      :eof -> {:ok, string(acc), c}
      {0, c1} -> doctype_id(c1, q, [0xFFFD | acc])
      {ch, c1} -> doctype_id(c1, q, [ch | acc])
    end
  end

  # The rest of a DOCTYPE, up to `>`, is ignored.
  defp bogus_doctype(c, t, {name, public, system} = ids, at) do
    case read(c) do
      {?>, c1} ->
        {{:doctype, name, public, system, at}, %{t | cursor: c1}}

      :eof ->
        {{:doctype, name, public, system, at}, %{report(t, :eof_in_doctype, at) | cursor: c}}

      {_, c1} ->
        bogus_doctype(c1, t, ids, at)
    end
  end

  defp skip_space(c) do
    case read(c) do
      {ch, c1} when ch in @space -> skip_space(c1)
      _ -> c
    end
  end

  # Character references. `c` is after `&`. Returns the characters to
  # append and the cursor after them; a `&` that starts no reference is
  # returned as itself, with the cursor right after it.

  defp reference(c, t, context, at) do
    case read(c) do
      {?#, c1} ->
        limited(t, c, at, fn t -> numeric(c1, t, c, at) end)

      {ch, _} when ch in ?a..?z or ch in ?A..?Z or ch in ?0..?9 ->
        limited(t, c, at, fn t -> named(c, t, context, at) end)

      _ ->
        {"&", c, t}
    end
  end

  defp limited(t, c, at, fun) do
    cond do
      t.references < t.max_character_references ->
        fun.(t)

      t.references == t.max_character_references ->
        {"&", c,
         %{report(t, :character_reference_limit_exceeded, at) | references: t.references + 1}}

      true ->
        {"&", c, t}
    end
  end

  defp named(c, t, context, at) do
    candidates = name_candidates(c, Entities.max_length(), [], [])

    case Enum.find(candidates, fn {name, _} -> Entities.lookup(name) end) do
      nil ->
        t =
          if unknown_named?(candidates),
            do: report(t, :unknown_named_character_reference, at),
            else: t

        {"&", c, t}

      {name, c1} ->
        resolve_named(name, c1, c, t, context, at)
    end
  end

  # The prefixes of the alphanumeric run at `c` (and a `;` after it),
  # longest first, each with the cursor after it.
  defp name_candidates(_, 0, _, out), do: out

  defp name_candidates(c, n, acc, out) do
    case read(c) do
      {?;, c1} ->
        [{List.to_string(Enum.reverse([?; | acc])), c1} | out]

      {ch, c1} ->
        if alnum?(ch) do
          acc = [ch | acc]
          name_candidates(c1, n - 1, acc, [{List.to_string(Enum.reverse(acc)), c1} | out])
        else
          out
        end

      :eof ->
        out
    end
  end

  defp unknown_named?([{name, _} | _]), do: String.ends_with?(name, ";")
  defp unknown_named?([]), do: false

  defp resolve_named(name, c1, c, t, context, at) do
    semicolon? = String.ends_with?(name, ";")

    cond do
      not semicolon? and context == :attribute and continues_name?(c1) ->
        {"&", c, t}

      semicolon? ->
        {Entities.lookup(name), c1, %{t | references: t.references + 1}}

      true ->
        t = report(t, :missing_semicolon_after_character_reference, at)
        {Entities.lookup(name), c1, %{t | references: t.references + 1}}
    end
  end

  defp continues_name?(c) do
    case read(c) do
      {ch, _} -> ch == ?= or alnum?(ch)
      :eof -> false
    end
  end

  defp numeric(c, t, amp, at) do
    {base, c1} =
      case read(c) do
        {x, c1} when x in [?x, ?X] -> {16, c1}
        _ -> {10, c}
      end

    case digits(c1, base, 0, 0) do
      {0, _, _} ->
        {"&", amp, report(t, :absence_of_digits_in_numeric_character_reference, at)}

      {_, value, c2} ->
        {c3, t} =
          case read(c2) do
            {?;, c3} -> {c3, t}
            _ -> {c2, report(t, :missing_semicolon_after_character_reference, at)}
          end

        {ch, t} = code_point(value, t, at)
        {<<ch::utf8>>, c3, %{t | references: t.references + 1}}
    end
  end

  defp digits(c, base, count, value) do
    case read(c) do
      {ch, c1} ->
        case digit(ch, base) do
          nil -> {count, value, c}
          d -> digits(c1, base, count + 1, min(value * base + d, 0x110000))
        end

      :eof ->
        {count, value, c}
    end
  end

  defp digit(ch, _) when ch in ?0..?9, do: ch - ?0
  defp digit(ch, 16) when ch in ?a..?f, do: ch - ?a + 10
  defp digit(ch, 16) when ch in ?A..?F, do: ch - ?A + 10
  defp digit(_, _), do: nil

  defp code_point(0, t, at), do: {0xFFFD, report(t, :null_character_reference, at)}

  defp code_point(v, t, at) when v > 0x10FFFF,
    do: {0xFFFD, report(t, :character_reference_outside_unicode_range, at)}

  defp code_point(v, t, at) when v in 0xD800..0xDFFF,
    do: {0xFFFD, report(t, :surrogate_character_reference, at)}

  defp code_point(v, t, at) when v in 0x80..0x9F,
    do: {Encoding.windows_1252(v), report(t, :control_character_reference, at)}

  defp code_point(v, t, at) do
    cond do
      v in 0xFDD0..0xFDEF or Bitwise.band(v, 0xFFFE) == 0xFFFE ->
        {v, report(t, :noncharacter_character_reference, at)}

      v == 0x0D or (v < 0x20 and v not in [?\t, ?\n, ?\f]) or v == 0x7F ->
        {v, report(t, :control_character_reference, at)}

      true ->
        {v, t}
    end
  end
end
