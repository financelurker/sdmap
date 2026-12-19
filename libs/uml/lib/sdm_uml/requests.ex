# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Requests do
  @moduledoc """
  Which call in a method's `control_flow` makes each of its requests and
  publications, and which code handles them, so that every diagram shows
  a call with an effect at its place and follows it to its handler.

  A `requests` or `publishes` link of a method is placed at a `call` node:

    1. **gRPC, exactly:** a call of a stub method (the `grpc_java`
       enrichment `grpc.role: "stub"`, or a method of the `stub` class of
       one of the method's `grpc.requests` named after the gRPC method)
       with address A makes the method's links to the gRPC operations with
       address A (several namespaces stay alternatives).
    2. **By `lines`:** on each line of the link's `lines`, the call into a
       client library (not code of the application, no call that prepares
       a message, no plain getter or setter), the first one outside the
       JDK if there is one, makes it, together with the calls of the same
       outer class right after it (a fluent chain such as
       `post().uri().body().retrieve()`), which join it. Links on the same
       line go to the same call.
    3. Without either, the link stays unplaced: the diagram shows it on
       the method as a whole, as before.

  The result depends only on the map, not on the order of its elements
  and links.
  """

  alias SdmSdk.{Element, Link}

  @placed ~w(requests publishes)

  @typedoc "What placing reads from the map (see `index/2`)."
  @type t :: %{
          links: %{String.t() => [Link.t()]},
          by_id: %{String.t() => Element.t()},
          by_key: %{String.t() => Element.t()},
          builders: SdmUml.Prepare.builders(),
          roots: MapSet.t(String.t()),
          reach: SdmReach.access()
        }

  @typedoc """
  The placement of a method's links: for each `call` node (by its index
  in the control flow) the links it makes, sorted; the nodes of a fluent
  chain that join the call before them, each with that call's index; and
  the links that no call makes.
  """
  @type placement :: %{
          calls: %{non_neg_integer() => [Link.t()]},
          joined: %{non_neg_integer() => non_neg_integer()},
          unplaced: [Link.t()]
        }

  @doc "What `place/2` and `handlers/2` read from a map's elements and links."
  @spec index([Element.t()], [Link.t()]) :: t()
  def index(elements, links) do
    sorted = Enum.sort_by(elements, & &1.id)

    %{
      links:
        links
        |> Enum.filter(&(&1.type in @placed))
        |> Enum.group_by(& &1.from)
        |> Map.new(fn {id, ls} -> {id, Enum.sort_by(ls, &{&1.type, &1.to})} end),
      by_id: Map.new(sorted, &{&1.id, &1}),
      by_key: for(e <- sorted, e.type in ["class", "method"], into: %{}, do: {e.key, e}),
      builders: SdmUml.Prepare.builders(elements),
      roots: for(%{type: "package", key: k} <- sorted, into: MapSet.new(), do: root(k)),
      reach: SdmReach.access(elements, links)
    }
  end

  @doc "Places the `requests` and `publishes` links of `method` at its calls."
  @spec place(Element.t(), t()) :: placement()
  def place(%Element{} = method, index) do
    links = Map.get(index.links, method.id, [])
    nodes = get_in(method.attributes, ["control_flow", "nodes"])

    if links == [] or not is_list(nodes) do
      %{calls: %{}, joined: %{}, unplaced: links}
    else
      calls =
        for {%{"kind" => "call", "method" => key} = n, i} <- Enum.with_index(nodes),
            is_binary(key) and n["lambda"] != true,
            do: {i, key, n["line"]}

      exact = exact(calls, links, method, index)
      placed = exact |> Map.values() |> List.flatten() |> MapSet.new()
      rest = Enum.reject(links, &MapSet.member?(placed, &1))
      taken = MapSet.new(Map.keys(exact))
      {by_line, joined} = by_lines(calls, rest, taken, index)

      result = Map.merge(exact, by_line, fn _i, a, b -> a ++ b end)
      done = result |> Map.values() |> List.flatten() |> MapSet.new()

      %{
        calls:
          Map.new(result, fn {i, ls} ->
            {i, ls |> Enum.uniq() |> Enum.sort_by(&{&1.type, &1.to})}
          end),
        joined: joined,
        unplaced: Enum.reject(links, &MapSet.member?(done, &1))
      }
    end
  end

  @doc """
  The code that handles what `links` lead to (see `SdmReach.offerers/2`),
  each once, with whether it is only possible, sorted by that, then key
  and id.
  """
  @spec handlers([Link.t()], t()) :: [{Element.t(), boolean()}]
  def handlers(links, index) do
    for l <- links,
        contract = index.by_id[l.to],
        contract != nil,
        {_offer, code, possible} <- SdmReach.offerers(contract, index.reach) do
      {code, possible}
    end
    |> Enum.sort_by(fn {code, possible} -> {possible, code.key, code.id} end)
    |> Enum.uniq_by(fn {code, _} -> code.id end)
  end

  # Rule 1: calls of gRPC stub methods.
  defp exact(calls, links, method, index) do
    stubs = get_in(method.attributes, ["grpc", "requests"]) || []

    for {i, key, _line} <- calls,
        address = stub_address(key, stubs, index),
        address != nil,
        ls = Enum.filter(links, &(grpc_address(&1, index) == address)),
        ls != [],
        into: %{},
        do: {i, ls}
  end

  defp stub_address(key, stubs, index) do
    case index.by_key[key] do
      %Element{attributes: %{"grpc" => %{"role" => "stub", "address" => address}}} ->
        address

      _ ->
        requested_address(key, stubs)
    end
  end

  defp requested_address(key, stubs) do
    {class, name} = split(key)

    hit =
      Enum.find(stubs, fn s ->
        s["stub"] == class and is_binary(s["address"]) and rpc_name(s["address"]) == name
      end)

    hit && hit["address"]
  end

  # "pkg.Service/GetQuote" is called as `getQuote`.
  defp rpc_name(address) do
    case address |> String.split("/") |> List.last() do
      <<first::utf8, rest::binary>> -> String.downcase(<<first::utf8>>) <> rest
      other -> other
    end
  end

  defp grpc_address(link, index) do
    case index.by_id[link.to] do
      %Element{attributes: %{"contract" => %{"technology" => "grpc", "address" => a}}} -> a
      _ -> nil
    end
  end

  # Rule 2: the call into a client library on each line of `lines`.
  defp by_lines(calls, links, taken, index) do
    on_line = Enum.group_by(calls, &elem(&1, 2))

    anchors =
      for l <- links,
          line <- Map.get(l.attributes, "lines", []),
          chain = chain(Map.get(on_line, line, []), taken, index),
          chain != [],
          do: {chain, l}

    calls =
      for {[i | _], l} <- anchors, reduce: %{}, do: (acc -> Map.update(acc, i, [l], &[l | &1]))

    joined =
      for {[i | rest], _} <- anchors, j <- rest, into: %{}, do: {j, i}

    {calls, joined}
  end

  # The indexes of the anchor call on a line and of the calls of its
  # fluent chain, or `[]`.
  defp chain(calls, taken, index) do
    library =
      Enum.reject(calls, fn {i, key, _} ->
        MapSet.member?(taken, i) or application?(key, index)
      end)

    anchor =
      Enum.find(library, fn {_, key, _} -> not String.starts_with?(key, "java.") end) ||
        List.first(library)

    case anchor do
      nil ->
        []

      {i, key, _} ->
        outer = outer(key)

        following =
          library
          |> Enum.drop_while(fn {j, _, _} -> j != i end)
          |> tl()
          |> Enum.take_while(fn {_, k, _} -> outer(k) == outer end)

        [i | Enum.map(following, &elem(&1, 0))]
    end
  end

  # Code of the application, a call that prepares a message, or a plain
  # getter or setter: no call into a client library.
  defp application?(key, index) do
    {class, _name} = split(key)
    package = class |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")

    (package != "" and MapSet.member?(index.roots, root(package))) or
      SdmUml.Prepare.step(key, index.builders) != nil or
      match?(%Element{attributes: %{"property" => _}}, index.by_key[key])
  end

  defp split(key) do
    case String.split(key, "#", parts: 2) do
      [class, rest] -> {class, rest |> String.split("(", parts: 2) |> hd()}
      [class] -> {class, ""}
    end
  end

  defp outer(key), do: key |> split() |> elem(0) |> String.split("$") |> hd()

  defp root(key), do: key |> String.split(".") |> Enum.take(2) |> Enum.join(".")
end
