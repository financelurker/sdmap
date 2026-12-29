# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.Values do
  @moduledoc """
  The values of a Spring Boot application's configuration files, to
  resolve `${…}` placeholders and to derive contract addresses and
  namespaces, following the specification's rules for configuration
  values (`SdmapSpec.ConfigValue`).

  Values are only used during the analysis; what an analyzer records is
  the part it derives, with where it came from (`t:source/0`), never the
  value itself.

  ## What is read

  `application.properties` and `application.yml` (or `.yaml`) at the
  classpath root and in `config/`, and their profile variants
  (`application-<profile>.*`), as `SdmapSpringConfig.config_file/1` finds
  them. A YAML document that activates a profile
  (`spring.config.activate.on-profile: <profile>`, or the older
  `spring.profiles`) belongs to that profile; a document with a profile
  expression (such as `!dev` or `dev & cloud`) is not used.

  Within a profile, as in Spring Boot, `config/` overrides the classpath
  root, `.properties` overrides YAML, and a later YAML document overrides
  an earlier one. A profile's value overrides the `default` one, which
  holds the files without a profile.

  Never used: the values of secret keys (`SdmapSpec.ConfigValue.secret_key?/1`).
  Of those, only their shape is kept (`secret/3`): whether the value is
  made only of placeholders, with their names and whether one has a
  default, or holds other text. Environment variables, system properties
  and command-line arguments are never read: the analysis depends only on
  the snapshot.
  """

  alias SdmapJavaArchive.{Properties, Zip}
  alias SdmapSpec.{ConfigValue, Contract}
  alias SdmapSpringConfig, as: Config
  alias SdmapSpringConfig.Yaml

  @max_depth 8

  @typedoc "Where a value came from: its key, file (the entry in the artifact) and profile."
  @type source :: %{key: String.t(), file: String.t(), profile: String.t()}

  @typedoc """
  A value for one profile (or several with the same value, then the first
  of them: `default` first, the others by name), with the sources of the
  configuration values it was resolved from.
  """
  @type candidate :: %{value: String.t(), profile: String.t(), sources: [source()]}

  @typedoc """
  The shape of a secret key's value: empty, only placeholders (their
  names, and whether one has a default), or other text.
  """
  @type secret :: :empty | {:placeholders, [String.t()], boolean()} | :literal

  @typedoc """
  The configuration of an artifact: per profile, each key's value and
  file, and each secret key's shape and file.
  """
  @opaque t :: %{
            values: %{String.t() => %{String.t() => {String.t(), String.t()}}},
            secrets: %{String.t() => %{String.t() => {secret(), String.t()}}}
          }

  @doc """
  Reads the configuration files among `files`, each with its `path`
  relative to the classpath root, its `entry` in the artifact and its
  `content`.
  """
  @spec read([%{path: String.t(), entry: String.t(), content: binary()}]) :: t()
  def read(files) do
    layers =
      for f <- files,
          {:ok, file_profile} <- [Config.config_file(f.path)],
          {profile, rank, entries} <- layers(f, file_profile),
          do: {profile, rank, f.entry, entries}

    layers
    |> Enum.sort_by(fn {profile, rank, entry, _} -> {profile, rank, entry} end)
    |> Enum.reduce(%{values: %{}, secrets: %{}}, fn {profile, _rank, entry, entries}, acc ->
      {secret, plain} =
        entries
        |> Enum.filter(fn {_key, value} -> is_binary(value) end)
        |> Enum.split_with(fn {key, _} -> ConfigValue.secret_key?(key) end)

      values =
        for {key, value} <- plain,
            into: profile_map(acc.values, profile),
            do: {key, {value, entry}}

      secrets =
        for {key, value} <- secret,
            into: profile_map(acc.secrets, profile),
            do: {key, {secret_shape(value), entry}}

      %{
        values: Map.put(acc.values, profile, values),
        secrets: Map.put(acc.secrets, profile, secrets)
      }
    end)
  end

  @doc """
  Reads the configuration files of an archive: those among its `entries`
  below the classpath root `root` (`SdmapJavaArchive.Zip.classpath_root/1`).
  """
  @spec read_archive(binary(), [Zip.entry()], String.t()) :: t()
  def read_archive(bytes, entries, root) do
    files =
      for e <- entries,
          String.starts_with?(e.name, root),
          path = String.replace_prefix(e.name, root, ""),
          Config.config_file(path) != :error,
          {:ok, content} <- [Zip.read(bytes, e)],
          do: %{path: path, entry: e.name, content: content}

    read(files)
  end

  @doc """
  Reads the configuration files of an artifact with the layout `layout`,
  whose bytes `read` gives. An EAR has none of its own.
  """
  @spec read_artifact(
          String.t() | nil,
          (-> {:ok, binary()} | {:error, reason}),
          Zip.limits()
        ) :: {:ok, t()} | {:error, reason | term()}
        when reason: term()
  def read_artifact(layout, read, limits) do
    case Zip.classpath_root(layout) do
      nil ->
        {:ok, read([])}

      root ->
        with {:ok, bytes} <- read.(),
             {:ok, entries, _problems} <- Zip.entries(bytes, limits),
             do: {:ok, read_archive(bytes, entries, root)}
    end
  end

  defp profile_map(maps, profile), do: Map.get(maps, profile, %{})

  # Only the placeholder names of a secret value are read, and whether one
  # has a default; never its text or the default itself.
  defp secret_shape(value) do
    if String.trim(value) == "", do: :empty, else: placeholders_only(value, [], false)
  end

  defp placeholders_only(text, names, default?) do
    case Config.next_placeholder(text) do
      {:ok, before, name, default, after_} ->
        if String.trim(before) == "" and name != "",
          do: placeholders_only(after_, [name | names], default? or default != nil),
          else: :literal

      :none ->
        if String.trim(text) == "" and names != [],
          do: {:placeholders, names |> Enum.uniq() |> Enum.sort(), default?},
          else: :literal
    end
  end

  # The entries of a file, by profile, with their precedence within the
  # profile: location, then format, then YAML document.
  defp layers(f, file_profile) do
    location = if String.starts_with?(f.path, "config/"), do: 1, else: 0

    if Path.extname(f.path) == ".properties" do
      [{file_profile, {location, 1, 0}, Properties.entries(f.content)}]
    else
      {entries, _problems} = Yaml.entries(f.content)

      for {doc, doc_entries} <- entries |> Enum.group_by(& &1.document) |> Enum.sort(),
          pairs = Enum.map(doc_entries, &{&1.key, &1.value}),
          {:ok, profile} <- [document_profile(pairs, file_profile)],
          do: {profile, {location, 0, doc}, pairs}
    end
  end

  @activation ["spring.config.activate.on-profile", "spring.profiles"]

  defp document_profile(pairs, file_profile) do
    case for({key, value} <- pairs, key in @activation, do: value) do
      [] ->
        {:ok, file_profile}

      [value | _] when file_profile == "default" and is_binary(value) ->
        if Regex.match?(~r/\A[A-Za-z0-9_.-]+\z/, value), do: {:ok, value}, else: :error

      _ ->
        :error
    end
  end

  @doc """
  The profiles of the configuration: `default` first, then the others by
  name.
  """
  @spec profiles(t()) :: [String.t()]
  def profiles(config) do
    others = Map.keys(config.values) ++ Map.keys(config.secrets)
    ["default" | others |> Enum.uniq() |> Enum.reject(&(&1 == "default")) |> Enum.sort()]
  end

  @doc """
  The shape of the secret key `key`'s value in `profile` (or `default`),
  with the file that gives it, or `:error` if neither gives it. Only the
  shape is kept, never the value.
  """
  @spec secret(t(), String.t(), String.t()) :: {:ok, secret(), String.t()} | :error
  def secret(config, profile, key) do
    with :error <- fetch_secret(config, profile, key) do
      if profile == "default", do: :error, else: fetch_secret(config, "default", key)
    end
  end

  defp fetch_secret(config, profile, key) do
    case config.secrets |> Map.get(profile, %{}) |> Map.fetch(key) do
      {:ok, {shape, file}} -> {:ok, shape, file}
      :error -> :error
    end
  end

  @doc """
  The secret keys of the configuration, sorted, each with its profiles'
  shapes and files: `{key, profile, shape, file}`.
  """
  @spec secrets(t()) :: [{String.t(), String.t(), secret(), String.t()}]
  def secrets(config) do
    entries =
      for {profile, keys} <- config.secrets,
          {key, {shape, file}} <- keys,
          do: {key, profile, shape, file}

    Enum.sort(entries)
  end

  @doc """
  The keys with a value in `profile` or `default`, each with its value,
  sorted by key: what a profile uses. Secret keys are not among them.
  """
  @spec effective(t(), String.t()) :: [{String.t(), String.t()}]
  def effective(config, profile) do
    default = Map.get(config.values, "default", %{})
    own = if profile == "default", do: %{}, else: Map.get(config.values, profile, %{})

    default
    |> Map.merge(own)
    |> Enum.map(fn {key, {value, _file}} -> {key, value} end)
    |> Enum.sort()
  end

  @doc """
  The value of `key` in `profile` or `default`, for the analysis only.
  Secret keys have none.
  """
  @spec lookup_value(t(), String.t(), String.t()) :: {:ok, String.t()} | :error
  def lookup_value(config, profile, key) do
    case lookup(config, profile, key) do
      {:ok, value, _source} -> {:ok, value}
      :error -> :error
    end
  end

  @doc """
  The values of `key`, one candidate per distinct value over the profiles.
  Empty if no profile has a value, or if the key is a secret key.
  """
  @spec value(t(), String.t()) :: [candidate()]
  def value(config, key) do
    candidates(config, fn profile ->
      case lookup(config, profile, key) do
        {:ok, value, source} -> {:ok, value, [source]}
        :error -> :error
      end
    end)
  end

  @doc ~S"""
  Resolves the placeholders (`${key}`, `${key:default}`) in `text`, one
  candidate per distinct result over the profiles. A placeholder without
  a value takes its default, which may hold placeholders itself, up to a
  depth of #{8}.

  Returns `{:error, reason}` if no profile resolves every placeholder:
  `{:unresolved, key}` for a key without value or default (also a secret
  key), `{:cycle, key}` for a key whose value leads back to it, and
  `:too_deep`. Text without placeholders is its own and only candidate.
  """
  @spec resolve(t(), String.t()) ::
          {:ok, [candidate()]}
          | {:error, {:unresolved, String.t()} | {:cycle, String.t()} | :too_deep}
  def resolve(config, text) do
    results = for p <- profiles(config), do: {p, resolve_in(config, p, text, [], 0)}

    case candidates(config, fn p -> List.keyfind(results, p, 0) |> elem(1) end) do
      [] -> results |> hd() |> elem(1)
      candidates -> {:ok, candidates}
    end
  end

  @doc """
  Resolves the placeholders in `text` for one profile, as `resolve/2`
  does for each: `{:ok, value, sources}` or `{:error, reason}`.
  """
  @spec resolve_profile(t(), String.t(), String.t()) ::
          {:ok, String.t(), [source()]} | {:error, term()}
  def resolve_profile(config, profile, text) do
    with {:ok, value, sources} <- resolve_in(config, profile, text, [], 0),
         do: {:ok, value, sort_sources(sources)}
  end

  @doc """
  The namespace of the application's own contracts in one profile, its
  name (`spring.application.name`), with the sources it was resolved from;
  `{nil, []}` if it has none.
  """
  @spec namespace(t(), String.t()) :: {String.t() | nil, [source()]}
  def namespace(config, profile) do
    case resolve_profile(config, profile, "${spring.application.name}") do
      {:ok, name, sources} -> {Contract.namespace(String.trim(name)), sources}
      {:error, _} -> {nil, []}
    end
  end

  @doc """
  The namespaces of the application's own contracts, one per distinct
  namespace over the profiles, sorted, each with where it came from
  (`resolved_from/2`).
  """
  @spec namespaces(t()) :: [{String.t() | nil, [%{String.t() => String.t()}]}]
  def namespaces(config) do
    config
    |> profiles()
    |> Enum.map(&namespace(config, &1))
    |> Enum.group_by(&elem(&1, 0), &resolved_from("namespace", elem(&1, 1)))
    |> Enum.map(fn {namespace, froms} -> {namespace, List.flatten(froms)} end)
    |> Enum.sort_by(&(elem(&1, 0) || ""))
  end

  @doc """
  The entries of the attribute `resolved_from` for the `part` of a
  contract (such as `namespace`) that was resolved from `sources`.
  """
  @spec resolved_from(String.t(), [source()]) :: [%{String.t() => String.t()}]
  def resolved_from(part, sources) do
    for s <- sources,
        do: %{"part" => part, "key" => s.key, "file" => s.file, "profile" => s.profile}
  end

  defp candidates(config, fun) do
    config
    |> profiles()
    |> Enum.flat_map(fn profile ->
      case fun.(profile) do
        {:ok, value, sources} ->
          [%{value: value, profile: profile, sources: sort_sources(sources)}]

        _ ->
          []
      end
    end)
    |> Enum.uniq_by(& &1.value)
  end

  defp sort_sources(sources),
    do: sources |> Enum.uniq() |> Enum.sort_by(&{&1.key, &1.file, &1.profile})

  defp lookup(config, profile, key) do
    with :error <- fetch(config, profile, key) do
      if profile == "default", do: :error, else: fetch(config, "default", key)
    end
  end

  defp fetch(config, profile, key) do
    case config.values |> Map.get(profile, %{}) |> Map.fetch(key) do
      {:ok, {value, file}} -> {:ok, value, %{key: key, file: file, profile: profile}}
      :error -> :error
    end
  end

  defp resolve_in(_config, _profile, _text, _seen, depth) when depth > @max_depth,
    do: {:error, :too_deep}

  defp resolve_in(config, profile, text, seen, depth) do
    case Config.next_placeholder(text) do
      :none ->
        {:ok, text, []}

      {:ok, before, key, default, after_} ->
        with {:ok, value, sources} <- placeholder(config, profile, key, default, seen, depth),
             {:ok, tail, more} <- resolve_in(config, profile, after_, seen, depth) do
          {:ok, before <> value <> tail, sources ++ more}
        end
    end
  end

  defp placeholder(config, profile, key, default, seen, depth) do
    cond do
      key in seen ->
        {:error, {:cycle, key}}

      ConfigValue.secret_key?(key) ->
        {:error, {:unresolved, key}}

      true ->
        config
        |> lookup(profile, key)
        |> placeholder_value(config, profile, key, default, seen, depth)
    end
  end

  defp placeholder_value({:ok, value, source}, config, profile, key, _default, seen, depth) do
    with {:ok, resolved, sources} <- resolve_in(config, profile, value, [key | seen], depth + 1),
         do: {:ok, resolved, [source | sources]}
  end

  defp placeholder_value(:error, _config, _profile, key, nil, _seen, _depth),
    do: {:error, {:unresolved, key}}

  defp placeholder_value(:error, config, profile, _key, default, seen, depth),
    do: resolve_in(config, profile, default, seen, depth + 1)
end
