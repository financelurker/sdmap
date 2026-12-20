# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleafSpring do
  @moduledoc """
  Thymeleaf with Spring MVC, a plugin of the Software Documentation Map
  (SDMap).

    * `SdmapThymeleafSpring.Dialect` (type `thymeleaf_spring`) is a dialect
      of the `html` analyzer that applies where `thymeleaf-spring` is in
      the artifact. It joins what a template says to what the `spring`
      analyzer found in the controllers: the URL a page is shown at (for
      forms without `action` and relative links), the types of the model
      objects a template binds, the fields it shows and edits, where it
      shows validation errors, and the texts of message keys from
      `spring.messages.basename`.

  Expressions are only parsed (`SdmapSpel`), never evaluated.
  """

  @doc "The plugin modules of this package."
  @spec plugins() :: [module()]
  def plugins, do: [SdmapThymeleafSpring.Dialect]
end
