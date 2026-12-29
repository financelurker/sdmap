# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Shared do
  @moduledoc """
  What several nodes of the activities of a file have behind them: the file
  has it once.

  Each call of a method that many classes implement has the same steps
  behind it, and each call that leads to the same code the same effects. In
  the text of an activity (`written/2`), `{"s": n}` stands for such a list, and
  the file has the lists in the order of these numbers (`file/1`). The page
  puts them back when it reads the file.
  """

  alias SdmapSpec.CanonicalJson
  alias SdmapWebmap.Activity

  # Goes before the digest that stands for a list until the file is made. A text of
  # the analyzed code with it stays as it is, since its digest is that of no list.
  @mark <<127>>
  @written_mark <<?", 127>>
  @digits 22

  # A shorter list is not worth a number.
  @least 40

  @typedoc """
  An activity as text in which digests stand for lists, with the text of each
  such list by its digest, the keys of the structures that it names (`named`), and
  its lists of effects by their keys (`listed`, see
  `SdmapWebmap.Activity.EffectSets`).
  """
  @type t :: %{
          text: String.t(),
          lists: %{String.t() => String.t()},
          named: %{String.t() => true},
          listed: %{String.t() => [non_neg_integer()]}
        }

  @typedoc "Stands for a list that `once/3` made."
  @type shared :: {:shared, String.t()}

  @typedoc "Names what a process keeps of the lists that it has made."
  @type kept :: reference()

  @doc """
  Calls `fun` with a name for the lists that `once/3` keeps, and forgets
  those of this process at the end.
  """
  @spec keeping((kept() -> result)) :: result when result: term()
  def keeping(fun) do
    kept = make_ref()

    try do
      fun.(kept)
    after
      for {{^kept, _} = key, _} <- Process.get(), do: Process.delete(key)
    end
  end

  @doc """
  The list that `fun` makes for `key`, made once in each process: as
  `{:shared, digest}`, which `written/2` and `list/2` know, or as it is if it
  is short.
  """
  @spec once(kept(), term(), (-> list())) :: list() | shared()
  def once(kept, key, fun) do
    with nil <- Process.get({kept, key}) do
      list = fun.()
      {plain, found} = plain(list, kept, %{lists: %{}, named: %{}, listed: %{}})
      text = CanonicalJson.encode!(plain)

      made =
        if apart?(text) do
          digest = digest(text)
          found = %{found | lists: Map.put(found.lists, digest, text)}
          Process.put({kept, digest}, {list, found})
          {:shared, digest}
        else
          list
        end

      Process.put({kept, key}, made)
      made
    end
  end

  @doc "A list that `once/3` made in this process, as `fun` gave it."
  @spec list(shared(), kept()) :: list()
  def list({:shared, digest}, kept), do: {kept, digest} |> Process.get() |> elem(0)

  # The names of classes in an activity depend on the others in it.
  defp apart?(text), do: byte_size(text) >= @least and not Activity.names_classes?(text)

  defp digest(text), do: text |> SdmapSpec.Id.digest() |> binary_part(0, @digits)

  @doc """
  An activity (see `SdmapWebmap.Activity`) as text without the lists that others
  may have, too: what its nodes have behind them and the effects in that.
  """
  @spec written(map(), kept()) :: t()
  def written(%{"nodes" => nodes} = activity, kept) do
    {nodes, found} =
      Enum.map_reduce(nodes, %{lists: %{}, named: %{}, listed: %{}}, fn
        [kind, line, text, target, ins, outs, [_ | _] = extra | more], found ->
          {extra, found} = plain(extra, kept, found)
          {extra, found} = put(extra, found)
          {more, found} = plain(more, kept, found)
          {[kind, line, text, target, ins, outs, extra | more], found}

        node, found ->
          {node, found}
      end)

    {rest, found} = activity |> Map.delete("nodes") |> plain(kept, found)
    text = rest |> Map.put("nodes", nodes) |> CanonicalJson.encode!()
    Map.put(found, :text, Activity.told_apart(text))
  end

  defp put(list, found) do
    text = CanonicalJson.encode!(list)

    if apart?(text) do
      digest = digest(text)
      {@mark <> digest, put_in(found.lists[digest], text)}
    else
      {list, found}
    end
  end

  # A part of an activity with the keys of its structures and lists in their
  # places.
  defp plain({:shared, digest}, kept, found) do
    if is_map_key(found.lists, digest) do
      {@mark <> digest, found}
    else
      {_list, more} = Process.get({kept, digest})
      {@mark <> digest, Map.merge(found, more, fn _, a, b -> Map.merge(a, b) end)}
    end
  end

  defp plain({:structure, key}, _kept, found), do: {key, put_in(found.named[key], true)}

  defp plain({:listed, key, numbers}, _kept, found),
    do: {key, put_in(found.listed[key], numbers)}

  defp plain([_ | _] = list, kept, found), do: Enum.map_reduce(list, found, &plain(&1, kept, &2))

  defp plain(map, kept, found) when is_map(map) do
    {pairs, found} =
      Enum.map_reduce(map, found, fn {key, value}, found ->
        {value, found} = plain(value, kept, found)
        {{key, value}, found}
      end)

    {Map.new(pairs), found}
  end

  defp plain(other, _kept, found), do: {other, found}

  @doc "The texts of the activities of a file with numbers for the lists, and the lists."
  @spec file([t()]) :: {[iodata()], [iodata()]}
  def file(activities) do
    lists = for %{lists: lists} <- activities, list <- lists, into: %{}, do: list
    digests = lists |> Map.keys() |> Enum.sort()
    numbers = digests |> Enum.with_index() |> Map.new()

    {for(%{text: text} <- activities, do: numbered(text, numbers)),
     for(digest <- digests, do: numbered(lists[digest], numbers))}
  end

  defp numbered(text, numbers) do
    [first | rest] = String.split(text, @written_mark)

    [
      first
      | Enum.map(rest, fn
          <<digest::binary-size(@digits), ?", rest::binary>> when is_map_key(numbers, digest) ->
            [~s({"s":), Integer.to_string(numbers[digest]), ?}, rest]

          rest ->
            [@written_mark, rest]
        end)
    ]
  end
end
