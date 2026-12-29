# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.Carries do
  @moduledoc """
  The roles of a `carries` link from an operation or a channel, as the
  data model defines them.

  There is at most one link of a type between two elements, so a class
  that an operation takes and gives (such as an owner that a `PUT` takes
  and returns) has one link with the role `both`. `many` is `true` where
  the link's roles carry a sequence; with `both`, where only one side
  does, it names that side (`request` or `response`).
  """

  @typedoc "A role of a `carries` link: `request`, `response` or `message`."
  @type role :: String.t()

  @doc """
  The roles the attributes of a `carries` link stand for, each with
  whether it carries a sequence, in the order request, response, message.

      iex> SdmapSpec.Carries.roles(%{"role" => "both", "many" => "response"})
      [{"request", false}, {"response", true}]

      iex> SdmapSpec.Carries.roles(%{"role" => "message", "many" => true})
      [{"message", true}]

      iex> SdmapSpec.Carries.roles(%{"input" => ["name"]})
      []
  """
  @spec roles(map()) :: [{role(), boolean()}]
  def roles(%{"role" => "both"} = attributes) do
    many = attributes["many"]
    for role <- ["request", "response"], do: {role, many == true or many == role}
  end

  def roles(%{"role" => role} = attributes) when role in ["request", "response", "message"],
    do: [{role, attributes["many"] == true}]

  def roles(_attributes), do: []

  @doc """
  For each side of a `carries` link, whether it is what the contract gives
  back (a response) rather than what it takes or sends; one `false` for a
  link without a role, such as from an interaction or a dataset.

      iex> SdmapSpec.Carries.responses(%{"role" => "both"})
      [false, true]

      iex> SdmapSpec.Carries.responses(%{})
      [false]
  """
  @spec responses(map()) :: [boolean()]
  def responses(attributes) do
    case roles(attributes) do
      [] -> [false]
      roles -> roles |> Enum.map(&(elem(&1, 0) == "response")) |> Enum.uniq()
    end
  end

  @doc """
  The attributes of one `carries` link for the roles a class has on an
  operation or a channel, each with whether it carries a sequence; the
  inverse of `roles/1`.

      iex> SdmapSpec.Carries.attributes([{"response", true}, {"request", false}])
      %{"role" => "both", "many" => "response"}

      iex> SdmapSpec.Carries.attributes([{"request", false}])
      %{"role" => "request"}
  """
  @spec attributes([{role(), boolean()}, ...]) :: map()
  def attributes(roles) do
    by_role =
      Enum.reduce(roles, %{}, fn {role, many}, acc ->
        Map.update(acc, role, many, &(&1 or many))
      end)

    case by_role do
      %{"request" => request, "response" => response} ->
        many =
          cond do
            request and response -> true
            request -> "request"
            response -> "response"
            true -> nil
          end

        with_many(%{"role" => "both"}, many)

      _ ->
        [{role, many}] = Enum.to_list(by_role)
        with_many(%{"role" => role}, many)
    end
  end

  defp with_many(attributes, many) when many in [nil, false], do: attributes
  defp with_many(attributes, many), do: Map.put(attributes, "many", many)
end
