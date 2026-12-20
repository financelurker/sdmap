# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml.TreeBuilder do
  @moduledoc """
  Builds the simplified tree from the tokens of `SdmapHtml.Tokenizer`.

  It follows the rules of the WHATWG HTML standard that decide which
  element a node belongs to: void elements, raw text elements, implied end
  tags (`p`, `li`, `dt`/`dd`, `option`, table rows and cells and others),
  scopes for end tags, and SVG and MathML. It does not add elements that
  are not in the source (no implied `html`, `head`, `body` or `tbody`),
  and it does not move nodes (no adoption agency for misnested formatting
  elements, no foster parenting in tables). `SdmapHtml` describes the
  differences.
  """

  alias SdmapHtml.{Comment, Doctype, Element, Text, Tokenizer}

  @void ~w(area base br col embed hr img input keygen link meta param source track wbr)
  @rcdata ~w(textarea title)
  @rawtext ~w(iframe noembed noframes style xmp)

  @optional_end ~w(body caption colgroup dd dt head html li optgroup option p rb rp rt rtc tbody td
                   tfoot th thead tr)

  @closes_p ~w(address article aside blockquote center details dialog dir div dl fieldset
               figcaption figure footer form h1 h2 h3 h4 h5 h6 header hgroup hr listing main menu
               nav ol p plaintext pre search section summary table ul xmp)

  @headings ~w(h1 h2 h3 h4 h5 h6)

  @special ~w(address applet area article aside base basefont bgsound blockquote body br button
              caption center col colgroup dd details dir div dl dt embed fieldset figcaption figure
              footer form frame frameset h1 h2 h3 h4 h5 h6 head header hgroup hr html iframe img
              input keygen li link listing main marquee menu meta nav noembed noframes noscript
              object ol p param plaintext pre script search section select source style summary
              table tbody td template textarea tfoot th thead title tr track ul wbr xmp)

  @default_scope ~w(applet caption html marquee object table td template th)
  @table_scope ~w(html table template)
  @table_end ~w(caption colgroup table tbody td tfoot th thead tr)

  @svg_integration ~w(desc foreignobject title)
  @math_integration ~w(annotation-xml mi mn mo ms mtext)

  # HTML start tags that end SVG or MathML content.
  @breakout ~w(b big blockquote body br center code dd div dl dt em embed h1 h2 h3 h4 h5 h6 head hr
               i img li listing menu meta nobr ol p pre ruby s small span strike strong sub sup
               table tt u ul var)

  @doc """
  Reads all tokens of `tokenizer` and builds the tree. Options:
  `:max_depth` and `:max_nodes`. Returns the top-level nodes, the number
  of nodes, and the tokenizer with all diagnostics.
  """
  @spec build(Tokenizer.t(), keyword()) ::
          {[SdmapHtml.tree_node()], non_neg_integer(), Tokenizer.t()}
  def build(tokenizer, opts) do
    s = %{
      tok: tokenizer,
      stack: [%{node: :root, children: []}],
      depth: 0,
      open: %{},
      count: 0,
      max_depth: Keyword.fetch!(opts, :max_depth),
      max_nodes: Keyword.fetch!(opts, :max_nodes),
      close_all: Keyword.get(opts, :self_closing, :void) == :all,
      depth_hit: false,
      full: false
    }

    loop(s)
  end

  defp loop(%{full: true} = s), do: finish(s)

  defp loop(s) do
    case Tokenizer.next(s.tok) do
      {:eof, tok} -> finish(%{s | tok: tok})
      {token, tok} -> loop(token(token, %{s | tok: tok}))
    end
  end

  # Tokens

  defp token({:text, "", _, _}, s), do: s
  defp token({:text, text, at, length}, s), do: append_text(s, text, at, length)

  defp token({:comment, text, {line, col, off} = at}, s) do
    with_id(s, at, fn id -> %Comment{id: id, text: text, line: line, column: col, offset: off} end)
  end

  defp token({:doctype, name, public, system, {line, col, off} = at}, s) do
    with_id(s, at, fn id ->
      %Doctype{
        id: id,
        name: name,
        public_id: public,
        system_id: system,
        line: line,
        column: col,
        offset: off
      }
    end)
  end

  defp token({:start_tag, name, _, _, at} = tag, s) do
    s = breakout(s, name, at)

    case namespace(s, name) do
      :html -> s |> implied(name, at) |> start_html(tag)
      ns -> start(s, tag, ns)
    end
  end

  defp token({:end_tag, "br", at}, s) do
    s = report(s, :unexpected_end_tag, at, "br")
    token({:start_tag, "br", [], false, at}, s)
  end

  defp token({:end_tag, name, at}, s) do
    case find(s, [name], scope(name)) do
      {:ok, index} -> s |> close(index, at) |> foreign()
      :error -> if s.depth_hit, do: s, else: report(s, :unexpected_end_tag, at, name)
    end
  end

  # Start tags

  defp start_html({:ignore, s}, _), do: s
  defp start_html(s, tag), do: start(s, tag, :html)

  defp start(s, {:start_tag, name, attributes, self_closing, {line, col, off} = at}, ns) do
    element = fn id ->
      %Element{
        id: id,
        name: name,
        namespace: ns,
        attributes: attributes,
        self_closing: self_closing,
        line: line,
        column: col,
        offset: off
      }
    end

    void? = void?(s, name, ns, self_closing)

    s =
      if ns == :html and self_closing and not void?,
        do: report(s, :non_void_html_element_start_tag_with_trailing_solidus, at, name),
        else: s

    cond do
      void? ->
        with_id(s, at, element)

      s.depth >= s.max_depth - 1 ->
        s =
          if s.depth_hit,
            do: s,
            else: report(%{s | depth_hit: true}, :depth_limit_exceeded, at, name)

        s |> with_id(at, element) |> text_state(name, ns)

      true ->
        s |> push(at, element) |> text_state(name, ns) |> foreign()
    end
  end

  # Whether the element has no children: void HTML elements, foreign ones
  # with `/>`, and, with `self_closing: :all`, any element with `/>`.
  defp void?(s, name, :html, self_closing), do: name in @void or (s.close_all and self_closing)
  defp void?(_s, _name, _ns, self_closing), do: self_closing

  defp text_state(%{full: true} = s, _, _), do: s
  defp text_state(s, name, :html) when name in @rcdata, do: switch(s, :rcdata, name)
  defp text_state(s, name, :html) when name in @rawtext, do: switch(s, :rawtext, name)
  defp text_state(s, "script", :html), do: switch(s, :script_data, "script")
  defp text_state(s, "plaintext", :html), do: switch(s, :plaintext, "plaintext")
  defp text_state(s, _, _), do: s

  defp switch(s, state, name), do: %{s | tok: Tokenizer.switch(s.tok, state, name)}

  defp foreign(s), do: %{s | tok: Tokenizer.foreign(s.tok, current_ns(s) != :html)}

  defp namespace(_, "svg"), do: :svg
  defp namespace(_, "math"), do: :math

  defp namespace(s, _) do
    case s.stack do
      [%{node: %Element{namespace: :html}} | _] -> :html
      [%{node: %Element{} = e} | _] -> if integration_point?(e), do: :html, else: e.namespace
      _ -> :html
    end
  end

  defp current_ns(%{stack: [%{node: %Element{namespace: ns} = e} | _]}),
    do: if(integration_point?(e), do: :html, else: ns)

  defp current_ns(_), do: :html

  defp integration_point?(%Element{namespace: :svg, name: name}), do: name in @svg_integration
  defp integration_point?(%Element{namespace: :math, name: name}), do: name in @math_integration
  defp integration_point?(_), do: false

  # An HTML start tag such as `<p>` or `<div>` in SVG or MathML content
  # closes the foreign elements.
  defp breakout(s, name, at) when name in @breakout do
    if current_ns(s) == :html do
      s
    else
      s |> report(:unexpected_html_element_in_foreign_content, at, name) |> pop_foreign()
    end
  end

  defp breakout(s, _, _), do: s

  defp pop_foreign(s) do
    if current_ns(s) == :html, do: foreign(s), else: s |> pop() |> pop_foreign()
  end

  # Implied end tags and ignored start tags, for an HTML start tag.
  defp implied(s, name, at) do
    s
    |> close_p(name, at)
    |> close_list_item(name, at)
    |> close_heading(name, at)
    |> close_option(name)
    |> close_table_part(name, at)
    |> close_ruby(name)
    |> close_nested(name, at)
    |> ignore_repeat(name, at)
  end

  defp close_p(s, name, at) when name in @closes_p, do: close_in_scope(s, ["p"], :button, at)
  defp close_p(s, _, _), do: s

  defp close_list_item(s, "li", at), do: close_item(s, ["li"], at)
  defp close_list_item(s, name, at) when name in ["dd", "dt"], do: close_item(s, ["dd", "dt"], at)
  defp close_list_item(s, _, _), do: s

  defp close_heading(%{stack: [%{node: %Element{name: h, namespace: :html}} | _]} = s, name, at)
       when name in @headings and h in @headings,
       do: s |> report(:unexpected_start_tag, at, name) |> pop()

  defp close_heading(s, _, _), do: s

  defp close_option(s, "option"), do: pop_if(s, ["option"])
  defp close_option(s, "optgroup"), do: s |> pop_if(["option"]) |> pop_if(["optgroup"])
  defp close_option(s, _), do: s

  defp close_table_part(s, name, at) when name in ["td", "th"],
    do: close_in_scope(s, ["td", "th"], :table, at)

  defp close_table_part(s, "tr", at), do: close_in_scope(s, ["tr"], :table, at)

  defp close_table_part(s, name, at) when name in ["tbody", "tfoot", "thead"],
    do: close_in_scope(s, ["tbody", "tfoot", "thead"], :table, at)

  defp close_table_part(s, "colgroup", _), do: pop_if(s, ["colgroup"])
  defp close_table_part(s, _, _), do: s

  defp close_ruby(s, name) when name in ["rt", "rp"], do: pop_if(s, ["rb", "rp", "rt"])
  defp close_ruby(s, name) when name in ["rb", "rtc"], do: pop_if(s, ["rb", "rp", "rt", "rtc"])
  defp close_ruby(s, _), do: s

  # A link in a link, or a button in a button, ends the outer one.
  defp close_nested(s, name, at) when name in ["a", "button"] do
    case find(s, [name], :default) do
      {:ok, index} -> s |> report(:unexpected_start_tag, at, name) |> close(index, at)
      :error -> s
    end
  end

  defp close_nested(s, _, _), do: s

  # A form in a form, and a second `html`, `head` or `body` inside one,
  # are ignored, as browsers do.
  defp ignore_repeat(s, name, at) when name in ["body", "form", "head", "html"] do
    if open?(s, [name]),
      do: {:ignore, report(s, :unexpected_start_tag, at, name)},
      else: s
  end

  defp ignore_repeat(s, _, _), do: s

  defp close_in_scope(s, names, scope, at) do
    case find(s, names, scope) do
      {:ok, index} -> close(s, index, at)
      :error -> s
    end
  end

  # The algorithm for `li`, `dd` and `dt`: the nearest open one is closed,
  # unless a special element other than `address`, `div` and `p` is in
  # between.
  defp close_item(s, names, at) do
    if open?(s, names), do: close_item_open(s, names, at), else: s
  end

  defp close_item_open(s, names, at) do
    case item_index(s.stack, names, 0) do
      nil -> s
      index -> close(s, index, at)
    end
  end

  defp item_index([%{node: :root}], _, _), do: nil

  defp item_index([%{node: e} | rest], names, i) do
    cond do
      e.namespace == :html and e.name in names -> i
      special?(e) and e.name not in ["address", "div", "p"] -> nil
      true -> item_index(rest, names, i + 1)
    end
  end

  defp pop_if(%{stack: [%{node: %Element{name: name, namespace: :html}} | _]} = s, names) do
    if name in names, do: pop(s), else: s
  end

  defp pop_if(s, _), do: s

  # Scopes

  defp scope("li"), do: :list_item
  defp scope("p"), do: :button
  defp scope(name) when name in @table_end, do: :table
  defp scope(_), do: :default

  # The index in the stack (0 is the current element) of the nearest open
  # element named one of `names`, unless a boundary of the scope comes first.
  defp find(s, names, scope) do
    if open?(s, names), do: find_open(s.stack, names, scope), else: :error
  end

  defp find_open(stack, names, scope), do: find_open(stack, names, scope, 0)

  defp find_open([%{node: :root}], _, _, _), do: :error

  defp find_open([%{node: e} | rest], names, scope, i) do
    cond do
      e.name in names -> {:ok, i}
      boundary?(e, scope) -> :error
      true -> find_open(rest, names, scope, i + 1)
    end
  end

  # Whether an element named one of `names` is open; keeps the
  # searches of the stack from running on every start tag.
  defp open?(s, names), do: Enum.any?(names, &Map.has_key?(s.open, &1))

  defp opened(open, %Element{name: name}), do: Map.update(open, name, 1, &(&1 + 1))

  defp closed(open, %Element{name: name}) do
    case Map.fetch!(open, name) do
      1 -> Map.delete(open, name)
      n -> Map.put(open, name, n - 1)
    end
  end

  defp boundary?(%Element{namespace: :html, name: name}, :table), do: name in @table_scope
  defp boundary?(%Element{}, :table), do: false

  defp boundary?(%Element{namespace: :html, name: name}, :list_item) when name in ["ol", "ul"],
    do: true

  defp boundary?(%Element{namespace: :html, name: "button"}, :button), do: true
  defp boundary?(%Element{namespace: :html, name: name}, _), do: name in @default_scope
  defp boundary?(e, _), do: integration_point?(e)

  defp special?(%Element{namespace: :html, name: name}), do: name in @special
  defp special?(e), do: integration_point?(e)

  # Tree

  defp with_id(%{full: true} = s, _, _), do: s

  defp with_id(s, at, fun) do
    case next_id(s, at) do
      {:ok, id, s} -> append(s, fun.(id))
      {:full, s} -> s
    end
  end

  defp push(%{full: true} = s, _, _), do: s

  defp push(s, at, fun) do
    case next_id(s, at) do
      {:ok, id, s} ->
        e = fun.(id)
        stack = [%{node: e, children: []} | s.stack]
        %{s | stack: stack, depth: s.depth + 1, open: opened(s.open, e)}

      {:full, s} ->
        s
    end
  end

  defp next_id(%{count: count, max_nodes: max} = s, at) when count >= max,
    do: {:full, %{report(s, :node_limit_exceeded, at) | full: true}}

  defp next_id(s, _), do: {:ok, s.count, %{s | count: s.count + 1}}

  defp append(%{stack: [frame | rest]} = s, node),
    do: %{s | stack: [%{frame | children: [node | frame.children]} | rest]}

  defp append_text(
         %{stack: [%{children: [%Text{} = last | siblings]} = frame | rest]} = s,
         text,
         {_, _, off},
         length
       )
       when last.offset + last.length == off do
    merged = %{last | text: last.text <> text, length: last.length + length}
    %{s | stack: [%{frame | children: [merged | siblings]} | rest]}
  end

  defp append_text(s, text, {line, col, off} = at, length) do
    with_id(s, at, fn id ->
      %Text{id: id, text: text, line: line, column: col, offset: off, length: length}
    end)
  end

  defp pop(%{stack: [%{node: %Element{} = e, children: children} | rest]} = s) do
    s = %{s | stack: rest, depth: s.depth - 1, open: closed(s.open, e)}
    append(s, %{e | children: Enum.reverse(children)})
  end

  # Closes the elements above `index` and the one at it. The ones above
  # whose end tag is not optional are reported as unclosed.
  defp close(s, 0, _), do: pop(s)

  defp close(%{stack: [%{node: e} | _]} = s, index, at) do
    s = if unclosed?(e), do: report(s, :unclosed_element, element_at(e), e.name), else: s
    s |> pop() |> close(index - 1, at)
  end

  defp unclosed?(%Element{namespace: :html, name: name}), do: name not in @optional_end
  defp unclosed?(_), do: false

  defp element_at(e), do: {e.line, e.column, e.offset}

  defp finish(%{depth: 0} = s), do: {Enum.reverse(hd(s.stack).children), s.count, s.tok}

  defp finish(%{stack: [%{node: e} | _]} = s) do
    s =
      if unclosed?(e) and not s.full,
        do: report(s, :unclosed_element, element_at(e), e.name),
        else: s

    s |> pop() |> finish()
  end

  defp report(s, code, at, detail \\ nil),
    do: %{s | tok: Tokenizer.report(s.tok, code, at, detail)}
end
