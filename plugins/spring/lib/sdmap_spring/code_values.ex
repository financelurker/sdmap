# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.CodeValues do
  @moduledoc """
  What `SdmapJavaArchive.Addresses` needs to read a text, such as a URL or
  a resource location, that the code assembles: the callers of a method
  with the values they pass (`callers/1`, for `Addresses.trace/4`), and
  what a field or property stands for (`field_text/2`, for
  `Addresses.render/2`):

    * a field with `@Value`, or one that a constructor stores a `@Value`
      parameter in, is the annotation's expression;
    * a field or property (a getter or a record's accessor) of a
      `@ConfigurationProperties` class is its key as a placeholder, such
      as `${app.export-dir}` for `getExportDir()` under the prefix `app`.

  The context holds the artifact's code (`SdmapSpring.Java`), a function
  that reads a class file, and the callers of each method by its id (from
  the `calls` links, `callers_of/1`).
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapSpring.{Beans, Java}

  @value "org.springframework.beans.factory.annotation.Value"

  @typedoc "The code, a reader of class files, and the callers of each method."
  @type context :: %{
          java: Java.t(),
          read: (SdmapSdk.Element.t() -> {:ok, binary()} | {:error, term()}),
          callers: %{String.t() => [String.t()]}
        }

  @doc "The ids of the methods that call each method, by its id, from the `calls` links."
  @spec callers_of([SdmapSdk.Link.t()]) :: %{String.t() => [String.t()]}
  def callers_of(links) do
    links
    |> Enum.filter(&(&1.type == "calls"))
    |> Enum.group_by(& &1.to, & &1.from)
  end

  @doc """
  For `SdmapJavaArchive.Addresses.trace/4`: each method that calls
  `method`, with the value it passes as the parameter at `index`.
  """
  @spec callers(context()) ::
          (SdmapSdk.Element.t(), non_neg_integer() ->
             [{SdmapSdk.Element.t(), SdmapJavaArchive.Addresses.value()}])
  def callers(context) do
    fn method, index ->
      {callee_name, callee_descriptor} = name_and_descriptor(method)

      for caller_id <- context.callers |> Map.get(method.id, []) |> Enum.uniq() |> Enum.sort(),
          caller = context.java.by_id[caller_id],
          caller != nil and caller.type == "function",
          class = context.java.by_id[caller.parent],
          class != nil,
          {:ok, bytes} <- [context.read.(class)],
          {:ok, parsed} <- [
            ClassFile.parse(bytes, addresses: [{call_class(method), callee_name}])
          ],
          m <- parsed.methods,
          "#{class.key}##{m.name}#{m.descriptor}" == caller.key,
          %{call: {_, ^callee_name, ^callee_descriptor}, arguments: args} <- m.addresses,
          value = Enum.at(args, index),
          value != nil,
          do: {caller, value}
    end
  end

  defp name_and_descriptor(method) do
    signature = Java.signature(method)
    [name, rest] = String.split(signature, "(", parts: 2)
    {name, "(" <> rest}
  end

  defp call_class(method), do: method.key |> String.split("#", parts: 2) |> hd()

  @doc """
  What a field or property of the artifact's classes stands for, or nil
  if it is not known.
  """
  @spec field_text(context(), SdmapJavaArchive.Addresses.member()) :: String.t() | nil
  def field_text(context, {owner, name, _descriptor}) do
    with %{} = class <- context.java.classes[owner] do
      field_value(context.java, class, name) || parameter_value(context, class, name) ||
        property_value(context.java, class, name)
    end
  end

  defp field_value(java, class, name) do
    Enum.find_value(Map.get(class.attributes, "fields", []), fn f ->
      if f["name"] == name, do: value_of(java, f["annotations"] || [])
    end)
  end

  defp parameter_value(context, class, name) do
    with {:ok, bytes} <- context.read.(class),
         {:ok, parsed} <- ClassFile.parse(bytes, copies: true) do
      methods = Map.new(Java.methods(context.java, class), &{&1.key, &1})
      Enum.find_value(parsed.methods, &constructor_value(context.java, class, methods, &1, name))
    else
      _ -> nil
    end
  end

  # The `@Value` on the parameter of a constructor that is stored in the
  # field `name`.
  defp constructor_value(java, class, methods, m, name) do
    with true <- m.name == "<init>",
         {index, ^name} <- List.keyfind(m.parameter_fields, name, 1),
         %{} = element <- methods["#{class.key}##{m.name}#{m.descriptor}"],
         annotations when is_list(annotations) <-
           Enum.at(Map.get(element.attributes, "parameter_annotations", []), index) do
      value_of(java, annotations)
    else
      _ -> nil
    end
  end

  defp value_of(java, annotations) do
    case Java.find(java, annotations, @value) do
      [a | _] -> Java.string(a, "value")
      [] -> nil
    end
  end

  # The key that a @ConfigurationProperties class binds to its field.
  defp property_value(java, class, name) do
    with prefix when is_binary(prefix) <- Beans.properties_prefix(java, class),
         true <- SdmapSpringConfig.property_key(prefix, name) in Beans.bound_keys(class, prefix) do
      "${" <> SdmapSpringConfig.property_key(prefix, name) <> "}"
    else
      _ -> nil
    end
  end
end
