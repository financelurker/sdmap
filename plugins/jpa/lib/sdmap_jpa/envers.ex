# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.Envers do
  @moduledoc """
  The tables Hibernate Envers writes for audited entities (`@Audited`, see
  `SdmapJpa.Callbacks`): for each table an audited entity is stored in, an
  audit table of the same name with a prefix and a suffix (by default
  none and `_AUD`, else `spring.jpa.properties.org.hibernate.envers.
  audit_table_prefix` and `…audit_table_suffix` of the application's
  configuration), with the table's columns and `REV` and `REVTYPE`; and
  the table of revisions, `REVINFO`.

  The component `aspect hibernate_envers audit` `writes` them: an audit
  table with the attribute `entities` (the class names of the entities
  stored in its table, sorted), since Envers writes it only where it runs
  for those entities' objects (rule 8 of the specification's "Following
  a chain"); `REVINFO` without, since every audited entity's change
  writes a revision.
  """

  alias SdmapSdk.{Aspect, Element, Link}

  @prefix_key "spring.jpa.properties.org.hibernate.envers.audit_table_prefix"
  @suffix_key "spring.jpa.properties.org.hibernate.envers.audit_table_suffix"

  @typedoc """
  An audit table: its name, schema and address (`SdmapSql.Schema.key/1`),
  columns, primary key and the addresses it references, and the entities
  it audits.
  """
  @type table :: %{
          name: String.t(),
          schema: String.t() | nil,
          address: String.t(),
          columns: [map()],
          primary_key: [String.t()],
          references: [String.t()],
          audits: [String.t()]
        }

  @doc "The configuration keys of the prefix and the suffix of audit tables."
  @spec keys() :: {String.t(), String.t()}
  def keys, do: {@prefix_key, @suffix_key}

  @doc """
  The audit tables of the entities among `mapped` (the tables of each
  entity class, `{class, mappings}`) that Envers audits (`audited`, their
  class ids), with `REVINFO`, sorted by address; none if none is audited.
  `affix` is `{prefix, suffix}`.
  """
  @spec tables([{Element.t(), [map()]}], MapSet.t(String.t()), {String.t(), String.t()}) ::
          [table()]
  def tables(mapped, audited, {prefix, suffix}) do
    audit =
      for {class, mappings} <- mapped,
          MapSet.member?(audited, class.id),
          m <- mappings,
          do: audit_table(m, class, prefix, suffix)

    if audit == [] do
      []
    else
      [revinfo() | audit]
      |> Enum.group_by(& &1.address)
      |> Enum.map(fn {_address, [first | _] = list} ->
        %{first | audits: list |> Enum.flat_map(& &1.audits) |> Enum.uniq() |> Enum.sort()}
      end)
      |> Enum.sort_by(& &1.address)
    end
  end

  defp audit_table(m, class, prefix, suffix) do
    name = prefix <> m.name <> suffix

    %{
      name: name,
      schema: m.schema,
      address: SdmapSql.Schema.key(List.wrap(m.schema) ++ [name]),
      columns:
        m.columns ++
          [%{"name" => "REV", "type" => "int"}, %{"name" => "REVTYPE", "type" => "byte"}],
      primary_key: m.primary_key ++ ["REV"],
      references: ["revinfo"],
      audits: [class.key]
    }
  end

  defp revinfo do
    %{
      name: "REVINFO",
      schema: nil,
      address: "revinfo",
      columns: [%{"name" => "REV", "type" => "int"}, %{"name" => "REVTSTMP", "type" => "long"}],
      primary_key: ["REV"],
      references: [],
      audits: []
    }
  end

  @doc """
  The `writes` links of the Envers component of `artifact` to the tables,
  each by the id of its dataset (`dataset_id`): an audit table with
  `entities`, the entities it audits, `REVINFO` without.
  """
  @spec links(Element.t(), [table()], (String.t() -> String.t())) :: [Link.t()]
  def links(artifact, tables, dataset_id) do
    envers = Aspect.id(artifact, "hibernate_envers", "audit")

    for t <- tables do
      attrs = if t.audits == [], do: %{}, else: %{"entities" => t.audits}
      Link.new("writes", envers, dataset_id.(t.address), attrs)
    end
  end
end
