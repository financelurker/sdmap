# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.MixProject do
  use Mix.Project

  @version "0.0.0-dev"
  @source_url "https://github.com/financelurker/sdmap"

  def project do
    [
      app: :sdmap_core,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      description: "Core of Software Documentation Map: builds the map from a snapshot.",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      dialyzer: [plt_local_path: "priv/plts", plt_core_path: "priv/plts"]
    ]
  end

  def application do
    [extra_applications: [:logger, :crypto]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      {:sdmap_spec, sdmap_dep("spec", "~> 0.0.0-dev")},
      {:sdmap_sdk, sdmap_dep("sdk", "~> 0.0.0-dev")},
      {:sdmap_reach, sdmap_dep("libs/reach", "~> 0.0.0-dev")},
      {:sdmap_lifecycle, sdmap_dep("libs/lifecycle", "~> 0.0.0-dev")},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:stream_data, "~> 1.4", only: :test}
    ]
  end

  # Sibling projects in this repository are path dependencies during
  # development. Set SDMAP_HEX=1 to resolve them from Hex instead, which is
  # required when publishing, because Hex packages cannot depend on paths.
  defp sdmap_dep(dir, requirement) do
    if System.get_env("SDMAP_HEX") == "1", do: requirement, else: [path: "../#{dir}"]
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
