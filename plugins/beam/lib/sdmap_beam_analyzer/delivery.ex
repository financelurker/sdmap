# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Delivery do
  @moduledoc """
  The forms besides a release folder in which Elixir and Erlang programs are
  delivered, and the file that says so in the snapshot.

  A file is recognized by its content, not by its name:

    * a release as an archive, as `mix release` with the step `:tar` and
      `rebar3 tar` build it: TAR, compressed with gzip or not, or ZIP
    * an escript, as `mix escript.build` and `rebar3 escriptize` build it: a
      script whose body is a ZIP archive with the folders of its applications
    * an archive of Mix or Erlang (`.ez`): a ZIP archive with the folder of
      an application

  The files of all of them get the paths that they have in a release folder,
  such as `lib/shop/ebin/shop.app` for `shop/ebin/shop.app` in an escript.
  The archives are read in memory within the limits of `SdmapFiles.Tar` and
  `SdmapFiles.Zip`, and archives in them are not read.

  What is known but not read is an error that says what to do: a program
  that Burrito or Bakeware packed, a package of Hex, which holds source
  code, and an escript without an archive.
  """

  alias SdmapBeamAnalyzer.Otp
  alias SdmapFiles.{Tar, Zip}

  @key "delivery.json"
  @max_priv_depth 16
  @releases ["start_erl.data", "COOKIE"]

  @typedoc "The files of an archive, and what `delivery.json` says of it."
  @type t :: %{
          about: %{String.t() => term()},
          files: %{String.t() => binary()},
          problems: [{String.t() | non_neg_integer(), atom()}]
        }

  @doc "The key of the item that describes the delivery, if it is no release folder."
  @spec key() :: String.t()
  def key, do: @key

  @doc """
  What a file at this path in a release is for the map: `:file`, a file of
  `priv/` (`:priv`), or `nil` if it is not read.

      iex> SdmapBeamAnalyzer.Delivery.kind("lib/shop-1.0/ebin/shop.app")
      :file
      iex> SdmapBeamAnalyzer.Delivery.kind("lib/shop-1.0/priv/static/app.js")
      :priv
      iex> SdmapBeamAnalyzer.Delivery.kind("erts-17.1/bin/erl")
      nil
  """
  @spec kind(String.t()) :: :file | :priv | nil
  def kind(path), do: path |> String.split("/") |> segments()

  defp segments(["releases", name]) when name in @releases, do: :file
  defp segments(["releases", _, name]) when name in ["sys.config", "runtime.exs"], do: :file
  defp segments(["releases", _, name]), do: if(Path.extname(name) == ".rel", do: :file)
  defp segments(["releases", _, "consolidated", name]), do: beam(name)
  # In a folder _build, each application has its own, an umbrella one for all.
  defp segments(["consolidated", name]), do: beam(name)
  defp segments(["lib", _, "consolidated", name]), do: beam(name)

  defp segments(["lib", _, "ebin", name]),
    do: if(Path.extname(name) == ".app", do: :file, else: beam(name))

  defp segments(["lib", app, "priv" | path]) when path != [] and length(path) <= @max_priv_depth,
    do: if(Otp.app?(Otp.application(app)), do: nil, else: :priv)

  defp segments(_path), do: nil

  defp beam(name), do: if(Path.extname(name) == ".beam", do: :file)

  @doc "Reads the file of a delivery with this name."
  @spec read(binary(), String.t()) :: {:ok, t()} | {:error, {atom(), String.t()}}
  def read(content, name) do
    with {:ok, form, files, problems} <- unpack(content),
         {:ok, root, files} <- arrange(files) do
      about = %{
        "layout" => layout(form, root, files),
        "name" => name |> Path.basename(".ez"),
        "sha256" => SdmapSpec.Id.digest(content),
        "size" => byte_size(content)
      }

      {:ok, %{about: about, files: files, problems: problems}}
    end
  end

  defp unpack(<<0x1F, 0x8B, _::binary>> = content), do: tar(content)
  defp unpack(<<_::binary-size(257), "ustar", _::binary>> = content), do: tar(content)
  defp unpack(<<"PK", _::binary>> = content), do: zip(content, :zip)

  defp unpack(<<"#!", _::binary>> = content) do
    with {:error, {:not_a_zip, _}} <- zip(content, :escript) do
      {:error,
       {:escript_without_archive,
        "the escript holds no archive with applications, but source code or a single module, " <>
          "which is not read"}}
    end
  end

  defp unpack(content) do
    {:error,
     cond do
       not program?(content) ->
         {:not_a_release,
          "the path is neither a folder nor a release, escript or .ez file: a .tar.gz, .tar or " <>
            "ZIP archive, or a script with one"}

       String.ends_with?(content, "BAKE") ->
         packed("Bakeware")

       :binary.match(content, ".burrito") != :nomatch ->
         packed("Burrito")

       true ->
         {:not_a_release, "the path is a program for one operating system, which is not read"}
     end}
  end

  # The programs of Linux, Windows and macOS.
  defp program?(<<0x7F, "ELF", _::binary>>), do: true
  defp program?(<<"MZ", _::binary>>), do: true
  defp program?(<<magic::32, _::binary>>), do: magic in [0xCFFAEDFE, 0xCEFAEDFE, 0xCAFEBABE]
  defp program?(_content), do: false

  defp packed(tool) do
    {:packed_release,
     "the program holds a release that #{tool} packed, which is not read; name the folder of " <>
       "the release instead, such as _build/prod/rel/my_app"}
  end

  defp tar(content) do
    case Tar.read(content, &(wanted?(&1) or package?(&1))) do
      {:ok, files, problems} -> {:ok, :tar, files, problems}
      {:error, reason} -> broken(reason)
    end
  end

  defp zip(content, form) do
    case Zip.entries(content) do
      {:ok, entries, problems} ->
        {read, failed} =
          for(entry <- entries, wanted?(entry.name), do: {entry.name, Zip.read(content, entry)})
          |> Enum.split_with(&match?({_name, {:ok, _}}, &1))

        # A name that is not wanted may be anything.
        problems =
          for {name, _} = problem <- problems, is_integer(name) or wanted?(name), do: problem

        {:ok, form, Map.new(read, fn {name, {:ok, bytes}} -> {name, bytes} end),
         problems ++ for({name, {:error, reason}} <- failed, do: {name, reason})}

      {:error, :not_a_zip} when form == :escript ->
        {:error, {:not_a_zip, ""}}

      {:error, reason} ->
        broken(reason)
    end
  end

  defp broken(reason) do
    {:error,
     {:unreadable_archive,
      "the archive cannot be read: #{reason |> to_string() |> String.replace("_", " ")}"}}
  end

  # A package of Hex: its files are in an archive of their own.
  defp package?(name), do: name == "contents.tar.gz"

  # An archive has the files of a release at its root or in one folder, or
  # the folders of applications at its root.
  @roots [:release, :folder, :applications]

  defp wanted?(name), do: Enum.any?(@roots, &(kind(path(&1, name)) != nil))

  defp path(:release, name), do: name
  defp path(:folder, name), do: name |> String.split("/", parts: 2) |> List.last()
  defp path(:applications, name), do: "lib/" <> name

  # The paths in a release, by the first of the roots that fits.
  defp arrange(files) do
    arranged =
      @roots
      |> Stream.map(&{&1, below(files, &1)})
      |> Enum.find(fn {_root, files} -> Enum.any?(files, &application?/1) end)

    cond do
      arranged != nil ->
        {root, files} = arranged
        {:ok, root, files}

      Enum.any?(files, fn {name, _} -> package?(name) end) ->
        {:error,
         {:source_package,
          "the file is a package of Hex, which holds source code and no compiled modules; name " <>
            "it in a source of the type source_code"}}

      true ->
        {:error,
         {:not_a_release, "the archive holds no application with an .app file in a folder ebin"}}
    end
  end

  defp below(files, root) do
    for {name, bytes} <- files,
        path = path(root, name),
        kind(path) != nil,
        into: %{},
        do: {path, bytes}
  end

  defp application?({path, _bytes}),
    do: match?(["lib", _, "ebin", _], String.split(path, "/")) and Path.extname(path) == ".app"

  defp layout(:escript, _root, _files), do: "escript"

  defp layout(form, root, files) do
    cond do
      Enum.any?(files, fn {path, _} -> String.starts_with?(path, "releases/") end) ->
        "otp-release"

      form == :zip and root == :applications ->
        "mix-archive"

      true ->
        "otp-applications"
    end
  end
end
