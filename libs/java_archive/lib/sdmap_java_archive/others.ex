# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Others do
  @moduledoc """
  Reads the class files of all JARs of a map, for an analyzer that looks at one
  JAR and follows its code into others, such as to a caller that decides a text.

  A JAR is opened when the first class of it is asked for, and then stays open
  for all processes that ask, so each is opened once at most.
  """

  alias SdmapJavaArchive.Zip
  alias SdmapSdk.Element

  @typedoc "Reads the class file of a class of any JAR."
  @type reader :: (Element.t() -> {:ok, binary()} | {:error, term()})

  @doc """
  Calls `fun` with a reader of the classes of the artifacts among the `elements`.
  `read` reads an item of a source, as that of `SdmapSdk.Analyzer.Input`.
  """
  @spec with_reader(
          [Element.t()],
          (String.t(), String.t() -> {:ok, binary()} | {:error, term()}),
          Zip.limits(),
          (reader() -> result)
        ) :: result
        when result: term()
  def with_reader(elements, read, limits \\ Zip.default_limits(), fun) do
    roots =
      for %{type: "artifact"} = e <- elements,
          root = Zip.classpath_root(e.attributes["layout"]),
          root != nil,
          into: %{},
          do: {e.source, root}

    open = fn source -> open(roots[source], source, read, limits) end
    {:ok, jars} = Agent.start_link(fn -> %{open: open, jars: %{}} end)

    try do
      fun.(&class(jars, &1))
    after
      Agent.stop(jars, :normal, :infinity)
    end
  end

  @doc "A reader that takes the classes of `source` from `own`, and all others from `others`."
  @spec beside(reader(), String.t(), (Element.t() -> term())) :: (Element.t() -> term())
  def beside(others, source, own) do
    fn
      %{source: ^source} = class -> own.(class)
      class -> others.(class)
    end
  end

  defp class(jars, %{source: source, key: key}) do
    # The process gives the place in the JAR only; its bytes are not copied.
    with {:ok, bytes, entry} <- Agent.get_and_update(jars, &find(&1, source, key), :infinity),
         do: Zip.read(bytes, entry)
  end

  defp find(state, source, key) do
    jar = Map.get_lazy(state.jars, source, fn -> state.open.(source) end)

    found =
      with %{bytes: bytes, entries: entries, root: root} <- jar do
        case entries[root <> String.replace(key, ".", "/") <> ".class"] do
          nil -> {:error, :missing}
          entry -> {:ok, bytes, entry}
        end
      end

    {found, put_in(state.jars[source], jar)}
  end

  defp open(nil, _source, _read, _limits), do: {:error, :no_classes}

  defp open(root, source, read, limits) do
    with {:ok, bytes} <- read.(source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes, limits) do
      entries = for e <- entries, String.ends_with?(e.name, ".class"), into: %{}, do: {e.name, e}
      %{bytes: bytes, entries: entries, root: root}
    end
  end
end
