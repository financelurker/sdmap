# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo.Config do
  @moduledoc """
  The configuration keys of an OTP release: those its configuration sets
  and those its code reads, as `config_property` elements, with the
  environment variables their values come from and the functions that
  read them.

  A key is the application and the path to it, joined by `.`, module
  names without `Elixir.`, such as `my_app.MyApp.Repo.username` or
  `logger.level`. The release's configuration is that of the version that
  `releases/start_erl.data` names (the artifact's `version`):

    * `releases/<version>/sys.config`, the configuration as it was built,
      read with `SdmapBeam.TermText`: each key of each application, and
      for a key whose value is a keyword list, each of its entries, one
      level deep. The release's environment (such as `prod`) is the `env`
      that the configuration of Elixir's `Config.Reader` names there;
      `elixir.config_provider_init`, which `mix release` writes, is not a
      key.
    * `releases/<version>/runtime.exs`, the configuration when the
      release starts (`SdmapBeamIo.RuntimeConfig`): its keys and the
      environment variables that their values read.

  A function that calls `Application.get_env/2,3`, `Application.fetch_env/2`,
  `Application.fetch_env!/2` or Erlang's `application:get_env/2,3` with a
  constant application and key `reads_config` that key and each key below
  it; a key that only code reads is a key too.

  Values are never recorded. A key is `secret` by
  `SdmapSpec.ConfigValue.secret_key?/1`. A key that `runtime.exs` binds to
  an environment variable `binds` it and `requires` it, with
  `heuristic: true` and `optional: true` unless the variable is read
  without a default (`System.fetch_env!/1`); such a key is `required` in
  the release's environment. A variable that a condition around a key
  reads is only required, optionally. A variable that a secret key binds
  is a secret too.
  """

  alias SdmapBeam.TermText
  alias SdmapBeamIo.RuntimeConfig
  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpec.ConfigValue

  @reads ~w(Application#get_env/2 Application#get_env/3 Application#fetch_env/2
            Application#fetch_env!/2 application#get_env/2 application#get_env/3)

  @typedoc """
  What the configuration of a release gives: its keys, their links, and
  the environment variables they read, each with whether a secret key
  binds it.
  """
  @type result :: %{
          elements: [Element.t()],
          links: [Link.t()],
          envs: %{String.t() => boolean()},
          diagnostics: [Diagnostic.t()]
        }

  @doc "The keys of the functions that read the configuration."
  @spec read_keys() :: [String.t()]
  def read_keys, do: @reads

  @doc "Whether a function of the map reads a configuration key."
  @spec reads?(Element.t()) :: boolean()
  def reads?(element), do: reads(element) != []

  @doc """
  The configuration keys of the release `artifact`, from the `items` of
  its source, which `read` reads, and its `functions`; `env_id` gives the
  id of the `config_source` of an environment variable by its name.
  """
  @spec contribution(Element.t(), [%{key: String.t()}], [Element.t()], function(), (String.t() ->
                                                                                      String.t())) ::
          result()
  def contribution(artifact, items, functions, read, env_id) do
    version = artifact.attributes["version"]
    keys = MapSet.new(items, & &1.key)
    read_item = fn name -> item("releases/#{version}/#{name}", keys, artifact.source, read) end

    {built, env, built_diags} = built(read_item.("sys.config"))
    {runtime, runtime_diags} = runtime(read_item.("runtime.exs"), env)

    set =
      Enum.map(built, &{&1, "releases/#{version}/sys.config", []}) ++
        Enum.map(runtime, &{&1.path, "releases/#{version}/runtime.exs", &1.envs})

    code = for f <- functions, path <- reads(f), uniq: true, do: {f.id, path}
    defined = for {path, _, _} <- set, uniq: true, do: path

    read_only =
      for {_, path} <- code,
          not Enum.any?(defined, &List.starts_with?(&1, path)),
          uniq: true,
          do: {path, nil, []}

    properties =
      (set ++ read_only)
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.sort()
      |> Enum.map(fn {path, group} -> property(artifact, path, group, env) end)

    links =
      Enum.flat_map(properties, &env_links(&1, env_id)) ++
        for {function_id, path} <- Enum.sort(code),
            {p, element, _} <- properties,
            List.starts_with?(p, path),
            do: Link.new("reads_config", function_id, element.id, %{})

    envs =
      for {_, element, envs} <- properties, e <- envs, reduce: %{} do
        acc ->
          secret = e.binds and element.attributes["secret"] == true
          Map.update(acc, e.name, secret, &(&1 or secret))
      end

    %{
      elements: Enum.map(properties, &elem(&1, 1)),
      links: links,
      envs: envs,
      diagnostics: built_diags ++ runtime_diags
    }
  end

  ## The configuration as built

  defp built(nil), do: {[], nil, []}
  defp built({:error, diagnostic}), do: {[], nil, [diagnostic]}

  defp built({:ok, text, location}) do
    case TermText.read(text) do
      {:ok, [apps]} when is_list(apps) ->
        {for(
           {:tuple, [{:atom, app}, entries]} <- apps,
           is_list(entries),
           path <- entries(app, entries),
           do: path
         ), environment(apps), []}

      {:ok, _} ->
        {[], nil, [unreadable(location, "it is not a list of applications")]}

      {:error, reason} ->
        {[], nil, [unreadable(location, inspect(reason))]}
    end
  end

  defp entries(app, entries) do
    for {:tuple, [{:atom, key}, value]} <- entries,
        {app, key} != {"elixir", "config_provider_init"},
        path <- split([app, name(key)], value),
        do: path
  end

  defp split(path, value) do
    case keyword(value) do
      [_ | _] = keys -> for k <- keys, do: path ++ [k]
      _ -> [path]
    end
  end

  defp keyword([_ | _] = list) do
    if Enum.all?(list, &match?({:tuple, [{:atom, _}, _]}, &1)),
      do: for({:tuple, [{:atom, k}, _]} <- list, do: name(k))
  end

  defp keyword(_value), do: nil

  # The environment that Elixir's Config.Reader reads runtime.exs in.
  defp environment(apps) do
    Enum.find_value(apps, fn
      {:tuple, [{:atom, "elixir"}, entries]} when is_list(entries) ->
        Enum.find_value(entries, fn
          {:tuple, [{:atom, "config_provider_init"}, init]} -> env_option(init, 0)
          _ -> nil
        end)

      _ ->
        nil
    end)
  end

  defp env_option(_term, depth) when depth > 8, do: nil
  defp env_option({:tuple, [{:atom, "env"}, {:atom, env}]}, _depth), do: env
  defp env_option({:tuple, items}, depth), do: Enum.find_value(items, &env_option(&1, depth + 1))

  defp env_option({:map, pairs}, depth),
    do: Enum.find_value(pairs, &env_option(elem(&1, 1), depth + 1))

  defp env_option(list, depth) when is_list(list),
    do: Enum.find_value(list, &env_option(&1, depth + 1))

  defp env_option(_term, _depth), do: nil

  defp name("Elixir." <> name), do: name
  defp name(name), do: name

  ## The configuration at start

  defp runtime(nil, _env), do: {[], []}
  defp runtime({:error, diagnostic}, _env), do: {[], [diagnostic]}

  defp runtime({:ok, text, location}, env) do
    case RuntimeConfig.read(text, env) do
      {:ok, keys} -> {keys, []}
      {:error, reason} -> {[], [unreadable(location, Atom.to_string(reason))]}
    end
  end

  defp item(key, keys, source, read) do
    location = %{"source" => source, "item" => key}

    if MapSet.member?(keys, key) do
      case read.(source, key) do
        {:ok, text} -> {:ok, text, location}
        {:error, _} -> {:error, unreadable(location, "it cannot be read")}
      end
    end
  end

  defp unreadable(location, why) do
    Diagnostic.warning(
      :unreadable_config,
      "#{location["item"]}: the configuration cannot be read (#{why}), so its keys are not known",
      location
    )
  end

  ## Reads in the code

  # The keys that a function reads, from the beam analyzer's control flow.
  defp reads(%Element{type: "function", attributes: %{"control_flow" => %{"nodes" => nodes}}})
       when is_list(nodes) do
    for %{"kind" => "call", "method" => method} = node <- nodes,
        method in @reads,
        [app, key | _] <- [Map.get(node, "from", [])],
        app = atom(app),
        key = atom(key),
        app != nil and key != nil,
        uniq: true,
        do: [app, name(key)]
  end

  defp reads(_element), do: []

  # The name of a constant atom, as the control flow writes it in Elixir
  # (`:app`, `MyApp.Repo`) or Erlang (`app`, `'Elixir.MyApp.Repo'`).
  defp atom(%{"constant" => text}) when is_binary(text), do: atom(text)
  defp atom(":\"" <> _), do: nil
  defp atom(":" <> name), do: name

  defp atom("'" <> rest),
    do: if(String.ends_with?(rest, "'"), do: String.trim_trailing(rest, "'"))

  defp atom(<<c, _::binary>> = name) when c in ?a..?z, do: name
  defp atom(<<c, _::binary>> = name) when c in ?A..?Z, do: "Elixir." <> name
  defp atom(_value), do: nil

  ## Elements and links

  defp property(artifact, path, group, env) do
    key = Enum.join(path, ".")
    envs = merge(Enum.flat_map(group, &elem(&1, 2)))
    files = for {_, file, _} <- group, file != nil, uniq: true, do: file

    attributes =
      %{}
      |> put_if(files != [], "defined_in", Enum.sort(files))
      |> put_if(env != nil and Enum.any?(envs, & &1.required), "required", [env])
      |> put_if(ConfigValue.secret_key?(key), "secret", true)

    element =
      Element.new("config_property", artifact.source, key,
        name: key,
        parent: artifact.id,
        layers: ["config"],
        attributes: attributes
      )

    {path, element, envs}
  end

  defp put_if(map, true, key, value), do: Map.put(map, key, value)
  defp put_if(map, false, _key, _value), do: map

  defp merge(envs) do
    envs
    |> Enum.group_by(& &1.name)
    |> Enum.map(fn {name, reads} ->
      %{
        name: name,
        required: Enum.any?(reads, & &1.required),
        binds: Enum.any?(reads, & &1.binds)
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp env_links({_path, element, envs}, env_id) do
    Enum.flat_map(envs, fn e ->
      to = env_id.(e.name)

      attributes =
        if e.required,
          do: %{"heuristic" => true},
          else: %{"heuristic" => true, "optional" => true}

      requires = Link.new("requires", element.id, to, attributes)
      if e.binds, do: [Link.new("binds", element.id, to, %{}), requires], else: [requires]
    end)
  end
end
