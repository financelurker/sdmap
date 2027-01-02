# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSource do
  @moduledoc """
  What source code adds to the functions of a compiled artifact: names of
  parameters, types and descriptions, and where the two do not fit.

  The artifact says what runs, the source says what it is called and what it
  means. So the source never adds a function to the map, and `compare/3`
  takes for granted that the two belong together: a function of the source
  and one of the artifact with the same name and the same number of
  parameters in the same file are the same. Where they differ nevertheless,
  it says so (`t:deviation/0`), for a warning now and for showing the
  differences later.

  It knows no language: each analyzer reads its language into
  `t:code/0`. Everything here is a pure function of its arguments.
  """

  @typedoc """
  A function as the source has it.

    * `kind`, `name`, `arity`: what identifies it in its file. The `kind` is
      a word of the analyzer, such as `:function` or `:macro`
    * `line`: its first line
    * `names`: the names of its parameters, `nil` for one without a name,
      such as a pattern
    * `parameters` and `returns`: the types as the source declares them, if
      it does
    * `documentation`: its description, as written
    * `deprecated`: `true`, or the text that says what to use instead
    * `exported`: whether other modules can call it. A compiler may leave
      out one that they cannot
    * `conditional`: whether the source holds it only under a condition, so
      that the artifact may lack it
  """
  @type code :: %{
          kind: atom(),
          name: String.t(),
          arity: non_neg_integer(),
          line: pos_integer(),
          names: [String.t() | nil],
          parameters: [String.t()] | nil,
          returns: String.t() | nil,
          documentation: String.t() | nil,
          deprecated: true | String.t() | nil,
          exported: boolean(),
          conditional: boolean()
        }

  @typedoc "A function of the artifact, with its first line if that is known."
  @type compiled :: %{
          :kind => atom(),
          :name => String.t(),
          :arity => non_neg_integer(),
          :line => pos_integer() | nil,
          optional(atom()) => term()
        }

  @typedoc """
  A function for which source and artifact differ: it is at another line
  (`:moved`), or only one of them has it (`:not_in_source`,
  `:not_in_artifact`). `source_line` and `artifact_line` are its lines, if
  known.
  """
  @type deviation :: %{
          change: :moved | :not_in_source | :not_in_artifact,
          kind: atom(),
          name: String.t(),
          arity: non_neg_integer(),
          source_line: pos_integer() | nil,
          artifact_line: pos_integer() | nil
        }

  @typedoc "What identifies a function in its file."
  @type key :: {kind :: atom(), name :: String.t(), arity :: non_neg_integer()}

  @doc """
  The functions of the source that the artifact has too, by key, and the
  deviations, sorted by line and key.

  No deviation is a function of the source that is not exported or only
  there under a condition, as the artifact may lack it, and a function of
  the artifact that code of the source such as the use of a macro may have
  written: one without a line, or one at a line for which `written?` is
  true.

      iex> code = %{kind: :function, name: "add", arity: 2, line: 3, names: ["a", "b"],
      ...>   parameters: nil, returns: nil, documentation: "Adds.", deprecated: nil,
      ...>   exported: true, conditional: false}
      iex> add = %{kind: :function, name: "add", arity: 2, line: 4}
      iex> sub = %{kind: :function, name: "sub", arity: 2, line: 9}
      iex> {found, deviations} = SdmapSource.compare([code], [add, sub], &(&1 == 20))
      iex> found[{:function, "add", 2}].documentation
      "Adds."
      iex> Enum.map(deviations, &{&1.change, &1.name, &1.source_line, &1.artifact_line})
      [{:moved, "add", 3, 4}, {:not_in_source, "sub", nil, 9}]
  """
  @spec compare([code()], [compiled()], (pos_integer() -> boolean())) ::
          {%{key() => code()}, [deviation()]}
  def compare(source, artifact, written?) do
    compiled = Map.new(artifact, &{key(&1), &1})
    source = Enum.group_by(source, &key/1)
    {found, missing} = Map.split_with(source, fn {key, _} -> is_map_key(compiled, key) end)
    found = Map.new(found, fn {key, codes} -> {key, at_line(codes, compiled[key][:line])} end)

    moved =
      for {key, %{line: line}} <- found,
          %{line: at} when at not in [nil, line] <- [compiled[key]],
          do: deviation(:moved, key, line, at)

    not_in_source =
      for {key, %{line: at}} <- compiled,
          not is_map_key(source, key),
          at != nil and not written?.(at),
          do: deviation(:not_in_source, key, nil, at)

    not_in_artifact =
      for {key, [code | _]} <- missing,
          code.exported and not code.conditional,
          do: deviation(:not_in_artifact, key, code.line, nil)

    {found,
     Enum.sort_by(
       moved ++ not_in_source ++ not_in_artifact,
       &{&1.source_line || &1.artifact_line || 0, &1.name, &1.arity, &1.kind, &1.change}
     )}
  end

  @doc """
  The one of several definitions of a function that was compiled: the source
  may hold one for each case of a condition. It is the one at the `line` of
  the artifact, or else the first.
  """
  @spec at_line([code(), ...], pos_integer() | nil) :: code()
  def at_line([first | _] = codes, line), do: Enum.find(codes, first, &(&1.line == line))

  defp key(%{kind: kind, name: name, arity: arity}), do: {kind, name, arity}

  defp deviation(change, {kind, name, arity}, source_line, artifact_line) do
    %{
      change: change,
      kind: kind,
      name: name,
      arity: arity,
      source_line: source_line,
      artifact_line: artifact_line
    }
  end
end
