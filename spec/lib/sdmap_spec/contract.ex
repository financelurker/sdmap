# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.Contract do
  @moduledoc """
  Interaction concepts, contracts and their identity, as the data model's
  "Interaction concepts and contracts" defines them.

  A **contract** is an element through which code interacts with
  something outside itself: an `operation` it calls or offers, a `channel`
  it sends to or listens on, a `dataset` it reads or writes, a `trigger`
  that starts it, a `config_source` it requires a value from, an
  `interaction` it offers a human. Each contract type stands for one
  **concept**; a **technology** (such as `http` or `kafka`) implements the
  concept.

  The **contract id** is the value id of `[concept, technology, namespace,
  address]`. It does not depend on the source, so independent analyzers,
  in any language and any map, compute the same id for the same contract.

  Realization links lead from code to a contract and have a **role**:
  `out` when the code uses or sends (`requests`, `publishes`, `writes`,
  `requires`, `uses`), `in` when it offers or receives (`exposes`,
  `listens`, `reads`, `handles`, `provides`, `offers`).
  """

  alias SdmapSpec.Id

  @concepts %{
    "operation" => "call",
    "channel" => "message",
    "dataset" => "data",
    "trigger" => "trigger",
    "config_source" => "configuration",
    "interaction" => "interaction"
  }

  @links %{
    "requests" => {"call", :out},
    "exposes" => {"call", :in},
    "publishes" => {"message", :out},
    "listens" => {"message", :in},
    "writes" => {"data", :out},
    "reads" => {"data", :in},
    "handles" => {"trigger", :in},
    "requires" => {"configuration", :out},
    "provides" => {"configuration", :in},
    "uses" => {"interaction", :out},
    "offers" => {"interaction", :in}
  }

  @typedoc """
  An interaction concept: `call`, `message`, `data`, `trigger`,
  `configuration` or `interaction`.
  """
  @type concept :: String.t()

  @typedoc "The role of a realization link."
  @type role :: :in | :out

  @doc """
  The name of an element as every output shows it: with a note where
  nothing in the map defines the dataset, only statements in the code name
  it (`known_from`).

      iex> SdmapSpec.Contract.shown_name(%{name: "invoice", attributes: %{"known_from" => "sql"}})
      "invoice (known only from SQL)"

      iex> SdmapSpec.Contract.shown_name(%{name: "orders", attributes: %{}})
      "orders"
  """
  @spec shown_name(%{:name => String.t(), :attributes => map(), optional(atom()) => term()}) ::
          String.t()
  def shown_name(%{name: name} = element) do
    case known_from(element) do
      nil -> name
      note -> "#{name} (#{note})"
    end
  end

  @doc """
  The note of `shown_name/1`, or `nil`: for an output that shows it beside
  the name, in place of the technology.

      iex> SdmapSpec.Contract.known_from(%{attributes: %{"known_from" => "sql"}})
      "known only from SQL"
  """
  @spec known_from(%{:attributes => map(), optional(atom()) => term()}) :: String.t() | nil
  def known_from(%{attributes: %{"known_from" => language}}) when is_binary(language),
    do: "known only from " <> String.upcase(language)

  def known_from(_element), do: nil

  @doc """
  The contract element types, each with its concept.

      iex> SdmapSpec.Contract.concepts()["operation"]
      "call"
  """
  @spec concepts() :: %{String.t() => concept()}
  def concepts, do: @concepts

  @doc "The concept of a contract element type, or `nil` for other types."
  @spec concept(String.t()) :: concept() | nil
  def concept(type), do: Map.get(@concepts, type)

  @doc "The realization link types, each with the concept of its contract and its role."
  @spec realization_links() :: %{String.t() => {concept(), role()}}
  def realization_links, do: @links

  @categories %{
    "data" => "data",
    "call" => "control",
    "message" => "control",
    "trigger" => "control",
    "configuration" => "configuration",
    "interaction" => "human"
  }

  @typedoc "A category of concepts: `data`, `control`, `configuration` or `human`."
  @type category :: String.t()

  @doc """
  The category of a concept, for readers that group contracts coarser
  than by concept: `data` (data), `control` (call, message, trigger: what
  starts or drives code), `configuration` (configuration) or `human`
  (interaction: what a human, or a test or script in a human's place, does
  with the application).

      iex> SdmapSpec.Contract.category("message")
      "control"
  """
  @spec category(concept()) :: category()
  def category(concept), do: Map.fetch!(@categories, concept)

  @doc """
  The contract id of a contract: the value id of `[concept, technology,
  namespace, address]`, with `nil` for an unknown namespace.
  """
  @spec id(concept(), String.t(), String.t() | nil, String.t()) :: Id.t()
  def id(concept, technology, namespace, address)
      when is_binary(concept) and is_binary(technology) and
             (is_binary(namespace) or is_nil(namespace)) and is_binary(address) do
    Id.value_id([concept, technology, namespace, address])
  end

  @doc """
  The `contract` attribute of a contract element.

      iex> c = SdmapSpec.Contract.attribute("call", "http", nil, "GET /owners/{}")
      iex> Map.delete(c, "id")
      %{"concept" => "call", "technology" => "http", "namespace" => nil, "address" => "GET /owners/{}"}
  """
  @spec attribute(concept(), String.t(), String.t() | nil, String.t()) :: map()
  def attribute(concept, technology, namespace, address) do
    %{
      "concept" => concept,
      "technology" => technology,
      "namespace" => namespace,
      "address" => address,
      "id" => id(concept, technology, namespace, address)
    }
  end

  @doc """
  The key of a contract element: technology, namespace (`-` if unknown)
  and address, separated by spaces.

      iex> SdmapSpec.Contract.key("http", nil, "GET /owners/{}")
      "http - GET /owners/{}"
  """
  @spec key(String.t(), String.t() | nil, String.t()) :: String.t()
  def key(technology, namespace, address),
    do: Enum.join([technology, namespace || "-", address], " ")

  @doc """
  A namespace as the specification records it: `nil` for an unknown
  namespace, including an empty one and `-`.
  """
  @spec namespace(String.t() | nil) :: String.t() | nil
  def namespace(ns) when ns in [nil, "", "-"], do: nil
  def namespace(ns) when is_binary(ns), do: ns

  @doc """
  Whether a contract of `technology` with an unknown namespace (`nil`)
  may meet contracts of any namespace with the same address, because the
  address names the service fully: `grpc` (`package.Service/Method`), not
  `http` (`GET /orders` exists in many services).

      iex> SdmapSpec.Contract.open_namespace?("grpc")
      true
      iex> SdmapSpec.Contract.open_namespace?("http")
      false
  """
  @spec open_namespace?(String.t()) :: boolean()
  def open_namespace?(technology), do: technology == "grpc"

  @doc """
  The technologies whose namespace is the service that serves a contract,
  so that the `services` of a map can name it (see "Contracts across
  maps").

      iex> SdmapSpec.Contract.service_technologies()
      ["grpc", "http"]
  """
  @spec service_technologies() :: [String.t()]
  def service_technologies, do: ["grpc", "http"]

  @doc """
  The canonical address of an HTTP operation (technology `http`): the
  method in upper case, a space, and the canonical path.

  The canonical path starts with `/`, has no `/` at the end (unless it is
  `/`), no empty segments, and no query or fragment. A path variable is
  written `{}`: a `{…}` part (with its name and any pattern, such as
  `{id:\\d+}`) and a segment that starts with `:` (such as `:id`); adjacent
  `{}` become one. A wildcard `*` within a segment stays (repeated `*`
  become one). A segment `**` and a capture of the rest of the path
  (`{*path}`) are written `**`, and repeated `**` segments become one. A
  configuration placeholder `${…}` stays as written. See
  `SdmapSpec.Pattern` for how such paths overlap.

      iex> SdmapSpec.Contract.http_address("get", "owners/{ownerId:\\\\d+}/pets/:petId/")
      "GET /owners/{}/pets/{}"
      iex> SdmapSpec.Contract.http_address("GET", "/files/*.png")
      "GET /files/*.png"
      iex> SdmapSpec.Contract.http_address("GET", "/static/**/{*rest}")
      "GET /static/**"
  """
  @spec http_address(String.t(), String.t()) :: String.t()
  def http_address(method, path) when is_binary(method) and is_binary(path) do
    String.upcase(method) <> " " <> http_path(path)
  end

  @doc """
  The canonical address of a method in a Java API (technology `java`): the
  class with dots, `#`, the method name (`<init>` for a constructor) and
  its descriptor.

      iex> SdmapSpec.Contract.java_address("com/example/Owners", "find", "(Ljava/lang/String;)V")
      "com.example.Owners#find(Ljava/lang/String;)V"
  """
  @spec java_address(String.t(), String.t(), String.t()) :: String.t()
  def java_address(class, method, descriptor)
      when is_binary(class) and is_binary(method) and is_binary(descriptor),
      do: String.replace(class, "/", ".") <> "#" <> method <> descriptor

  @doc """
  The canonical address of a function in the API of code on the BEAM
  (technology `beam`): the module as written in Elixir source, `#`, the
  function name, `/` and the arity.

      iex> SdmapSpec.Contract.beam_address("SdmapSdk.Element", "new", 3)
      "SdmapSdk.Element#new/3"
      iex> SdmapSpec.Contract.beam_address("lists", "map", 2)
      "lists#map/2"
  """
  @spec beam_address(String.t(), String.t(), non_neg_integer()) :: String.t()
  def beam_address(module, function, arity)
      when is_binary(module) and is_binary(function) and is_integer(arity) and arity >= 0,
      do: module <> "#" <> function <> "/" <> Integer.to_string(arity)

  @doc """
  The canonical address of a gRPC method (technology `grpc`): the full
  name of the service (its proto package, a dot and the service name), `/`
  and the method name, as the `.proto` file writes them.

      iex> SdmapSpec.Contract.grpc_address("helloworld.Greeter", "SayHello")
      "helloworld.Greeter/SayHello"
  """
  @spec grpc_address(String.t(), String.t()) :: String.t()
  def grpc_address(service, method) when is_binary(service) and is_binary(method),
    do: service <> "/" <> method

  @doc """
  The canonical address of the nodes with a label in a graph database
  (technology `neo4j`): the label as a node pattern.

      iex> SdmapSpec.Contract.node_address("Movie")
      "(:Movie)"
  """
  @spec node_address(String.t()) :: String.t()
  def node_address(label) when is_binary(label), do: "(:" <> label <> ")"

  @doc """
  The canonical address of the relationships of a type in a graph
  database (technology `neo4j`): the type as a relationship pattern.

      iex> SdmapSpec.Contract.relationship_address("ACTED_IN")
      "[:ACTED_IN]"
  """
  @spec relationship_address(String.t()) :: String.t()
  def relationship_address(type) when is_binary(type), do: "[:" <> type <> "]"

  @doc """
  The namespace of a requested HTTP operation (technology `http`): the host of its
  URL in lower case, or `nil` for the machine that asks itself (`localhost`,
  `127.0.0.1`, `::1`), which names no service.

      iex> SdmapSpec.Contract.http_namespace("Inventory.example")
      "inventory.example"
      iex> SdmapSpec.Contract.http_namespace("localhost")
      nil
  """
  @spec http_namespace(String.t()) :: String.t() | nil
  def http_namespace(host) when is_binary(host) do
    host = String.downcase(host)
    if host in ~w(localhost 127.0.0.1 ::1 [::1]), do: nil, else: namespace(host)
  end

  @doc """
  The namespace of a requested gRPC method (technology `grpc`): the host
  that a channel target names, in lower case, without scheme, user info
  and port, or `nil` if the target names no host that a service could
  have (local transports such as `unix:` and `in-process:`, unresolved
  `${…}` placeholders, empty targets).

  A target is a [gRPC name](https://github.com/grpc/grpc/blob/master/doc/naming.md):
  `scheme:[//authority/]endpoint`, or `host:port` without scheme. With an
  authority and an endpoint, the endpoint names the host; with an
  authority only (Spring's `static://host:port`), the authority does. A
  list of addresses (`ipv4:10.0.0.1:50051,10.0.0.2`) gives its hosts,
  sorted and joined with commas.

      iex> SdmapSpec.Contract.grpc_namespace("dns:///Orders.Shop.svc:8443")
      "orders.shop.svc"
      iex> SdmapSpec.Contract.grpc_namespace("static://user@inventory:9090")
      "inventory"
      iex> SdmapSpec.Contract.grpc_namespace("discovery:///billing")
      "billing"
      iex> SdmapSpec.Contract.grpc_namespace("localhost:50051")
      "localhost"
      iex> SdmapSpec.Contract.grpc_namespace("unix:///tmp/grpc.sock")
      nil
  """
  @spec grpc_namespace(String.t()) :: String.t() | nil
  def grpc_namespace(target) when is_binary(target) do
    text = String.trim(target)

    if text == "" or String.contains?(text, "${"),
      do: nil,
      else: text |> grpc_endpoint() |> grpc_hosts()
  end

  @local_schemes ~w(unix unix-abstract vsock in-process inprocess self)

  # The part of a target that names the host or hosts, or nil.
  defp grpc_endpoint(text) do
    case Regex.run(~r/^([A-Za-z][A-Za-z0-9+.-]*):(.*)$/s, text) do
      [_, scheme, rest] ->
        cond do
          Regex.match?(~r/^[0-9]*$/, rest) -> text
          String.downcase(scheme) in @local_schemes -> nil
          true -> after_authority(rest)
        end

      nil ->
        text
    end
  end

  defp after_authority("//" <> rest) do
    case String.split(rest, "/", parts: 2) do
      [_authority, endpoint] when endpoint != "" -> endpoint
      [authority | _] -> authority
    end
  end

  defp after_authority(rest), do: rest

  defp grpc_hosts(nil), do: nil

  defp grpc_hosts(endpoint) do
    hosts =
      endpoint
      |> String.split(["?", "#"], parts: 2)
      |> hd()
      |> String.split(",")
      |> Enum.map(&grpc_host/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.sort()
      |> Enum.dedup()

    if hosts == [], do: nil, else: Enum.join(hosts, ",")
  end

  defp grpc_host(address) do
    address = address |> String.trim() |> String.split("@") |> List.last()

    host =
      case address do
        "[" <> rest -> rest |> String.split("]", parts: 2) |> hd()
        _ -> without_port(String.split(address, ":"), address)
      end

    String.downcase(host)
  end

  # `host:port` loses its port; a bare IPv6 address (several colons) stays.
  defp without_port([host, _port], _address), do: host
  defp without_port(_parts, address), do: address

  @doc """
  Whether a technology is the API of code (`java`, `beam`): its contracts
  are a map's exposed entry points only if the map has no others.

      iex> SdmapSpec.Contract.api?("beam")
      true
      iex> SdmapSpec.Contract.api?("http")
      false
  """
  @spec api?(String.t() | nil) :: boolean()
  def api?(technology), do: technology in ["beam", "java"]

  @doc """
  Whether a technology of `data` contracts is a relational database (`sql`),
  which a transaction that only reads keeps from storing data (`persists`).

      iex> SdmapSpec.Contract.relational?("sql")
      true
      iex> SdmapSpec.Contract.relational?("file")
      false
  """
  @spec relational?(String.t() | nil) :: boolean()
  def relational?(technology), do: technology == "sql"

  @doc """
  The exposed ones of a map's entry contracts (`operation`, `channel`,
  `trigger`), as the technology `java` defines them: those of technologies
  other than the APIs of code (`api?/1`), or, if there are none, those.
  The order is kept. `technology` gives the technology of an item.

      iex> SdmapSpec.Contract.exposed(["java", "http"], & &1)
      ["http"]
      iex> SdmapSpec.Contract.exposed(["beam", "cli"], & &1)
      ["cli"]
      iex> SdmapSpec.Contract.exposed(["java", "beam"], & &1)
      ["java", "beam"]
  """
  @spec exposed([item], (item -> String.t() | nil)) :: [item] when item: term()
  def exposed(items, technology) do
    case Enum.reject(items, &api?(technology.(&1))) do
      [] -> items
      others -> others
    end
  end

  @doc "The canonical path of `http_address/2`."
  @spec http_path(String.t()) :: String.t()
  def http_path(path) when is_binary(path) do
    segments =
      path
      |> String.split(["?", "#"], parts: 2)
      |> hd()
      |> erase_variables()
      |> String.split("/", trim: true)
      |> Enum.map(fn
        ":" <> _ -> "{}"
        "**" -> "**"
        segment -> merge_variables(segment)
      end)
      |> Enum.chunk_by(&(&1 == "**"))
      |> Enum.flat_map(fn
        ["**" | _] -> ["**"]
        other -> other
      end)

    "/" <> Enum.join(segments, "/")
  end

  defp merge_variables(segment) do
    merged = segment |> String.replace("{}{}", "{}") |> String.replace("**", "*")
    if merged == segment, do: segment, else: merge_variables(merged)
  end

  # Replaces each `{…}` (balanced, so patterns with braces stay inside)
  # by `{}`, except after `$`.
  defp erase_variables(path), do: erase(path, [], nil)

  defp erase(<<>>, acc, _prev), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  defp erase(<<?{, ?*, rest::binary>>, acc, prev) when prev != ?$ do
    erase(skip_braces(rest, 1), ["**" | acc], ?*)
  end

  defp erase(<<?{, rest::binary>>, acc, prev) when prev != ?$ do
    erase(skip_braces(rest, 1), ["{}" | acc], ?})
  end

  defp erase(<<c::utf8, rest::binary>>, acc, _prev), do: erase(rest, [<<c::utf8>> | acc], c)

  defp erase(<<b, rest::binary>>, acc, _prev), do: erase(rest, [<<b>> | acc], b)

  defp skip_braces(<<>>, _depth), do: <<>>
  defp skip_braces(<<?}, rest::binary>>, 1), do: rest
  defp skip_braces(<<?}, rest::binary>>, depth), do: skip_braces(rest, depth - 1)
  defp skip_braces(<<?{, rest::binary>>, depth), do: skip_braces(rest, depth + 1)
  defp skip_braces(<<_, rest::binary>>, depth), do: skip_braces(rest, depth)
end
