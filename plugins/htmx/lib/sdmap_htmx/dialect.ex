# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtmx.Dialect do
  @moduledoc ~S"""
  Dialect `htmx` of the `html` analyzer (`SdmapSdk.Dialect`): reads the
  requests that [htmx](https://htmx.org/) attributes send. Attributes are
  written `hx-x` or `data-hx-x`. Nothing is evaluated: a URL is read as
  written, and what is not a path of the application is reported.

  | Attribute | Result |
  |---|---|
  | `hx-get`, `hx-post`, `hx-put`, `hx-patch`, `hx-delete` | a request of that method to the URL, which replaces the node's own (htmx takes over its click or submit): a path of the application (`/…`) is an `http` address that the node `requests` and a `web` interaction it offers; a URL of another host is only requested, in that host's namespace; a relative or empty URL, or one with template syntax (`${`, `{{`, `#{`), is `unresolved_address` with the attribute's name |
  | `hx-trigger` | the event of the offer (`event`): the first event that a human causes, without modifiers and filters. If every trigger is one that no human causes (`load`, `revealed`, `intersect`, `every …`), the node only requests, and offers nothing. Without it, the default of htmx: `submit` for a form, `change` for `input`, `select` and `textarea`, `click` otherwise |
  | `hx-target`, `hx-swap` | the hints `target` (as written) and `swap` (its first word) of the offers, from the node or the nearest node above it, since htmx inherits them |
  | `hx-on:…`, `hx-on-…`, `hx-on` | `script_not_analyzed` with the attribute's name: the code is not read |
  | other attributes of htmx 2 | nothing: they do not change what is requested |
  | anything else | `unknown_dialect_attribute`, once per name and document |

  The dialect has no options and applies to every run; a document
  without htmx attributes gives an empty result.
  """

  @behaviour SdmapSdk.Dialect

  alias SdmapHtml.{Element, Tree, Url}
  alias SdmapSdk.Dialect.{Address, Result, UiDiagnostic}
  alias SdmapSpec.Contract

  @verbs %{
    "hx-get" => "GET",
    "hx-post" => "POST",
    "hx-put" => "PUT",
    "hx-patch" => "PATCH",
    "hx-delete" => "DELETE"
  }

  # Attributes of htmx 2 that do not change what is requested, or that
  # are read as hints.
  @known ~w(hx-boost hx-confirm hx-disable hx-disabled-elt hx-disinherit hx-encoding hx-ext
            hx-headers hx-history hx-history-elt hx-include hx-indicator hx-inherit hx-params
            hx-preserve hx-prompt hx-push-url hx-replace-url hx-request hx-select hx-select-oob
            hx-swap hx-swap-oob hx-sync hx-target hx-trigger hx-validate hx-vals hx-vars)

  # Triggers that no human causes.
  @automatic ~w(load revealed intersect every)

  @max_hint 200

  @impl true
  def type, do: "htmx"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def language, do: "html"

  @impl true
  def prefixes, do: ["data-hx-", "hx-"]

  @impl true
  def validate_options(options) do
    case options |> Map.keys() |> Enum.sort() do
      [] -> :ok
      keys -> {:error, for(k <- keys, do: {"/" <> k, "is not an option of the htmx dialect"})}
    end
  end

  @impl true
  def analyze(document, _context) do
    elements = for %Element{} = e <- Tree.nodes(document.tree), do: e
    parents = parents(document.tree.children, nil, %{})
    by_id = Map.new(elements, &{&1.id, &1})
    ctx = %{parents: parents, by_id: by_id}

    {addresses, diagnostics} =
      elements
      |> Enum.flat_map(&requests(&1, ctx))
      |> Enum.split_with(&match?(%Address{}, &1))

    {:ok,
     %Result{
       addresses: addresses,
       diagnostics: diagnostics ++ scripts(elements) ++ unknown(elements)
     }}
  end

  ## Requests

  defp requests(el, ctx) do
    for {name, a} <- htmx(el), Map.has_key?(@verbs, name) do
      request(el, a, Map.fetch!(@verbs, name), ctx)
    end
  end

  defp request(el, a, method, ctx) do
    url = String.trim(a.value)

    case if(template?(url), do: :template, else: Url.classify(url)) do
      {:local, path} ->
        {event, offer?} = trigger(el)

        %Address{
          node: el.id,
          technology: "http",
          address: Contract.http_address(method, path),
          mode: :replaces,
          offer: offer?,
          hints: hints(el, event, ctx)
        }

      {:external, host, path} ->
        %Address{
          node: el.id,
          technology: "http",
          namespace: host,
          address: Contract.http_address(method, path),
          mode: :replaces
        }

      _ ->
        %UiDiagnostic{
          code: "unresolved_address",
          node: el.id,
          detail: a.name,
          line: a.line,
          column: a.column
        }
    end
  end

  defp template?(url), do: String.contains?(url, ["${", "{{", "\#{"])

  # The event of the offer, and whether a human starts the request.
  defp trigger(el) do
    case attribute(el, "hx-trigger") do
      nil ->
        {default_event(el), true}

      a ->
        events =
          a.value
          |> String.split(",")
          |> Enum.map(&event/1)
          |> Enum.reject(&(&1 == nil))

        case Enum.reject(events, &(&1 in @automatic)) do
          [first | _] -> {first, true}
          [] when events == [] -> {default_event(el), true}
          [] -> {nil, false}
        end
    end
  end

  # The event name of one trigger, without its filter and modifiers.
  defp event(spec) do
    case spec |> String.trim() |> String.split(~r/\s+/, parts: 2) do
      [""] -> nil
      [name | _] -> name |> String.split("[", parts: 2) |> hd() |> nonempty()
    end
  end

  defp default_event(%Element{name: "form"}), do: "submit"

  defp default_event(%Element{name: name}) when name in ["input", "select", "textarea"],
    do: "change"

  defp default_event(_el), do: "click"

  defp hints(el, event, ctx) do
    target = inherited(el, "hx-target", ctx)
    swap = inherited(el, "hx-swap", ctx)

    %{
      "event" => event,
      "target" => target && target.value |> String.trim() |> String.slice(0, @max_hint),
      "swap" => swap && swap.value |> String.split() |> List.first()
    }
    |> Enum.reject(fn {_, v} -> v in [nil, ""] end)
    |> Map.new()
  end

  # The attribute at the node or the nearest node above it that has it.
  defp inherited(nil, _name, _ctx), do: nil

  defp inherited(el, name, ctx) do
    attribute(el, name) || inherited(ctx.by_id[ctx.parents[el.id]], name, ctx)
  end

  ## Diagnostics

  defp scripts(elements) do
    for el <- elements, {name, a} <- htmx(el), handler?(name) do
      %UiDiagnostic{
        code: "script_not_analyzed",
        node: el.id,
        detail: a.name,
        line: a.line,
        column: a.column
      }
    end
  end

  defp handler?("hx-on"), do: true
  defp handler?("hx-on:" <> _), do: true
  defp handler?("hx-on-" <> _), do: true
  defp handler?(_), do: false

  defp unknown(elements) do
    for el <- elements,
        {name, a} <- htmx(el),
        not Map.has_key?(@verbs, name),
        name not in @known,
        not handler?(name) do
      a
    end
    |> Enum.uniq_by(& &1.name)
    |> Enum.map(fn a ->
      %UiDiagnostic{
        code: "unknown_dialect_attribute",
        detail: a.name,
        line: a.line,
        column: a.column
      }
    end)
  end

  ## Attributes

  # The htmx attributes of a node, by their name without `data-`.
  defp htmx(el) do
    for a <- el.attributes, name = canonical(a.name), name != nil, do: {name, a}
  end

  defp canonical("data-hx-" <> rest), do: "hx-" <> rest
  defp canonical("hx-" <> _ = name), do: name
  defp canonical(_), do: nil

  defp attribute(el, name) do
    Enum.find_value(htmx(el), fn {n, a} -> if n == name, do: a end)
  end

  defp parents(nodes, parent, acc) do
    Enum.reduce(nodes, acc, fn
      %Element{id: id, children: children}, acc -> parents(children, id, Map.put(acc, id, parent))
      node, acc -> Map.put(acc, node.id, parent)
    end)
  end

  defp nonempty(""), do: nil
  defp nonempty(s), do: s
end
