# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Answers do
  @moduledoc """
  The methods by which code answers a request with an HTTP status: those of servlets,
  Spring's `ResponseEntity` and the `Response` of JAX-RS.
  """

  @servlet ~r/^(?:javax|jakarta)\.servlet\.http\.HttpServletResponse(?:Wrapper)?#(\w+)\(/
  @response ~r/^(?:javax|jakarta)\.ws\.rs\.core\.Response(\$ResponseBuilder)?#(\w+)\(/
  @entity "org.springframework.http.ResponseEntity"
  @http_servlet ~r/^(?:javax|jakarta)\.servlet\.http\.HttpServlet$/
  @mapping ~r/^org\.springframework\.web\.bind\.annotation\.\w*Mapping$/
  @status "org.springframework.web.bind.annotation.ResponseStatus"
  @refusals ~w(badRequest notFound unprocessableEntity unprocessableContent internalServerError)

  @gives ~r/^(?:org\.springframework\.http\.ResponseEntity|(?:javax|jakarta)\.ws\.rs\.core\.Response)[#$]/
  @sent ~r/^(?:javax|jakarta)\.servlet\.http\.HttpServletResponse(?:Wrapper)?#sendError\(/

  @doc """
  The `control_flow` of a method of a class with a mark where it answers with an error.

  `sendError` counts everywhere. After `setStatus`, Spring sets the status again for a
  handler with `@ResponseStatus` or one that returns an answer. So it counts only in a
  method that is a handler itself, without these: of a servlet, or with a mapping of
  Spring. The code of any other method does not show for which handlers it runs.
  """
  @spec mark(map(), map(), String.t()) :: map() | nil
  def mark(method, class, returns) do
    sets =
      if handler?(method, class) and not again?(method, class, returns), do: @servlet, else: @sent

    methods = %{sets: sets, gives: @gives, status: &status/1}
    SdmapJavaFlow.Answers.mark(method.control_flow, methods)
  end

  defp handler?(method, class) do
    Enum.any?(method.annotations, &(&1["type"] =~ @mapping)) or
      (to_string(class.super) =~ @http_servlet and method.name =~ ~r/^(do[A-Z]|service$)/)
  end

  defp again?(method, class, returns) do
    returns <> "#" =~ @gives or
      Enum.any?(method.annotations ++ class.annotations, &(&1["type"] == @status))
  end

  @doc "What a call has to do with a status (see `t:SdmapJavaFlow.Answers.status/0`)."
  @spec status(String.t()) :: :error | :on | integer() | nil
  def status(@entity <> "#<init>(" <> _), do: -1
  def status(@entity <> "#status(" <> _), do: 0
  def status(@entity <> "$" <> _), do: :on

  def status(@entity <> "#" <> rest),
    do: if((rest |> String.split("(") |> hd()) in @refusals, do: :error)

  def status("org.springframework.http.HttpStatus" <> rest) do
    cond do
      rest =~ ~r/^(Code)?#(valueOf|resolve)\(I\)/ -> 0
      rest =~ ~r/^(Code)?#value\(/ -> :on
      true -> nil
    end
  end

  def status(key) do
    case Regex.run(@servlet, key) || Regex.run(@response, key) do
      [_, "sendError"] -> :error
      [_, "setStatus"] -> 0
      [_, _, "status"] -> 0
      [_, _, name] when name in ~w(notAcceptable serverError) -> :error
      [_, "$" <> _, _] -> :on
      _ -> nil
    end
  end
end
