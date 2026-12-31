# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.TransactionsTest do
  use ExUnit.Case, async: true
  doctest SdmapJavaArchive.Transactions

  alias SdmapJavaArchive.Transactions

  defp step(key, arguments \\ nil),
    do: Transactions.step(%{"method" => key <> ")V", "arguments" => arguments})

  @both for root <- ~w(javax jakarta), do: root
  @managers for name <- ~w(transaction.PlatformTransactionManager orm.jpa.JpaTransactionManager
                           transaction.support.AbstractPlatformTransactionManager
                           jdbc.datasource.DataSourceTransactionManager),
                do: "org.springframework." <> name

  test "knows the rollbacks of JPA, JTA, Hibernate, Spring and JDBC" do
    own =
      ["org.hibernate.Transaction"] ++
        for root <- @both,
            name <- ~w(persistence.EntityTransaction transaction.UserTransaction
                       transaction.TransactionManager transaction.Transaction),
            do: "#{root}.#{name}"

    for class <- own ++ @managers ++ ["java.sql.Connection"] do
      assert {class, step(class <> "#rollback(")} == {class, :undoes}
      assert {class, step(class <> "#commit(")} == {class, :ends}
    end

    for class <- own, do: assert({class, step(class <> "#setRollbackOnly(")} == {class, :marks})
    for class <- own, do: assert({class, step(class <> "#begin(")} == {class, :begins})
    for class <- @managers, do: assert(step(class <> "#getTransaction(LD;") == :begins)
    assert step("org.hibernate.Session#beginTransaction(") == :begins
    assert step("org.hibernate.SharedSessionContract#beginTransaction(") == :begins
  end

  test "a part that is rolled back leaves the transaction open" do
    assert step("java.sql.Connection#rollback(Ljava/sql/Savepoint;") == :marks

    assert step("org.springframework.transaction.TransactionStatus#rollbackToSavepoint(LO;") ==
             :marks
  end

  test "JDBC begins one where each statement no longer commits itself" do
    assert step("java.sql.Connection#setAutoCommit(Z", ["0"]) == :begins
    assert step("java.sql.Connection#setAutoCommit(Z", nil) == :begins
    assert step("java.sql.Connection#setAutoCommit(Z", ["1"]) == :ends
  end

  test "other methods do nothing with it" do
    # The current one, which is there already.
    assert step("jakarta.transaction.TransactionManager#getTransaction(") == nil
    assert step("shop.Transaction#rollback(") == nil
    assert Transactions.step(%{"kind" => "return"}) == nil
  end
end
