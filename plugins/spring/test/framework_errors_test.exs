# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.FrameworkErrorsTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSpring.Analyzer

  @web "org.springframework.web."
  @bind @web <> "bind.annotation."
  @controller "io.sdmap.mvc.errors.ErrorController"
  @plain @controller <> "#plain()Ljava/lang/String;"
  @own "io.sdmap.mvc.errors.ErrorHandlers#own(Lio/sdmap/mvc/errors/Missing;)Ljava/lang/String;"

  @not_valid @web <> "bind.MethodArgumentNotValidException"
  @unreadable "org.springframework.http.converter.HttpMessageNotReadableException"
  @mismatch @web <> "method.annotation.MethodArgumentTypeMismatchException"
  @missing @web <> "bind.MissingServletRequestParameterException"
  @too_large @web <> "multipart.MaxUploadSizeExceededException"
  @by_request [@not_valid, @unreadable, @mismatch, @missing, @too_large]

  # The errors that only some code may cause for `plain()`, by that code, with
  # these parameters (type and annotations) and `more` errors with handlers.
  defp from(parameters, more \\ [], annotations \\ nil) do
    more = for error <- more, do: %{"class" => error}

    plain = %{
      "parameters" => for({type, _} <- parameters, do: type),
      "parameter_annotations" => for({_, named} <- parameters, do: named)
    }

    elements =
      mvc_app().elements
      |> with_attributes(@plain, plain)
      |> with_attributes(@plain, if(annotations, do: %{"annotations" => annotations}, else: %{}))
      |> with_attributes(@own, %{
        "annotations" => [annotation("ExceptionHandler", %{"value" => more})]
      })

    {:ok, c} = Analyzer.analyze(%{mvc_app() | elements: elements})
    id = Enum.find(elements, &(&1.key == @plain)).id

    [from] = for %{element: ^id, attributes: %{"errors_from" => f}} <- c.enrichments, do: f
    from
  end

  defp with_attributes(elements, key, attributes) do
    for e <- elements do
      if e.key == key, do: %{e | attributes: Map.merge(e.attributes, attributes)}, else: e
    end
  end

  defp annotation(name, values \\ %{}),
    do: %{"type" => if(name =~ ".", do: name, else: @bind <> name), "values" => values}

  # Which errors Spring itself may cause for a method with these parameters.
  defp by_spring(parameters, annotations \\ nil) do
    created = from(parameters, [@too_large], annotations)["created"] || []
    @by_request -- created
  end

  test "Spring causes an error of the request only for a method that takes such a parameter" do
    string = "java.lang.String"
    assert by_spring([]) == []
    assert by_spring([{string, [annotation("RequestParam", %{"required" => false})]}]) == []
    assert by_spring([{string, [annotation("RequestParam")]}]) == [@missing]
    default = annotation("RequestParam", %{"defaultValue" => "1"})
    assert by_spring([{"int", [default]}]) == [@mismatch]
    assert by_spring([{"java.util.Optional", [annotation("RequestParam")]}]) == [@mismatch]
    assert by_spring([{"long", [annotation("PathVariable")]}]) == [@mismatch]

    entry = "io.sdmap.mvc.errors.Entry"
    body = annotation("RequestBody")
    assert by_spring([{entry, [body]}]) == [@unreadable]

    assert by_spring([{entry, [annotation("jakarta.validation.Valid"), body]}]) ==
             [@not_valid, @unreadable]

    # Bound from the fields of the request.
    assert by_spring([{entry, []}]) == [@not_valid, @mismatch]
    assert by_spring([{"org.springframework.ui.Model", []}]) == []
  end

  test "an upload fails only where Spring reads a form" do
    post = [annotation("PostMapping", %{"value" => ["/x"]})]
    file = {"org.springframework.web.multipart.MultipartFile", [annotation("RequestParam")]}
    request = {"jakarta.servlet.http.HttpServletRequest", []}
    named = {"java.lang.String", [annotation("RequestParam")]}

    assert @too_large in by_spring([file], post)
    assert @too_large in by_spring([request], post)
    assert @too_large in by_spring([named], post)
    refute @too_large in by_spring([named])

    refute @too_large in by_spring(
             [{"io.sdmap.mvc.errors.Entry", [annotation("RequestBody")]}],
             post
           )
  end

  test "any other error comes from the code that may throw it" do
    argument = ~w(java.lang.IllegalArgumentException java.lang.IllegalStateException)
    calls = ~w(java.lang.UnsupportedOperationException java.util.NoSuchElementException)

    more = [
      "java.lang.RuntimeException",
      "javax.servlet.ServletException",
      "org.acme.LimitException",
      "org.springframework.beans.TypeMismatchException",
      "org.springframework.validation.BindException",
      "org.springframework.web.HttpRequestMethodNotSupportedException"
    ]

    assert %{"calls" => found, "library" => library} = from([], more)
    assert found == Enum.sort(argument ++ calls)

    # What is above an error of the request may be thrown as another one below it.
    assert library == [
             "io.sdmap.mvc.errors.Closed",
             "org.acme.LimitException",
             "org.springframework.beans.TypeMismatchException",
             "org.springframework.dao.DataAccessException",
             "org.springframework.dao.DuplicateKeyException",
             "org.springframework.validation.BindException",
             "org.springframework.web.client.RestClientException"
           ]

    assert %{"calls" => ^calls} = from([{"java.lang.String", [annotation("RequestParam")]}])
  end
end
