# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.MixProject do
  use Mix.Project

  def project do
    [
      app: :sdmap_tools,
      version: "0.0.0-dev",
      elixir: "~> 1.18",
      deps: deps(),
      dialyzer: [
        plt_local_path: "priv/plts",
        plt_core_path: "priv/plts",
        plt_add_apps: [:mix]
      ]
    ]
  end

  def application do
    [extra_applications: [:logger, :tools]]
  end

  defp deps do
    [
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_dna, "~> 1.6", only: [:dev, :test], runtime: false},
      {:stream_data, "~> 1.4", only: :test}
    ]
  end
end
