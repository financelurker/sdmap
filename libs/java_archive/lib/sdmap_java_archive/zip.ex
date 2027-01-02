# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Zip do
  @moduledoc """
  Reads Java archives (JAR, WAR, EAR) from memory: ZIP archives, read by
  `SdmapFiles.Zip` within its limits, and where an application's classes and
  files are in them.
  """

  alias SdmapFiles.Zip
  alias SdmapSdk.Diagnostic

  @typedoc "See `SdmapFiles.Zip`."
  @type limits :: Zip.limits()

  @typedoc "See `SdmapFiles.Zip`."
  @type entry :: Zip.entry()

  @doc "The default limits, see `SdmapFiles.Zip`."
  @spec default_limits() :: Zip.limits()
  defdelegate default_limits, to: Zip

  @doc "The limits that an analyzer's `options` set, see `SdmapFiles.Zip.limits/1`."
  @spec limits(%{String.t() => term()}) :: Zip.limits()
  defdelegate limits(options), to: Zip

  @doc "The file entries of an archive and the problems of skipped ones, see `SdmapFiles.Zip.entries/2`."
  @spec entries(binary(), Zip.limits()) ::
          {:ok, [Zip.entry()], [Zip.problem()]} | {:error, atom()}
  def entries(archive, limits \\ Zip.default_limits()), do: Zip.entries(archive, limits)

  @doc "The uncompressed content of an entry, see `SdmapFiles.Zip.read/2`."
  @spec read(binary(), Zip.entry()) :: {:ok, binary()} | {:error, atom()}
  defdelegate read(archive, entry), to: Zip

  @doc "`entries/2` with a diagnostic at `location` if the archive cannot be read."
  @spec open(binary(), Zip.limits(), map()) ::
          {:ok, [Zip.entry()], [Zip.problem()]} | {:error, Diagnostic.t()}
  def open(archive, limits, location) do
    with {:error, reason} <- entries(archive, limits),
         do: {:error, Diagnostic.error(:invalid_jar, "cannot read the JAR: #{reason}", location)}
  end

  @doc """
  Where an application's own classes and resources start in an archive
  with the layout `layout` (the attribute `layout` of its artifact): the
  folder of a Spring Boot JAR or a WAR, `""` for a plain JAR, or `nil` for
  an EAR, which holds them in its modules.

      iex> SdmapJavaArchive.Zip.classpath_root("spring-boot")
      "BOOT-INF/classes/"
      iex> SdmapJavaArchive.Zip.classpath_root("ear")
      nil
  """
  @spec classpath_root(String.t() | nil) :: String.t() | nil
  def classpath_root("spring-boot"), do: "BOOT-INF/classes/"
  def classpath_root("war"), do: "WEB-INF/classes/"
  def classpath_root("ear"), do: nil
  def classpath_root(_layout), do: ""

  @doc """
  The path of an entry `name` as a file of the application, given the
  prefix of the classpath root (`classpath_root/1`), or `nil` if it is none
  of the application's own files: below the prefix, without class files,
  Maven metadata and the manifest; in a WAR also `/` and the path of what
  lies outside `WEB-INF/classes/`, `WEB-INF/lib/` and `META-INF/`.

      iex> SdmapJavaArchive.Zip.file_path("BOOT-INF/classes/templates/a.html", "BOOT-INF/classes/")
      "templates/a.html"
      iex> SdmapJavaArchive.Zip.file_path("BOOT-INF/classes/io/A.class", "BOOT-INF/classes/")
      nil
      iex> SdmapJavaArchive.Zip.file_path("static/index.html", "WEB-INF/classes/")
      "/static/index.html"
      iex> SdmapJavaArchive.Zip.file_path("WEB-INF/lib/a.jar", "WEB-INF/classes/")
      nil
      iex> SdmapJavaArchive.Zip.file_path("META-INF/MANIFEST.MF", "")
      nil
  """
  @spec file_path(String.t(), String.t()) :: String.t() | nil
  def file_path(name, prefix) do
    path = String.replace_prefix(name, prefix, "")

    cond do
      String.starts_with?(name, prefix) and own_file?(path, prefix) -> path
      prefix == "WEB-INF/classes/" and web_file?(name) -> "/" <> name
      true -> nil
    end
  end

  defp web_file?(name) do
    not String.starts_with?(name, ["WEB-INF/classes/", "WEB-INF/lib/", "META-INF/"]) and
      not String.ends_with?(name, ".class")
  end

  defp own_file?(path, prefix) do
    not String.ends_with?(path, ".class") and
      not String.starts_with?(path, "META-INF/maven/") and
      path != "META-INF/MANIFEST.MF" and
      (prefix != "" or not String.starts_with?(path, ["BOOT-INF/", "WEB-INF/"]))
  end
end
