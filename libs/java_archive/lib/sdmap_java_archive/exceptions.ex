# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Exceptions do
  @moduledoc """
  Whether a `catch` catches an exception: from the super classes of the
  classes of an artifact and of the common exceptions of the JDK, whose
  code no artifact holds.
  """

  @typedoc """
  What a `throw` throws: an object of exactly this class, one of this
  class or below it, or `:unknown`.
  """
  @type thrown :: {:exactly | :below, String.t()} | :unknown

  @throwable "java.lang.Throwable"

  # The classes below each exception, by package.
  @jdk [
    {@throwable, "java.lang", ~w(Exception Error)},
    {"java.lang.Error", "java.lang",
     ~w(AssertionError LinkageError ThreadDeath VirtualMachineError)},
    {"java.lang.LinkageError", "java.lang",
     ~w(ExceptionInInitializerError IncompatibleClassChangeError NoClassDefFoundError
        UnsatisfiedLinkError)},
    {"java.lang.VirtualMachineError", "java.lang",
     ~w(InternalError OutOfMemoryError StackOverflowError)},
    {"java.lang.Exception", "java.lang",
     ~w(CloneNotSupportedException InterruptedException ReflectiveOperationException
        RuntimeException)},
    {"java.lang.ReflectiveOperationException", "java.lang",
     ~w(ClassNotFoundException IllegalAccessException InstantiationException
        NoSuchFieldException NoSuchMethodException)},
    {"java.lang.ReflectiveOperationException", "java.lang.reflect",
     ~w(InvocationTargetException)},
    {"java.lang.RuntimeException", "java.lang",
     ~w(ArithmeticException ArrayStoreException ClassCastException IllegalArgumentException
        IllegalMonitorStateException IllegalStateException IndexOutOfBoundsException
        MatchException NegativeArraySizeException NullPointerException SecurityException
        UnsupportedOperationException)},
    {"java.lang.IllegalArgumentException", "java.lang",
     ~w(IllegalThreadStateException NumberFormatException)},
    {"java.lang.IndexOutOfBoundsException", "java.lang",
     ~w(ArrayIndexOutOfBoundsException StringIndexOutOfBoundsException)},
    {"java.lang.Exception", "java.io", ~w(IOException)},
    {"java.lang.RuntimeException", "java.io", ~w(UncheckedIOException)},
    {"java.io.IOException", "java.io",
     ~w(EOFException FileNotFoundException InterruptedIOException ObjectStreamException
        UnsupportedEncodingException UTFDataFormatException)},
    {"java.io.IOException", "java.net",
     ~w(MalformedURLException ProtocolException SocketException UnknownHostException)},
    {"java.io.InterruptedIOException", "java.net", ~w(SocketTimeoutException)},
    {"java.net.SocketException", "java.net", ~w(BindException ConnectException)},
    {"java.lang.Exception", "java.net", ~w(URISyntaxException)},
    {"java.io.IOException", "java.nio.file", ~w(FileSystemException)},
    {"java.nio.file.FileSystemException", "java.nio.file",
     ~w(AccessDeniedException DirectoryNotEmptyException FileAlreadyExistsException
        NoSuchFileException NotDirectoryException)},
    {"java.lang.RuntimeException", "java.util",
     ~w(ConcurrentModificationException EmptyStackException MissingResourceException
        NoSuchElementException)},
    {"java.util.NoSuchElementException", "java.util", ~w(InputMismatchException)},
    {"java.lang.Exception", "java.util.concurrent",
     ~w(BrokenBarrierException ExecutionException TimeoutException)},
    {"java.lang.IllegalStateException", "java.util.concurrent", ~w(CancellationException)},
    {"java.lang.RuntimeException", "java.util.concurrent",
     ~w(CompletionException RejectedExecutionException)},
    {"java.lang.RuntimeException", "java.time", ~w(DateTimeException)},
    {"java.time.DateTimeException", "java.time.format", ~w(DateTimeParseException)},
    {"java.lang.Exception", "java.sql", ~w(SQLException)},
    {"java.lang.Exception", "java.text", ~w(ParseException)},
    {"java.lang.Exception", "java.security", ~w(GeneralSecurityException)},
    {"java.security.GeneralSecurityException", "java.security",
     ~w(KeyException NoSuchAlgorithmException SignatureException)}
  ]

  @supers for {super, package, names} <- @jdk,
              name <- names,
              into: %{},
              do: {package <> "." <> name, super}

  @doc """
  Whether a handler of `caught` (a class, or `any`) catches `thrown`:
  `:maybe` where the classes known do not tell. `supers` has the super
  class of each class of the artifact.
  """
  @spec caught(thrown(), String.t(), %{String.t() => String.t() | nil}) :: :yes | :no | :maybe
  def caught(_thrown, caught, _supers) when caught in ["any", @throwable], do: :yes
  def caught(:unknown, _caught, _supers), do: :maybe

  def caught({how, class}, caught, supers) do
    chain = lineage(class, &supers[&1])

    cond do
      caught in chain -> :yes
      how == :below and class in lineage(caught, &supers[&1]) -> :maybe
      # No library extends a class of the artifact.
      List.last(chain) == @throwable or is_map_key(supers, caught) -> :no
      true -> :maybe
    end
  end

  @doc "The super class of a common exception of the JDK, or `nil`."
  @spec super(String.t()) :: String.t() | nil
  def super(class), do: @supers[class]

  @doc """
  The class and its super classes as far as they are known: `super_of` gives
  that of a class of the artifact, or `nil`.
  """
  @spec lineage(String.t(), (String.t() -> String.t() | nil)) :: [String.t()]
  def lineage(class, super_of), do: lineage(class, super_of, 0)

  defp lineage(class, _super_of, depth) when depth > 64, do: [class]

  defp lineage(class, super_of, depth) do
    case super_of.(class) || @supers[class] do
      nil -> [class]
      super -> [class | lineage(super, super_of, depth + 1)]
    end
  end
end
