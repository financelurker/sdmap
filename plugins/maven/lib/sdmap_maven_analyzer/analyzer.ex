# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMavenAnalyzer.Analyzer do
  @moduledoc """
  Analyzer `maven`: says of the artifacts of a `maven` source which module
  of the project they are.

  Each artifact gets the attribute `maven` (see the specification's
  "Attributes of Maven modules"): the module's POM and packaging and the
  profiles it can be built with. A module without a built artifact gets an
  `artifact` of its own with its coordinates, and a warning, unless only a
  profile that is not applied adds it to the project.

  The project is read from the POMs in the snapshot, through
  `SdmapMaven.Project`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapMaven.Project
  alias SdmapMavenAnalyzer.Connector
  alias SdmapSdk.Analyzer.Contribution
  alias SdmapSdk.{Diagnostic, Element, Enrichment}

  @impl true
  def type, do: "maven"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides, do: ["artifact", "artifact.maven"]

  @impl true
  def reads, do: ["artifact"]

  @doc "Applies if the snapshot has a source of type `maven`."
  @impl true
  def applies?(input), do: projects(input) != []

  @impl true
  def validate_options(options) do
    case for {key, _} <- Enum.sort(options),
             do: {"/" <> key, "is not an option of the maven analyzer"} do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  # The projects, without their parts, which have no modules.json.
  defp projects(input) do
    for %{type: "maven"} = source <- input.sources,
        Enum.any?(source.items, &(&1.key == Connector.modules_key())),
        do: source
  end

  @impl true
  def analyze(input) do
    artifacts = for %{type: "artifact"} = e <- input.elements, into: %{}, do: {e.source, e.id}
    types = Map.new(input.sources, &{&1.id, &1.type})
    found = Enum.flat_map(projects(input), &project(&1, input, artifacts, types))

    {:ok,
     %Contribution{
       elements: for(%Element{} = e <- found, do: e),
       enrichments: for(%Enrichment{} = e <- found, do: e),
       diagnostics: for(%Diagnostic{} = d <- found, do: d)
     }}
  end

  defp project(source, input, artifacts, types) do
    with {:ok, json} <- input.read.(source.id, Connector.modules_key()),
         {:ok, %{"profiles" => profiles, "parts" => parts}} <- JSON.decode(json) do
      for module <- Project.load(&pom(source, input, &1), profiles: profiles).modules,
          name = parts[module.pom],
          part = "#{source.id}/#{name}",
          result <- module(module, part, artifacts[part], types[part]),
          do: result
    else
      _ ->
        message = "the item #{Connector.modules_key()} cannot be read"
        [Diagnostic.warning(:invalid_project, message, %{"source" => source.id})]
    end
  end

  defp pom(source, input, path) do
    if Enum.any?(source.items, &(&1.key == path)),
      do: input.read.(source.id, path),
      else: {:error, :enoent}
  end

  # An artifact another analyzer found, or a module that was not built.
  defp module(module, _part, artifact, "jar") when is_binary(artifact),
    do: [Enrichment.new(artifact, attributes: %{"maven" => attribute(module, true)})]

  defp module(module, part, nil, "maven") do
    name = [module.artifact || Path.dirname(module.pom), module.version]

    element =
      Element.new("artifact", part, "artifact",
        name: name |> Enum.reject(&is_nil/1) |> Enum.join(" "),
        attributes:
          Map.reject(
            %{
              "group" => module.group,
              "artifact" => module.artifact,
              "version" => module.version,
              "purl" => purl(module),
              "maven" => attribute(module, false)
            },
            fn {_, value} -> value == nil end
          )
      )

    [element | not_built(module, part)]
  end

  # The jar analyzer has reported that it cannot read the artifact.
  defp module(_module, _part, _artifact, _type), do: []

  defp not_built(%{only_in_profiles: []} = module, part) do
    message =
      "the snapshot has no built artifact of #{module.pom}, so its code is missing; " <>
        "build the project (mvn package) before sdmap acquire"

    [Diagnostic.warning(:module_not_built, message, %{"source" => part})]
  end

  defp not_built(_module, _part), do: []

  defp purl(%{group: g, artifact: a, version: v})
       when is_binary(g) and is_binary(a) and is_binary(v),
       do: "pkg:maven/#{g}/#{a}@#{v}"

  defp purl(_), do: nil

  defp attribute(module, built?) do
    %{
      "pom" => module.pom,
      "packaging" => module.packaging,
      "built" => built?,
      "profiles" =>
        for p <- module.profiles do
          %{
            "id" => p.id,
            "declared_in" => p.declared_in,
            "activation" => p.activation,
            "changes" => p.changes,
            "applied" => p.applied
          }
        end
    }
    |> then(fn attribute ->
      if module.only_in_profiles == [],
        do: attribute,
        else: Map.put(attribute, "only_in_profiles", module.only_in_profiles)
    end)
  end
end
