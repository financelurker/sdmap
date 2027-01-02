# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapJavaArchive.TestHelper do
  @moduledoc false

  # The sample app of the JAR plugin's tests: real class files built by javac.
  @fixture Path.expand("../../../plugins/jar/test/fixtures/sample-app/sample-app.jar", __DIR__)

  def fixture, do: File.read!(@fixture)

  @doc "Builds a ZIP in memory from `{name, content}` pairs with :zip."
  def zip(files) do
    {:ok, {_, bytes}} =
      :zip.create(
        ~c"t.zip",
        for({name, content} <- files, do: {String.to_charlist(name), content}),
        [:memory]
      )

    bytes
  end
end
