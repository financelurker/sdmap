# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNeo4j.Driver do
  @moduledoc """
  The methods of the Neo4j Java driver that take Cypher as their first
  argument: those of sessions and transactions, `Driver.executableQuery`
  and the constructor of a query object. Bytecode names the type that the
  code calls them on, so every type that has or inherits one is listed.
  """

  @runners ~w(QueryRunner SimpleQueryRunner Session Transaction TransactionContext
              async.AsyncQueryRunner async.AsyncSession async.AsyncTransaction
              async.AsyncTransactionContext
              reactive.ReactiveQueryRunner reactive.ReactiveSession reactive.ReactiveTransaction
              reactive.ReactiveTransactionContext
              reactivestreams.ReactiveQueryRunner reactivestreams.ReactiveSession
              reactivestreams.ReactiveTransaction reactivestreams.ReactiveTransactionContext
              reactive.RxQueryRunner reactive.RxSession reactive.RxTransaction)
  @old_runners ~w(StatementRunner Session Transaction)

  @targets for(r <- @runners, n <- ~w(run runAsync), do: {"org.neo4j.driver." <> r, n}) ++
             for(r <- @old_runners, n <- ~w(run runAsync), do: {"org.neo4j.driver.v1." <> r, n}) ++
             [
               {"org.neo4j.driver.Driver", "executableQuery"},
               {"org.neo4j.driver.Query", "<init>"},
               {"org.neo4j.driver.Query", "withText"},
               {"org.neo4j.driver.v1.Statement", "<init>"}
             ]

  @doc "The methods, each as class and name, for `SdmapJavaArchive.ClassFile.parse/2`."
  @spec targets() :: [{String.t(), String.t()}]
  def targets, do: @targets

  @doc """
  Whether a call of one of them passes Cypher, by its descriptor: `run`
  also takes a query object, whose constructor counts instead.
  """
  @spec cypher?(String.t()) :: boolean()
  def cypher?(descriptor), do: String.starts_with?(descriptor, "(Ljava/lang/String;")
end
