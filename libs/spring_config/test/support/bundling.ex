# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTest.Bundling do
  @moduledoc false

  alias SdmapSdk.Element

  @doc """
  The input of an analyzer with the only artifact of `input` as a module of
  Spring Boot applications: `applications` maps the name of each to its
  configuration files, path to content.
  """
  def in_applications(input, applications) do
    sha256 = "5d"
    [module] = Enum.filter(input.elements, &(&1.type == "artifact"))
    module = put_in(module.attributes["sha256"], sha256)
    others = Enum.reject(input.elements, &(&1.id == module.id))

    bundling =
      for {name, _files} <- applications, element <- application(name, sha256), do: element

    %{
      input
      | sources: input.sources ++ for({name, _} <- applications, do: source(input, name)),
        elements: [module | others] ++ bundling,
        read: fn source, item ->
          case applications do
            %{^source => files} -> {:ok, jar(files)}
            _ -> input.read.(source, item)
          end
        end
    }
  end

  defp source(input, name), do: %{hd(input.sources) | id: name}

  defp application(name, sha256) do
    app =
      Element.new("artifact", name, "artifact",
        name: name,
        attributes: %{"layout" => "spring-boot"}
      )

    module = [name: "module", parent: app.id, attributes: %{"sha256" => sha256}]
    [app, Element.new("library", name, "module", module)]
  end

  defp jar(files) do
    entries =
      for {path, content} <- files,
          do: {String.to_charlist("BOOT-INF/classes/" <> path), content}

    {:ok, {_name, bytes}} = :zip.create(~c"app.jar", entries, [:memory])
    bytes
  end
end
