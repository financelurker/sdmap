# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Source do
  @moduledoc """
  What the source code of Elixir and Erlang says that a release does not
  keep: the names of parameters, the types of `@spec` and `-spec`,
  descriptions, what is deprecated, which fields of a struct are required,
  and the records of Erlang.

  It reads declarations only. What code does comes from the release, so
  the bodies of functions are skipped. The source is untrusted: it is
  parsed and never run, no macro is expanded, and no atom is created from
  it. Elixir is read with Elixir's own parser, Erlang with Erlang's own
  grammar (see `SdmapBeam.Source.ErlangTokens`).

  A text in the source that only a macro or a value of the compiler
  completes, such as an interpolation in a description, is written as `…`.
  """

  alias SdmapBeam.Source.{ElixirFile, ErlangFile}

  @typedoc "A field of a struct or a record, with its type if the source declares one."
  @type field :: %{name: String.t(), type: String.t() | nil, required: boolean()}

  @typedoc """
  A module of a source file.

    * `name`: as `SdmapBeam.Module` writes it
    * `line`: where it begins
    * `functions`: its functions, macros and callbacks (`kind` `:function`,
      `:macro` or `:callback`), sorted by line, name and arity. Types are
      written as in the source, with the names of modules in full
    * `fields`: of its struct: those whose type the type of the struct
      declares (`@type t :: %__MODULE__{…}`) and those it requires
      (`@enforce_keys`), sorted by name
    * `records`: the records it defines with `-record`, sorted by name
    * `written`: the lines with code that may write functions, such as
      the use of a macro
  """
  @type unit :: %{
          name: String.t(),
          line: pos_integer(),
          documentation: String.t() | nil,
          functions: [SdmapSource.code()],
          fields: [field()],
          records: [%{name: String.t(), fields: [field()]}],
          written: MapSet.t(pos_integer())
        }

  @typedoc "Why a file cannot be read, with the line if it is known."
  @type reason :: {:syntax, pos_integer() | nil} | :encoding

  @doc """
  The modules of a source file, in the order of the file, and the lines of
  parts that cannot be read: an Erlang form that only its macros make
  valid. A file whose name ends in neither `.ex` nor `.erl` has none.

      iex> {:ok, [module], []} = SdmapBeam.Source.read("lib/shop.ex", \"""
      ...> defmodule Shop do
      ...>   @doc "Adds an item."
      ...>   @spec add(Shop.Cart.t(), item :: map()) :: Shop.Cart.t()
      ...>   def add(cart, %{} = item), do: put(cart, item)
      ...> end
      ...> \""")
      iex> [add] = module.functions
      iex> {module.name, add.name, add.line, add.names, add.parameters, add.returns, add.documentation}
      {"Shop", "add", 4, ["cart", "item"], ["Shop.Cart.t()", "map()"], "Shop.Cart.t()", "Adds an item."}
  """
  @spec read(String.t(), binary()) :: {:ok, [unit()], [pos_integer()]} | {:error, reason()}
  def read(path, content) do
    with {:ok, text} <- text(content) do
      case Path.extname(path) do
        ".ex" -> ElixirFile.read(text)
        ".erl" -> ErlangFile.read(text)
        _ -> {:ok, [], []}
      end
    end
  end

  # Old Erlang files are in Latin-1.
  defp text(content) do
    cond do
      String.valid?(content) -> {:ok, content}
      content =~ ~r/\A[^\n]*\n?[^\n]*coding[:=]\s*latin-?1/i -> {:ok, latin1(content)}
      true -> {:error, :encoding}
    end
  end

  defp latin1(content), do: :unicode.characters_to_binary(content, :latin1)

  @doc false
  # The names of the parameters over all clauses of a function: the first
  # one a clause gives, or else the first one with a leading `_`, without
  # it, or else the one the specification gives.
  @spec names([[String.t() | nil]], [String.t() | nil]) :: [String.t() | nil]
  def names(clauses, declared) do
    clauses
    |> Enum.zip_with(& &1)
    |> Enum.with_index(fn names, i ->
      {hidden, shown} =
        names |> Enum.reject(&is_nil/1) |> Enum.split_with(&String.starts_with?(&1, "_"))

      List.first(shown) ||
        hidden |> Enum.map(&String.trim_leading(&1, "_")) |> Enum.find(&(&1 != "")) ||
        Enum.at(declared, i)
    end)
  end

  @doc false
  # The types at each place over all clauses of a specification.
  @spec alternatives([String.t()]) :: String.t()
  def alternatives(types) do
    case Enum.uniq(types) do
      [type] -> type
      types -> Enum.join(types, " | ")
    end
  end

  @typedoc false
  @type variables :: %{String.t() => String.t()}

  # How long a type is written in full, in bytes.
  @longest 1_000

  @doc false
  # The types of the variables that `when` declares, as text, with those of
  # other variables in their places. A variable without a type (`nil`) and
  # one within its own type stay names.
  @spec variables(%{String.t() => term()}, (term(), variables() -> String.t())) :: variables()
  def variables(types, text) do
    names = Map.new(types, fn {name, _} -> {name, name} end)

    Enum.reduce(1..4, names, fn _round, texts ->
      Map.new(types, fn {name, type} ->
        {name, if(type, do: text.(type, Map.put(texts, name, name)), else: name)}
      end)
    end)
  end

  @doc false
  # A type with the types of the variables in their places. Variables of
  # variables could make it grow without bound, so a long one keeps their
  # names. `text` is given what stands for a variable, `nil` for one that
  # is not declared.
  @spec in_full(((String.t() -> String.t() | nil) -> iodata()), variables()) :: String.t()
  def in_full(text, variables) do
    short = IO.iodata_to_binary(text.(&if(is_map_key(variables, &1), do: &1)))

    if variables == %{} or byte_size(short) > @longest do
      short
    else
      full = IO.iodata_to_binary(text.(&Map.get(variables, &1)))
      if byte_size(full) > 4 * @longest, do: short, else: full
    end
  end
end
