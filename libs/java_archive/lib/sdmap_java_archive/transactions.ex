# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Transactions do
  @moduledoc """
  The methods by which Java code begins, ends and rolls back a transaction itself:
  those of JDBC, JPA, JTA, Hibernate and Spring.
  """

  @manager ~S"org\.springframework\.(?:\w+\.)*\w*TransactionManager"
  @jta ~S"(?:jakarta|javax)\.transaction\.(?:UserTransaction|TransactionManager|Transaction)"
  @jpa ~S"(?:jakarta|javax)\.persistence\.EntityTransaction|org\.hibernate\.Transaction"
  @status ~S"org\.springframework\.transaction\.(?:support\.)?\w*(?:Transaction(?:Status|Execution)|SavepointManager)"

  @begins ~r/^(?:(?:#{@jpa}|#{@jta})#begin|(?:#{@manager})#getTransaction|org\.hibernate\.\w*Session\w*#beginTransaction)\(/
  @ends ~r/^(?:#{@jpa}|#{@jta}|#{@manager}|java\.sql\.Connection)#commit\(/
  @undoes ~r/^(?:(?:#{@jpa}|#{@jta}|#{@manager})#rollback\(|java\.sql\.Connection#rollback\(\))/
  # The transaction goes on, but what it wrote may be lost at its end.
  @marks ~r/^(?:(?:#{@status}|#{@jpa}|#{@jta})#(?:setRollbackOnly|markRollbackOnly|rollbackToSavepoint)|java\.sql\.Connection#rollback)\(/
  # Nearly every call is one of other code.
  @roots ~w(java.sql.Connection# org.hibernate. org.springframework. jakarta. javax.)
  @own_commit "java.sql.Connection#setAutoCommit("

  @typedoc """
  What a call does with the transaction: it begins or commits one, rolls it back, or
  marks it so that its end, or a part of it, is rolled back.
  """
  @type step :: :begins | :ends | :undoes | :marks

  @doc """
  What a `call` node of a `control_flow` does with a transaction, or nil.

      iex> SdmapJavaArchive.Transactions.step(%{"method" => "java.sql.Connection#rollback()V"})
      :undoes
      iex> SdmapJavaArchive.Transactions.step(%{"method" => "java.sql.Connection#close()V"})
      nil
  """
  @spec step(map()) :: step() | nil
  def step(%{"method" => @own_commit <> _} = node),
    do: if(node["arguments"] == ["1"], do: :ends, else: :begins)

  def step(%{"method" => key}) when is_binary(key) do
    cond do
      not String.starts_with?(key, @roots) -> nil
      key =~ @undoes -> :undoes
      key =~ @marks -> :marks
      key =~ @begins -> :begins
      key =~ @ends -> :ends
      true -> nil
    end
  end

  def step(_node), do: nil

  @doc """
  Whether a call that marks a transaction does so with all of it, not only with what follows a
  savepoint.

      iex> SdmapJavaArchive.Transactions.whole?(%{"method" => "java.sql.Connection#rollback(Ljava/sql/Savepoint;)V"})
      false
  """
  @spec whole?(map()) :: boolean()
  def whole?(%{"method" => key}), do: key =~ ~r/#(setRollbackOnly|markRollbackOnly)\(/
end
