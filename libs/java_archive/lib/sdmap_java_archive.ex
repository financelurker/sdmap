# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive do
  @moduledoc """
  Defensive readers for Java archives, shared by the plugins of the Software
  Documentation Map (SDMap) that analyze Java artifacts: the Java analyzer and
  framework analyzers such as Spring.

    * `SdmapJavaArchive.Zip` lists and reads the entries of a JAR, WAR or ZIP
      in memory, with limits against oversized archives and decompression
      bombs.
    * `SdmapJavaArchive.ClassFile` parses class files.
    * `SdmapJavaArchive.Descriptor` and `SdmapJavaArchive.ModifiedUtf8` decode
      the encodings used in class files.
    * `SdmapJavaArchive.Properties` reads `.properties` files and JAR manifests.

  Everything is only parsed, never executed or loaded. Malformed input gives
  an error, not a crash.
  """
end
