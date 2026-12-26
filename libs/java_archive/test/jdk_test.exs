# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.JdkTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Jdk

  doctest SdmapJavaArchive.Jdk

  test "knows classes, interfaces and exceptions" do
    assert %{final: false, interface: false, supertypes: list} = Jdk.type("java.util.ArrayList")
    assert "java.lang.Iterable" in list
    assert %{interface: true, methods: []} = Jdk.type("java.io.Serializable")

    assert Jdk.type("java.io.FileNotFoundException").supertypes == [
             "java.io.FileNotFoundException",
             "java.io.IOException",
             "java.io.Serializable",
             "java.lang.Exception",
             "java.lang.Object",
             "java.lang.Throwable"
           ]
  end
end
