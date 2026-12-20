# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Reuse do
  @moduledoc """
  Reads `REUSE.toml`, which declares the license of files that cannot carry
  an SPDX header, such as JSON, or that keep a third-party license, such as
  vendored files. The format follows the REUSE specification 3.3.

  Only the part of TOML that `REUSE.toml` needs is accepted: comments,
  `version = 1`, `[[annotations]]` tables, and keys with a string or a
  one-line array of strings as value. Each annotation needs `path`,
  `SPDX-FileCopyrightText` and `SPDX-License-Identifier`. `precedence` may
  only be `"closest"`, the default: a header in the file wins over the
  annotation.

  In `path`, `*` matches any characters except `/`, `**` matches any
  characters including `/`, and `\\\\*` matches a literal `*`. If several
  annotations match a file, the last one applies.
  """

  @typedoc "One `[[annotations]]` table."
  @type annotation :: %{paths: [String.t()], license: String.t(), copyright: [String.t()]}

  @doc "Parses the source of a `REUSE.toml`."
  @spec parse(binary()) :: {:ok, [annotation()]} | {:error, String.t()}
  def parse(source) do
    source
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.reduce_while({:top, %{}, []}, &parse_line/2)
    |> finish()
  end

  @doc """
  Reads and parses `REUSE.toml` in the repository root. A missing file has no
  annotations; an invalid one raises a `Mix.Error`.
  """
  @spec read!(Path.t()) :: [annotation()]
  def read!(root) do
    path = Path.join(root, "REUSE.toml")

    with {:ok, source} <- File.read(path),
         {:ok, annotations} <- parse(source) do
      annotations
    else
      {:error, :enoent} -> []
      {:error, reason} -> Mix.raise("#{path}: #{reason_text(reason)}")
    end
  end

  defp reason_text(reason) when is_binary(reason), do: reason
  defp reason_text(reason), do: :file.format_error(reason) |> to_string()

  @doc """
  The license an annotation declares for `path` (relative to the repository
  root, with `/`), or `nil`.
  """
  @spec license_for([annotation()], String.t()) :: String.t() | nil
  def license_for(annotations, path) do
    annotations
    |> Enum.reverse()
    |> Enum.find_value(fn a -> if Enum.any?(a.paths, &path_matches?(&1, path)), do: a.license end)
  end

  @doc "Whether a REUSE path pattern matches a path."
  @spec path_matches?(String.t(), String.t()) :: boolean()
  def path_matches?(pattern, path), do: Regex.match?(glob_regex(pattern), path)

  defp glob_regex(pattern) do
    body =
      pattern
      |> tokens([])
      |> Enum.map_join(fn
        :globstar -> ".*"
        :star -> "[^/]*"
        {:char, c} -> Regex.escape(c)
      end)

    Regex.compile!("\\A" <> body <> "\\z", "u")
  end

  defp tokens("", acc), do: Enum.reverse(acc)
  defp tokens("\\*" <> rest, acc), do: tokens(rest, [{:char, "*"} | acc])
  defp tokens("**" <> rest, acc), do: tokens(rest, [:globstar | acc])
  defp tokens("*" <> rest, acc), do: tokens(rest, [:star | acc])

  defp tokens(string, acc) do
    {char, rest} = String.next_codepoint(string)
    tokens(rest, [{:char, char} | acc])
  end

  defp parse_line({line, number}, {section, table, done}) do
    case classify(String.trim(line)) do
      :skip ->
        {:cont, {section, table, done}}

      :annotations ->
        {:cont, {:annotation, %{}, close(section, table, done)}}

      {:pair, key, value} ->
        put(section, table, done, key, value, number)

      :invalid ->
        {:halt, {:error, "line #{number}: unsupported syntax"}}
    end
  end

  defp put(:top, table, done, "version", 1, _number),
    do: {:cont, {:top, Map.put(table, "version", 1), done}}

  defp put(:annotation, table, done, key, value, number) do
    if Map.has_key?(table, key),
      do: {:halt, {:error, "line #{number}: duplicate key #{key}"}},
      else: {:cont, {:annotation, Map.put(table, key, value), done}}
  end

  defp put(_section, _table, _done, key, _value, number),
    do: {:halt, {:error, "line #{number}: unexpected key #{key}"}}

  defp close(_section, table, done), do: [table | done]

  defp finish({:error, _} = error), do: error

  # The version is the only top-level key, so it was seen if and only if the
  # top-level table is not empty when the first annotation starts.
  defp finish({section, table, done}) do
    tables = Enum.reverse(close(section, table, done))

    case tables do
      [%{"version" => 1} | annotations] ->
        annotations
        |> Enum.with_index(1)
        |> Enum.reduce_while({:ok, []}, &annotation/2)
        |> reverse()

      _ ->
        {:error, "missing version = 1 before the first annotation"}
    end
  end

  defp reverse({:ok, list}), do: {:ok, Enum.reverse(list)}
  defp reverse(error), do: error

  defp annotation({table, index}, {:ok, acc}) do
    with {:ok, paths} <- strings(table, "path"),
         {:ok, [license]} <- strings(table, "SPDX-License-Identifier"),
         {:ok, copyright} <- strings(table, "SPDX-FileCopyrightText"),
         :ok <- precedence(table),
         [] <-
           Map.keys(table) -- ~w(path precedence SPDX-License-Identifier SPDX-FileCopyrightText) do
      {:cont, {:ok, [%{paths: paths, license: license, copyright: copyright} | acc]}}
    else
      _ ->
        {:halt,
         {:error,
          "annotation #{index}: needs path, SPDX-FileCopyrightText and one SPDX-License-Identifier, and no other keys"}}
    end
  end

  defp strings(table, key) do
    case Map.get(table, key) do
      value when is_binary(value) -> {:ok, [value]}
      [_ | _] = values -> {:ok, values}
      _ -> :error
    end
  end

  defp precedence(table) do
    if Map.get(table, "precedence", "closest") == "closest", do: :ok, else: :error
  end

  defp classify(""), do: :skip
  defp classify("#" <> _), do: :skip
  defp classify("[[annotations]]"), do: :annotations

  defp classify(line) do
    with [key, value] <- String.split(line, "=", parts: 2),
         key = String.trim(key),
         true <- Regex.match?(~r/\A[A-Za-z0-9_-]+\z/, key),
         {:ok, value} <- value(String.trim(value)) do
      {:pair, key, value}
    else
      _ -> :invalid
    end
  end

  defp value("1"), do: {:ok, 1}

  defp value("[" <> rest), do: string_list(String.trim_leading(rest), [])

  defp value(string) do
    case basic_string(string) do
      {:ok, value, rest} -> if comment_or_empty?(rest), do: {:ok, value}, else: :error
      :error -> :error
    end
  end

  defp string_list("]" <> rest, acc) do
    if comment_or_empty?(rest), do: {:ok, Enum.reverse(acc)}, else: :error
  end

  defp string_list(string, acc) do
    case basic_string(string) do
      {:ok, value, rest} ->
        case String.trim_leading(rest) do
          "," <> rest -> string_list(String.trim_leading(rest), [value | acc])
          "]" <> _ = rest -> string_list(rest, [value | acc])
          _ -> :error
        end

      :error ->
        :error
    end
  end

  defp basic_string("\"" <> rest), do: basic_string(rest, "")
  defp basic_string(_), do: :error

  defp basic_string("\"" <> rest, acc), do: {:ok, acc, rest}
  defp basic_string("\\\"" <> rest, acc), do: basic_string(rest, acc <> "\"")
  defp basic_string("\\\\" <> rest, acc), do: basic_string(rest, acc <> "\\")
  defp basic_string("\\" <> _, _acc), do: :error
  defp basic_string("", _acc), do: :error

  defp basic_string(string, acc) do
    {char, rest} = String.next_codepoint(string)
    basic_string(rest, acc <> char)
  end

  defp comment_or_empty?(rest) do
    rest = String.trim(rest)
    rest == "" or String.starts_with?(rest, "#")
  end
end
