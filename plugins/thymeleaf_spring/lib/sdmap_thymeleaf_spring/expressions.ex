# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleafSpring.Expressions do
  @moduledoc """
  Reads the parts of Thymeleaf expressions that the integration with
  Spring needs, without evaluating anything: the property paths of
  variable (`${…}`) and selection (`*{…}`) expressions, parsed with
  `SdmapSpel`; the fields named in `#fields.hasErrors('x')` and
  `#fields.errors('x')`; iteration variables of `th:each`; message keys;
  and relative link targets.
  """

  alias SdmapSpel.{Node, Tree}

  @typedoc "A property path of an expression: `:variable` for `${…}`, `:selection` for `*{…}`."
  @type path :: {:variable | :selection, [String.t()]}

  @doc ~S"""
  The property paths in a Thymeleaf attribute value: of each `${…}` and
  `*{…}` in it, the paths of properties (`owner.lastName`) that the
  SpEL expression reads, outermost first, in source order.

      iex> SdmapThymeleafSpring.Expressions.paths("${owner.firstName + ' ' + owner.lastName}")
      [{:variable, ["owner", "firstName"]}, {:variable, ["owner", "lastName"]}]
      iex> SdmapThymeleafSpring.Expressions.paths("*{telephone}")
      [{:selection, ["telephone"]}]
      iex> SdmapThymeleafSpring.Expressions.paths("\#{owner.lastName}")
      []
  """
  @spec paths(String.t() | nil) :: [path()]
  def paths(nil), do: []

  def paths(value) do
    for {kind, inner} <- expressions(value),
        {:ok, node} <- [SdmapSpel.parse(inner)],
        path <- node_paths(node),
        do: {kind, path}
  end

  @doc ~S"""
  The fields whose errors an attribute value asks for, from
  `#fields.hasErrors('x')`, `#fields.errors('x')` and
  `#fields.hasErrors('${o.x}')`-like forms with a plain field name; the
  global checks (`'*'`, `'all'`, `'global'`, `hasAnyErrors()`) name no
  field.

      iex> SdmapThymeleafSpring.Expressions.error_fields("${#fields.hasErrors('lastName')} ? 'error'")
      ["lastName"]
      iex> SdmapThymeleafSpring.Expressions.error_fields("${#fields.hasErrors('*')}")
      []
  """
  @spec error_fields(String.t() | nil) :: [String.t()]
  def error_fields(nil), do: []

  def error_fields(value) do
    for {_kind, inner} <- expressions(value),
        {:ok, node} <- [SdmapSpel.parse(inner)],
        field <- Tree.walk(node, [], &error_field/2) |> Enum.reverse(),
        field not in ["*", "all", "global"],
        Regex.match?(~r/\A[\w$]+(\.[\w$]+)*\z/, field),
        do: field
  end

  defp error_field(
         %Node{
           kind: :compound,
           children: [
             %Node{kind: :variable, value: "fields"},
             %Node{kind: :method, value: m, children: [%Node{kind: :string, value: f} | _]}
             | _
           ]
         },
         acc
       )
       when m in ["hasErrors", "errors"],
       do: [f | acc]

  defp error_field(_node, acc), do: acc

  @doc ~S"""
  Whether an attribute shows the validation errors of the form's object
  as a whole: `"all"` for every error (`th:errors="*{*}"` or `*{all}`,
  `#fields.errors('*')`, `#fields.allErrors()`), `"global"` for those of
  no field (`th:errors="*{global}"`, `#fields.errors('global')`,
  `#fields.globalErrors()`), else `nil`. Only what gives the messages
  counts; a check such as `#fields.hasAnyErrors()` only decides whether
  something is shown. `"all"` wins, since it includes the global ones.

      iex> SdmapThymeleafSpring.Expressions.object_errors("errors", "*{*}")
      "all"
      iex> SdmapThymeleafSpring.Expressions.object_errors("each", "err : ${#fields.globalErrors()}")
      "global"
      iex> SdmapThymeleafSpring.Expressions.object_errors("if", "${#fields.hasAnyErrors()}")
      nil
  """
  @spec object_errors(String.t(), String.t() | nil) :: String.t() | nil
  def object_errors(_name, nil), do: nil

  def object_errors(name, value) do
    selected =
      case {name, Regex.run(~r/\A\s*\*\{\s*(\*|all|global)\s*\}\s*\z/, value)} do
        {"errors", [_, "global"]} -> ["global"]
        {"errors", [_, _all]} -> ["all"]
        _ -> []
      end

    called =
      for {_kind, inner} <- expressions(value),
          {:ok, node} <- [SdmapSpel.parse(inner)],
          kind <- Tree.walk(node, [], &object_error/2),
          do: kind

    cond do
      "all" in (selected ++ called) -> "all"
      "global" in (selected ++ called) -> "global"
      true -> nil
    end
  end

  defp object_error(
         %Node{
           kind: :compound,
           children: [%Node{kind: :variable, value: "fields"}, %Node{kind: :method} = m | _]
         },
         acc
       ) do
    case {m.value, m.children} do
      {"allErrors", _} -> ["all" | acc]
      {"globalErrors", _} -> ["global" | acc]
      {"errors", [%Node{kind: :string, value: f} | _]} when f in ["*", "all"] -> ["all" | acc]
      {"errors", [%Node{kind: :string, value: "global"} | _]} -> ["global" | acc]
      _ -> acc
    end
  end

  defp object_error(_node, acc), do: acc

  @doc ~S"""
  The variable and the iterated expression of a `th:each` value
  (`pet : ${owner.pets}`, also with a status variable `pet, stat : …`).

      iex> SdmapThymeleafSpring.Expressions.each("pet, stat : ${owner.pets}")
      {:ok, "pet", "${owner.pets}"}
      iex> SdmapThymeleafSpring.Expressions.each("${owners}")
      :error
  """
  @spec each(String.t() | nil) :: {:ok, String.t(), String.t()} | :error
  def each(nil), do: :error

  def each(value) do
    case Regex.run(~r/\A\s*([A-Za-z_$][\w$]*)\s*(?:,\s*[A-Za-z_$][\w$]*\s*)?:(.+)\z/s, value) do
      [_, var, expr] -> {:ok, var, String.trim(expr)}
      nil -> :error
    end
  end

  @doc ~S"""
  The key of a message expression, if the whole value is one, without
  its parameters.

      iex> SdmapThymeleafSpring.Expressions.message_key(" \#{owner.lastName} ")
      {:ok, "owner.lastName"}
      iex> SdmapThymeleafSpring.Expressions.message_key("\#{welcome(${name})}")
      {:ok, "welcome"}
      iex> SdmapThymeleafSpring.Expressions.message_key("\#{${key}}")
      :error
  """
  @spec message_key(String.t() | nil) :: {:ok, String.t()} | :error
  def message_key(nil), do: :error

  def message_key(value) do
    case Regex.run(~r/\A#\{\s*([\w.\-]+)\s*(?:\(.*\))?\s*\}\z/s, String.trim(value)) do
      [_, key] -> {:ok, key}
      nil -> :error
    end
  end

  @doc ~S"""
  The relative target of a link expression `@{…}` that is the whole
  value, as path segments: path variables (`{id}`) and preprocessed
  segments (`__${…}__`) become `{}`, parameters in `(…)` are the query
  and are left out. `:absolute` for a target that does not depend on the
  page (`/…`, `~/…`, another host); `:error` for one that needs
  evaluating.

      iex> SdmapThymeleafSpring.Expressions.relative_link("@{{id}/edit(id=${owner.id})}")
      {:ok, ["{}", "edit"]}
      iex> SdmapThymeleafSpring.Expressions.relative_link("@{__${owner.id}__/pets/new}")
      {:ok, ["{}", "pets", "new"]}
      iex> SdmapThymeleafSpring.Expressions.relative_link("@{/owners}")
      :absolute
      iex> SdmapThymeleafSpring.Expressions.relative_link("@{${next}}")
      :error
  """
  @spec relative_link(String.t() | nil) :: {:ok, [String.t()]} | :absolute | :error
  def relative_link(nil), do: :error

  def relative_link(value) do
    value = String.trim(value)

    with true <- String.starts_with?(value, "@{") and String.ends_with?(value, "}"),
         {:ok, inner} <- whole(value, 2) do
      inner |> without_parameters() |> String.trim() |> relative()
    else
      _ -> :error
    end
  end

  @doc ~S"""
  The relative target of a URL as written in markup (`href`, `action`),
  as path segments, without query and fragment. `:absolute` for a path
  of the server, another host, a fragment or another scheme.

      iex> SdmapThymeleafSpring.Expressions.relative_url("edit?x=1")
      {:ok, ["edit"]}
      iex> SdmapThymeleafSpring.Expressions.relative_url("/owners")
      :absolute
  """
  @spec relative_url(String.t() | nil) :: {:ok, [String.t()]} | :absolute | :error
  def relative_url(nil), do: :error

  def relative_url(value) do
    value = String.trim(value)

    cond do
      value == "" or String.starts_with?(value, ["#", "?"]) -> :absolute
      String.contains?(value, ["${", "*{", "\#{", "@{"]) -> :error
      true -> relative(value)
    end
  end

  defp relative(path) do
    cond do
      String.starts_with?(path, ["/", "~/"]) -> :absolute
      Regex.match?(~r/\A[a-zA-Z][a-zA-Z0-9+.\-]*:/, path) -> :absolute
      true -> segments(path |> String.split(["?", "#"], parts: 2) |> hd())
    end
  end

  defp segments(path) do
    path
    |> String.split("/")
    |> Enum.reduce_while([], fn segment, acc ->
      cond do
        Regex.match?(~r/\A__.+__\z/, segment) ->
          {:cont, ["{}" | acc]}

        Regex.match?(~r/\A\{[^{}$*#@]*\}\z/, segment) ->
          {:cont, ["{}" | acc]}

        String.contains?(segment, ["$", "{", "}", "*", "#", "@", "|", "'", "+", " "]) ->
          {:halt, :error}

        true ->
          {:cont, [segment | acc]}
      end
    end)
    |> case do
      :error -> :error
      acc -> {:ok, Enum.reverse(acc)}
    end
  end

  @doc """
  Resolves relative path segments against the path of a page, as a
  browser does: the last segment of the page's path is replaced, `.` and
  `..` are followed.

      iex> SdmapThymeleafSpring.Expressions.resolve("/owners/{}", ["{}", "edit"])
      "/owners/{}/edit"
      iex> SdmapThymeleafSpring.Expressions.resolve("/owners/{}/edit", [""])
      "/owners/{}/"
      iex> SdmapThymeleafSpring.Expressions.resolve("/owners/{}/edit", ["..", "pets"])
      "/owners/pets"
  """
  @spec resolve(String.t(), [String.t()]) :: String.t()
  def resolve(base, segments) do
    base_dir = base |> String.split("/") |> Enum.drop(-1)

    segments
    |> Enum.reduce(Enum.reverse(base_dir), fn
      ".", acc -> acc
      "..", [_ | rest] = acc when length(acc) > 1 -> rest
      "..", acc -> acc
      s, acc -> [s | acc]
    end)
    |> Enum.reverse()
    |> Enum.join("/")
    |> then(fn
      "" -> "/"
      "/" <> _ = path -> path
      path -> "/" <> path
    end)
  end

  ## Expressions in a value

  # Each `${…}` and `*{…}` of a value with its inside.
  defp expressions(value), do: scan(value, 0, [])

  defp scan(value, from, acc) do
    case :binary.match(value, ["${", "*{"], scope: {from, byte_size(value) - from}) do
      :nomatch ->
        Enum.reverse(acc)

      {at, 2} ->
        kind = if binary_part(value, at, 1) == "$", do: :variable, else: :selection

        case closing(value, at + 2) do
          nil ->
            Enum.reverse(acc)

          close ->
            inner = binary_part(value, at + 2, close - at - 2)
            scan(value, close + 1, [{kind, inner} | acc])
        end
    end
  end

  # The inside of the expression that opens at the start of `value` and
  # closes at its end (`open` is the length of the opening).
  defp whole(value, open) do
    if closing(value, open) == byte_size(value) - 1,
      do: {:ok, binary_part(value, open, byte_size(value) - open - 1)},
      else: :error
  end

  # The byte offset of the `}` that closes the brace opened before
  # `from`, skipping quoted text.
  defp closing(value, from) do
    value
    |> binary_part(from, byte_size(value) - from)
    |> :binary.bin_to_list()
    |> Enum.with_index(from)
    |> Enum.reduce_while({1, false}, fn
      {?', _}, {depth, quoted} -> {:cont, {depth, not quoted}}
      _, {depth, true} -> {:cont, {depth, true}}
      {?{, _}, {depth, false} -> {:cont, {depth + 1, false}}
      {?}, i}, {1, false} -> {:halt, {:at, i}}
      {?}, _}, {depth, false} -> {:cont, {depth - 1, false}}
      _, acc -> {:cont, acc}
    end)
    |> case do
      {:at, i} -> i
      _ -> nil
    end
  end

  # `path(params)`: the parameters are the last balanced parentheses.
  defp without_parameters(inner) do
    if String.ends_with?(inner, ")") do
      case opening(inner) do
        nil -> inner
        at -> binary_part(inner, 0, at)
      end
    else
      inner
    end
  end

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

  # The outermost property paths of a SpEL tree: a property chain is one
  # path; inside method arguments, indexers and operators the walk goes on.
  defp node_paths(%Node{} = node) do
    case Tree.property_path(node) do
      [_ | _] = path ->
        if node.kind in [:compound, :property], do: [path], else: []

      _ ->
        Enum.flat_map(node.children, &node_paths/1)
    end
  end
end
