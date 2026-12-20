# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive do
  @moduledoc """
  Defensive readers for Java archives, shared by the plugins of the Software
  Documentation Map (SDMap) that analyze Java artifacts: the Java analyzer and
  framework analyzers such as Spring.

    * `SdmJavaArchive.Zip` lists and reads the entries of a JAR, WAR or ZIP
      in memory, with limits against oversized archives and decompression
      bombs.
    * `SdmJavaArchive.ClassFile` parses class files.
    * `SdmJavaArchive.Descriptor` and `SdmJavaArchive.ModifiedUtf8` decode
      the encodings used in class files.
    * `SdmJavaArchive.Properties` reads `.properties` files and JAR manifests.

  Everything is only parsed, never executed or loaded. Malformed input gives
  an error, not a crash.
  """
end
