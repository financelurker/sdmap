# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.Handler do
  @moduledoc """
  What the code of one event handler does, as far as it can be read
  without running it (`spec/docs/data-model.md`, "JavaScript in HTML").

  `read/1` parses the code with `SdmapJs.parse_statements/2` and returns a
  `t:t/0`:

    * `calls`: the dotted names of the page's functions it calls, such as
      `confirmDelete`, sorted, each once
    * `navigations`: where it navigates to, as `SdmapHtml.Url.classify/1`
      gives it (`{:local, path}`, `{:external, host, path}`, …), or
      `:dynamic` for a URL that is not a constant
    * `cancels`: `true` if it cancels the default action of its element
      (`return false`, `….preventDefault()`)
    * `complete`: `false` if it could not be parsed, if it holds control
      flow or functions of its own, or if it holds something that is none of
      the above nor a known call of a browser object, so that it may do more
      than is recorded
  """

  alias SdmapHtml.Url
  alias SdmapJs.{Node, Tree}

  defstruct calls: [], navigations: [], cancels: false, complete: true

  @type navigation :: Url.t() | :dynamic

  @type t :: %__MODULE__{
          calls: [String.t()],
          navigations: [navigation()],
          cancels: boolean(),
          complete: boolean()
        }

  # Objects of the browser, and its functions: calls of them are no
  # functions of the page.
  @browser ~w(window document event console history location navigator screen self top
              parent globalThis frames alert confirm prompt print open close focus blur
              setTimeout setInterval clearTimeout clearInterval requestAnimationFrame
              queueMicrotask localStorage sessionStorage performance Math JSON Date Number
              String Boolean Object Array Promise Reflect Intl URL URLSearchParams
              parseInt parseFloat isNaN isFinite encodeURIComponent decodeURIComponent
              encodeURI decodeURI structuredClone)

  # Requests that a script sends itself are imperative code.
  @imperative ~w(fetch XMLHttpRequest)

  @location ~w(location location.href window.location window.location.href
               document.location document.location.href)

  @navigating ~w(location.assign location.replace window.location.assign
                 window.location.replace document.location.assign
                 document.location.replace window.open open)

  # What code may consist of that runs straight through.
  @simple ~w(statements expression_statement return empty declaration declarator identifier
             this null boolean number string template regex array object property member
             index call new spread unary update binary conditional assign sequence arrow
             parameter)a

  @doc """
  Reads the code of a handler.

      iex> SdmapJsAnalyzer.Handler.read("return confirmDelete(this.dataset.id)").calls
      ["confirmDelete"]

      iex> h = SdmapJsAnalyzer.Handler.read("location.href = '/owners/new'")
      iex> h.navigations
      [{:local, "/owners/new"}]

      iex> SdmapJsAnalyzer.Handler.read("if (x) y()").complete
      false
  """
  @spec read(String.t()) :: t()
  def read(code) do
    case SdmapJs.parse_statements(code) do
      {:ok, %Node{children: statements} = code} ->
        if simple?(code),
          do: statements |> Enum.flat_map(&statement/1) |> summary(),
          else: %__MODULE__{complete: false}

      {:error, _diagnostic} ->
        %__MODULE__{complete: false}
    end
  end

  defp summary(findings) do
    %__MODULE__{
      calls: for({:call, name} <- findings, uniq: true, do: name) |> Enum.sort(),
      navigations: for({:navigate, to} <- findings, uniq: true, do: to) |> Enum.sort(),
      cancels: :cancel in findings,
      complete: :unknown not in findings
    }
  end

  # Whether the code runs straight through. With control flow, functions or classes of its
  # own, nothing is said about any of it, since what runs is then not clear.
  defp simple?(nil), do: true
  defp simple?(%Node{kind: kind}) when kind not in @simple, do: false
  defp simple?(%Node{modifiers: [_ | _]}), do: false

  defp simple?(%Node{kind: :declaration, value: value}) when value not in ~w(var let const),
    do: false

  defp simple?(%Node{children: children}), do: Enum.all?(children, &simple?/1)

  defp statement(%Node{kind: :expression_statement, children: [e]}), do: expression(e)
  defp statement(%Node{kind: :return, children: []}), do: []

  defp statement(%Node{kind: :return, children: [%Node{kind: :boolean, value: false}]}),
    do: [:cancel]

  defp statement(%Node{kind: :return, children: [e]}), do: expression(e)
  defp statement(%Node{kind: :empty}), do: []

  defp statement(%Node{kind: :declaration, children: declarators}),
    do: Enum.flat_map(declarators, &Enum.flat_map(&1.children, fn init -> expression(init) end))

  defp statement(_), do: [:unknown]

  # What an expression does; conditions and operands of logical operators
  # are read as well, since they run.
  defp expression(%Node{kind: :unary, value: op, children: [e]}) when op in ["!", "void"],
    do: expression(e)

  defp expression(%Node{kind: :binary, value: op, children: [l, r]})
       when op in ["&&", "||", "??"],
       do: expression(l) ++ expression(r)

  defp expression(%Node{kind: kind, children: children}) when kind in [:conditional, :sequence],
    do: Enum.flat_map(children, &expression/1)

  defp expression(%Node{kind: kind}) when kind in [:boolean, :number, :string, :null],
    do: []

  defp expression(%Node{kind: :identifier, value: "undefined"}), do: []

  defp expression(%Node{kind: :assign, value: "=", children: [target, value]} = node) do
    if Tree.path(target) in @location, do: [navigate(value)], else: unknown(node)
  end

  defp expression(%Node{kind: :call} = call), do: call(call, Tree.callee(call))
  defp expression(node), do: unknown(node)

  defp call(call, name) when name in @navigating do
    case Tree.arguments(call) do
      [url | _] -> [navigate(url)]
      [] -> []
    end
  end

  defp call(call, name) do
    cond do
      name != nil and String.ends_with?(name, ".preventDefault") ->
        [:cancel]

      name != nil and root(name) in @imperative ->
        [:unknown]

      name != nil and root(name) not in @browser ->
        [{:call, name}]

      browser?(call) ->
        []

      true ->
        [:unknown]
    end
  end

  # A call of a browser object or of the element itself (`this.form.submit()`).
  defp browser?(%Node{children: [callee | _]}) do
    case base(callee) do
      %Node{kind: :this} -> true
      %Node{kind: :identifier, value: name} -> name in @browser
      _ -> false
    end
  end

  defp base(%Node{kind: kind, children: [object | _]}) when kind in [:member, :index, :call],
    do: base(object)

  defp base(node), do: node

  defp root(name), do: name |> String.split(".", parts: 2) |> hd()

  defp navigate(value) do
    case Tree.constant_string(value) do
      nil -> {:navigate, :dynamic}
      url -> {:navigate, Url.classify(url)}
    end
  end

  defp unknown(_node), do: [:unknown]
end
