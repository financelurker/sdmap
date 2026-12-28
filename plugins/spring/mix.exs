# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.MixProject do
  use Mix.Project

  @version "0.0.0-dev"
  @source_url "https://github.com/financelurker/sdmap"

  def project do
    [
      app: :sdmap_spring,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description:
        "Spring analyzer for Software Documentation Map: endpoints, configuration keys, database tables, templates, jobs and stereotypes.",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      dialyzer: [plt_local_path: "priv/plts", plt_core_path: "priv/plts"]
    ]
  end

  def application do
    [extra_applications: [:logger, :crypto]]
  end

  defp deps do
    [
      {:sdmap_spec, sdmap_dep("spec", "~> 0.0.0-dev")},
      {:sdmap_sdk, sdmap_dep("sdk", "~> 0.0.0-dev")},
      {:sdmap_java_archive, sdmap_dep("libs/java_archive", "~> 0.0.0-dev")},
      {:sdmap_java_flow, sdmap_dep("libs/java_flow", "~> 0.0.0-dev")},
      {:sdmap_sql, sdmap_dep("libs/sql", "~> 0.0.0-dev")},
      {:sdmap_cypher, sdmap_dep("libs/cypher", "~> 0.0.0-dev")},
      {:sdmap_reach, sdmap_dep("libs/reach", "~> 0.0.0-dev")},
      {:sdmap_aspectj, sdmap_dep("libs/aspectj", "~> 0.0.0-dev")},
      {:sdmap_spring_config, sdmap_dep("libs/spring_config", "~> 0.0.0-dev")},
      {:sdmap_spel, sdmap_dep("libs/spel", "~> 0.0.0-dev")},
      {:sdmap_files, sdmap_dep("libs/files", "~> 0.0.0-dev")},
      {:sdmap_xml, sdmap_dep("libs/xml", "~> 0.0.0-dev")},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:stream_data, "~> 1.4", only: :test}
    ]
  end

  # Sibling projects in this repository are path dependencies during
  # development, named by their folder relative to the repository root. Set
  # SDMAP_HEX=1 to resolve them from Hex instead, which is required when
  # publishing, because Hex packages cannot depend on paths.
  defp sdmap_dep(dir, requirement) do
    if System.get_env("SDMAP_HEX") == "1", do: requirement, else: [path: "../../#{dir}"]
  end

  defp package do
    [
      licenses: ["AGPL-3.0-only"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib mix.exs README.md CHANGELOG.md LICENSES)
    ]
  end

  defp docs do
    [main: "readme", extras: ["README.md", "CHANGELOG.md"]]
  end
end
