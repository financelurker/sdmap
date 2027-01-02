# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Cursor do
  @moduledoc false
  # Where the parser is: the token it looks at, and the source after it. Every
  # step gives a new cursor, so going back means to use an old one.
  #
  # What the syntax around a place allows is in the context, a map that the
  # functions of the parser pass down:
  #
  #   * `ts`, `jsx`: the language
  #   * `await`, `yield`: whether the word is an operator here
  #   * `in`: whether `in` is an operator, which it is not at the start of a `for`
  #   * `then`: whether this is between the `?` and the `:` of a condition, where
  #     `(a): b => c` may be no arrow function
  #   * `decorator`: in the expression of a decorator, which ends before a `[`
  #   * `extends`: whether `extends` after a type starts a conditional type
  #   * `depth`, `max_depth`: the nesting

  alias SdmapJs.{Lexer, Node}

  @enforce_keys [:source, :type, :value, :at, :stop, :nl]
  defstruct [:source, :type, :value, :at, :stop, :nl, last: 0, count: 0, max: 0, script: false]

  @type t :: %__MODULE__{}
  @type context :: map()

  @doc false
  # At the first token from the offset `from` on.
  @spec new(binary(), non_neg_integer(), non_neg_integer(), boolean()) :: t()
  def new(source, from, max_tokens, script?) do
    next(%__MODULE__{
      source: source,
      type: nil,
      value: nil,
      at: from,
      stop: from,
      nl: false,
      max: max_tokens,
      script: script?
    })
  end

  @doc false
  @spec next(t()) :: t()
  def next(%{stop: stop} = p) do
    {type, value, at, new, nl} = Lexer.token(p.source, stop, p.script)
    count = if type == :eof, do: p.count, else: p.count + 1
    if count > p.max, do: throw({:js, :limit_exceeded, at, "max_tokens"})

    %{p | type: type, value: value, at: at, stop: new, nl: nl, last: stop, count: count}
  end

  @doc false
  # The same place with another reading of its token.
  @spec reread(t(), atom(), term(), non_neg_integer()) :: t()
  def reread(p, type, value, stop), do: %{p | type: type, value: value, stop: stop}

  @doc false
  # Past the punctuator or word `value`, which has to be here.
  @spec expect(t(), String.t()) :: t()
  def expect(%{type: type, value: value} = p, value) when type in [:punct, :keyword, :name],
    do: next(p)

  def expect(p, _value), do: unexpected(p)

  @doc false
  # Whether the punctuator `value` is here.
  defmacro at?(p, value) do
    quote do: unquote(p).type == :punct and unquote(p).value == unquote(value)
  end

  @doc false
  # Whether the word `value` is here, written without escapes.
  @spec word?(t(), String.t()) :: boolean()
  def word?(%{type: type, value: value} = p, value) when type in [:name, :keyword],
    do: p.stop - p.at == byte_size(value)

  def word?(_p, _value), do: false

  @doc false
  @spec unexpected(t()) :: no_return()
  def unexpected(%{type: :eof, at: at}), do: throw({:js, :unexpected_end, at, nil})

  def unexpected(%{type: type, value: value, at: at}) when type in [:punct, :keyword],
    do: throw({:js, :unexpected_token, at, value})

  def unexpected(%{type: :name, at: at}), do: throw({:js, :unexpected_token, at, "identifier"})

  def unexpected(%{type: type, at: at}),
    do: throw({:js, :unexpected_token, at, Atom.to_string(type)})

  @doc false
  # A node from `at` to the last token that was read.
  @spec node(t(), atom(), non_neg_integer(), keyword()) :: Node.t()
  def node(p, kind, at, fields \\ []),
    do: struct!(%Node{kind: kind, offset: at, length: p.last - at}, fields)

  @doc false
  # The context one level deeper; past the limit, the parse stops.
  @spec deeper(context(), t()) :: context()
  def deeper(%{depth: depth, max_depth: max} = c, _p) when depth < max,
    do: %{c | depth: depth + 1}

  def deeper(_c, p), do: throw({:js, :limit_exceeded, p.at, "max_depth"})

  @doc false
  # The context inside brackets, where nothing of the syntax around them counts.
  @spec inside(context(), t()) :: context()
  def inside(c, p), do: deeper(%{c | in: true, then: false, decorator: false, extends: true}, p)

  @doc false
  # What `item` reads between the brackets `open` and `close`, with commas between.
  @spec items(t(), context(), {String.t(), String.t()}, (t(), context() -> {item, t()})) ::
          {[item], t()}
        when item: term()
  def items(p, c, {open, close}, item),
    do: p |> expect(open) |> items(inside(c, p), close, item, [])

  defp items(%{type: :punct, value: close} = p, _c, close, _item, acc),
    do: {Enum.reverse(acc), next(p)}

  defp items(p, c, close, item, acc) do
    {value, p} = item.(p, c)
    p = if at?(p, ",") or not at?(p, close), do: expect(p, ","), else: p
    items(p, c, close, item, [value | acc])
  end

  @read {__MODULE__, :read}

  # An attempt that fails makes the source after it be read again, and attempts stand within
  # attempts. So what was read at a place is kept in the process until the parse ends, as is
  # what could not be read there: nothing is read more often than a few times.

  @doc false
  # Runs `parse`, which may make attempts.
  @spec attempts((-> result)) :: result when result: term()
  def attempts(parse) do
    Process.put(@read, %{})
    parse.()
  after
    Process.delete(@read)
  end

  @doc false
  # What `parse` reads at `p`, or `nil` if it cannot. `what` names what it reads, with all of
  # the context that matters to it.
  @spec attempt(t(), term(), (-> result)) :: result | nil when result: term()
  def attempt(p, what, parse) do
    once(p, what, parse)
  catch
    {:js, _, _, detail} when detail != "max_tokens" -> nil
  end

  @doc false
  # What `parse` reads at `p`, read only the first time. Throws if it cannot.
  @spec once(t(), term(), (-> result)) :: result when result: term()
  def once(%{at: at}, what, parse) do
    case Process.get(@read) do
      %{{^what, ^at} => {:ok, result}} -> result
      %{{^what, ^at} => error} -> throw(error)
      _ -> keep({what, at}, parse)
    end
  end

  defp keep(key, parse) do
    result = parse.()
    Process.put(@read, Map.put(Process.get(@read), key, {:ok, result}))
    result
  catch
    {:js, _, _, _} = error ->
      Process.put(@read, Map.put(Process.get(@read), key, error))
      throw(error)
  end
end
