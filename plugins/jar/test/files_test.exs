# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.FilesTest do
  use ExUnit.Case, async: true

  alias SdmapJar.Files
  alias SdmapJavaArchive.Zip
  alias SdmapSdk.Element

  @artifact Element.new("artifact", "app", "artifact")

  defp resources(files, prefix) do
    {:ok, {_, bytes}} =
      :zip.create(~c"app.jar", for({name, content} <- files, do: {~c"#{name}", content}), [
        :memory
      ])

    {:ok, entries, []} = Zip.entries(bytes)
    Files.resources(bytes, entries, prefix, @artifact, %{"source" => "app"})
  end

  test "the files of a WAR: below the classpath root and of the web application" do
    {files, []} =
      resources(
        [
          {"WEB-INF/classes/application.properties", "a=1"},
          {"WEB-INF/classes/io/A.class", "class"},
          {"WEB-INF/web.xml", "<web-app/>"},
          {"WEB-INF/lib/library.jar", "jar"},
          {"META-INF/context.xml", "<Context/>"},
          {"index.html", "<html/>"}
        ],
        "WEB-INF/classes/"
      )

    assert Enum.sort(Enum.map(files, & &1.key)) ==
             ["/WEB-INF/web.xml", "/index.html", "application.properties"]

    page = Enum.find(files, &(&1.key == "/index.html"))
    assert page.parent == @artifact.id
    assert page.layers == ["resources"]

    assert page.attributes == %{
             "path" => "index.html",
             "size" => 7,
             "sha256" => SdmapSpec.Id.digest("<html/>"),
             "media_type" => "text/html"
           }
  end

  test "an EAR has no files of its own" do
    assert resources([{"META-INF/application.xml", "<application/>"}], nil) == {[], []}
  end
end
