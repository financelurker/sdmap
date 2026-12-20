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
      releases: releases(),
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
      {:sdm_html_analyzer, sdm_dep("plugins/html", "~> 0.0.0-dev")},
      {:sdm_thymeleaf, sdm_dep("plugins/thymeleaf", "~> 0.0.0-dev")},
      {:sdm_thymeleaf_spring, sdm_dep("plugins/thymeleaf_spring", "~> 0.0.0-dev")},
      {:sdm_htmx, sdm_dep("plugins/htmx", "~> 0.0.0-dev")},
      {:sdm_js_analyzer, sdm_dep("plugins/js", "~> 0.0.0-dev")},
      {:sdm_ui, sdm_dep("plugins/ui", "~> 0.0.0-dev")},
      {:sdm_jpa, sdm_dep("plugins/jpa", "~> 0.0.0-dev")},
      {:sdm_java_io, sdm_dep("plugins/java_io", "~> 0.0.0-dev")},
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

  # One release, sdmap, with its own Erlang runtime (ERTS). bin/sdmap is the
  # command line tool (rel/sdmap); the start script that Mix generates is
  # renamed to bin/sdmap-release, because its commands (version, eval, start,
  # ...) would clash with those of the CLI. LICENSES/ gets the license texts
  # and the list of all applications in the release, see SdmCli.Release.
  defp releases do
    [
      sdmap: [
        include_executables_for: [:unix],
        quiet: true,
        steps: [:assemble, &finish_release/1]
      ]
    ]
  end

  defp finish_release(release) do
    bin = Path.join(release.path, "bin")
    File.rename!(Path.join(bin, "sdmap"), Path.join(bin, "sdmap-release"))
    File.cp!("rel/sdmap", Path.join(bin, "sdmap"))
    File.chmod!(Path.join(bin, "sdmap"), 0o755)

    licenses = Path.join(release.path, "LICENSES")
    File.rm_rf!(licenses)
    File.mkdir_p!(licenses)

    for file <- SdmCli.Release.license_files() do
      File.cp!(Path.join("..", file.source), Path.join(licenses, file.target))
    end

    applications =
      for {app, spec} <- release.applications do
        {app, to_string(spec[:vsn]), app_licenses(app)}
      end

    applications = [{:erts, to_string(release.erts_version), nil} | applications]

    File.write!(
      Path.join(licenses, "DEPENDENCIES.md"),
      SdmCli.Release.dependencies(applications)
    )

    Mix.shell().info("""
    Release sdmap written to #{Path.relative_to_cwd(release.path)}. Run it with:

        #{Path.relative_to_cwd(Path.join(bin, "sdmap"))} help
    """)

    release
  end

  # The licenses in the package section of a sibling project's mix.exs, or
  # nil for applications of Elixir and Erlang/OTP.
  defp app_licenses(:sdm_cli), do: package()[:licenses]

  defp app_licenses(app) do
    case Mix.Project.deps_paths()[app] do
      nil ->
        nil

      path ->
        Mix.Project.in_project(app, path, fn _ -> Mix.Project.config()[:package][:licenses] end)
    end
  end

  # Sibling projects in this repository are path dependencies during
  # development. Set SDMAP_HEX=1 to resolve them from Hex instead, which is
  # required when publishing, because Hex packages cannot depend on paths.
  defp sdm_dep(dir, requirement) do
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
