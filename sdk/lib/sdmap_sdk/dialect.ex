# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect do
  @moduledoc """
  Behaviour of dialects: hooks that run inside the analyzer of their base
  language, such as Thymeleaf or htmx inside the `html` analyzer, and later
  React or Vue inside the `js` analyzer.

  The base analyzer parses each document once and hands the whole tree to
  every dialect of its language that applies (`run/3`). A dialect reads the
  tree, and read-only what earlier analyzers found (the elements and links
  in the `SdmapSdk.Dialect.Context`), and returns what it recognized as a
  `SdmapSdk.Dialect.Result`: offers, addresses, bindings, marks, fragments,
  includes, enrichments and diagnostics. The base analyzer turns these into the elements and
  links of the map, with `SdmapSdk.Ui`; a dialect never builds the elements of
  the document itself, because their keys depend on what every dialect
  says (a local name may be a field binding).

  ## Trees and nodes

  The tree is abstract to this behaviour (`t:tree/0`): its form, and how a
  node is referred to (`t:node_ref/0`), are defined and documented by the
  base analyzer of the language, together with the version of the parser
  that builds it. Every entry of a result names the node it is about; the
  base analyzer maps nodes to the elements it builds.

  ## Prefixes and order

  A dialect claims the attribute prefixes it owns, such as `th:` and
  `data-th-` (`c:prefixes/0`). The base analyzer reports an attribute with
  a claimed prefix that the owning dialect does not recognize as
  `unknown_dialect_attribute`. Several dialects may work on the same
  document; a dialect may read attributes that another one owns (an
  integration such as `thymeleaf_spring` reads `th:` attributes and owns
  none). Two dialects that claim the same prefix, or one prefix that
  starts another, are a reported conflict (`order/1`): both still run, and
  the prefix belongs to the first by type.

  Dialects run one after another in a fixed order, by type. A dialect does
  not see the results of the others, so the order never changes what a
  dialect finds; it only fixes the order of what the base analyzer gets.

  ## Preparing

  A dialect is called for each document. What it needs of the map for
  every document, such as the templates by name, it builds once in
  `c:prepare/1` and looks up in the context's `prepared`. Going through the
  elements or links of the context for each document would make the run
  time grow with the documents times the size of the map.

  ## Rules

  Like an analyzer, a dialect is a pure function of its input. It MUST NOT
  read the network, the clock or the environment, nor files other than
  through the document's `read` function (files of the same artifact,
  such as a message bundle), and MUST return
  the same result for the same input, whatever order its input lists are
  in. It only parses: it never executes or loads the document, its
  expressions or its scripts, and treats the text in them as data. A
  problem with part of a document is a diagnostic, and the dialect goes on;
  an error stops only this dialect for this document. Diagnostics and
  warnings never contain code, secrets or configuration values.
  """

  alias SdmapSdk.Diagnostic
  alias SdmapSdk.Dialect.{Context, Document, Result}

  @typedoc "A parsed document, in the form that the base analyzer defines."
  @type tree :: term()

  @typedoc "A reference to a node of a tree, in the form that the base analyzer defines."
  @type node_ref :: term()

  @typedoc "A dialect module and its options from the configuration."
  @type entry :: {module(), map()}

  @doc "The dialect type, as used in the configuration, such as `thymeleaf`."
  @callback type() :: String.t()

  @doc "The SDK version the dialect was written for. See `SdmapSdk.compatible?/1`."
  @callback sdk_version() :: String.t()

  @doc "The language of the base analyzer it runs in, such as `html` or `js`."
  @callback language() :: String.t()

  @doc """
  The attribute prefixes the dialect owns, such as `["data-th-", "th:"]`:
  lower case, ending in `:` or `-`. May be empty.
  """
  @callback prefixes() :: [String.t()]

  @doc """
  Checks the dialect's `options` from the configuration. Errors carry JSON
  Pointers relative to the options object.
  """
  @callback validate_options(options :: map()) :: :ok | {:error, [SdmapSpec.error()]}

  @doc """
  Whether the dialect applies to this run, given what earlier analyzers
  found, such as whether `thymeleaf-spring` is in the artifact. It MUST be
  a pure and cheap function of the context. A dialect that does not
  implement it always applies.
  """
  @callback applies?(Context.t()) :: boolean()

  @doc """
  Builds what the dialect needs of the context for every document, such as
  an index of the elements it looks up. Its other callbacks, except
  `c:applies?/1`, get it as the context's `prepared`. It is called once for
  all documents, and only if the dialect applies. It MUST be a pure
  function of the context. Processes that analyze documents at the same
  time each get a copy, so it should hold ids rather than elements.
  """
  @callback prepare(Context.t()) :: term()

  @doc "Analyzes one document and returns what the dialect recognized."
  @callback analyze(Document.t(), Context.t()) ::
              {:ok, Result.t()} | {:error, Diagnostic.t()}

  @doc """
  Whether the template engine reads the document of this `key` (as the
  base analyzer keys documents) so that a start tag ending in `/>`
  closes the element, whatever its name, as Thymeleaf's parser does.
  The base analyzer then parses it that way. It MUST be a pure and cheap
  function of `key` and the context, with the dialect's `options` (such
  as the templates that earlier analyzers found). A dialect that does
  not implement it says no.
  """
  @callback self_closing?(key :: String.t(), Context.t()) :: boolean()

  @doc """
  Rebuilds the document's tree as the template engine would before it is
  shown, such as by putting a fragment called with constant arguments in
  place of the call. Returns the new tree, in the base analyzer's form,
  and diagnostics about nodes of it (such as a call left in place at a
  limit). The base analyzer runs every dialect on the new tree. It MUST
  only parse, never evaluate, and MUST bound what it adds. A dialect that
  does not implement it leaves the tree as it is.
  """
  @callback expand(Document.t(), Context.t()) ::
              {:ok, tree(), [SdmapSdk.Dialect.UiDiagnostic.t()]}

  @optional_callbacks applies?: 1, prepare: 1, self_closing?: 2, expand: 2

  @prefix ~r/^[a-z][a-z0-9_.:-]*[:-]$/

  @doc """
  Puts dialects in their fixed order, by type, without repeats, and checks
  their prefixes. Returns the ordered dialects and warnings:
  `:invalid_dialect_prefix` for a prefix that is not lower case or does
  not end in `:` or `-` (the prefix is ignored), and
  `:dialect_prefix_conflict` for two dialects that claim the same prefix
  or one that starts another. The order does not depend on the input
  order.
  """
  @spec order([entry()]) :: {[entry()], [Diagnostic.t()]}
  def order(entries) do
    ordered =
      entries
      |> Enum.sort_by(fn {m, o} -> {m.type(), inspect(m), o} end)
      |> Enum.uniq_by(fn {m, _} -> m end)

    invalid =
      for {m, _} <- ordered,
          p <- Enum.sort(m.prefixes()),
          not valid_prefix?(p),
          do:
            Diagnostic.warning(
              :invalid_dialect_prefix,
              "Dialect #{m.type()} claims an invalid attribute prefix; it is ignored",
              %{"dialect" => m.type(), "prefix" => to_string(p)}
            )

    claims = for {m, _} <- ordered, p <- valid_prefixes(m), do: {p, m.type()}

    conflicts =
      for {{p1, t1}, i} <- Enum.with_index(claims),
          {p2, t2} <- Enum.drop(claims, i + 1),
          t1 != t2,
          String.starts_with?(p1, p2) or String.starts_with?(p2, p1),
          do:
            Diagnostic.warning(
              :dialect_prefix_conflict,
              "Dialects #{t1} and #{t2} claim overlapping attribute prefixes; #{t1} owns them",
              %{"dialects" => "#{t1} #{t2}", "prefixes" => Enum.join(Enum.sort([p1, p2]), " ")}
            )

    {ordered, invalid ++ conflicts}
  end

  @doc """
  The type of the dialect that owns an attribute, by its prefix, or `nil`
  if none claims it. Attribute names are compared in lower case. Where
  prefixes conflict, the first dialect by type owns it.
  """
  @spec owner([entry()], String.t()) :: String.t() | nil
  def owner(entries, attribute) do
    name = String.downcase(attribute)
    {ordered, _} = order(entries)

    Enum.find_value(ordered, fn {m, _} ->
      if Enum.any?(valid_prefixes(m), &String.starts_with?(name, &1)), do: m.type()
    end)
  end

  @doc """
  Asks each dialect once whether it applies, lets those that do prepare
  (`c:prepare/1`), and returns the context with what they answered. A base
  analyzer calls it once, before its first document, and hands the
  context to `run/3`, `expand/3` and `self_closing?/4`; for a dialect that
  is not prepared, these do it themselves, on every call.
  """
  @spec prepare([entry()], Context.t()) :: Context.t()
  def prepare(entries, %Context{} = context) do
    prepared =
      for {m, options} = entry <- entries, not is_map_key(context.dialects, entry) do
        own = %{context | options: options || %{}}
        {entry, guarded(fn -> if applies?(m, own), do: {:applies, prepared(m, own)} end)}
      end

    %{context | dialects: Map.merge(context.dialects, Map.new(prepared))}
  end

  defp prepared(m, context),
    do: if(function_exported?(m, :prepare, 1), do: m.prepare(context))

  # The context as a dialect gets it, `nil` if it does not apply.
  defp own_context({_, options} = entry, context) do
    case context.dialects[entry] do
      {:ok, {:applies, prepared}} ->
        {:ok, %{context | options: options || %{}, prepared: prepared}}

      other ->
        other
    end
  end

  @doc """
  Runs the dialects of `document`'s language that apply on it, in their
  fixed order (`order/1`), and returns `{results, warnings}`: one
  `{type, result}` per dialect that ran, with its result sorted
  (`SdmapSdk.Dialect.Result.sort/1`), and the warnings of the run.

  The context's `options` are set to each dialect's own. A dialect whose
  `applies?/1`, `prepare/1` or `analyze/2` raises or exits, or whose `analyze/2`
  returns an error or something other than a result, is reported as
  `:dialect_failed` with the document's location and left out for this
  document; the others still run. Warnings of the dialects
  themselves are in their results.
  """
  @spec run([entry()], Document.t(), Context.t()) ::
          {[{String.t(), Result.t()}], [Diagnostic.t()]}
  def run(entries, %Document{} = document, %Context{} = context) do
    {ordered, _} = order(entries)
    entries = Enum.filter(ordered, fn {m, _} -> m.language() == document.language end)
    context = prepare(entries, context)

    entries
    |> Enum.reduce({[], []}, fn {m, _} = entry, acc ->
      step(m, document, own_context(entry, context), acc)
    end)
    |> then(fn {results, warnings} -> {Enum.reverse(results), Enum.reverse(warnings)} end)
  end

  @doc """
  Whether any dialect of `language` that applies to this run reads the
  document of `key` with `/>` closing every element (see
  `c:self_closing?/2`). A dialect that raises counts as no.
  """
  @spec self_closing?([entry()], String.t(), String.t(), Context.t()) :: boolean()
  def self_closing?(entries, language, key, %Context{} = context) do
    entries = implementing(entries, language, :self_closing?)
    context = prepare(entries, context)

    Enum.any?(entries, fn {m, _} = entry -> closes?(m, key, own_context(entry, context)) end)
  end

  defp closes?(m, key, {:ok, %Context{} = context}),
    do: guarded(fn -> m.self_closing?(key, context) end) == {:ok, true}

  defp closes?(_m, _key, _skipped_or_failed), do: false

  @doc """
  Lets the dialects of `document`'s language that apply and implement
  `c:expand/2` rebuild its tree, one after another in their fixed order
  (`order/1`). Returns the document with the last tree, the diagnostics
  of each dialect that expanded (`{type, diagnostics}`), and warnings: a
  dialect that raises, exits or returns something else is reported as
  `:dialect_failed`, and the tree stays as it was before it.
  """
  @spec expand([entry()], Document.t(), Context.t()) ::
          {Document.t(), [{String.t(), [SdmapSdk.Dialect.UiDiagnostic.t()]}], [Diagnostic.t()]}
  def expand(entries, %Document{} = document, %Context{} = context) do
    {ordered, _} = order(entries)
    entries = implementing(ordered, document.language, :expand)
    context = prepare(entries, context)

    entries
    |> Enum.reduce({document, [], []}, fn {m, _} = entry, acc ->
      expand_step(m, own_context(entry, context), acc)
    end)
    |> then(fn {doc, found, warnings} -> {doc, Enum.reverse(found), Enum.reverse(warnings)} end)
  end

  # The dialects of the language with the optional callback of two arguments.
  defp implementing(entries, language, callback) do
    Enum.filter(entries, fn {m, _} ->
      Code.ensure_loaded(m)
      m.language() == language and function_exported?(m, callback, 2)
    end)
  end

  defp expand_step(_m, {:ok, nil}, acc), do: acc

  defp expand_step(m, {:error, reason}, {doc, found, warnings}),
    do: {doc, found, [failed(m, doc, reason) | warnings]}

  defp expand_step(m, {:ok, context}, {doc, found, warnings}) do
    case guarded(fn -> m.expand(doc, context) end) do
      {:ok, {:ok, tree, ds}} when is_list(ds) ->
        {%{doc | tree: tree}, [{m.type(), ds} | found], warnings}

      {:ok, _} ->
        {doc, found, [failed(m, doc, "returned an invalid tree") | warnings]}

      {:error, reason} ->
        {doc, found, [failed(m, doc, reason) | warnings]}
    end
  end

  defp step(m, document, {:ok, %Context{} = context}, acc), do: analyze(m, document, context, acc)
  defp step(_m, _document, {:ok, nil}, acc), do: acc

  defp step(m, document, {:error, reason}, {results, warnings}),
    do: {results, [failed(m, document, reason) | warnings]}

  defp applies?(m, context) do
    Code.ensure_loaded(m)
    if function_exported?(m, :applies?, 1), do: m.applies?(context) == true, else: true
  end

  defp analyze(m, document, context, {results, warnings}) do
    case guarded(fn -> m.analyze(document, context) end) do
      {:ok, {:ok, %Result{} = result}} ->
        {[{m.type(), Result.sort(result)} | results], warnings}

      {:ok, {:error, %Diagnostic{} = d}} ->
        {results, [failed(m, document, d.message) | warnings]}

      {:ok, _} ->
        {results, [failed(m, document, "returned an invalid result") | warnings]}

      {:error, reason} ->
        {results, [failed(m, document, reason) | warnings]}
    end
  end

  defp guarded(fun) do
    {:ok, fun.()}
  rescue
    e -> {:error, "raised #{inspect(e.__struct__)}"}
  catch
    kind, _ -> {:error, "failed with #{kind}"}
  end

  defp failed(m, document, reason) do
    Diagnostic.warning(
      :dialect_failed,
      "Dialect #{m.type()} failed on this document: #{reason}",
      %{"dialect" => m.type(), "source" => document.source, "item" => document.item}
      |> then(fn l -> if document.path, do: Map.put(l, "path", document.path), else: l end)
    )
  end

  defp valid_prefix?(p), do: is_binary(p) and Regex.match?(@prefix, p)

  defp valid_prefixes(m), do: m.prefixes() |> Enum.filter(&valid_prefix?/1) |> Enum.uniq()
end
