# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.MixProject do
  use Mix.Project

  @version "0.0.0-dev"
  @source_url "https://github.com/financelurker/software-documentation-map"

  def project do
    [
      app: :sdmap_spec,
      version: @version,
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description:
        "Open specification of the Software Documentation Map data model and map-to-map references.",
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
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:stream_data, "~> 1.4", only: :test}
    ]
  end

  defp package do
    [
      licenses: ["Apache-2.0", "CC-BY-4.0"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib priv docs mix.exs README.md CHANGELOG.md LICENSES)
    ]
  end

  defp docs do
    [main: "readme", extras: ["README.md", "CHANGELOG.md"]]
  end
end
