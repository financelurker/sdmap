# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Neutral do
  @moduledoc """
  Checks that outputs know no technology by name.

  Analyzers say in the words of the specification what code does, and
  outputs only show it, so that a new language or framework changes no
  output. These break the rule in the strings, atoms and read attributes
  of an output's code:

    * a package name (`java.util.List`, `org.springframework.…`);
    * the name of a technology, as a whole word: of a plugin or of a
      technology of the specification (`words/2`), so that a new analyzer
      makes the check stricter by itself, and a few names of languages;
    * how a language writes something in its names (`<init>`, `lambda$`).

  Comments and docs may hold them. The check finds words, not intents: a
  technology that is neither a plugin nor in the specification goes
  unnoticed.

  What is still there is in `priv/neutral.txt`, with how often each file
  holds it. The numbers may only go down: what is gone from the code must
  leave the list too.
  """

  @scopes ~w(cli/lib core/lib libs/reach/lib libs/uml/lib plugins/json/lib plugins/mermaid/lib
             plugins/webmap/lib plugins/webmap/priv/app)

  # The names of packages, or the start of one (`"java."`). `org.example`
  # stands for the user's own code in help texts.
  @package ~r"""
  (?<![\w./@-])
  (?: (?:java|javax|jakarta|kotlin|scala|groovy|reactor|lombok)\.(?:[a-z]\w*(?:\.\w+)*|$)
    | (?!org\.example\.)(?:org|com|io)\.[a-z]\w*(?:\.\w+)+ )
  """x

  # Parts of the names of plugins and technologies that are words of the
  # specification or of the outputs themselves.
  @generic ~w(argument cli env event file html io js json map mermaid property references schedule
              similarity startup ui web webmap)

  # Languages and platforms that give no plugin its name.
  @languages ~w(elixir erlang json_schema kotlin otp scala)

  # How the names of compiled code write what is no word of the source.
  @notations ["<init>", "<clinit>", "lambda$"]

  @known_file Path.expand("../../priv/neutral.txt", __DIR__)
  @external_resource @known_file
  @known (for line <- @known_file |> File.read!() |> String.split("\n", trim: true),
              not String.starts_with?(line, "#"),
              [path, name, count] = String.split(line, " "),
              reduce: %{} do
            acc ->
              names = List.duplicate(name, String.to_integer(count))
              Map.update(acc, path, names, &(&1 ++ names))
          end)

  @doc "The folders whose code is checked, relative to the repository root."
  @spec scopes() :: [String.t()]
  def scopes, do: @scopes

  @doc "The names that the code of outputs still holds, by file, each as often as it is there."
  @spec known() :: %{String.t() => [String.t()]}
  def known, do: @known

  @doc """
  The names of technologies, from the names of the plugins and of the
  technologies in the specification.

      iex> SdmapTools.Neutral.words(["grpc_java", "ui"], ["jvm_property"]) -- ~w(elixir erlang otp)
      ["grpc", "java", "json_schema", "jvm", "kotlin", "scala"]
  """
  @spec words([String.t()], [String.t()]) :: [String.t()]
  def words(plugins, technologies) do
    parts = Enum.flat_map(plugins ++ technologies, &String.split(&1, "_"))
    Enum.sort(Enum.uniq(parts ++ @languages) -- @generic)
  end

  @doc "`words/2` of the repository at `root`."
  @spec words(Path.t()) :: [String.t()]
  def words(root) do
    technologies =
      for file <- File.ls!(Path.join(root, "spec/docs/technologies")),
          Path.extname(file) == ".md" and file != "README.md",
          do: Path.rootname(file)

    words(File.ls!(Path.join(root, "plugins")), technologies)
  end

  @doc """
  The findings for `files` (path and content): `{path, :new, name}` for a
  name of `names/3` that is there more often than `known` says,
  `{path, :gone, name}` for one that is there less often.

      iex> SdmapTools.Neutral.check([{"a.ex", ~s|# java.lang.A\\nx = "java.util.List"|}], [], %{})
      [{"a.ex", :new, "java.util.List"}]
      iex> SdmapTools.Neutral.check([{"a.ex", "x = 1"}], [], %{"a.ex" => ["java.util.List"]})
      [{"a.ex", :gone, "java.util.List"}]
  """
  @spec check([{String.t(), String.t()}], [String.t()], %{String.t() => [String.t()]}) ::
          [{String.t(), :new | :gone, String.t()}]
  def check(files, words, known) do
    found = Map.new(files, fn {path, content} -> {path, names(path, content, words)} end)

    for path <- Enum.sort(Map.keys(Map.merge(found, known))),
        {kind, names} <- [
          new: Map.get(found, path, []) -- Map.get(known, path, []),
          gone: Map.get(known, path, []) -- Map.get(found, path, [])
        ],
        name <- Enum.uniq(names),
        do: {path, kind, name}
  end

  @doc """
  The names in the code of a source file, sorted, each as often as it is
  there: package names, `words` and the notations of languages.
  """
  @spec names(String.t(), String.t(), [String.t()]) :: [String.t()]
  def names(path, content, words) do
    any = Enum.map_join(words, "|", &Regex.escape/1)
    # `http` is no name in `http://`, nor is a word within a package name.
    word = Regex.compile!("(?<![a-z0-9])(?:#{any})(?![a-z0-9]|://)")

    {texts, code} = path |> Path.extname() |> texts(content)

    packages = Enum.flat_map(texts, &Regex.scan(@package, &1))
    notations = for t <- texts, n <- @notations, _ <- 2..length(String.split(t, n))//1, do: n

    technologies =
      for t <- code,
          words != [],
          t = @package |> Regex.replace(t, " ") |> String.downcase(),
          found <- Regex.scan(word, t),
          do: found

    Enum.sort(List.flatten([packages, notations, technologies]))
  end

  # The quoted texts of a source file, and what of it may hold the words.
  # Of Elixir code, both are its strings and atoms, without its docs and the
  # module of calls such as `:erlang.phash2/1`.
  defp texts(ext, content) when ext in [".ex", ".exs"] do
    {_, texts} =
      content
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:@, _, [{doc, _, _}]}, acc when doc in [:moduledoc, :doc, :typedoc, :shortdoc] ->
          {nil, acc}

        {:., _, [module, _]}, acc when is_atom(module) ->
          {nil, acc}

        text, acc when is_binary(text) ->
          {text, [text | acc]}

        atom, acc when is_atom(atom) ->
          {atom, [Atom.to_string(atom) | acc]}

        node, acc ->
          {node, acc}
      end)

    {texts, texts}
  end

  # Of JavaScript code, the words may be anywhere outside its comments: it
  # reads attributes as `e.attributes.maven`.
  defp texts(".js", content) do
    code = Regex.replace(~r{/\*.*?\*/|(?:^|\s)//.*?$}sm, content, "")

    texts = for [_, _, text] <- Regex.scan(~r/(["'`])((?:\\.|(?!\1).)*)\1/s, code), do: text
    {texts, [code]}
  end

  defp texts(_ext, _content), do: {[], []}
end
