# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Enhanced do
  @moduledoc """
  The methods that a persistence provider adds to the classes of entities when they are
  compiled, EclipseLink (weaving) and Hibernate (bytecode enhancement):

      public String _persistence_get_text() {
        _persistence_checkFetched("text");   // loads the field and sets it
        return text;
      }

  Such a method sets fields when it loads them, which changes nothing that is stored. Only
  those that stand for an assignment in the code (`_persistence_set_…`, `$$_hibernate_write_…`) do.

  The name alone does not tell, as the application may use it, too. The class must have
  an interface that only the provider adds, and the method no line numbers where the
  other methods of its class have some. In a class without any, none is known.
  """

  alias SdmapSdk.Element

  # By the interface that the provider adds: how the names of its methods begin, and those
  # of them that change the object.
  @eclipselink {"#_persistence_", "#_persistence_set"}
  @hibernate {"#$$_hibernate_", "#$$_hibernate_write_"}
  @providers %{
    "org.eclipse.persistence.internal.weaving.PersistenceWeaved" => @eclipselink,
    "org.hibernate.engine.spi.ManagedEntity" => @hibernate,
    "org.hibernate.engine.spi.ManagedMappedSuperclass" => @hibernate,
    "org.hibernate.engine.spi.ManagedComposite" => @hibernate
  }

  @doc "Those of the `methods` of a class that the provider added and that change nothing stored."
  @spec loading(Element.t(), [Element.t()]) :: [Element.t()]
  def loading(class, methods) do
    with [{added, changing} | _] <-
           for(i <- class.attributes["interfaces"] || [], names = @providers[i], do: names),
         {[_ | _], without} <- Enum.split_with(methods, &lines?/1) do
      for m <- without,
          String.contains?(m.key, added) and not String.contains?(m.key, changing),
          do: m
    else
      _ -> []
    end
  end

  defp lines?(%{attributes: %{"control_flow" => %{"nodes" => nodes}}}),
    do: Enum.any?(nodes, &is_map_key(&1, "line"))

  defp lines?(_method), do: false
end
