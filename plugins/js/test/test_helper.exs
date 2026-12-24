# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapJsAnalyzer.TestHelper do
  @moduledoc false

  # Builds what the `jar`, `spring` and `html` analyzers would find for
  # the fixture's documents, without depending on them: the artifact, a
  # screen per document, an area per form, a UI element per element with
  # an id, `embedded_code` for scripts, `on…` attributes and
  # `javascript:` URLs, and the `offers` of links with a path and of
  # submit buttons.

  alias SdmapHtml.{Element, Text, Tree}
  alias SdmapSdk.{Link, Ui}
  alias SdmapSpec.Contract

  @fixtures Path.expand("fixtures", __DIR__)
  @root "BOOT-INF/classes/"

  def files do
    for path <- Path.wildcard(Path.join(@fixtures, "**/*")),
        File.regular?(path),
        do: {Path.relative_to(path, @fixtures), File.read!(path)}
  end

  def jar(files \\ files()) do
    entries = for {name, bytes} <- files, do: {String.to_charlist(@root <> name), bytes}
    {:ok, {_, bytes}} = :zip.create(~c"petclinic.jar", entries, [:memory])
    bytes
  end

  def artifact do
    SdmapSdk.Element.new("artifact", "app", "artifact",
      name: "petclinic.jar",
      attributes: %{"layout" => "spring-boot"}
    )
  end

  def map(files \\ files()) do
    artifact = artifact()
    method = SdmapSdk.Element.new("function", "app", "Owners#find()V", parent: artifact.id)

    exposed =
      SdmapSdk.Element.new("operation", "app", Contract.key("http", "petclinic", "GET /owners"),
        name: "GET /owners",
        parent: artifact.id,
        attributes: %{
          "contract" => Contract.attribute("call", "http", "petclinic", "GET /owners")
        }
      )

    {elements, links} =
      files
      |> Enum.map(fn {key, bytes} -> document(artifact, key, bytes) end)
      |> Enum.reduce({[], []}, fn {e, l}, {es, ls} -> {es ++ e, ls ++ l} end)

    {[artifact, method, exposed | elements], [Link.new("exposes", method.id, exposed.id) | links]}
  end

  defp document(artifact, key, bytes) do
    {:ok, tree} = SdmapHtml.parse(bytes)
    path = @root <> key
    nodes = for %Element{} = el <- Tree.nodes(tree), do: el
    parents = parents(tree.children, nil, %{})

    screen_code = for el <- nodes, el.name == "script", e <- script(el, path), do: e

    screen =
      Ui.screen(artifact, key, %{kind: "page"},
        attributes: compact(%{"embedded_code" => screen_code})
      )

    forms =
      for el <- nodes, el.name == "form" do
        {el.id,
         Ui.area(screen, "form " <> Tree.attribute(el, "id"), %{kind: "form"},
           attributes: compact(%{"embedded_code" => handlers(el, path)})
         )}
      end
      |> Map.new()

    ui =
      for el <- nodes,
          el.name not in ["form", "html", "body"],
          id = Tree.attribute(el, "id"),
          id do
        parent = Enum.find_value(ancestors(el.id, parents), screen, &forms[&1])

        Ui.ui_element(parent, el.name <> " " <> id, %{kind: el.name},
          attributes: compact(%{"embedded_code" => handlers(el, path)})
        )
        |> then(&{el, &1})
      end

    offers =
      for {el, e} <- ui,
          address = markup_address(el),
          address != nil,
          interaction = Ui.interaction(artifact, "web", "petclinic", address),
          item <- [{:element, interaction}, {:link, Ui.offers(e, interaction)}],
          do: item

    elements =
      [screen | Map.values(forms)] ++
        Enum.map(ui, &elem(&1, 1)) ++ for({:element, i} <- offers, do: i)

    {Enum.uniq_by(elements, & &1.id), for({:link, l} <- offers, do: l)}
  end

  defp markup_address(%Element{name: "a"} = el) do
    case SdmapHtml.Url.classify(Tree.attribute(el, "href")) do
      {:local, path} -> Contract.http_address("GET", path)
      _ -> nil
    end
  end

  defp markup_address(%Element{name: "button"} = el) do
    if Tree.attribute(el, "type") in [nil, "submit"], do: "POST /owners/{}/notes"
  end

  defp markup_address(_), do: nil

  defp script(el, path) do
    case {Tree.attribute(el, "src"), el.children} do
      {nil, [%Text{} = t | _]} ->
        [
          %{
            "language" => "js",
            "kind" => "script",
            "path" => path,
            "offset" => t.offset,
            "length" => t.length,
            "line" => t.line,
            "column" => t.column
          }
        ]

      {nil, _} ->
        []

      {src, _} ->
        a = Enum.find(el.attributes, &(&1.name == "src"))
        [code("external_script", a, path) |> Map.put("src", src) |> Map.delete("attribute")]
    end
  end

  defp handlers(el, path) do
    for a <- el.attributes,
        String.starts_with?(a.name, "on") or
          (a.name == "href" and String.starts_with?(a.value, "javascript:")),
        do: code("handler", a, path)
  end

  defp code(kind, a, path) do
    %{
      "language" => "js",
      "kind" => kind,
      "attribute" => a.name,
      "path" => path,
      "offset" => a.value_offset,
      "length" => a.value_length,
      "line" => a.line,
      "column" => a.column
    }
  end

  defp compact(map), do: map |> Enum.reject(fn {_, v} -> v in [nil, []] end) |> Map.new()

  defp parents(nodes, parent, acc) do
    Enum.reduce(nodes, acc, fn
      %Element{id: id, children: children}, acc -> parents(children, id, Map.put(acc, id, parent))
      node, acc -> Map.put(acc, node.id, parent)
    end)
  end

  defp ancestors(id, parents) do
    case parents[id] do
      nil -> []
      p -> [p | ancestors(p, parents)]
    end
  end

  def input(opts \\ []) do
    files = Keyword.get(opts, :files, files())
    bytes = Keyword.get_lazy(opts, :jar, fn -> jar(files) end)
    {elements, links} = map(files)
    sha = SdmapSpec.Id.digest(bytes)

    %SdmapSdk.Analyzer.Input{
      sources: [
        %SdmapSdk.Analyzer.SnapshotSource{
          id: "app",
          type: "jar",
          mode: :pinned,
          items: [
            %{
              key: "artifact",
              sha256: sha,
              size: byte_size(bytes),
              origin: "petclinic.jar",
              revision: "sha256:" <> sha
            }
          ]
        }
      ],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      file_reader: fn "app" -> open(bytes) end,
      elements: Keyword.get(opts, :elements, elements),
      links: Keyword.get(opts, :links, links),
      options: Keyword.get(opts, :options, %{}),
      analyzers: ["html", "jar", "js"]
    }
  end

  # Opens the JAR as the `jar` connector does: its files by their names.
  defp open(bytes) do
    case :zip.unzip(bytes, [:memory]) do
      {:ok, entries} ->
        files = Map.new(entries, fn {name, data} -> {List.to_string(name), data} end)

        {:ok,
         fn path ->
           with :error <- Map.fetch(files, path),
                do:
                  {:error,
                   SdmapSdk.Diagnostic.error(:unknown_entry, "the JAR has no such file", %{
                     "entry" => path
                   })}
         end}

      {:error, _} ->
        {:error,
         SdmapSdk.Diagnostic.error(:invalid_jar, "cannot read the JAR", %{"item" => "artifact"})}
    end
  end
end
