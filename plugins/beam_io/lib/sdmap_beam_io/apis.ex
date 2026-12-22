# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo.Apis do
  @moduledoc """
  The functions of Elixir and Erlang/OTP that read or write files or read
  the environment, and those that build paths, by their keys in the map
  (`File#read/1`, `file#read_file/1`).

  Files (the argument that names the path, and whether the code reads or
  writes it; `:folder` for a folder):

    * Elixir `File`: `read`, `read!`, `stream!`, `ls`, `ls!` (the folder)
      read; `write`, `write!`, `touch`, `touch!`, `rm`, `rm!`, `rm_rf`,
      `rm_rf!` (the folder) write; `cp`, `cp!` read their source and
      write their target, `cp_r`, `cp_r!` the same for folders; `rename`,
      `rename!` write both; `open`, `open!` write with the mode `:write`
      or `:append` where the code names it, else read.
    * Elixir `Path.wildcard` and Erlang `filelib:wildcard` read the files
      that match.
    * Erlang `file`: `read_file`, `consult`, `list_dir`, `list_dir_all`
      (the folder) read; `write_file`, `delete`, `del_dir`, `del_dir_r`
      (the folder) write; `copy` reads its source and writes its target;
      `rename` writes both; `open` like Elixir's. `filelib:fold_files`
      reads its folder.

  Paths (`built/2`): `Path.join`, `Path.expand`, `Path.absname`,
  `filename:join`, `filename:absname`, Erlang's `++`, and the functions
  that turn chardata into a binary or a list (`to_string`, interpolation,
  `IO.chardata_to_string`, `List.to_string`, `unicode:characters_to_*`,
  `erlang:list_to_binary`, `binary_to_list`, `iolist_to_binary`,
  `lists:flatten`, `filename:flatten`). A path that is an option with a
  default (`Keyword.get/3`, `Map.get/3`, `maps:get/3`,
  `proplists:get_value/3`) is its default, as with a placeholder
  `${key:default}` of Spring.

  The environment (`env/1`): `System.get_env/1`, `System.fetch_env/1`,
  `System.fetch_env!/1`, `os:getenv/1` need the variable;
  `System.get_env/2` and `os:getenv/2` have a default, so it is optional.
  """

  alias SdmapBeam.Texts

  @typedoc "One use of a path by a call: the argument, the access and whether it is a folder."
  @type use :: %{arg: non_neg_integer(), access: :read | :write, form: :file | :folder}

  @read_1 ~w(File#read/1 File#read!/1 File#stream!/1 File#stream!/2 File#stream!/3
             File#open/1 File#open!/1 Path#wildcard/1 Path#wildcard/2 file#read_file/1
             file#consult/1 filelib#wildcard/1 filelib#wildcard/2)
  @folder_read ~w(File#ls/1 File#ls!/1 file#list_dir/1 file#list_dir_all/1
                  filelib#fold_files/5)
  @write_1 ~w(File#write/2 File#write/3 File#write!/2 File#write!/3 File#touch/1 File#touch/2
              File#touch!/1 File#touch!/2 File#rm/1 File#rm!/1 file#write_file/2
              file#write_file/3 file#delete/1 file#delete/2)
  @folder_write ~w(File#rm_rf/1 File#rm_rf!/1 file#del_dir/1 file#del_dir_r/1)
  @copy ~w(File#cp/2 File#cp/3 File#cp!/2 File#cp!/3 file#copy/2 file#copy/3)
  @copy_folder ~w(File#cp_r/2 File#cp_r/3 File#cp_r!/2 File#cp_r!/3)
  @rename ~w(File#rename/2 File#rename!/2 file#rename/2)
  @open ~w(File#open/2 File#open/3 File#open!/2 File#open!/3 file#open/2)

  @required ~w(System#get_env/1 System#fetch_env/1 System#fetch_env!/1 os#getenv/1)
  @optional ~w(System#get_env/2 os#getenv/2)

  @identity ~w(Path#expand/1 Path#absname/1 filename#absname/1 String.Chars#to_string/1
               IO#chardata_to_string/1 List#to_string/1 unicode#characters_to_binary/1
               unicode#characters_to_list/1 erlang#list_to_binary/1 erlang#binary_to_list/1
               erlang#iolist_to_binary/1 lists#flatten/1 filename#flatten/1)
  @relative ~w(Path#expand/2 Path#absname/2 filename#absname/2)
  @join ~w(Path#join/2 filename#join/2)
  @join_list ~w(Path#join/1 filename#join/1)
  @default ~w(Keyword#get/3 Map#get/3 maps#get/3 proplists#get_value/3)

  @doc "The keys of the functions that read or write files."
  @spec file_keys() :: [String.t()]
  def file_keys,
    do:
      Enum.sort(
        @read_1 ++
          @folder_read ++
          @write_1 ++
          @folder_write ++
          @copy ++
          @copy_folder ++
          @rename ++ @open
      )

  @doc "The keys of the functions that read the environment."
  @spec env_keys() :: [String.t()]
  def env_keys, do: Enum.sort(@required ++ @optional)

  @doc """
  The uses of paths by a call of the function `key`; `constant` gives
  the constant an argument is, by index, or nil (for the mode of `open`).
  """
  @spec uses(String.t(), (non_neg_integer() -> String.t() | nil)) :: [use()]
  def uses(key, _constant) when key in @read_1, do: [use(0, :read, :file)]
  def uses(key, _constant) when key in @folder_read, do: [use(0, :read, :folder)]
  def uses(key, _constant) when key in @write_1, do: [use(0, :write, :file)]
  def uses(key, _constant) when key in @folder_write, do: [use(0, :write, :folder)]
  def uses(key, _constant) when key in @copy, do: [use(0, :read, :file), use(1, :write, :file)]

  def uses(key, _constant) when key in @copy_folder,
    do: [use(0, :read, :folder), use(1, :write, :folder)]

  def uses(key, _constant) when key in @rename, do: [use(0, :write, :file), use(1, :write, :file)]

  def uses(key, constant) when key in @open do
    writes? = Regex.match?(~r/\b(write|append)\b/, constant.(1) || "")
    [use(0, if(writes?, do: :write, else: :read), :file)]
  end

  def uses(_key, _constant), do: []

  defp use(arg, access, form), do: %{arg: arg, access: access, form: form}

  @doc """
  Whether a call of the function `key` reads an environment variable
  named by its first argument: `:required`, `:optional` (with a default)
  or nil.
  """
  @spec env(String.t()) :: :required | :optional | nil
  def env(key) when key in @required, do: :required
  def env(key) when key in @optional, do: :optional
  def env(_key), do: nil

  @doc """
  The texts of the path that a call of the function `key` builds from its
  arguments (`from`), given a function for the texts of a value; nil if
  it builds no path.
  """
  @spec built(String.t(), [term()], (term() -> [Texts.t()])) :: [Texts.t()] | nil
  def built(key, [value | _], parts) when key in @identity, do: parts.(value)

  def built(key, [path, base], parts) when key in @relative do
    for p <- parts.(path), b <- parts.(base), uniq: true do
      if absolute?(p), do: p, else: join([b, p])
    end
  end

  def built(key, [a, b], parts) when key in @join,
    do: Texts.concat([parts.(a), [[{:text, "/"}]], parts.(b)])

  def built(key, [%{"list" => items}], parts) when key in @join_list,
    do: items |> Enum.map(parts) |> Enum.intersperse([[{:text, "/"}]]) |> Texts.concat()

  def built("erlang#++/2", [a, b], parts), do: Texts.concat([parts.(a), parts.(b)])
  def built(key, [_from, _key, default], parts) when key in @default, do: parts.(default)
  def built(_key, _from, _parts), do: nil

  defp absolute?([{:text, "/" <> _} | _]), do: true
  defp absolute?([{:text, "~" <> _} | _]), do: true
  defp absolute?(_text), do: false

  defp join([b, p]), do: hd(Texts.concat([[b], [[{:text, "/"}]], [p]]))
end
