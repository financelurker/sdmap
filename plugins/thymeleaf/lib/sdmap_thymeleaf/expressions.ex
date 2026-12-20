# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleaf.Expressions do
  @moduledoc ~S"""
  Reads the Thymeleaf expressions that the dialect understands, as text:
  link expressions (`@{…}`), message expressions (`#{…}`), fragment
  expressions (`~{template :: name}`), fragment signatures and the names
  of selection and variable expressions. Nothing is ever evaluated; what
  needs evaluation (SpEL in `${…}`, concatenation, literal substitution)
  is not resolved.
  """

  @name ~r/\A[A-Za-z_][A-Za-z0-9_-]*\z/
  @binding ~r/\A[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*|\[[0-9]+\])*\z/
  @dynamic ["${", "*{", "\#{", "@{", "~{", "|", "'", " "]

  @typedoc """
  A link: a path of the application (`{:local, path, heuristic}`), or of
  another host (`{:external, host, path}`).
  """
  @type link :: {:local, String.t(), boolean()} | {:external, String.t(), String.t()}

  @doc ~S"""
  The target of a link expression, if the whole value is one link
  expression whose path is known without evaluating anything. Path
  variables stay patterns, parameters in `(…)` are the query and are
  left out, `~/` is the server's root, and a segment that is only a
  preprocessed expression (`__${…}__`) becomes a variable (`heuristic`).

      iex> SdmapThymeleaf.Expressions.link("@{/owners/{ownerId}/edit(ownerId=${owner.id})}")
      {:ok, {:local, "/owners/{ownerId}/edit", false}}
      iex> SdmapThymeleaf.Expressions.link(" @{/owners/__${owner.id}__/pets/new} ")
      {:ok, {:local, "/owners/{}/pets/new", true}}
      iex> SdmapThymeleaf.Expressions.link("@{https://User:pw@Example.com:8443/docs?x=1}")
      {:ok, {:external, "example.com", "/docs"}}
      iex> SdmapThymeleaf.Expressions.link("@{'/vets.html?page=1'}")
      {:ok, {:local, "/vets.html", false}}
      iex> SdmapThymeleaf.Expressions.link("@{'/vets/' + ${id}}")
      :error
      iex> SdmapThymeleaf.Expressions.link("@{__${link}__}")
      :error
      iex> SdmapThymeleaf.Expressions.link("@{/a} + ${b}")
      :error
  """
  @spec link(String.t() | nil) :: {:ok, link()} | :error
  def link(nil), do: :error

  def link(value) do
    with {:ok, inner} <- wrapped(String.trim(value), "@{"),
         {path, _params} <- split_parameters(inner) do
      target(String.trim(path))
    end
  end

  defp target("~/" <> rest), do: local("/" <> rest)

  # A path written as one text literal: `'/vets.html?page=1'`.
  defp target("'" <> rest = path) do
    if String.ends_with?(rest, "'") and not String.contains?(String.trim_trailing(rest, "'"), "'"),
      do: target(String.trim_trailing(rest, "'")),
      else: target_path(path)
  end

  defp target(path), do: target_path(path)

  defp target_path(path) do
    case Regex.run(~r{\A(?:https?:)?//([^/?#]*)(.*)\z}is, path) do
      [_, authority, rest] -> external(authority, rest)
      nil -> if String.starts_with?(path, "/"), do: local(path), else: :error
    end
  end

  defp external(authority, rest) do
    host =
      authority
      |> String.split("@")
      |> List.last()
      |> String.split(":")
      |> hd()
      |> String.downcase()

    with false <- host == "",
         {:ok, path, false} <- segments(rest) do
      {:ok, {:external, host, path}}
    else
      _ -> :error
    end
  end

  defp local(path) do
    case segments(path) do
      {:ok, path, heuristic} -> {:ok, {:local, path, heuristic}}
      :error -> :error
    end
  end

  defp segments(path) do
    path = path |> String.split(["?", "#"], parts: 2) |> hd()

    path
    |> String.split("/")
    |> Enum.reduce_while({[], false}, fn segment, {acc, heuristic} ->
      cond do
        not String.contains?(segment, @dynamic) ->
          {:cont, {[segment | acc], heuristic}}

        Regex.match?(~r/\A__.+__\z/, segment) ->
          {:cont, {["{}" | acc], true}}

        true ->
          {:halt, :error}
      end
    end)
    |> case do
      :error -> :error
      {acc, heuristic} -> {:ok, acc |> Enum.reverse() |> Enum.join("/") |> slash(), heuristic}
    end
  end

  defp slash(""), do: "/"
  defp slash(path), do: path

  # `path(params)`: the parameters are the last balanced parentheses.
  defp split_parameters(inner) do
    if String.ends_with?(inner, ")") do
      case opening(inner) do
        nil -> {inner, ""}
        at -> {binary_part(inner, 0, at), binary_part(inner, at, byte_size(inner) - at)}
      end
    else
      {inner, ""}
    end
  end

  # The byte offset of the `(` that opens the last `)`. Delimiters are
  # ASCII, so bytes are enough.
  defp opening(text) do
    text
    |> :binary.bin_to_list()
    |> Enum.with_index()
    |> Enum.reverse()
    |> Enum.reduce_while(0, fn
      {?), _i}, depth -> {:cont, depth + 1}
      {?(, i}, 1 -> {:halt, {:at, i}}
      {?(, _i}, depth -> {:cont, depth - 1}
      _, depth -> {:cont, depth}
    end)
    |> case do
      {:at, i} -> i
      _ -> nil
    end
  end

  # The inside of `open … }` if the whole value is that one expression.
  defp wrapped(value, open) do
    if String.starts_with?(value, open) and String.ends_with?(value, "}") and
         closing(value, byte_size(open)) == byte_size(value) - 1,
       do: {:ok, binary_part(value, byte_size(open), byte_size(value) - byte_size(open) - 1)},
       else: :error
  end

  # The byte offset of the `}` that closes the brace opened before `from`.
  defp closing(value, from) do
    value
    |> binary_part(from, byte_size(value) - from)
    |> :binary.bin_to_list()
    |> Enum.with_index(from)
    |> Enum.reduce_while(1, fn
      {?{, _}, depth -> {:cont, depth + 1}
      {?}, i}, 1 -> {:halt, {:at, i}}
      {?}, _}, depth -> {:cont, depth - 1}
      _, depth -> {:cont, depth}
    end)
    |> case do
      {:at, i} -> i
      _ -> nil
    end
  end

  @doc ~S"""
  The assignments of a `th:attr` value, by attribute name in lower case:
  `name=expression`, separated by commas outside parentheses, braces
  and text literals. What is no assignment is left out.

      iex> SdmapThymeleaf.Expressions.assignments("href=@{/a(x=1,y=2)}, title=\#{t}")
      [{"href", "@{/a(x=1,y=2)}"}, {"title", "\#{t}"}]
      iex> SdmapThymeleaf.Expressions.assignments("alt='a, b'")
      [{"alt", "'a, b'"}]
  """
  @spec assignments(String.t() | nil) :: [{String.t(), String.t()}]
  def assignments(nil), do: []

  def assignments(value) do
    for part <- top_level_split(value),
        [name, expression] <- [String.split(part, "=", parts: 2)],
        name = name |> String.trim() |> String.downcase(),
        Regex.match?(~r/\A[a-z][a-z0-9_:.-]*\z/, name),
        do: {name, String.trim(expression)}
  end

  # Splits at commas outside brackets and text literals.
  defp top_level_split(value) do
    {parts, current, _, _} =
      for <<c <- value>>, reduce: {[], [], 0, false} do
        {parts, current, depth, quoted} ->
          cond do
            c == ?' -> {parts, [c | current], depth, not quoted}
            quoted -> {parts, [c | current], depth, quoted}
            c in [?(, ?{, ?[] -> {parts, [c | current], depth + 1, quoted}
            c in [?), ?}, ?]] -> {parts, [c | current], depth - 1, quoted}
            c == ?, and depth == 0 -> {[current | parts], [], depth, quoted}
            true -> {parts, [c | current], depth, quoted}
          end
      end

    [current | parts]
    |> Enum.reverse()
    |> Enum.map(&(&1 |> Enum.reverse() |> :erlang.list_to_binary()))
  end

  @doc ~S"""
  The key of a message expression, if the whole value is one, without
  its parameters.

      iex> SdmapThymeleaf.Expressions.message_key("\#{owner.lastName}")
      {:ok, "owner.lastName"}
      iex> SdmapThymeleaf.Expressions.message_key("\#{welcome(${name})}")
      {:ok, "welcome"}
      iex> SdmapThymeleaf.Expressions.message_key("\#{${key}}")
      :error
  """
  @spec message_key(String.t() | nil) :: {:ok, String.t()} | :error
  def message_key(nil), do: :error

  def message_key(value) do
    with {:ok, inner} <- wrapped(String.trim(value), "\#{"),
         {key, _params} <- split_parameters(inner),
         key = String.trim(key),
         true <- Regex.match?(~r/\A[A-Za-z0-9_][A-Za-z0-9_.-]*\z/, key) do
      {:ok, key}
    else
      _ -> :error
    end
  end

  @doc ~S"""
  The name of a fragment signature and its parameters, in their order.

      iex> SdmapThymeleaf.Expressions.signature("layout (template, menu)")
      {:ok, "layout", ["template", "menu"]}
      iex> SdmapThymeleaf.Expressions.signature("nav")
      {:ok, "nav", []}
      iex> SdmapThymeleaf.Expressions.signature("${x}")
      :error
  """
  @spec signature(String.t() | nil) :: {:ok, String.t(), [String.t()]} | :error
  def signature(nil), do: :error

  def signature(value) do
    {name, params} = split_parameters(String.trim(value))
    name = String.trim(name)

    params =
      params
      |> String.trim_leading("(")
      |> String.trim_trailing(")")
      |> String.split(",")
      |> Enum.map(&(&1 |> String.split("=") |> hd() |> String.trim()))
      |> Enum.reject(&(&1 == ""))

    if Regex.match?(@name, name), do: {:ok, name, params}, else: :error
  end

  @doc ~S"""
  What a fragment expression names: `{:fragment, template, name}` (the
  template `nil` for the same document: `~{:: name}`, `this :: name`),
  `{:parameter, name}` for a bare `${name}` (the content a caller passes),
  or `:error` for what cannot be resolved without evaluating it: a
  selector that is not a fragment name, a whole template, or an
  expression.

      iex> SdmapThymeleaf.Expressions.fragment("~{fragments/layout :: layout (~{::body},'owners')}")
      {:fragment, "fragments/layout", "layout"}
      iex> SdmapThymeleaf.Expressions.fragment("fragments/footer :: footer")
      {:fragment, "fragments/footer", "footer"}
      iex> SdmapThymeleaf.Expressions.fragment("~{::menuItem ('/','home')}")
      {:fragment, nil, "menuItem"}
      iex> SdmapThymeleaf.Expressions.fragment("${template}")
      {:parameter, "template"}
      iex> SdmapThymeleaf.Expressions.fragment("~{fragments/x :: #main}")
      :error
  """
  @spec fragment(String.t() | nil) ::
          {:fragment, String.t() | nil, String.t()} | {:parameter, String.t()} | :error
  def fragment(nil), do: :error

  def fragment(value) do
    value = String.trim(value)

    inner =
      case wrapped(value, "~{") do
        {:ok, inner} -> String.trim(inner)
        :error -> value
      end

    cond do
      match = Regex.run(~r/\A\$\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}\z/, inner) ->
        {:parameter, Enum.at(match, 1)}

      String.contains?(inner, "::") ->
        [template, selector] = String.split(inner, "::", parts: 2)
        named(String.trim(template), selector)

      true ->
        :error
    end
  end

  @doc ~S"""
  A call of a fragment by name whose arguments are all constant: text
  literals (`'…'`) and message expressions (`\#{key}`), by position
  (`nil`) or by name. Gives `{:ok, template, name, arguments}`, the
  template as for `fragment/1`; anything else gives `:error`.

      iex> SdmapThymeleaf.Expressions.call("~{::menuItem ('/owners/find','owners',\#{findOwners})}")
      {:ok, nil, "menuItem", [{nil, "'/owners/find'"}, {nil, "'owners'"}, {nil, "\#{findOwners}"}]}
      iex> SdmapThymeleaf.Expressions.call("fragments/x :: f (label='a, b')")
      {:ok, "fragments/x", "f", [{"label", "'a, b'"}]}
      iex> SdmapThymeleaf.Expressions.call("~{fragments/layout :: layout (~{::body},'owners')}")
      :error
  """
  @spec call(String.t() | nil) ::
          {:ok, String.t() | nil, String.t(), [{String.t() | nil, String.t()}]} | :error
  def call(nil), do: :error

  def call(value) do
    inner =
      case wrapped(String.trim(value), "~{") do
        {:ok, inner} -> String.trim(inner)
        :error -> String.trim(value)
      end

    with {:fragment, template, name} <- fragment(value),
         [_, selector] <- String.split(inner, "::", parts: 2),
         {_name, "(" <> _ = params} <- split_parameters(String.trim(selector)),
         args = arguments(params),
         true <- args != [] and Enum.all?(args, fn {_, v} -> constant?(v) end) do
      {:ok, template, name, args}
    else
      _ -> :error
    end
  end

  # `(a, name=b)`: by position (`nil`) or by name.
  defp arguments(params) do
    for part <- params |> String.slice(1..-2//1) |> top_level_split(),
        part = String.trim(part),
        part != "" do
      case Regex.run(~r/\A([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)\s*(.*)\z/s, part) do
        [_, name, v] -> {name, String.trim(v)}
        nil -> {nil, part}
      end
    end
  end

  defp constant?(v), do: text(v) != nil or match?({:ok, _}, message_key(v))

  @doc ~S"""
  The text of a text literal (`'…'`), or `nil`.

      iex> SdmapThymeleaf.Expressions.text("'/vets.html'")
      "/vets.html"
      iex> SdmapThymeleaf.Expressions.text("${x}")
      nil
  """
  @spec text(String.t()) :: String.t() | nil
  def text(value) do
    case Regex.run(~r/\A'([^']*)'\z/, String.trim(value)) do
      [_, text] -> text
      nil -> nil
    end
  end

  defp named(template, selector) do
    template = template |> String.trim("'") |> String.trim()

    with {:ok, name, _params} <- signature(selector),
         false <- String.contains?(template, @dynamic) or String.contains?(template, "..") do
      {:fragment, if(template in ["", "this"], do: nil, else: template), name}
    else
      _ -> :error
    end
  end

  @doc ~S"""
  The name an expression binds: `*{lastName}` and `${owner}` give
  `lastName` and `owner`; anything that needs evaluating gives `:error`.

      iex> SdmapThymeleaf.Expressions.binding("*{address.city}")
      {:ok, "address.city"}
      iex> SdmapThymeleaf.Expressions.binding("*{__${name}__}")
      :error
  """
  @spec binding(String.t() | nil) :: {:ok, String.t()} | :error
  def binding(nil), do: :error

  def binding(value) do
    value = String.trim(value)

    with {:ok, inner} <- either(wrapped(value, "*{"), fn -> wrapped(value, "${") end),
         inner = String.trim(inner),
         true <- Regex.match?(@binding, inner) do
      {:ok, inner}
    else
      _ -> :error
    end
  end

  defp either({:ok, _} = ok, _), do: ok
  defp either(:error, fun), do: fun.()

  @doc ~S"""
  The value of a token or text literal, such as `post` or `'post'`, in
  lower case, or `nil` for anything else.

      iex> SdmapThymeleaf.Expressions.literal(" 'PUT' ")
      "put"
      iex> SdmapThymeleaf.Expressions.literal("${method}")
      nil
  """
  @spec literal(String.t() | nil) :: String.t() | nil
  def literal(nil), do: nil

  def literal(value) do
    token = value |> String.trim() |> String.trim("'") |> String.downcase()
    if Regex.match?(~r/\A[a-z]+\z/, token), do: token
  end
end
