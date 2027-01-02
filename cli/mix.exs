# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.MixProject do
  use Mix.Project

  @version "0.0.0-dev"
  @source_url "https://github.com/financelurker/sdmap"

  # Mix checks the version of Elixir (`elixir:` below), but not that of
  # Erlang/OTP. OTP 25 compiles SDMap, too, but matches binary patterns of
  # libs/beam wrongly, so that valid files are not read.
  if String.to_integer(System.otp_release()) < 26 do
    Mix.raise("SDMap needs Erlang/OTP 26 or later, but this is #{System.otp_release()}")
  end

  def project do
    [
      app: :sdmap_cli,
      version: @version,
      elixir: "~> 1.18",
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
      {:sdmap_core, sdmap_dep("core", "~> 0.0.0-dev")},
      {:sdmap_uml, sdmap_dep("libs/uml", "~> 0.0.0-dev")},
      {:sdmap_jar, sdmap_dep("plugins/jar", "~> 0.0.0-dev")},
      {:sdmap_spring, sdmap_dep("plugins/spring", "~> 0.0.0-dev")},
      {:sdmap_flyway, sdmap_dep("plugins/flyway", "~> 0.0.0-dev")},
      {:sdmap_html_analyzer, sdmap_dep("plugins/html", "~> 0.0.0-dev")},
      {:sdmap_thymeleaf, sdmap_dep("plugins/thymeleaf", "~> 0.0.0-dev")},
      {:sdmap_thymeleaf_spring, sdmap_dep("plugins/thymeleaf_spring", "~> 0.0.0-dev")},
      {:sdmap_htmx, sdmap_dep("plugins/htmx", "~> 0.0.0-dev")},
      {:sdmap_js_analyzer, sdmap_dep("plugins/js", "~> 0.0.0-dev")},
      {:sdmap_ui, sdmap_dep("plugins/ui", "~> 0.0.0-dev")},
      {:sdmap_jpa, sdmap_dep("plugins/jpa", "~> 0.0.0-dev")},
      {:sdmap_java_io, sdmap_dep("plugins/java_io", "~> 0.0.0-dev")},
      {:sdmap_neo4j, sdmap_dep("plugins/neo4j", "~> 0.0.0-dev")},
      {:sdmap_reactor, sdmap_dep("plugins/reactor", "~> 0.0.0-dev")},
      {:sdmap_grpc_java, sdmap_dep("plugins/grpc_java", "~> 0.0.0-dev")},
      {:sdmap_grpc_spring, sdmap_dep("plugins/grpc_spring", "~> 0.0.0-dev")},
      {:sdmap_lognet_grpc, sdmap_dep("plugins/lognet_grpc", "~> 0.0.0-dev")},
      {:sdmap_beam_analyzer, sdmap_dep("plugins/beam", "~> 0.0.0-dev")},
      {:sdmap_beam_io, sdmap_dep("plugins/beam_io", "~> 0.0.0-dev")},
      {:sdmap_source_code, sdmap_dep("plugins/sourcecode", "~> 0.0.0-dev")},
      {:sdmap_maven_analyzer, sdmap_dep("plugins/maven", "~> 0.0.0-dev")},
      {:sdmap_npm, sdmap_dep("plugins/npm", "~> 0.0.0-dev")},
      {:sdmap_webmap, sdmap_dep("plugins/webmap", "~> 0.0.0-dev")},
      {:sdmap_mermaid, sdmap_dep("plugins/mermaid", "~> 0.0.0-dev")},
      {:sdmap_json, sdmap_dep("plugins/json", "~> 0.0.0-dev")},
      {:sdmap_map_references, sdmap_dep("plugins/map_references", "~> 0.0.0-dev")},
      {:sdmap_similarity, sdmap_dep("plugins/similarity", "~> 0.0.0-dev")},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false}
    ]
  end

  # One release, sdmap, with its own Erlang runtime (ERTS). bin/sdmap is the
  # command line tool (rel/sdmap); the start script that Mix generates is
  # renamed to bin/sdmap-release, because its commands (version, eval, start,
  # ...) would clash with those of the CLI. LICENSES/ gets the license texts
  # and the list of all applications in the release, see SdmapCli.Release.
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

    # What Dialyzer keeps in a checkout (`plt_local_path`).
    for plts <- Path.wildcard(Path.join(release.path, "lib/*/priv/plts")), do: File.rm_rf!(plts)

    licenses = Path.join(release.path, "LICENSES")
    File.rm_rf!(licenses)
    File.mkdir_p!(licenses)

    for file <- SdmapCli.Release.license_files() do
      File.cp!(Path.join("..", file.source), Path.join(licenses, file.target))
    end

    applications =
      for {app, spec} <- release.applications do
        {app, to_string(spec[:vsn]), app_licenses(app)}
      end

    applications = [{:erts, to_string(release.erts_version), nil} | applications]

    File.write!(
      Path.join(licenses, "DEPENDENCIES.md"),
      SdmapCli.Release.dependencies(applications)
    )

    Mix.shell().info("""
    Release sdmap written to #{Path.relative_to_cwd(release.path)}. Run it with:

        #{Path.relative_to_cwd(Path.join(bin, "sdmap"))} help
    """)

    release
  end

  # The licenses in the package section of a sibling project's mix.exs, or
  # nil for applications of Elixir and Erlang/OTP.
  defp app_licenses(:sdmap_cli), do: package()[:licenses]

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
