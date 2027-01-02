# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeam.Module do
  @moduledoc """
  What a BEAM file says about its module, as the specification's
  "Attributes of BEAM elements" uses it: its name and language, its kind,
  its behaviours, its functions and macros, the callbacks it declares if
  it is a behaviour, the fields of its struct, its native records, the
  features of Erlang it uses, the atoms it names, its source file, and the
  files it was compiled from besides its source.

  Module names are written as in Elixir source: `Elixir.SdmapCore.Build`
  as `SdmapCore.Build`, an Erlang module by its name, and an Erlang
  module whose name begins with an upper case letter with a leading `:`.
  """

  alias SdmapBeam.{Atoms, Callbacks, Chunks, Exports, Lines, Literals, Records, Struct, Term}

  @enforce_keys [:name, :language, :kind, :behaviours, :functions]
  defstruct [
    :name,
    :language,
    :kind,
    :behaviours,
    :functions,
    :source_file,
    callbacks: [],
    fields: [],
    records: [],
    features: [],
    named: [],
    files: [],
    paths: [],
    external_resources: []
  ]

  @typedoc "A function or macro, by its name and arity as written in the source."
  @type function_info :: %{name: String.t(), arity: non_neg_integer(), kind: :function | :macro}

  @typedoc """
  A module: `name` as written in Elixir source, `language` `:elixir` or
  `:erlang`, `kind` as the specification defines it, `behaviours` sorted,
  `functions` the exported functions and macros other than those the
  compiler generates, sorted by name, then arity, `callbacks` those of a
  module that exports `behaviour_info/1` (`SdmapBeam.Callbacks`),
  `fields` those of a struct or exception (`SdmapBeam.Struct`), `records`
  the native records it defines (`SdmapBeam.Records`), `features` the
  features of Erlang that were enabled when it was compiled, such as
  `maybe_expr`, sorted, `named` the atoms that its code and its literals name, other than its own,
  sorted (among them the modules it uses, by the names of their atoms),
  `source_file` (the path of the module's own source as the compiler
  recorded it, often relative to the project, or `nil`), `files` (the
  paths of all files its code was written in, such as those of the macros
  it uses), `paths` (the absolute paths among its literals, sorted,
  without repeats), and `external_resources`, the paths of the files that
  Elixir's `@external_resource` names, as written when the module was
  compiled (often absolute paths of the machine that built it), sorted,
  without repeats.
  """
  @type t :: %__MODULE__{
          name: String.t(),
          language: :elixir | :erlang,
          kind: String.t(),
          behaviours: [String.t()],
          functions: [function_info()],
          callbacks: [Callbacks.callback()],
          fields: [String.t()],
          records: [Records.native()],
          features: [String.t()],
          named: [String.t()],
          source_file: String.t() | nil,
          files: [String.t()],
          paths: [String.t()],
          external_resources: [String.t()]
        }

  @typedoc "Why a module cannot be read."
  @type reason ::
          Chunks.reason()
          | :malformed
          | {:missing_chunk, String.t()}
          | {:attributes, Term.reason()}
          | :records

  @generated [{"module_info", 0}, {"module_info", 1}, {"__info__", 1}, {"behaviour_info", 1}]

  @doc "Reads the module of a BEAM file."
  @spec read(binary()) :: {:ok, t()} | {:error, reason()}
  def read(binary) do
    with {:ok, chunks} <- Chunks.read(binary),
         {:ok, [module | _] = atoms} <- atoms(chunks),
         {:ok, exports} <- Exports.read(chunks, atoms),
         {:ok, attributes} <- attributes(chunks),
         {:ok, records} <- records(chunks, atoms),
         {:ok, files} <- Lines.files(chunks),
         {:ok, source} <- Lines.source(chunks) do
      kind = kind(exports)
      literals = literals(chunks)

      {:ok,
       %__MODULE__{
         name: name(module),
         language: if(String.starts_with?(module, "Elixir."), do: :elixir, else: :erlang),
         kind: kind,
         behaviours: behaviours(attributes),
         functions: functions(exports),
         callbacks: callbacks(chunks, atoms, exports),
         fields:
           if(kind in ["struct", "exception"], do: Struct.fields(literals, module), else: []),
         records: records,
         features: features(chunks),
         named: named(atoms, literals, module),
         source_file: source,
         files: files,
         paths: paths(literals),
         external_resources: external_resources(attributes)
       }}
    end
  end

  @doc """
  The name of a module as written in Elixir source, from the name of its
  atom.

      iex> SdmapBeam.Module.name("Elixir.SdmapCore.Build")
      "SdmapCore.Build"
      iex> SdmapBeam.Module.name("lists")
      "lists"
      iex> SdmapBeam.Module.name("Example")
      ":Example"
  """
  @spec name(String.t()) :: String.t()
  def name("Elixir." <> name), do: name
  def name(<<first, _::binary>> = name) when first in ?A..?Z, do: ":" <> name
  def name(name), do: name

  defp atoms(chunks) do
    case Atoms.read(chunks) do
      {:ok, []} -> {:error, :malformed}
      other -> other
    end
  end

  defp attributes(%{"Attr" => data}) do
    case Term.decode(data) do
      {:ok, list} when is_list(list) -> {:ok, list}
      {:ok, _other} -> {:error, {:attributes, :malformed}}
      {:error, reason} -> {:error, {:attributes, reason}}
    end
  end

  defp attributes(_chunks), do: {:ok, []}

  defp records(chunks, atoms) do
    with {:error, :malformed} <- Records.read(chunks, atoms), do: {:error, :records}
  end

  # The `Meta` chunk is a list of properties; its `enabled_features` are
  # all that compilers write there so far.
  defp features(chunks) do
    with %{"Meta" => data} <- chunks,
         {:ok, list} when is_list(list) <- Term.decode(data) do
      for {:tuple, [{:atom, "enabled_features"}, names]} <- list,
          is_list(names),
          {:atom, name} <- names,
          uniq: true do
        name
      end
      |> Enum.sort()
    else
      _ -> []
    end
  end

  defp kind(exports) do
    has? = &(&1 in exports)

    cond do
      has?.({"__protocol__", 1}) -> "protocol"
      has?.({"__impl__", 1}) -> "implementation"
      has?.({"behaviour_info", 1}) -> "behaviour"
      has?.({"__struct__", 0}) and has?.({"exception", 1}) -> "exception"
      has?.({"__struct__", 0}) -> "struct"
      true -> "module"
    end
  end

  defp behaviours(attributes) do
    for {:tuple, [{:atom, key}, modules]} <- attributes,
        key in ["behaviour", "behavior"],
        is_list(modules),
        {:atom, module} <- modules,
        uniq: true do
      name(module)
    end
    |> Enum.sort()
  end

  defp external_resources(attributes) do
    for {:tuple, [{:atom, "external_resource"}, paths]} <- attributes,
        is_list(paths),
        path <- paths,
        {:ok, text} <- [Term.text(path)] do
      text
    end
    |> Enum.sort()
    |> Enum.dedup()
  end

  # The literals that can be decoded; none if the table cannot be read.
  defp literals(chunks) do
    case Literals.read(chunks) do
      {:ok, literals} ->
        for encoded <- Tuple.to_list(literals), {:ok, term} <- [Term.decode(encoded)], do: term

      {:error, _} ->
        []
    end
  end

  defp named(atoms, literals, module) do
    (atoms ++ Enum.flat_map(literals, &Term.atoms/1))
    |> Enum.uniq()
    |> List.delete(module)
    |> Enum.sort()
  end

  defp callbacks(chunks, atoms, exports) do
    if {"behaviour_info", 1} in exports, do: Callbacks.read(chunks, atoms), else: []
  end

  defp functions(exports) do
    for {name, arity} <- exports,
        {name, arity} not in @generated,
        not String.starts_with?(name, "-") do
      case name do
        "MACRO-" <> macro when arity >= 1 -> %{name: macro, arity: arity - 1, kind: :macro}
        _ -> %{name: name, arity: arity, kind: :function}
      end
    end
    |> Enum.sort_by(&{&1.name, &1.arity, &1.kind})
  end

  # The texts among the literals, at any depth, that are absolute paths.
  defp paths(literals) do
    literals
    |> Enum.flat_map(&Term.texts/1)
    |> Enum.filter(&path?/1)
    |> Enum.sort()
    |> Enum.dedup()
  end

  defp path?("/" <> rest), do: String.contains?(rest, "/") and String.printable?(rest)
  defp path?(_text), do: false
end
