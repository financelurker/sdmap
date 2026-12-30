# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ImportResourceTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapJavaArchive.Zip
  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, War}

  @m "io.sdmap.modules."
  @notice "io/sdmap/modules/core/Notice"
  @context """
  <beans xmlns="http://www.springframework.org/schema/beans">
    <import resource="parts/beans.xml"/>
  </beans>
  """
  @beans """
  <beans xmlns="http://www.springframework.org/schema/beans">
    <bean id="notices" class="io.sdmap.modules.core.StoredNotices"/>
    <bean id="audit" class="io.sdmap.modules.web.LogAudit"/>
  </beans>
  """

  defp zip(files) do
    entries = for {name, content} <- files, do: {~c"#{name}", content}
    {:ok, {_name, bytes}} = :zip.create(~c"core.jar", entries, [:memory])
    bytes
  end

  defp context(root),
    do: [{root <> "spring/context.xml", @context}, {root <> "spring/parts/beans.xml", @beans}]

  # The beans as {file, class} and the codes of the diagnostics.
  defp imported(files, locations, root) do
    bytes = zip(files)
    {:ok, entries, _problems} = Zip.entries(bytes, Zip.default_limits())
    loc = %{"source" => "core", "item" => "artifact"}
    found = War.imported(bytes, entries, loc, locations, root)
    {Enum.map(found.beans, &{&1.file, &1.class}), Enum.map(found.diagnostics, & &1.code)}
  end

  test "reads the files below the root of the classpath and the files they import" do
    for root <- ["", "BOOT-INF/classes/", "WEB-INF/classes/"] do
      file = root <> "spring/parts/beans.xml"

      assert imported(context(root), ["classpath:/spring/context.xml"], root) ==
               {[{file, @m <> "core.StoredNotices"}, {file, @m <> "web.LogAudit"}], []}
    end
  end

  test "a location without a prefix is on the classpath, in a WAR a path of the WAR" do
    assert {[_, _], []} =
             imported(context("BOOT-INF/classes/"), ["spring/context.xml"], "BOOT-INF/classes/")

    assert {[_, _], []} =
             imported(context("WEB-INF/"), ["/WEB-INF/spring/context.xml"], "WEB-INF/classes/")

    assert imported(context("WEB-INF/classes/"), ["spring/context.xml"], "WEB-INF/classes/") ==
             {[], []}
  end

  test "leaves out a file of another archive and other prefixes, reports a broken file" do
    files = [
      {"spring/context.xml", @context},
      {"broken.xml", ~s(<!DOCTYPE beans [<!ENTITY a "aaaa">]><beans>&a;</beans>)}
    ]

    locations =
      ~w(classpath:elsewhere.xml file:/etc/beans.xml classpath:spring/context.xml classpath:broken.xml)

    assert imported(files, locations, "") == {[], [:skipped_xml]}
  end

  @import_resource "org.springframework.context.annotation.ImportResource"
  @enable_tx "org.springframework.transaction.annotation.EnableTransactionManagement"
  @transactional "org.springframework.transaction.annotation.Transactional"
  @service "org.springframework.stereotype.Service"

  defp annotation(type, values \\ %{}), do: %{"type" => type, "values" => values}

  # The two modules with `StoredNotices` and `LogAudit` as beans by the
  # XML files in `core` only, which `Base` has in `annotations`; without the
  # repositories, whose entity has no table here, and what uses them.
  defp imported_modules(annotations) do
    input = modules()

    elements =
      Enum.reject(input.elements, &(&1.key =~ ~r/web\.(Member|Cleanup)|core\.(Members|Tables)/))

    input = %{input | elements: elements}
    notices = Enum.find(input.elements, &(&1.key == @m <> "core.StoredNotices"))

    start =
      Element.new("function", "core", notices.key <> "#init()V",
        parent: notices.id,
        layers: ["java"],
        attributes: %{
          "kind" => "method",
          "access" => ["public"],
          "returns" => "void",
          "annotations" => [annotation("jakarta.annotation.PostConstruct")]
        }
      )

    elements =
      Enum.map(input.elements, fn
        %Element{type: "unit", key: @m <> "core.Base"} = e ->
          %{e | attributes: Map.put(e.attributes, "annotations", annotations)}

        %Element{type: "unit", key: @m <> "core.StoredNotices"} = e ->
          %{e | attributes: Map.put(e.attributes, "annotations", [annotation(@transactional)])}

        %Element{type: "unit"} = e ->
          %{
            e
            | attributes:
                Map.update!(e.attributes, "annotations", &(&1 -- [annotation(@service)]))
          }

        e ->
          e
      end)

    jar = zip(context(""))

    %{
      input
      | elements: [start | elements],
        read: fn
          "core", "artifact" -> {:ok, jar}
          source, item -> input.read.(source, item)
        end
    }
  end

  # What the analyzer says of the two classes, by source and name.
  defp found(input) do
    {:ok, c} = Analyzer.analyze(input)
    n = Map.new(input.elements ++ c.elements, &{&1.id, {&1.source, label(&1)}})

    %{
      diagnostics: c.diagnostics,
      beans:
        for(e <- c.enrichments, s = e.attributes["spring"]["stereotypes"], do: {n[e.element], s}),
      links:
        for l <- c.links, l.type in ~w(handles injects intercepts) do
          beans = for p <- l.attributes["points"] || [], b <- p["beans"] || [], do: b
          {l.type, n[l.from], n[l.to], beans}
        end
    }
  end

  test "a class that an imported XML file declares is a bean, in every source" do
    imports = annotation(@import_resource, %{"value" => "classpath:/spring/context.xml"})
    found = found(imported_modules([imports, annotation(@enable_tx)]))
    notices = {"core", @m <> "core.StoredNotices"}

    assert found.diagnostics == []
    assert {notices, ["xml_bean"]} in found.beans
    assert {{"web", @m <> "web.LogAudit"}, ["xml_bean"]} in found.beans

    assert Enum.sort(found.links) == [
             # Its method runs at the start, and the transaction runs round the
             # method of its interface.
             {"handles", {"core", @m <> "core.StoredNotices#init()V"},
              {"core", "start of artifact"}, []},
             # It gets the bean of the other source, and that one gets it.
             {"injects", notices, {"core", @m <> "core.Audit"}, [@m <> "web.LogAudit"]},
             {"injects", {"web", @m <> "web.NoticeController"}, {"core", @m <> "core.Notices"},
              [@m <> "core.StoredNotices"]},
             {"intercepts", {"core", "aspect spring transaction"},
              {"core", @m <> "core.StoredNotices#find(Ljava/lang/String;)L#{@notice};"}, []}
           ]
  end

  test "without @ImportResource no XML file is read" do
    found = found(imported_modules([annotation(@enable_tx)]))

    assert found.beans == [{{"web", @m <> "web.NoticeController"}, ["rest_controller"]}]

    assert found.links == [
             {"injects", {"web", @m <> "web.NoticeController"}, {"core", @m <> "core.Notices"},
              []}
           ]
  end
end
