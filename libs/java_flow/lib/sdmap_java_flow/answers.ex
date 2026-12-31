# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Answers do
  @moduledoc """
  Where Java code answers a request with an error, an HTTP status of 400 or
  above: at a call that sets the status of the response, or where a function
  returns an answer that has one.

      response.sendError(503);
      return ResponseEntity.notFound().build();

  The node gets `"outcome": "error"` in the `control_flow` only where the code shows
  the status: as a number, a constant with the name of a status, or either of several.
  A `return` counts only where a method that makes answers gives the value: a number or
  a constant that a function returns is no answer. The analyzer says which methods of its
  frameworks have to do with a status (`t:methods/0`).
  """

  alias SdmapReach.Origins

  @typedoc """
  By their keys, the methods that set the status of the response, those that give an
  answer, and what a call of a method has to do with a status.
  """
  @type methods :: %{sets: Regex.t(), gives: Regex.t(), status: status()}

  @typedoc """
  What a call of a method, by its key, has to do with a status: it is an `:error`,
  it has that of what it is called `:on` or of an argument (by its place, -1 for the
  last), or none that is known (`nil`).
  """
  @type status :: (String.t() -> :error | :on | integer() | nil)

  # As HTTP and the enums of Java name them (`HttpStatus`, `Response.Status`).
  @errors MapSet.new(~w(
    BAD_REQUEST UNAUTHORIZED PAYMENT_REQUIRED FORBIDDEN NOT_FOUND METHOD_NOT_ALLOWED
    NOT_ACCEPTABLE PROXY_AUTHENTICATION_REQUIRED REQUEST_TIMEOUT CONFLICT GONE LENGTH_REQUIRED
    PRECONDITION_FAILED PAYLOAD_TOO_LARGE CONTENT_TOO_LARGE REQUEST_ENTITY_TOO_LARGE
    URI_TOO_LONG REQUEST_URI_TOO_LONG UNSUPPORTED_MEDIA_TYPE REQUESTED_RANGE_NOT_SATISFIABLE
    EXPECTATION_FAILED I_AM_A_TEAPOT MISDIRECTED_REQUEST UNPROCESSABLE_ENTITY
    UNPROCESSABLE_CONTENT LOCKED FAILED_DEPENDENCY TOO_EARLY UPGRADE_REQUIRED
    PRECONDITION_REQUIRED TOO_MANY_REQUESTS REQUEST_HEADER_FIELDS_TOO_LARGE
    UNAVAILABLE_FOR_LEGAL_REASONS INTERNAL_SERVER_ERROR NOT_IMPLEMENTED BAD_GATEWAY
    SERVICE_UNAVAILABLE GATEWAY_TIMEOUT HTTP_VERSION_NOT_SUPPORTED VARIANT_ALSO_NEGOTIATES
    INSUFFICIENT_STORAGE LOOP_DETECTED BANDWIDTH_LIMIT_EXCEEDED NOT_EXTENDED
    NETWORK_AUTHENTICATION_REQUIRED))

  @doc """
  The flow with the marks. A call that sets the status has none if the code may set one
  after it that is no error, or not known.
  """
  @spec mark(map() | nil, methods()) :: map() | nil
  def mark(%{"nodes" => [_ | _] = nodes} = flow, methods) do
    at = {List.to_tuple(nodes), methods}
    indexed = Enum.with_index(nodes)

    sets = for {%{"kind" => "call", "method" => key}, i} <- indexed, key =~ methods.sets, do: i
    {errors, others} = Enum.split_with(sets, &error?(%{"node" => &1}, at))

    returns =
      for {%{"kind" => "return", "value" => value}, i} <- indexed,
          answer?(value, at) and error?(value, at),
          do: i

    case Map.new(last(errors, others, flow) ++ returns, &{&1, true}) do
      none when none == %{} -> flow
      marks -> %{flow | "nodes" => for({node, i} <- indexed, do: marked(node, marks[i]))}
    end
  end

  def mark(flow, _methods), do: flow

  defp marked(node, nil), do: node
  defp marked(node, true), do: Map.put(node, "outcome", "error")

  # Those from which no other one is reached.
  defp last(errors, others, _flow) when errors == [] or others == [], do: errors

  defp last(errors, others, flow) do
    back = Enum.group_by(flow["edges"], & &1["to"], & &1["from"])
    before = Origins.leading(Enum.flat_map(others, &(back[&1] || [])), back)
    Enum.reject(errors, &is_map_key(before, &1))
  end

  defp answer?(%{"one_of" => values}, at), do: Enum.all?(values, &answer?(&1, at))

  defp answer?(%{"node" => i}, {nodes, methods}) when i < tuple_size(nodes),
    do: (elem(nodes, i)["method"] || "") =~ methods.gives

  defp answer?(_value, _at), do: false

  # Whether each status that a value may have is an error. Many ways through the code
  # may lead to the same value: each is looked at once.
  defp error?(value, at), do: errors?([value], at, %{}, false)

  defp errors?([], _at, _seen, found?), do: found?

  defp errors?([value | rest], at, seen, found?) when is_map_key(seen, value),
    do: errors?(rest, at, seen, found?)

  defp errors?([value | rest], at, seen, found?) do
    case behind(value, at) do
      true -> errors?(rest, at, seen, true)
      false -> false
      values -> errors?(values ++ rest, at, Map.put(seen, value, true), found?)
    end
  end

  # Whether a value is an error, or the values that tell it.
  defp behind(%{"constant" => constant}, _at),
    do: match?({status, ""} when status >= 400, Integer.parse(constant))

  defp behind(%{"static" => field}, _at),
    do: (field |> String.split("#") |> List.last()) in @errors

  defp behind(%{"one_of" => values}, _at), do: values

  defp behind(%{"node" => i}, {nodes, %{status: status}}) when i < tuple_size(nodes) do
    node = elem(nodes, i)

    case status.(node["method"] || "") do
      nil -> false
      :error -> true
      :on -> [node["on"]]
      i -> [Enum.at(node["from"] || [], i)]
    end
  end

  defp behind(_value, _at), do: false
end
