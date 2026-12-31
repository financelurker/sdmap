# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.FrameworkErrors do
  @moduledoc """
  Which exceptions Spring itself throws for a handler method of a controller, by
  what it takes:

  | Exception | Only for |
  |---|---|
  | `MethodArgumentNotValidException`, `BindException` | an object that Spring binds or validates |
  | `HttpMessageNotReadableException` | a body that Spring reads |
  | `MethodArgumentTypeMismatchException` and what is above it | a parameter that Spring converts |
  | `MissingServletRequestParameterException` | a `@RequestParam` that must be there |
  | `MaxUploadSizeExceededException`, `MultipartException` | an upload, or the fields of a form |
  | `IllegalArgumentException`, `IllegalStateException` | any parameter |

  Code may still throw one itself. Of the others, those of the JDK that no instruction throws need a call, and
  those of a library that Spring does not call for a request need one of a
  library. `sort/3` says so to `SdmapReach.Errors` (`errors_from`). Any other may
  always occur, such as `Exception`, `IOException` (the answer may fail to
  be written) or one of `org.springframework.web`.
  """

  alias SdmapJavaFlow.Constraints
  alias SdmapSdk.Element
  alias SdmapSpring.{Arguments, Java, Web}

  @bind "org.springframework.web.bind.annotation."
  @multipart "org.springframework.web.multipart."
  @object ~w(org.springframework.web.bind.MethodArgumentNotValidException
             org.springframework.validation.BindException)
  @unreadable ~w(org.springframework.http.converter.HttpMessageNotReadableException)
  @mismatch ~w(org.springframework.web.method.annotation.MethodArgumentTypeMismatchException
               org.springframework.beans.TypeMismatchException)
  @missing ~w(org.springframework.web.bind.MissingServletRequestParameterException)
  @upload [@multipart <> "MaxUploadSizeExceededException", @multipart <> "MultipartException"]
  @argument ~w(java.lang.IllegalArgumentException java.lang.IllegalStateException)
  @by_rule @object ++ @mismatch ++ @upload
  # Those with none below them.
  @created @unreadable ++
             @missing ++ [hd(@object), hd(@mismatch), hd(@upload)]

  # What an instruction throws, and what is above it or also comes from writing the answer.
  @by_code ~w(java.lang.Throwable java.lang.Exception java.lang.RuntimeException java.lang.Error
              java.lang.NullPointerException java.lang.ArithmeticException
              java.lang.ClassCastException java.lang.IndexOutOfBoundsException
              java.lang.ArrayIndexOutOfBoundsException java.lang.ArrayStoreException
              java.lang.NegativeArraySizeException java.lang.StackOverflowError
              java.lang.OutOfMemoryError java.lang.VirtualMachineError java.lang.LinkageError
              java.lang.NoClassDefFoundError java.lang.ExceptionInInitializerError
              java.io.IOException)
  # What Spring calls, or may call, for each request.
  @for_requests ~w(org.springframework. jakarta.servlet. javax.servlet. jakarta.validation.
                   javax.validation. com.fasterxml.jackson. tools.jackson.)
  # Parts of Spring that only code calls.
  @by_calls ~w(dao. data. jdbc. jms. kafka. ldap. mail. orm. amqp. transaction. web.client.
               web.reactive.function.client.)
            |> Enum.map(&("org.springframework." <> &1))

  @body [@bind <> "RequestBody", @bind <> "RequestPart"]
  @entities ~w(org.springframework.http.HttpEntity org.springframework.http.RequestEntity)
  @requests ~w(jakarta.servlet. javax.servlet. org.springframework.web.context.request.)
  # What Spring gives as it is.
  @given @requests ++ ~w(java.security. org.springframework.ui. org.springframework.validation.)
  @object_model @bind <> "ModelAttribute"

  @doc """
  Of the `errors` that handlers of a controller name, those that only the code
  which its handler `method` leads to may cause: by the kind of code that it takes.
  """
  @spec sort([String.t()], Java.t(), Element.t()) :: %{String.t() => [String.t()]}
  def sort(errors, java, method) do
    if Web.mapped?(java, method) do
      parameters = parameters(java, method)
      by_spring = for {names, true} <- by_spring(java, method, parameters), n <- names, do: n

      errors
      |> Enum.reject(&(&1 in by_spring))
      |> Enum.group_by(&needs/1)
      |> Map.delete(nil)
      |> Map.new(fn {from, names} -> {from, names |> Enum.uniq() |> Enum.sort()} end)
    else
      %{}
    end
  end

  defp by_spring(java, method, parameters) do
    any? = &Enum.any?(parameters, &1)
    form? = not (reads_only?(java, method) or parameters == [])

    [
      {@object, any?.(&(object?(java, &1) or validated?(&1)))},
      {@unreadable, any?.(&body?(java, &1))},
      {@mismatch, any?.(&converted?(java, &1))},
      {@missing, any?.(&needed?(java, &1))},
      {@upload, any?.(&(upload?(&1) or (form? and not body?(java, &1))))},
      {@argument, parameters != []}
    ]
  end

  defp needs("java." <> _ = error) when error not in @by_code, do: "calls"

  defp needs(error) do
    cond do
      error in @created -> "created"
      error in @by_rule -> "library"
      error in @by_code -> nil
      String.starts_with?(error, @by_calls) -> "library"
      String.starts_with?(error, @for_requests) -> nil
      true -> "library"
    end
  end

  # The parameters with their annotations, also those that a super type of the
  # controller gives them.
  defp parameters(java, method) do
    declared = [method | declarations(java, method)]
    generic = method.attributes["generic_parameters"] || []

    for {type, i} <- Enum.with_index(method.attributes["parameters"] || []) do
      annotations =
        Enum.flat_map(declared, &(Enum.at(&1.attributes["parameter_annotations"] || [], i) || []))

      %{type: type, generic: Enum.at(generic, i) || type, annotations: annotations}
    end
  end

  defp declarations(java, method) do
    arity = length(method.attributes["parameters"] || [])

    for class <- Java.hierarchy(java, Java.owner(java, method)),
        m <- Java.methods(java, class),
        m.id != method.id,
        Java.method_name(m) == Java.method_name(method),
        length(m.attributes["parameters"] || []) == arity,
        do: m
  end

  defp body?(java, %{annotations: annotations, type: type}),
    do: type in @entities or Enum.any?(@body, &Java.has?(java, annotations, &1))

  defp object?(java, %{annotations: annotations, type: type, generic: generic}) do
    Java.has?(java, annotations, @object_model) or
      Arguments.implicit?(java, annotations, type, generic)
  end

  defp validated?(%{annotations: annotations}) do
    Constraints.valid?(annotations) or
      Enum.any?(annotations, &(&1["type"] =~ ~r/\.Valid[^.]*\z/))
  end

  defp converted?(java, %{type: type} = parameter) do
    not (type == "java.lang.String" or body?(java, parameter) or
           String.starts_with?(type, @given))
  end

  defp needed?(java, %{annotations: annotations, type: type}) do
    type != "java.util.Optional" and
      Enum.any?(Java.find(java, annotations, @bind <> "RequestParam"), fn a ->
        Java.values(a, "required") != [false] and Java.values(a, "defaultValue") == []
      end)
  end

  defp upload?(%{annotations: annotations, generic: generic, type: type}) do
    String.contains?(generic, ["Multipart", "Part", "FilePart"]) or
      String.starts_with?(type, @requests) or
      Enum.any?(annotations, &(&1["type"] == @bind <> "RequestPart"))
  end

  # Whether the method only answers requests without a body.
  defp reads_only?(java, method),
    do: Java.has?(java, Java.annotations(method), @bind <> "GetMapping")
end
