# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Callbacks do
  @moduledoc """
  Which calls of libraries, other than the JDK, surely run a function that
  they get: a `TransactionTemplate` runs its callback before it returns. A
  `RowMapper` runs only if there are rows, and a library that is not named
  here may keep the function or drop it.

  A new library needs an entry here only if it runs what it gets in any case.
  Without one, what a function does counts as possible. The same holds for an interface that
  calls a method of its own (`default/1`).
  """

  # What runs each function that it gets, each time it returns normally.
  @runs ~r"""
  ^(
    org\.springframework\.(
      transaction\.support\.Transaction(Template|Operations)\#execute
      |transaction\.reactive\.TransactionalOperator\#create
      |orm\.(hibernate\d\.HibernateTemplate|jpa\.\w+)\#execute
      |jdbc\.core\.(\w+\.)*\w+\#execute\(
      |jms\.core\.Jms(Messaging)?(Template|Operations)\#(send|sendAndReceive|execute)\(
      |web\.client\.Rest(Template|Operations)\#execute\(
      |security\.config\.
    )
    |org\.springframework\.retry\.(support\.RetryTemplate|RetryOperations)\#execute\(
      Lorg/springframework/retry/RetryCallback;(Lorg/springframework/retry/RetryState;)?\)
    |org\.springframework\.core\.retry\.Retry(Template|Operations)\#execute\(
    |io\.github\.resilience4j\.(retry\.Retry|circuitbreaker\.CircuitBreaker|bulkhead\.Bulkhead
      |ratelimiter\.RateLimiter)\#execute(Checked)?(Callable|Runnable|Supplier)\(
    |org\.hibernate\.(\w+\.)*(Session|SharedSessionContract|StatelessSession)\#do(Returning)?Work\(
    |org\.neo4j\.driver\.(\w+\.)*Session\#(execute(Read|Write)|(read|write)Transaction)\(
    |org\.apache\.http\.(\w+\.)*\w*HttpClient\#execute\(
    |org\.apache\.hc\.client5\.http\.(\w+\.)*\w*HttpClient\#execute\(
  )
  """x

  # What only starts it, or keeps it to run it at another time.
  @later ~r/^org\.springframework\.(transaction\.reactive|security\.config)\./

  # Of a call that also gets others, the types that it surely runs.
  @types [
    {~r/^org\.springframework\.jdbc\.core\.(\w+\.)*\w+#(query|update)/,
     ~w(ResultSetExtractor PreparedStatementCreator PreparedStatementSetter)}
  ]

  # What a transaction calls of each synchronization that code registers with it.
  @registers ~r/^org\.springframework\.transaction\.support\.TransactionSynchronizationManager#registerSynchronization\(/
  @synchronization ~w(afterCommit afterCompletion beforeCommit beforeCompletion)
  # Methods of interfaces that have code themselves, which calls another one.
  @default %{
    {"org.springframework.context.ApplicationEventPublisher", "publishEvent",
     "(Lorg/springframework/context/ApplicationEvent;)V"} => "(Ljava/lang/Object;)V"
  }

  alias SdmapJavaArchive.Descriptor

  @doc """
  The method that a call surely reaches of a class which does not have the called one
  itself, as the interface calls it there; `nil` if that is not known.

      iex> event = "(Lorg/springframework/context/ApplicationEvent;)V"
      iex> SdmapJavaArchive.Callbacks.default({"org.springframework.context.ApplicationEventPublisher", "publishEvent", event})
      {"org.springframework.context.ApplicationEventPublisher", "publishEvent", "(Ljava/lang/Object;)V"}
      iex> SdmapJavaArchive.Callbacks.default({"java.util.List", "forEach", "(Ljava/util/function/Consumer;)V"})
      nil
  """
  @spec default({String.t(), String.t(), String.t()}) ::
          {String.t(), String.t(), String.t()} | nil
  def default({class, name, _} = ref) do
    with descriptor when descriptor != nil <- @default[ref], do: {class, name, descriptor}
  end

  @doc """
  Whether a call of the method surely runs the function that it gets as
  argument `n`.

      iex> SdmapJavaArchive.Callbacks.runs?("org.springframework.transaction.support.TransactionTemplate#execute(Lorg/springframework/transaction/support/TransactionCallback;)Ljava/lang/Object;", 0)
      true
      iex> SdmapJavaArchive.Callbacks.runs?("org.springframework.jdbc.core.JdbcTemplate#query(Ljava/lang/String;Lorg/springframework/jdbc/core/RowMapper;)Ljava/util/List;", 1)
      false
      iex> SdmapJavaArchive.Callbacks.runs?("com.example.Retry#call(Ljava/lang/Runnable;)V", 0)
      false
  """
  @spec runs?(String.t(), non_neg_integer()) :: boolean()
  def runs?(key, n) do
    key =~ @runs or
      Enum.any?(@types, fn {methods, types} -> key =~ methods and type(key, n) in types end)
  end

  @doc """
  The names of the methods that a call surely runs of the object that it gets, if it
  knows several (`afterCommit` of a `TransactionSynchronization`); `[]` for any other.
  """
  @spec methods(String.t()) :: [String.t()]
  def methods(key), do: if(key =~ @registers, do: @synchronization, else: [])

  @doc """
  Whether such a call returns only after the function has run without an exception.

      iex> SdmapJavaArchive.Callbacks.awaits?("io.github.resilience4j.retry.Retry#executeSupplier(Ljava/util/function/Supplier;)Ljava/lang/Object;", 0)
      true
      iex> SdmapJavaArchive.Callbacks.awaits?("org.springframework.retry.support.RetryTemplate#execute(Lorg/springframework/retry/RetryCallback;Lorg/springframework/retry/RecoveryCallback;)Ljava/lang/Object;", 0)
      false
  """
  @spec awaits?(String.t(), non_neg_integer()) :: boolean()
  def awaits?(key, n), do: runs?(key, n) and not (key =~ @later)

  defp type(key, n) do
    [_, descriptor] = String.split(key, "(", parts: 2)

    with {:ok, {types, _returns}} <- Descriptor.method("(" <> descriptor),
         type when is_binary(type) <- Enum.at(types, n),
         do: type |> String.split(".") |> List.last(),
         else: (_ -> nil)
  end
end
