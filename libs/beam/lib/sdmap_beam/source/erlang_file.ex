# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Source.ErlangFile do
  @moduledoc """
  The module of an Erlang source file (see `SdmapBeam.Source`).

  The file is read form by form, without the preprocessor: header files
  are not included and macros not expanded, so a macro in a type or a
  parameter is written as in the source (`?TIMEOUT`). Declarations go
  through Erlang's own grammar; of a function, only the parameters of its
  clauses do.

  Descriptions come from `-doc` and `-moduledoc` (Erlang/OTP 27 and later)
  and from the tag `@doc` of EDoc in the comment above a function or the
  module.
  """

  alias SdmapBeam.Source
  alias SdmapBeam.Source.{ErlangTokens, ErlangType}

  @doc "The module of the text of a file, and the lines of the forms that cannot be read."
  @spec read(String.t()) ::
          {:ok, [Source.unit()], [pos_integer()]} | {:error, Source.reason()}
  def read(text) do
    case ErlangTokens.read(text) do
      {:ok, tokens, comments} ->
        state = %{
          name: nil,
          line: 1,
          offset: 0,
          documentation: nil,
          doc: nil,
          branches: 0,
          comments: comments(comments),
          above: nil,
          deprecated: %{},
          exports: MapSet.new(),
          heads: [],
          specs: %{},
          records: %{},
          written: MapSet.new(),
          unread: []
        }

        state = tokens |> forms([], []) |> Enum.reduce(state, &form/2)
        {:ok, if(state.name, do: [complete(state)], else: []), Enum.reverse(state.unread)}

      {:error, {line, _reason}} ->
        {:error, {:syntax, line}}
    end
  end

  defp forms([], _form, forms), do: Enum.reverse(forms)

  defp forms([{:dot, _} = dot | rest], form, forms),
    do: forms(rest, [], [Enum.reverse([dot | form]) | forms])

  defp forms([token | rest], form, forms), do: forms(rest, [token | form], forms)

  ## Forms

  defp form([{:-, line}, {:atom, _, name} | rest] = form, state),
    do: attribute(name, rest, line, form, state)

  defp form([{:-, line}, {word, _} | rest] = form, state) when word in [:if, :else],
    do: attribute(word, rest, line, form, state)

  defp form([{:atom, line, name}, {:"(", _} | _] = form, state) do
    name = to_string(name)
    [names | _] = clauses = form |> macros() |> clauses(name, [])

    head = %{
      name: name,
      arity: length(names),
      line: line + state.offset,
      clauses: Enum.filter(clauses, &(length(&1) == length(names))),
      documentation: state.doc || edoc(state, line, "doc"),
      deprecated: edoc(state, line, "deprecated"),
      conditional: state.branches > 0
    }

    done(%{state | heads: [head | state.heads]})
  end

  # A macro that stands for a function or an attribute.
  defp form([{:"?", _} | _] = form, state) do
    lines = for token <- form, into: state.written, do: elem(token, 1)
    done(%{state | written: lines})
  end

  defp form(_form, state), do: state

  defp done(state), do: %{state | doc: nil, above: nil}

  defp attribute(:module, [_, {:atom, _, name} | _], line, _form, state) do
    name = to_string(name)
    documentation = state.documentation || edoc(state, line, "doc")
    %{done(state) | name: module(name), line: line, documentation: documentation}
  end

  defp attribute(name, _rest, line, form, state) when name in [:spec, :callback] do
    with {:ok, {:attribute, _, _, {_, clauses} = declared}} <- parse(form),
         specs = Enum.map(clauses, &ErlangType.spec/1),
         false <- Enum.any?(specs, &is_nil/1) do
      key =
        {if(name == :spec, do: :function, else: :callback), declared_name(declared),
         length(hd(specs).names)}

      state = %{state | specs: Map.put(state.specs, key, specs), above: state.above || line}
      if name == :callback, do: callback(key, line, state), else: state
    else
      _ -> %{state | unread: [line | state.unread]}
    end
  end

  defp attribute(:record, _rest, line, form, state) do
    case parse(form) do
      {:ok, {:attribute, _, :record, {name, fields}}} ->
        fields = Enum.map(fields, &ErlangType.field/1)
        put_in(state.records[to_string(name)], %{name: to_string(name), fields: fields})

      _ ->
        %{state | unread: [line | state.unread]}
    end
  end

  defp attribute(:doc, rest, line, _form, state) do
    state = %{state | above: state.above || line}

    case described(rest) do
      nil -> state
      text -> %{state | doc: text}
    end
  end

  defp attribute(:moduledoc, rest, _line, _form, state),
    do: %{state | documentation: described(rest) || state.documentation}

  defp attribute(:deprecated, _rest, _line, form, state) do
    case parse(form) do
      {:ok, {:attribute, _, :deprecated, value}} ->
        %{
          state
          | deprecated: value |> List.wrap() |> Enum.reduce(state.deprecated, &deprecated/2)
        }

      _ ->
        state
    end
  end

  defp attribute(:export, _rest, _line, form, state) do
    case parse(form) do
      {:ok, {:attribute, _, :export, functions}} when is_list(functions) ->
        %{state | exports: MapSet.union(state.exports, MapSet.new(functions))}

      _ ->
        state
    end
  end

  # Code that was generated from another file has the lines of that file.
  defp attribute(:file, [_, {:string, _, _}, _, {:integer, _, first} | _], line, _form, state),
    do: %{state | offset: first - line}

  # A module may be compiled without the code between these.
  defp attribute(name, _rest, _line, _form, state) when name in [:ifdef, :ifndef, :if],
    do: %{state | branches: state.branches + 1}

  defp attribute(:endif, _rest, _line, _form, state),
    do: %{state | branches: max(state.branches - 1, 0)}

  defp attribute(_name, _rest, _line, _form, state), do: state

  defp callback({_kind, name, arity}, line, state) do
    head = %{
      kind: :callback,
      name: name,
      arity: arity,
      line: line,
      clauses: [List.duplicate(nil, arity)],
      documentation: state.doc || edoc(state, line, "doc"),
      deprecated: nil,
      conditional: state.branches > 0
    }

    done(%{state | heads: [head | state.heads]})
  end

  defp declared_name({{name, _arity}, _}), do: to_string(name)
  defp declared_name({{_module, name, _arity}, _}), do: to_string(name)

  # The text of `-doc "…".` and `-doc("…").`; `-doc false.`, `-doc hidden.`
  # and metadata have none.
  defp described([{:"(", _} | rest]), do: described(rest)
  defp described([{:string, _, text} | _]), do: blank(text)
  defp described(_rest), do: nil

  defp deprecated({name, arity}, all), do: deprecated({name, arity, true}, all)

  defp deprecated({name, arity, text}, all) when is_binary(name) do
    text = if is_binary(text) and arity != :_, do: blank(text) || true, else: true
    Map.put(all, {name, if(is_integer(arity), do: arity, else: :any)}, text)
  end

  defp deprecated(name, all) when is_binary(name) and name != "module",
    do: Map.put(all, {name, :any}, true)

  defp deprecated(_other, all), do: all

  ## Functions

  # The names of the parameters of each clause: what is between the parentheses after
  # the function's name, at the beginning and after each `;` that ends a
  # clause. Another `;` is in a guard or within `case … end` and the like.
  defp clauses([{:atom, _, name}, {:"(", _} | rest], text, clauses) do
    if to_string(name) == text do
      {parameters, rest} = parameters(rest, 0, [], [])
      names = Enum.map(parameters, &ErlangType.name/1)
      rest |> body() |> clauses(text, [names | clauses])
    else
      Enum.reverse(clauses)
    end
  end

  defp clauses(_rest, _text, clauses), do: Enum.reverse(clauses)

  # The tokens of each parameter, and what follows the closing parenthesis.
  defp parameters([{:")", _} | rest], 0, [], []), do: {[], rest}

  defp parameters([{:")", _} | rest], 0, one, all),
    do: {Enum.reverse([Enum.reverse(one) | all]), rest}

  defp parameters([{:",", _} | rest], 0, one, all),
    do: parameters(rest, 0, [], [Enum.reverse(one) | all])

  defp parameters([token | rest], depth, one, all),
    do: parameters(rest, depth + nesting(elem(token, 0)), [token | one], all)

  defp parameters([], _depth, one, all), do: {Enum.reverse([Enum.reverse(one) | all]), []}

  defp nesting(open) when open in [:"(", :"[", :"{", :"<<"], do: 1
  defp nesting(close) when close in [:")", :"]", :"}", :">>"], do: -1
  defp nesting(_token), do: 0

  # What follows the `;` at the end of a clause: first its guard up to the
  # `->`, then its body.
  defp body([{:->, _} | rest]), do: after_clause(rest, 0)
  defp body([_ | rest]), do: body(rest)
  defp body([]), do: []

  defp after_clause([{:";", _} | rest], 0), do: rest

  defp after_clause([{:fun, _}, {:var, _, _}, {:"(", _} | rest], depth),
    do: after_clause(rest, depth + 2)

  defp after_clause([{:fun, _}, {:"(", _} | rest], depth), do: after_clause(rest, depth + 2)

  defp after_clause([{:atom, _, "maybe"}, next | rest], depth) do
    opens? = elem(next, 0) in [:atom, :var, :"{", :"[", :"<<", :"?", :case, :string]
    after_clause([next | rest], if(opens?, do: depth + 1, else: depth))
  end

  defp after_clause([token | rest], depth) do
    depth =
      case elem(token, 0) do
        word when word in [:begin, :case, :if, :receive, :try] -> depth + 1
        :end -> depth - 1
        other -> depth + nesting(other)
      end

    after_clause(rest, max(depth, 0))
  end

  defp after_clause([], _depth), do: []

  ## Grammar

  defp parse(form) do
    form |> macros() |> :erl_parse.parse_form()
  catch
    # The grammar compares some names with its own atoms.
    _, _ -> :error
  end

  # `?NAME` as an atom with that name, so that the grammar reads it.
  defp macros([{:"?", line}, {:"?", _}, {kind, _, name} | rest]) when kind in [:atom, :var],
    do: [{:atom, line, "??#{name}"} | macros(rest)]

  defp macros([{:"?", line}, {kind, _, name} | rest]) when kind in [:atom, :var],
    do: [{:atom, line, "?#{name}"} | macros(rest)]

  defp macros([token | rest]), do: [token | macros(rest)]
  defp macros([]), do: []

  ## Comments

  # The blocks of comments on lines one after another, by their last line.
  defp comments(comments) do
    comments
    |> Enum.chunk_while(
      [],
      fn
        {line, _} = comment, [{last, _} | _] = block when line == last + 1 ->
          {:cont, [comment | block]}

        comment, [] ->
          {:cont, [comment]}

        comment, block ->
          {:cont, block, [comment]}
      end,
      fn block -> {:cont, block, []} end
    )
    |> Enum.reject(&(&1 == []))
    |> Map.new(fn [{last, _} | _] = block ->
      {last, block |> Enum.reverse() |> Enum.map(&elem(&1, 1))}
    end)
  end

  # The text of a tag of EDoc in the comment right above the line, or above
  # the specification that stands before it.
  defp edoc(state, line, tag) do
    with lines when lines != nil <-
           state.comments[line - 1] || state.comments[(state.above || line) - 1],
         [first | rest] <- Enum.drop_while(lines, &(not (&1 =~ ~r/\A\s*@#{tag}\b/))) do
      [
        String.replace(first, ~r/\A\s*@#{tag}\b/, "")
        | Enum.take_while(rest, &(not (&1 =~ ~r/\A\s*@[a-z]/)))
      ]
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 =~ ~r/\A[-=*%]{3,}\z/))
      |> Enum.join("\n")
      |> blank()
    else
      _ -> nil
    end
  end

  defp blank(text) do
    case String.trim(text) do
      "" -> nil
      text -> text
    end
  end

  ## Result

  defp complete(state) do
    %{
      name: state.name,
      line: state.line,
      documentation: state.documentation,
      functions:
        state.heads
        |> Enum.reverse()
        |> Enum.map(&code(&1, state))
        |> Enum.sort_by(&{&1.line, &1.name, &1.arity, &1.kind}),
      fields: [],
      records: state.records |> Map.values() |> Enum.sort_by(& &1.name),
      written: state.written
    }
  end

  defp code(head, state) do
    kind = Map.get(head, :kind, :function)
    specs = Map.get(state.specs, {kind, head.name, head.arity}, [])
    declared = specs |> List.first(%{names: []}) |> Map.fetch!(:names)

    %{
      kind: kind,
      name: head.name,
      arity: head.arity,
      line: head.line,
      names: Source.names(head.clauses, declared),
      parameters:
        if(specs != [],
          do: specs |> Enum.map(& &1.parameters) |> Enum.zip_with(&Source.alternatives/1)
        ),
      returns: if(specs != [], do: Source.alternatives(Enum.map(specs, & &1.returns))),
      documentation: head.documentation,
      deprecated:
        state.deprecated[{head.name, head.arity}] || state.deprecated[{head.name, :any}] ||
          head.deprecated,
      exported: kind == :callback or {head.name, head.arity} in state.exports,
      conditional: head.conditional
    }
  end

  # As `SdmapBeam.Module` writes names of Erlang modules.
  defp module("Elixir." <> name), do: name
  defp module(<<first::utf8, _::binary>> = name) when first in ?A..?Z, do: ":" <> name
  defp module(name), do: name
end
