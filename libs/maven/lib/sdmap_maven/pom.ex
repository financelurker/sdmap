# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMaven.Pom do
  @moduledoc """
  One POM as it is written: nothing is inherited and no `${…}` replaced
  (see `SdmapMaven.Project` for that).
  """

  @typedoc """
  When Maven activates a profile without being asked: `default` for
  `activeByDefault`, and the conditions `jdk`, `os`, `property` (its name,
  never its value) and `file`, as written.
  """
  @type activation :: %{String.t() => String.t() | true}

  @typedoc "A dependency as written; `type` is `jar` unless it says otherwise."
  @type dependency :: %{
          group: String.t() | nil,
          artifact: String.t() | nil,
          version: String.t() | nil,
          type: String.t(),
          classifier: String.t() | nil,
          scope: String.t() | nil,
          optional: String.t() | nil,
          exclusions: [{group :: String.t() | nil, artifact :: String.t() | nil}]
        }

  @typedoc "A license as the POM names it."
  @type license :: %{name: String.t() | nil, url: String.t() | nil}

  @typedoc """
  A profile. `changes` names the members of the POM it sets, such as
  `dependencies`, sorted.
  """
  @type profile :: %{
          id: String.t(),
          activation: activation(),
          changes: [String.t()],
          modules: [String.t()],
          properties: %{String.t() => String.t()},
          dependencies: [dependency()],
          managed: [dependency()],
          final_name: String.t() | nil,
          directory: String.t() | nil
        }

  @type parent :: %{
          group: String.t() | nil,
          artifact: String.t() | nil,
          version: String.t() | nil,
          relative_path: String.t()
        }

  @type t :: %{
          group: String.t() | nil,
          artifact: String.t() | nil,
          version: String.t() | nil,
          packaging: String.t(),
          parent: parent() | nil,
          modules: [String.t()],
          properties: %{String.t() => String.t()},
          dependencies: [dependency()],
          managed: [dependency()],
          final_name: String.t() | nil,
          directory: String.t() | nil,
          licenses: [license()],
          relocation:
            %{group: String.t() | nil, artifact: String.t() | nil, version: String.t() | nil}
            | nil,
          profiles: [profile()]
        }

  @doc """
  Reads a POM.

      iex> {:ok, pom} = SdmapMaven.Pom.parse("<project><artifactId>shop</artifactId></project>")
      iex> {pom.artifact, pom.packaging}
      {"shop", "jar"}

      iex> SdmapMaven.Pom.parse("<html/>")
      {:error, :not_a_pom}
  """
  @spec parse(binary()) :: {:ok, t()} | {:error, SdmapXml.problem() | :not_a_pom}
  def parse(bytes) do
    case SdmapXml.parse(bytes) do
      {:ok, %{name: "project"} = root} -> {:ok, pom(root)}
      {:ok, _} -> {:error, :not_a_pom}
      error -> error
    end
  end

  defp pom(root) do
    Map.merge(model(root), %{
      group: text(root, "groupId"),
      artifact: text(root, "artifactId"),
      version: text(root, "version"),
      packaging: text(root, "packaging") || "jar",
      parent: root |> SdmapXml.children("parent") |> List.first() |> parent(),
      licenses:
        for(
          l <- list(root, "licenses", "license"),
          license = %{name: text(l, "name"), url: text(l, "url")},
          license != %{name: nil, url: nil},
          do: license
        ),
      relocation:
        root |> list("distributionManagement", "relocation") |> List.first() |> relocation(),
      profiles: for(p <- list(root, "profiles", "profile"), do: profile(p))
    })
  end

  # What a POM and a profile both can set.
  defp model(element) do
    build = element |> SdmapXml.children("build") |> List.first()

    %{
      modules:
        for(
          {list, item} <- [{"modules", "module"}, {"subprojects", "subproject"}],
          %{text: path} <- list(element, list, item),
          path != "",
          do: path
        ),
      properties:
        for(
          p <- SdmapXml.children(element, "properties"),
          %{name: name, text: value} <- p.children,
          into: %{},
          do: {name, value}
        ),
      dependencies: for(d <- list(element, "dependencies", "dependency"), do: dependency(d)),
      managed:
        for(
          m <- SdmapXml.children(element, "dependencyManagement"),
          d <- list(m, "dependencies", "dependency"),
          do: dependency(d)
        ),
      final_name: build && text(build, "finalName"),
      directory: build && text(build, "directory")
    }
  end

  defp dependency(element) do
    %{
      group: text(element, "groupId"),
      artifact: text(element, "artifactId"),
      version: text(element, "version"),
      type: text(element, "type") || "jar",
      classifier: text(element, "classifier"),
      scope: text(element, "scope"),
      optional: text(element, "optional"),
      exclusions:
        for(
          e <- list(element, "exclusions", "exclusion"),
          do: {text(e, "groupId"), text(e, "artifactId")}
        )
    }
  end

  # Where the artifact was published instead; what is nil did not change.
  defp relocation(nil), do: nil

  defp relocation(element) do
    %{
      group: text(element, "groupId"),
      artifact: text(element, "artifactId"),
      version: text(element, "version")
    }
  end

  defp parent(nil), do: nil

  defp parent(element) do
    %{
      group: text(element, "groupId"),
      artifact: text(element, "artifactId"),
      version: text(element, "version"),
      # An empty element says that the parent is not in the project.
      relative_path: SdmapXml.child_text(element, "relativePath") || "../pom.xml"
    }
  end

  defp profile(element) do
    Map.merge(model(element), %{
      id: text(element, "id") || "default",
      activation:
        for(
          a <- SdmapXml.children(element, "activation"),
          condition <- a.children,
          {key, value} <- condition(condition),
          into: %{},
          do: {key, value}
        ),
      changes:
        element.children
        |> Enum.map(& &1.name)
        |> Enum.reject(&(&1 in ["id", "activation"]))
        |> Enum.uniq()
        |> Enum.sort()
    })
  end

  defp condition(%{name: "activeByDefault", text: "true"}), do: [{"default", true}]
  defp condition(%{name: "jdk", text: jdk}) when jdk != "", do: [{"jdk", jdk}]
  defp condition(%{name: "property"} = e), do: for(n <- [text(e, "name")], n, do: {"property", n})

  defp condition(%{name: name, children: [_ | _] = children}) when name in ["os", "file"],
    do: [{name, Enum.map_join(children, ", ", &"#{&1.name} #{&1.text}")}]

  defp condition(_), do: []

  defp list(element, list, item),
    do: for(l <- SdmapXml.children(element, list), i <- SdmapXml.children(l, item), do: i)

  defp text(element, name) do
    case SdmapXml.child_text(element, name) do
      "" -> nil
      text -> text
    end
  end
end
