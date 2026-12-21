# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Analyzer do
  @moduledoc """
  Analyzer `beam`: turns the items of an `otp_release` source into the
  map's structure of an OTP release, as the specification's "Attributes of
  BEAM elements" describes it.

    * The release is the `artifact`, with the layout `otp-release`, its
      name and version (from `releases/<version>/<name>.rel`, for the
      version that `releases/start_erl.data` names) and its ERTS version.
    * Each application with an `.app` file is a `library`, with a
      `depends_on` link to each application it needs that the release
      holds. Applications that Erlang/OTP or Elixir ships get `otp: true`
      and no further elements.
    * The modules of the other applications are `unit`s in `namespace`s of
      their library, and their exported functions and macros are
      `function`s.

  A file that cannot be read is reported as a warning and left out; the
  rest of the release is still analyzed. Functions that a module does not
  export are not in the map yet: they, their lines and their calls need
  the `Code` chunk.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapBeam.{Module, Term, TermText}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}

  # The applications that Erlang/OTP 29 and Elixir 1.20 ship.
  @otp ~w(asn1 common_test compiler crypto debugger dialyzer diameter edoc
          eex eldap elixir erl_interface erts et eunit ex_unit ftp iex inets
          jinterface kernel logger megaco mix mnesia observer odbc os_mon
          parsetools public_key reltool runtime_tools sasl snmp ssh ssl
          stdlib syntax_tools tftp tools wx xmerl)

  @impl true
  def type, do: "beam"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides, do: ["artifact", "library", "namespace", "unit", "function", "depends_on"]

  @impl true
  def reads, do: []

  @doc "Applies if the snapshot has a source of type `otp_release`."
  @impl true
  def applies?(input), do: Enum.any?(input.sources, &(&1.type == "otp_release"))

  @impl true
  def validate_options(options) do
    case Enum.sort(Map.keys(options)) do
      [] ->
        :ok

      keys ->
        {:error, for(key <- keys, do: {"/" <> key, "is not an option of the beam analyzer"})}
    end
  end

  @impl true
  def analyze(input) do
    sources = for source <- input.sources, source.type == "otp_release", do: source

    results =
      SdmapSdk.Analyzer.map_nested(input, sources, "releases", & &1.id, fn source, _input ->
        release(source, fn key -> input.read.(source.id, key) end)
      end)

    {:ok,
     %Contribution{
       elements: Enum.flat_map(results, & &1.elements),
       links: Enum.flat_map(results, & &1.links),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  ## One release

  defp release(source, read) do
    keys = source.items |> Enum.map(& &1.key) |> Enum.sort()

    ctx = %{
      source: source.id,
      read: read,
      artifact: Element.new("artifact", source.id, "artifact").id
    }

    {release, release_diags} = release_attributes(keys, ctx)
    {apps, app_diags} = applications(keys, ctx)
    {modules, module_diags} = modules(keys, apps, ctx)

    units = Enum.map(modules, fn {app, module} -> module_elements(app, module, ctx) end)
    code = Enum.flat_map(units, & &1.elements)
    namespaces = namespaces(units, ctx)
    languages = for(e <- code, e.type == "unit", layer <- e.layers, uniq: true, do: layer)

    artifact =
      Element.new("artifact", ctx.source, "artifact",
        name: release_name(release),
        layers: languages,
        attributes: Map.put(release, "layout", "otp-release")
      )

    %{
      elements: [artifact] ++ Enum.map(apps, & &1.element) ++ namespaces ++ code,
      links: depends_on(apps),
      diagnostics: release_diags ++ app_diags ++ module_diags ++ no_applications(apps, ctx)
    }
  end

  defp release_name(%{"release" => name, "version" => version}), do: name <> " " <> version
  defp release_name(%{"version" => version}), do: "release " <> version
  defp release_name(_release), do: "release"

  defp warning(ctx, code, message, key),
    do: Diagnostic.warning(code, message, %{"source" => ctx.source, "item" => key})

  defp no_applications([], ctx),
    do: [
      Diagnostic.warning(
        :no_applications,
        "the release has no application with an .app file in lib/*/ebin",
        %{"source" => ctx.source}
      )
    ]

  defp no_applications(_apps, _ctx), do: []

  # The versions from start_erl.data, and the name from the .rel file of
  # that release version.
  defp release_attributes(keys, ctx) do
    key = "releases/start_erl.data"

    with true <- key in keys,
         {:ok, data} <- ctx.read.(key),
         [erts, version] <- String.split(String.trim(data)) do
      base = %{"erts_version" => erts, "version" => version}

      rel =
        Enum.find(
          keys,
          &(Path.dirname(&1) == "releases/" <> version and Path.extname(&1) == ".rel")
        )

      case rel && rel_name(rel, ctx) do
        nil ->
          {base, []}

        {:ok, name} ->
          {Map.put(base, "release", name), []}

        :error ->
          {base,
           [
             warning(
               ctx,
               :unreadable_release,
               "the .rel file is not a release resource file",
               rel
             )
           ]}
      end
    else
      false ->
        {%{}, []}

      _ ->
        {%{},
         [
           warning(
             ctx,
             :unreadable_release,
             "start_erl.data does not hold an ERTS version and a release version",
             key
           )
         ]}
    end
  end

  defp rel_name(key, ctx) do
    with {:ok, text} <- ctx.read.(key),
         {:ok, [{:tuple, [{:atom, "release"}, {:tuple, [name, _version]} | _]}]} <-
           TermText.read(text),
         {:ok, name} <- Term.text(name) do
      {:ok, name}
    else
      _ -> :error
    end
  end

  ## Applications

  defp applications(keys, ctx) do
    results =
      for key <- keys, [_, dir, file] <- [Regex.run(~r{^lib/([^/]+)/ebin/([^/]+)\.app$}, key)] do
        case application(key, dir, file, ctx) do
          {:ok, app} ->
            {:ok, app}

          :error ->
            {:error,
             warning(
               ctx,
               :unreadable_application,
               "the .app file is not an application resource file",
               key
             )}
        end
      end

    {for({:ok, app} <- results, do: app), for({:error, d} <- results, do: d)}
  end

  defp application(key, dir, file, ctx) do
    with {:ok, text} <- ctx.read.(key),
         {:ok, [{:tuple, [{:atom, "application"}, {:atom, name}, props]}]} when is_list(props) <-
           TermText.read(text),
         true <- name == file do
      props = Map.new(for {:tuple, [{:atom, k}, v]} <- props, do: {k, v})
      version = text_of(props["vsn"])

      needs =
        Enum.uniq(atoms_of(props["applications"]) ++ atoms_of(props["included_applications"]))

      otp? = name in @otp

      attributes =
        Map.reject(
          %{
            "path" => "lib/" <> dir,
            "application" => name,
            "version" => version,
            "description" => text_of(props["description"]),
            "applications" => Enum.sort(needs),
            "otp" => if(otp?, do: true)
          },
          fn {_k, v} -> v in [nil, []] end
        )

      element =
        Element.new("library", ctx.source, "path:lib/" <> dir,
          name: Enum.join(Enum.reject([name, version], &is_nil/1), " "),
          parent: ctx.artifact,
          layers: ["libraries"],
          attributes: attributes
        )

      {:ok,
       %{
         name: name,
         dir: dir,
         otp?: otp?,
         needs: needs,
         modules: atoms_of(props["modules"]),
         element: element
       }}
    else
      _ -> :error
    end
  end

  defp text_of(nil), do: nil

  defp text_of(term) do
    case Term.text(term) do
      {:ok, text} -> text
      :error -> nil
    end
  end

  defp atoms_of(list) when is_list(list), do: for({:atom, name} <- list, do: name)
  defp atoms_of(_term), do: []

  defp depends_on(apps) do
    by_name = Map.new(apps, &{&1.name, &1.element.id})

    for app <- apps, need <- app.needs, to = by_name[need], to != nil, to != app.element.id do
      Link.new("depends_on", app.element.id, to, %{})
    end
  end

  ## Modules

  # The modules of the applications that Erlang/OTP and Elixir do not
  # ship, each once: a module that two applications hold is kept in the
  # first one by path.
  defp modules(keys, apps, ctx) do
    results =
      for app <- apps,
          not app.otp?,
          key <- keys,
          Path.dirname(key) == "lib/" <> app.dir <> "/ebin",
          Path.extname(key) == ".beam" do
        with {:ok, binary} <- ctx.read.(key),
             {:ok, module} <- Module.read(binary) do
          {:ok, app, key, module}
        else
          {:error, %Diagnostic{} = d} ->
            {:error, d}

          {:error, reason} ->
            {:error,
             warning(
               ctx,
               :unreadable_module,
               "the BEAM file cannot be read: #{reason(reason)}",
               key
             )}
        end
      end

    {modules, duplicates} =
      for({:ok, app, key, module} <- results, do: {app, key, module})
      |> Enum.reduce({[], MapSet.new(), []}, fn {app, key, module}, {kept, seen, dups} ->
        if MapSet.member?(seen, module.name),
          do:
            {kept, seen,
             [
               warning(
                 ctx,
                 :duplicate_module,
                 "the module #{module.name} is also in another application",
                 key
               )
               | dups
             ]},
          else: {[{app, key, module} | kept], MapSet.put(seen, module.name), dups}
      end)
      |> then(fn {kept, _seen, dups} -> {Enum.reverse(kept), Enum.reverse(dups)} end)

    unlisted =
      for {app, key, module} <- modules,
          atom_name(module) not in app.modules,
          do:
            warning(
              ctx,
              :unlisted_module,
              "the module #{module.name} is not listed in the modules of #{app.name}.app",
              key
            )

    errors = for {:error, d} <- results, do: d
    {for({app, _key, module} <- modules, do: {app, module}), errors ++ duplicates ++ unlisted}
  end

  defp atom_name(%Module{language: :elixir, name: name}), do: "Elixir." <> name
  defp atom_name(%Module{name: ":" <> name}), do: name
  defp atom_name(%Module{name: name}), do: name

  defp reason({:missing_chunk, id}), do: "it has no #{id} chunk"
  defp reason({:attributes, _}), do: "its attributes are malformed"
  defp reason(:compressed), do: "it is compressed"
  defp reason(reason), do: to_string(reason) |> String.replace("_", " ")

  defp module_elements(app, module, ctx) do
    language = Atom.to_string(module.language)
    namespace = namespace_key(app, module.name)

    unit =
      Element.new("unit", ctx.source, module.name,
        name: module.name |> String.trim_leading(":") |> String.split(".") |> List.last(),
        parent: Element.new("namespace", ctx.source, namespace).id,
        layers: [language],
        attributes:
          Map.reject(
            %{
              "kind" => module.kind,
              "behaviours" => module.behaviours,
              "source_file" => module.source_file
            },
            fn {_k, v} -> v in [nil, []] end
          )
      )

    functions =
      for f <- module.functions do
        signature = "#{f.name}/#{f.arity}"

        Element.new("function", ctx.source, module.name <> "#" <> signature,
          name: signature,
          parent: unit.id,
          layers: [language],
          attributes: %{
            "kind" => Atom.to_string(f.kind),
            "name" => f.name,
            "arity" => f.arity,
            "access" => ["public"]
          }
        )
      end

    %{
      namespace: namespace,
      library: app.element.id,
      language: language,
      elements: [unit | functions]
    }
  end

  # The application, `/`, and the module name up to its last `.`.
  defp namespace_key(app, name) do
    prefix =
      case String.split(name, ".") do
        [_] -> "(default namespace)"
        parts -> parts |> Enum.drop(-1) |> Enum.join(".")
      end

    app.name <> "/" <> prefix
  end

  # One namespace for each namespace key of the units, in the library of
  # its application, with the languages of its units as layers.
  defp namespaces(units, ctx) do
    for {{key, library}, of_key} <- Enum.group_by(units, &{&1.namespace, &1.library}) do
      [_app, prefix] = String.split(key, "/", parts: 2)
      layers = of_key |> Enum.map(& &1.language) |> Enum.uniq()
      Element.new("namespace", ctx.source, key, name: prefix, parent: library, layers: layers)
    end
  end
end
