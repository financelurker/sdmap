# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli.MixProject do
  use Mix.Project

  @version "0.0.0-dev"
  @source_url "https://github.com/financelurker/software-documentation-map"

  def project do
    [
      app: :sdm_cli,
      version: @version,
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      escript: [main_module: SdmCli, name: "sdm"],
      description: "Command line interface of Software Documentation Map.",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      dialyzer: [plt_local_path: "priv/plts", plt_core_path: "priv/plts"]
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      {:sdm_core, sdm_dep("core", "~> 0.0.0-dev")},
      {:sdm_jar, sdm_dep("plugins/jar", "~> 0.0.0-dev")},
      {:sdm_spring, sdm_dep("plugins/spring", "~> 0.0.0-dev")},
      {:sdm_flyway, sdm_dep("plugins/flyway", "~> 0.0.0-dev")},
      {:sdm_jpa, sdm_dep("plugins/jpa", "~> 0.0.0-dev")},
      {:sdm_grpc_java, sdm_dep("plugins/grpc_java", "~> 0.0.0-dev")},
      {:sdm_grpc_spring, sdm_dep("plugins/grpc_spring", "~> 0.0.0-dev")},
      {:sdm_lognet_grpc, sdm_dep("plugins/lognet_grpc", "~> 0.0.0-dev")},
      {:sdm_webmap, sdm_dep("plugins/webmap", "~> 0.0.0-dev")},
      {:sdm_mermaid, sdm_dep("plugins/mermaid", "~> 0.0.0-dev")},
      {:sdm_json, sdm_dep("plugins/json", "~> 0.0.0-dev")},
      {:sdm_map, sdm_dep("plugins/sdm_map", "~> 0.0.0-dev")},
      {:sdm_similarity, sdm_dep("plugins/similarity", "~> 0.0.0-dev")},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false}
    ]
  end

  # Sibling projects in this repository are path dependencies during
  # development. Set SDM_HEX=1 to resolve them from Hex instead, which is
  # required when publishing, because Hex packages cannot depend on paths.
  defp sdm_dep(dir, requirement) do
    if System.get_env("SDM_HEX") == "1", do: requirement, else: [path: "../#{dir}"]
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
