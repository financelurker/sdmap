# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity.Names do
  @moduledoc """
  Names of structures and fields as tokens that compare across
  technologies: `customerId`, `customer_id`, `CUSTOMER_ID` and
  `CustomerID` all give `["customer", "id"]`.

  Each token is lower case and mapped to its canonical word by a small
  dictionary of abbreviations and synonyms, in English and German
  (`nr`, `no` and `number` give `number`; `client` and `kunde` give
  `customer`). The dictionary is part of the model: changing it changes
  `version/0`.
  """

  @version "1"

  # Words that mean the same in field and structure names, by canonical
  # word. Kept small and general; domain words belong to a project.
  @synonyms %{
    "number" => ~w(nr no num nummer),
    "identifier" => ~w(ident),
    "customer" => ~w(client kunde),
    "amount" => ~w(amt betrag total sum summe),
    "quantity" => ~w(qty qnt menge anzahl count cnt),
    "price" => ~w(preis),
    "address" => ~w(addr adresse anschrift),
    "description" => ~w(desc descr beschreibung),
    "name" => ~w(nm bezeichnung),
    "date" => ~w(dt datum),
    "time" => ~w(zeit),
    "created" => ~w(creation erstellt angelegt),
    "updated" => ~w(modified changed geaendert),
    "status" => ~w(state zustand),
    "type" => ~w(kind typ art),
    "email" => ~w(mail),
    "phone" => ~w(tel telephone telefon),
    "first" => ~w(given),
    "last" => ~w(family surname),
    "order" => ~w(bestellung auftrag),
    "product" => ~w(artikel),
    "currency" => ~w(waehrung ccy),
    "city" => ~w(ort stadt town),
    "street" => ~w(strasse),
    "zip" => ~w(postcode postal plz),
    "country" => ~w(land),
    "user" => ~w(benutzer),
    "account" => ~w(konto),
    "message" => ~w(msg nachricht)
  }

  @canonical (for {word, others} <- @synonyms, other <- others, into: %{} do
                {other, word}
              end)

  # Suffixes that say how a structure is used, not what it holds.
  @role_words ~w(dto entity record model data request response reply message msg
                 table view vo bean pojo info details payload event command)

  @doc "The version of the dictionary, part of the model name."
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  The canonical tokens of a name.

      iex> SdmapSimilarity.Names.tokens("customerNr")
      ["customer", "number"]
      iex> SdmapSimilarity.Names.tokens("CUSTOMER_ID")
      ["customer", "id"]
      iex> SdmapSimilarity.Names.tokens("HTTPStatusCode2")
      ["http", "status", "code", "2"]
      iex> SdmapSimilarity.Names.tokens("order_addresses")
      ["order", "address"]
  """
  @spec tokens(String.t()) :: [String.t()]
  def tokens(name) do
    name
    |> split()
    |> Enum.map(&String.downcase/1)
    |> Enum.map(&singular/1)
    |> Enum.map(&Map.get(@canonical, &1, &1))
  end

  # English plurals of the simple kinds: `customers`, `addresses`,
  # `categories`; not `status` or `address`.
  defp singular(word) do
    cond do
      String.length(word) <= 3 -> word
      String.ends_with?(word, "ies") -> String.slice(word, 0..-4//1) <> "y"
      String.ends_with?(word, ["sses", "xes", "ches", "shes"]) -> String.slice(word, 0..-3//1)
      String.ends_with?(word, ["ss", "us", "is"]) -> word
      String.ends_with?(word, "s") -> String.slice(word, 0..-2//1)
      true -> word
    end
  end

  @doc """
  The tokens of a structure's name, without the words that only say how
  it is used (`Dto`, `Entity`, `Request`, …), unless nothing else is left.

      iex> SdmapSimilarity.Names.structure_tokens("CustomerDto")
      ["customer"]
      iex> SdmapSimilarity.Names.structure_tokens("shop.customer_account")
      ["customer", "account"]
  """
  @spec structure_tokens(String.t()) :: [String.t()]
  def structure_tokens(name) do
    tokens = name |> simple_name() |> tokens()

    case Enum.reject(tokens, &(&1 in @role_words)) do
      [] -> tokens
      kept -> kept
    end
  end

  @doc """
  The tokens of a field's name within its structure: without a leading
  prefix that repeats the structure's name (`order_id` in `Order` is `id`),
  unless nothing else is left.

      iex> SdmapSimilarity.Names.field_tokens("order_id", ["order"])
      ["id"]
      iex> SdmapSimilarity.Names.field_tokens("order", ["order"])
      ["order"]
  """
  @spec field_tokens(String.t(), [String.t()]) :: [String.t()]
  def field_tokens(name, structure_tokens) do
    tokens = tokens(name)

    if structure_tokens != [] and List.starts_with?(tokens, structure_tokens) and
         length(tokens) > length(structure_tokens),
       do: Enum.drop(tokens, length(structure_tokens)),
       else: tokens
  end

  # The last part of a qualified name: after the last `.`, `$` or `/`.
  defp simple_name(name), do: name |> String.split([".", "$", "/"]) |> List.last()

  # Splits at `_`, `-`, spaces and other separators, between a lower case
  # letter or digit and an upper case letter, before the last capital of a
  # run of capitals followed by a lower case letter, and between letters
  # and digits.
  defp split(name) do
    ~r/[A-Z]+(?=[A-Z][a-z])|[A-Z]?[a-z]+|[A-Z]+|[0-9]+/u
    |> Regex.scan(name)
    |> List.flatten()
  end
end
