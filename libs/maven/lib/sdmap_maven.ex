# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMaven do
  @moduledoc """
  Reads Maven projects from their POMs, without running Maven.

    * `SdmapMaven.Pom` reads one `pom.xml` as it is written.
    * `SdmapMaven.Project` follows the modules of a project from its root
      POM and says what each of them builds, with what it inherits from
      parents in the project.

  Both are pure: `SdmapMaven.Project` gets the files through a function, so
  a connector can read them from the disk and an analyzer from a snapshot.
  POMs are untrusted input: XML is read by `SdmapXml`, paths that lead out
  of the project are refused, and depth and size are limited.
  """
end
