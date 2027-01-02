# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Growth.Apps do
  @moduledoc """
  Applications of any size for `check.exs`, most of them in Java, one function per shape.
  A shape gives its sources for a size n, as `{class, code}` pairs; twice the
  size is an application that is twice as large and otherwise alike.

  Whoever reads a new annotation or technology adds it to a shape, or adds
  a shape: the check only finds what grows here.
  """

  @spring "org.springframework"
  @simple "#{@spring}.data.jpa.repository.support.SimpleJpaRepository"
  @service "@org.springframework.stereotype.Service"
  @bean "@org.springframework.context.annotation.Bean"
  @autowired "@org.springframework.beans.factory.annotation.Autowired"
  @configuration "@org.springframework.context.annotation.Configuration"
  @modulith "org.springframework.modulith.events"
  @multicaster "#{@spring}.context.event.SimpleApplicationEventMulticaster"
  @pool "org.springframework.scheduling.concurrent.ThreadPoolTaskExecutor"

  @grpc Path.expand("../../plugins/jar/test/fixtures/grpc-app", __DIR__)
  @api "com.example.orders.api"

  @doc "The shapes with the sizes to compare. `:split` ones are in several JARs."
  def shapes do
    [
      web: {40, 80},
      generic: {50, 100},
      async: {100, 200},
      retry: {100, 200},
      valid: {50, 100},
      conditional: {50, 100},
      plain: {100, 200},
      registering: {100, 200},
      branches: {4, 8},
      keyed: {100, 200},
      jdbc: {100, 200},
      queries: {100, 200},
      arguments: {50, 100},
      messaging: {50, 100},
      clients: {50, 100},
      security: {50, 100},
      grpc: {20, 40},
      npm: {100, 200},
      split: {:web, {40, 80}},
      split: {:queries, {100, 200}},
      split: {:security, {50, 100}},
      split: {:messaging, {50, 100}}
    ]
    |> Enum.map(fn
      {:split, {shape, sizes}} -> {{:split, shape}, sizes}
      whole -> whole
    end)
  end

  @doc "Writes and compiles the application of `shape` with size `n` into `dir`."
  def build({:split, shape}, n, dir) do
    build(shape, n, dir)
    split(dir)
  end

  # A workspace of n applications, each with a package of its own that needs another one,
  # and classes that use those of the others, by way of a file that hands all of them on.
  def build(:npm, n, dir) do
    write = fn path, content ->
      path = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, if(is_binary(content), do: content, else: JSON.encode!(content)))
    end

    package = &%{"version" => "1.0.0", "dependencies" => %{"p#{rem(&1, n) + 1}" => "1"}}
    packages = for i <- 1..n, into: %{}, do: {"node_modules/p#{i}", package.(i)}
    target = %{"options" => %{"main" => "src/main.ts"}}

    projects =
      for i <- 1..n, into: %{} do
        write.("apps/a#{i}/package.json", package.(i))

        write.(
          "apps/a#{i}/src/main.ts",
          "import {C#{i}} from './c'; import 'p#{i}'; new C#{i}().run(1);"
        )

        write.("apps/a#{i}/src/c.ts", """
        import {C#{rem(i, n) + 1}} from '../../all';
        @Mark({name: 'c#{i}'}) export class C#{i} {
          constructor(private other: C#{rem(i, n) + 1}) {}
          run(to: number): C#{rem(i, n) + 1}[] { return [this.other]; }
        }
        """)

        {"a#{i}", %{"root" => "apps/a#{i}", "architect" => %{"build" => target}}}
      end

    write.("apps/all.ts", Enum.map_join(1..n, "\n", &"export * from './a#{&1}/src/c';"))
    write.("package.json", %{"name" => "growth"})
    write.("package-lock.json", %{"lockfileVersion" => 3, "packages" => packages})
    write.("angular.json", %{"projects" => projects})
    options = %{"path" => "."}
    source = %{"id" => "app", "type" => "npm", "mode" => "refreshed", "options" => options}
    config(dir, "npm", [source])
  end

  def build(shape, n, dir) do
    files =
      for {class, code} <- frameworks(shape) ++ sources(shape, n) do
        path = Path.join([dir, "src", String.replace(class, ".", "/") <> ".java"])
        File.mkdir_p!(Path.dirname(path))
        [_, package] = Regex.run(~r/^(.*)\.[^.]+$/, class)
        File.write!(path, "package #{package};\n#{code}\n")
        path
      end

    list = Path.join(dir, "sources")
    File.write!(list, Enum.join(files, "\n"))
    classes = Path.join(dir, "classes")
    javac = ~w(-nowarn -proc:none -g -parameters --release 17 -d #{classes} @#{list})
    run!("javac", javac)
    run!("jar", ["--create", "--file", Path.join(dir, "app.jar"), "-C", classes, packaged(shape)])

    config(dir, to_string(shape), jars(["app"]))
  end

  defp jars(names) do
    for id <- names do
      options = %{"path" => id <> ".jar"}
      %{"id" => id, "type" => "jar", "mode" => "refreshed", "options" => options}
    end
  end

  defp config(dir, name, sources) do
    File.write!(
      Path.join(dir, "sdmap.json"),
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => name,
        "snapshot" => "snapshot",
        "sources" => sources,
        "outputs" => for(t <- ~w(webmap mermaid json), do: %{"type" => t, "path" => "out/#{t}"})
      })
    )
  end

  # Packages the application as Spring Boot does, with every second class, and those
  # inside it, in JARs that it bundles: more JARs, not larger ones, for a larger application.
  defp split(dir) do
    app = Path.join(dir, "app.jar")
    {:ok, files} = app |> String.to_charlist() |> :zip.unzip([:memory])
    outer = &(&1 |> to_string() |> String.replace(~r/(\$.*)?\.class$/, ""))
    own = for {~c"app/" ++ _ = name, _} <- files, uniq: true, do: outer.(name)
    moved = own |> Enum.sort() |> Enum.drop(1) |> Enum.take_every(2) |> Enum.with_index()
    jar_of = Map.new(moved, fn {class, i} -> {class, "core#{div(i, 10)}"} end)
    {rest, jars} = files |> Enum.group_by(&jar_of[outer.(elem(&1, 0))]) |> Map.pop(nil)

    libraries =
      for {jar, files} <- jars do
        bytes = zip(files)
        File.write!(Path.join(dir, jar <> ".jar"), bytes)
        {~c"BOOT-INF/lib/#{jar}.jar", bytes}
      end

    # Its name says that Spring Modulith sends events to Kafka.
    broker = {~c"BOOT-INF/lib/spring-modulith-events-kafka-1.4.3.jar", zip([{~c"none", ""}])}
    libraries = [broker | libraries]
    rest = for {name, content} <- rest, do: {~c"BOOT-INF/classes/" ++ name, content}
    File.write!(app, zip(libraries ++ rest))
    config(dir, "split", jars(["app" | Map.keys(jars)]))
  end

  defp zip(files) do
    {:ok, {_name, bytes}} = :zip.create(~c"any.jar", files, [:memory])
    bytes
  end

  # A call of a repository of the generic service would lead to each
  # repository of the application if Spring Data were in its JAR.
  defp packaged(:generic), do: "app"
  # The rules of Spring Security would be those of its classes if they were in the JAR.
  defp packaged(:security), do: "app"
  defp packaged(_shape), do: "."

  defp run!(command, args) do
    {output, code} = System.cmd(command, args, stderr_to_stdout: true)
    if code != 0, do: raise("#{command} failed:\n#{output}")
  end

  # Entities, repositories, services and controllers that use each other.
  defp sources(:web, n) do
    Enum.flat_map(1..n, fn i ->
      # Names as long in the larger application as in the smaller one: how wide the
      # boxes of a diagram are counts for how they are packed.
      p = "app.m#{10 + div(i, 8)}"
      o = other(i)
      q = "app.m#{10 + div(o, 8)}"

      [
        {"#{p}.E#{i}",
         ~s"""
         import jakarta.persistence.*;
         @Entity @Table(name = "t#{i}") public class E#{i} {
           @Id Long id; String name; int count; @ManyToOne #{q}.E#{o} other;
           @OneToMany(mappedBy = "owner", cascade = CascadeType.ALL) java.util.List<L#{i}> lines;
           @ElementCollection java.util.Set<String> tags;
           public java.util.List<L#{i}> getLines() { return lines; }
           public java.util.Set<String> getTags() { return tags; }
           public String getName() { return name; }
           public void setName(String n) { name = n; }
           public void setCount(int c) { count = c; }
           public enum State {
             NEW(1), PAID(2);
             private final int code; State(int c) { code = c; } public int getCode() { return code; }
           }
           State state = State.NEW; int code;
           public boolean isPaid() { return state == State.PAID || code == State.PAID.getCode(); }
           public void setCode(int c) { code = c; }
           public State getState() { return state; }
           public void setState(State s) { state = s; }
         }
         """},
        {"#{p}.L#{i}",
         ~s"""
         import jakarta.persistence.*;
         @Entity @Table(name = "l#{i}") public class L#{i} {
           @Id Long id; @ManyToOne(fetch = FetchType.LAZY) E#{i} owner;
           public E#{i} getOwner() { return owner; }
         }
         """},
        {"#{p}.D#{i}",
         "public class D#{i} { public String name; public int count; public #{q}.D#{o} other; }"},
        {"#{p}.R#{i}",
         ~s"""
         public interface R#{i} extends #{@spring}.data.jpa.repository.JpaRepository<E#{i}, Long> {
           java.util.List<E#{i}> findByName(String name);
           @#{@spring}.data.jpa.repository.EntityGraph(attributePaths = "other")
           java.util.List<E#{i}> findByCount(int count, #{@spring}.data.domain.Sort sort);
         }
         """},
        {"#{p}.S#{i}",
         ~s"""
         #{@service} public class S#{i} {
           final R#{i} repo; final #{q}.S#{o} other;
           static #{@spring}.transaction.support.TransactionTemplate tx;
           public S#{i}(R#{i} r, #{q}.S#{o} o) { repo = r; other = o; }
           public E#{i} one(Long id) { return repo.findById(id).orElseThrow(); }
           public E#{i} other(Long id) {
             repo.findById(id).ifPresentOrElse(e -> check(e, 1), () -> touch(id, 1));
             return repo.findById(id).or(() -> repo.findById(1L)).orElseGet(() -> one(id));
           }
           public java.util.List<E#{i}> all(String n) {
             if (n == null) return repo.findAll();
             return repo.findByName(n);
           }
           public E#{i} save(D#{i} d, int x) {
             E#{i} e = new E#{i}(); e.setName(d.name); e.setCount(d.count);
             if (x > 0) { check(e, x); } else { x++; }
             for (int k = 0; k < x; k++) { touch(1L, x); }
             try { repo.save(e); } catch (RuntimeException ex) { x--; }
             return e;
           }
           public void touch(Long id, int x) { E#{i} e = one(id); e.setCount(x); repo.save(e); }
           public void pay(Long id) {
             E#{i} e = one(id);
             if (e.getState() != E#{i}.State.NEW || e.isPaid()) throw new IllegalStateException();
             e.setCode(E#{i}.State.PAID.getCode());
             tx.executeWithoutResult(t -> { e.setState(E#{i}.State.PAID); repo.save(e); });
             try { repo.save(e); } catch (RuntimeException ex) { repo.save(e); throw ex; }
           }
           public void mark(Long id) { one(id).setCount(0); }
           public void drop(Long id) {
             E#{i} e = one(id);
             for (L#{i} l : e.getLines()) l.getOwner().getTags().size();
             repo.delete(e);
           }
           public java.util.List<E#{i}> sorted() {
             return repo.findByCount(1, #{@spring}.data.domain.Sort.by("other.name"));
           }
           #{@spring}.data.jpa.domain.Specification<E#{i}> of(String n) {
             return (root, query, c) -> c.equal(root.get("other").get("name"), n);
           }
           void check(E#{i} e, int x) {
             if (e.getName() == null) throw new IllegalArgumentException();
             #{if o != i, do: "other.touch(1L, x - 1);"}
           }
         }
         """},
        {"#{p}.C#{i}",
         ~s"""
         import #{@spring}.web.bind.annotation.*;
         @RestController @RequestMapping("/api/r#{i}") public class C#{i} {
           final S#{i} svc;
           public C#{i}(S#{i} s) { svc = s; }
           @GetMapping public java.util.List<E#{i}> list(String n) { return svc.all(n); }
           @GetMapping("/{id}") public E#{i} one(@PathVariable("id") Long id) { return svc.one(id); }
           @PostMapping public E#{i} add(@RequestBody D#{i} d, int x) { return svc.save(d, x); }
           @PostMapping("/{id}/pay") public void pay(@PathVariable("id") Long id) { svc.pay(id); }
           @PostMapping("/{id}/mark") public void mark(@PathVariable("id") Long id) {
             svc.mark(id); svc.touch(id, 1); svc.drop(id);
           }
         }
         """}
      ]
    end)
  end

  # Services that inherit their methods from a generic one, behind interfaces,
  # and change what they load, and what it leads to, without a save; and SQL
  # that names tables no one defines, handed on to a method that all share.
  # Repositories with code of their own that calls that of Spring Data, all of a base interface
  # whose method the base class has that a factory names.
  defp sources(:generic, n) do
    [
      {"app.Main",
       "@#{@spring}.boot.autoconfigure.SpringBootApplication " <>
         "@#{@spring}.transaction.annotation.EnableTransactionManagement public class Main { }"},
      {"app.Base",
       ~s"""
       public abstract class Base<E> {
         final #{@spring}.data.jpa.repository.JpaRepository<E, Long> repo; boolean on;
         Base(#{@spring}.data.jpa.repository.JpaRepository<E, Long> r) { repo = r; }
         public void save(E e) { if (e == null) throw new IllegalArgumentException(); repo.save(e); }
         public void update(E e) { save(e); }
         public void maybe(E e) { if (on) repo.save(e); }
         public E byId(Long id) { return repo.findById(id).orElseThrow(); }
       }
       """},
      {"app.Config",
       "@#{@spring}.data.jpa.repository.config.EnableJpaRepositories(" <>
         "repositoryFactoryBeanClass = SharedFactory.class) public class Config { }"},
      {"app.Shared",
       "@#{@spring}.data.repository.NoRepositoryBean public interface Shared<E> extends " <>
         "#{@spring}.data.jpa.repository.JpaRepository<E, Long> { void drop(Long id); }"},
      {"app.SharedFactory",
       "public class SharedFactory { protected Class<?> getRepositoryBaseClass(Object o) { " <>
         "return SharedBase.class; } }"},
      {"app.SharedBase",
       "public class SharedBase<E> extends #{@simple}<E, Long> implements Shared<E> { " <>
         "jakarta.persistence.EntityManager em; " <>
         "public void drop(Long id) { em.remove(findById(id).get()); } }"},
      {"app.Sql",
       ~s"""
       public class Sql {
         static boolean on; static #{@spring}.jdbc.core.JdbcTemplate db;
         static void run(String sql) { if (on) twice(sql); else db.update(sql); }
         static void twice(String sql) { if (on) return; db.update(sql); db.update(sql + " "); }
       }
       """}
      | Enum.flat_map(1..n, fn i ->
          own = if rem(i, 2) == 0, do: "public void maybe(E#{i} e) { }", else: ""

          [
            {"app.E#{i}",
             "import jakarta.persistence.*; @Entity @Table(name = \"t#{i}\") " <>
               "public class E#{i} { @Id Long id; String status; @ManyToOne E#{other(i)} other; " <>
               "void setStatus(String s) { status = s; if (s == null) other.setStatus(id + s); } }"},
            {"app.R#{i}", "public interface R#{i} extends Shared<E#{i}> {}"},
            {"app.K#{i}",
             "#{@service} public class K#{i} extends " <>
               "#{@simple}<E#{i}, Long> { " <>
               "public <S extends E#{i}> S save(S e) { return super.save(e); } }"},
            {"app.P#{i}",
             "public interface P#{i} { void save(E#{i} e); void update(E#{i} e); " <>
               "void maybe(E#{i} e); void drop(Long id); E#{i} byId(Long id); }"},
            {"app.S#{i}",
             "#{@service} public class S#{i} extends Base<E#{i}> implements P#{i} { " <>
               "final R#{i} own; public S#{i}(R#{i} r) { super(r); own = r; } #{own} " <>
               "public void drop(Long id) { own.drop(id); } " <>
               "@#{@spring}.transaction.annotation.Transactional " <>
               "public void close(Long id) { byId(id).setStatus(\"closed\"); } " <>
               "public void log(#{@spring}.jdbc.core.JdbcTemplate db) { " <>
               "db.update(\"insert into log.audit#{i} (id) select id from t#{i}\"); } " <>
               "public void purge() { Sql.run(\"delete from log.audit#{i}\"); } }"},
            {"app.C#{i}",
             ~s"""
             import #{@spring}.web.bind.annotation.*;
             @RestController @RequestMapping("/api/r#{i}") public class C#{i} {
               final P#{i} port; final P#{other(i)} other;
               public C#{i}(P#{i} p, P#{other(i)} o) { port = p; other = o; }
               @PostMapping("/{id}") public void pay(@PathVariable("id") Long id) {
                 E#{i} e = port.byId(id); port.update(e); port.maybe(e); port.drop(id); other.save(null);
               }
             }
             """}
          ]
        end)
    ]
  end

  # Code and objects that maps, an enum and Spring keep by keys, ten in each, with callers
  # that give one, and handlers that say themselves what they are for.
  defp sources(:keyed, n) do
    Enum.flat_map(1..div(n, 10), fn g ->
      keys = ((g - 1) * 10 + 1)..(g * 10)
      all = fn separator, text -> Enum.map_join(keys, separator, text) end

      [
        {"app.Handler#{g}",
         "public interface Handler#{g} { String type(); boolean supports(Object o); void handle(); }"},
        {"app.Mode#{g}",
         "public enum Mode#{g} { #{all.(", ", &"M#{&1}(Jobs#{g}::j#{&1})")}; " <>
           "final Runnable code; Mode#{g}(Runnable code) { this.code = code; } " <>
           "void run() { code.run(); } }"},
        {"app.Jobs#{g}",
         ~s"""
         import java.util.*;
         #{@service} public class Jobs#{g} {
           private final Map<String, Runnable> jobs = new HashMap<>();
           private final Map<String, Handler#{g}> byType = new HashMap<>();
           #{@autowired} private List<Handler#{g}> handlers;
           #{@autowired} private Map<String, Handler#{g}> beans;
           public Jobs#{g}(List<Handler#{g}> all) {
             #{all.("\n", &~s|register("j#{&1}", Jobs#{g}::j#{&1});|)}
             for (Handler#{g} h : all) byType.put(h.type(), h);
           }
           void register(String name, Runnable job) { jobs.put(name, job); }
           void named(String name) { jobs.get(name).run(); }
           void typed(String name) { byType.get(name).handle(); }
           void bean(String name) { beans.get(name).handle(); }
           void asked(Object o) { for (Handler#{g} h : handlers) if (h.supports(o)) h.handle(); }
           #{all.("\n", &~s|static void j#{&1}() { System.getProperty("j#{&1}"); }|)}
           #{all.("\n", &~s|void c#{&1}() { jobs.get("j#{&1}").run(); }|)}
         }
         """}
        | Enum.flat_map(keys, &keyed(&1, g))
      ]
    end)
  end

  # Plain Java: proxies whose handlers call their target, fields that hide
  # one of the superclass, and stores to static fields of other classes.
  defp sources(:plain, n) do
    constants = Enum.map_join(1..n, ", ", &~s|C#{&1}("/data/c#{&1}.txt")|)

    file =
      {"app.File",
       "public enum File { #{constants}; final String path; File(String path) { this.path = path; } " <>
         "String path() { return path; } }"}

    Enum.flat_map(1..n, fn i ->
      [
        {"app.I#{i}", "public interface I#{i} { void go(); void stop(); }"},
        {"app.T#{i}",
         ~s"""
         public class T#{i} implements I#{i} {
           static int count = start();
           static int start() { return 1; }
           public void go() { T#{other(i)}.count++; }
           public void stop() { T#{other(i)}.count = 0; }
         }
         """},
        {"app.H#{i}",
         ~s"""
         import java.lang.reflect.*;
         public class H#{i} implements InvocationHandler {
           final Object target;
           H#{i}(Object target) { this.target = target; }
           public Object invoke(Object proxy, Method method, Object[] args) throws Throwable {
             return method.invoke(target, args);
           }
         }
         """},
        {"app.X#{i}", "public class X#{i} { protected I#{i} p = new T#{i}(); }"},
        {"app.W#{i}",
         ~s"""
         import java.nio.file.*;
         public class W#{i} {
           public void write() throws java.io.IOException { Files.writeString(Path.of(File.C#{i}.path), ""); }
           public void append() throws java.io.IOException { add(File.C#{i}); }
           void add(File f) throws java.io.IOException { Files.writeString(Path.of(f.path()), ""); }
           void start() throws java.io.IOException { new ProcessBuilder("a#{i}").start(); }
           int ask() throws java.io.IOException {
             var c = (java.net.HttpURLConnection) new java.net.URL("http://a/#{i}").openConnection();
             c.setRequestMethod("PUT");
             return c.getResponseCode() + c.getInputStream().read();
           }
           void send(java.net.http.HttpClient http) throws Exception {
             var r = java.net.http.HttpRequest.newBuilder(java.net.URI.create("http://b/#{i}"));
             http.send(r.DELETE().build(), java.net.http.HttpResponse.BodyHandlers.discarding());
           }
         }
         """},
        {"app.Y#{i}",
         ~s"""
         import java.lang.reflect.Proxy;
         public class Y#{i} extends X#{i} {
           private final I#{i} p = (I#{i}) Proxy.newProxyInstance(
             I#{i}.class.getClassLoader(), new Class<?>[] { I#{i}.class }, new H#{i}(new T#{i}()));
           public void run() { p.go(); super.p.stop(); }
         }
         """}
      ]
    end) ++ [file]
  end

  # Classes that register themselves with a library, each at the field that all of them
  # inherit: as an enhancer of JPA entities writes them.
  defp sources(:registering, n) do
    base =
      {"app.Base",
       ~s"""
       import java.beans.*;
       public abstract class Base implements PropertyChangeListener {
         protected final PropertyChangeSupport changes = new PropertyChangeSupport(this);
         static void watch(Base object) { object.changes.addPropertyChangeListener(object); }
         void changed() { changes.firePropertyChange("a", 1, 2); }
       }
       """}

    [
      base
      | for i <- 1..n do
          {"app.R#{i}",
           ~s"""
           public class R#{i} extends Base {
             R#{i}() { watch(this); }
             void first() { changes.firePropertyChange("first", 1, 2); }
             void second() { changes.firePropertyChange("second", 1, 2); }
             public void propertyChange(java.beans.PropertyChangeEvent event) {}
           }
           """}
        end
    ]
  end

  # Variables one after another, each made of the one before in two branches:
  # by a method of the application, a list and an `Optional`.
  defp sources(:branches, n) do
    made = fn name, type, first, next ->
      values =
        for i <- 0..n do
          value = if i > 0, do: next.("#{name}#{i - 1}")

          cases =
            for k <- 0..1,
                do: "case #{k}: #{name}#{i} = #{value || first.("new P#{k}()")}; break; "

          "#{type} #{name}#{i} = null; switch (x[#{i}]) { #{cases} }\n"
        end

      Enum.join(values)
    end

    [
      {"app.P", "public interface P { P next(P p); void work(); }"},
      {"app.P0",
       "public class P0 implements P { public P next(P p) { return p; } public void work() {} }"},
      {"app.P1", "public class P1 extends P0 { public void work() {} }"},
      {"app.C",
       ~s"""
       import java.util.*;
       import #{@spring}.web.bind.annotation.*;
       @RestController public class C {
         @PostMapping("/a") public void a(int[] x) {
           #{made.("a", "P", & &1, &"#{&1}.next(#{&1})")} a#{n}.work();
         }
         @PostMapping("/b") public void b(int[] x) {
           #{made.("b", "List<P>", &"List.of(#{&1})", &"List.of(#{&1}.get(0), #{&1}.get(1))")}
           for (P p : b#{n}) p.work();
         }
         @PostMapping("/c") public void c(int[] x) {
           #{made.("c", "Optional<P>", &"Optional.of(#{&1})", &"#{&1}.map(q -> q.next(q))")}
           c#{n}.get().work();
         }
       }
       """}
    ]
  end

  # Asynchronous methods, beans that could be their executor, some of them with code around
  # each task, streams that one method
  # hands to the next, and events that wait for the end of a transaction, also those that it
  # sends after the commit. The errors of the other listeners end in a handler.
  defp sources(:async, n) do
    [
      {"app.About", "public class About<T> { }"},
      {"app.After",
       "import #{@spring}.transaction.annotation.Transactional; " <>
         "@java.lang.annotation.Retention(java.lang.annotation.RetentionPolicy.RUNTIME) " <>
         "@Transactional @#{@spring}.transaction.event.TransactionalEventListener " <>
         "public @interface After { @#{@spring}.core.annotation.AliasFor(" <>
         "annotation = Transactional.class, attribute = \"readOnly\") boolean reads(); }"},
      {"app.Own",
       "public record Own(#{@spring}.context.ApplicationEventPublisher to, boolean on) " <>
         "implements #{@spring}.context.ApplicationEventPublisher { " <>
         "public void publishEvent(Object e) { if (on) to.publishEvent(e); } }"},
      {"app.Main",
       "#{@configuration} @#{@spring}.scheduling.annotation.EnableAsync " <>
         "@#{@spring}.transaction.annotation.EnableTransactionManagement public class Main { " <>
         "#{@bean} public #{@multicaster} applicationEventMulticaster() { " <>
         "#{@multicaster} m = new #{@multicaster}(); " <>
         "m.setErrorHandler(t -> System.out.println(t)); return m; } }"}
      | Enum.flat_map(1..n, fn i ->
          [
            {"app.S#{i}",
             "#{@service} public class S#{i} { @#{@spring}.scheduling.annotation.Async " <>
               "public void run(int x) { System.out.println(x); } }"},
            {"app.Q#{i}",
             ~s"""
             import java.util.concurrent.*;
             #{@service} public class Q#{i} implements Runnable {
               final BlockingQueue<Integer> queue = new LinkedBlockingQueue<>();
               final reactor.core.publisher.Sinks.Many<Integer> sink =
                 reactor.core.publisher.Sinks.many().multicast().onBackpressureBuffer();
               final S#{i} service;
               public Q#{i}(S#{i} s) { service = s; new Thread(this).start(); }
               public void put(int x) { queue.add(x); }
               public void listen() { sink.asFlux().doOnNext(service::run).subscribe(this::put); }
               public void send(Q#{i} other) { other.queue.add(1); other.sink.tryEmitNext(1); }
               public void run() {
                 service.run(0);
                 try { while (true) service.run(queue.take()); } catch (InterruptedException e) { }
               }
             }
             """},
            {"app.L#{i}",
             ~s"""
             import java.util.stream.Stream;
             public class L#{i} {
               static Stream<Integer> make() { return Stream.of(1).peek(x -> System.out.println(x)); }
               static Stream<Integer> give() { return #{if rem(i, 10) == 1, do: "make", else: "L#{i - 1}.give"}().map(x -> x + 1); }
               static void use() { give().toList(); }
               static void leave() { make(); L#{other(i)}.give(); }
             }
             """},
            {"app.V#{i}",
             ~s"""
             import #{@spring}.transaction.event.*;
             #{@service} public class V#{i} {
               public record Done(int x) { }
               #{@spring}.context.ApplicationEventPublisher events;
               V#{other(i)} other;
               #{@autowired} #{@pool} p#{i};
               public void aside(int x) { p#{i}.execute(() -> tell(x)); }
               @#{@spring}.transaction.annotation.Transactional public void run(int x) {
                 java.util.List<Runnable> steps = new java.util.ArrayList<>();
                 steps.add(() -> tell(x));
                 steps.clear();
                 steps.add(() -> tell(x + 1));
                 steps.forEach(Runnable::run);
                 other.tell(x);
                 #{@spring}.transaction.support.TransactionSynchronizationManager.registerSynchronization(
                   new #{@spring}.transaction.support.TransactionSynchronization() {
                     public void afterCommit() { events.publishEvent(new Done(x)); }
                   });
               }
               public void maybe(int x) { new app.Own(events, x > 0).publishEvent(new Done(x)); }
               public static class Told extends app.About<Done> { }
               public void tell(int x) { events.publishEvent(new Done(x)); events.publishEvent(new Told()); }
               @TransactionalEventListener @#{@spring}.core.annotation.Order(#{i})
               public void done(Done d) { System.out.println(d); }
               @#{@spring}.scheduling.annotation.Async @TransactionalEventListener
               public void told(app.About<Done> d) { System.out.println(d); }
               @#{@modulith}.ApplicationModuleListener
               public void next(Done d) { events.publishEvent(new Next(d.x())); }
               public record Next(int x) { }
               @app.After(reads = true) public void last(Next n) { System.out.println(n); }
             }
             """},
            {"app.C#{i}",
             "#{@configuration} public class C#{i} { #{@bean} public java.util.Random r#{i}() " <>
               "{ return new java.util.Random(); } #{@bean} public #{@pool} p#{i}() { " <>
               "#{@pool} p = new #{@pool}(); " <>
               "p.setTaskDecorator(r -> () -> { System.out.println(#{i}); r.run(); }); return p; } }"}
          ]
        end)
    ]
  end

  # One class with many retried methods.
  defp sources(:retry, n) do
    retry = "#{@spring}.retry.annotation"

    methods =
      for i <- 1..n do
        "@#{retry}.Retryable public String m#{i}(int x) throws java.io.IOException " <>
          "{ return \"\" + x; }\n"
      end

    [
      {"app.Main", "#{@configuration} @#{retry}.EnableRetry public class Main {}"},
      {"app.R",
       "#{@service} public class R { #{methods} @#{retry}.Recover " <>
         "public String back(java.io.IOException e, int x) { return \"\"; } }"}
      | failing(n)
    ]
  end

  # Methods that always throw, advice that catches their exceptions, and
  # callers that go on after it.
  defp failing(n) do
    aspectj = "org.aspectj.lang"
    throw = "throw new IllegalStateException();"

    fails = for i <- 1..n, do: "public void f#{i}() { #{throw} }\n"

    calls =
      for i <- 1..n do
        "public void c#{i}() { try { fails.f#{i}(); fails.log(#{i}); } " <>
          "catch (IllegalStateException e) { fails.log(-1); } }\n"
      end

    [
      {"app.Fails", "#{@service} public class Fails { #{fails} public void log(int x) {} }"},
      {"app.Calls",
       "#{@service} public class Calls { private final Fails fails; " <>
         "public Calls(Fails fails) { this.fails = fails; } #{calls} }"},
      {"app.Caught",
       "@#{aspectj}.annotation.Aspect #{@service} public class Caught { " <>
         "@#{aspectj}.annotation.Around(\"execution(* app.Fails.f*(..))\") " <>
         "public Object go(#{aspectj}.ProceedingJoinPoint p) throws Throwable { " <>
         "try { return p.proceed(); } catch (IllegalStateException e) { return null; } } }"}
    ]
  end

  # Objects with a rule each, one inside the other, and a method for each.
  defp sources(:valid, n) do
    processor = "#{@spring}.validation.beanvalidation.MethodValidationPostProcessor"

    [
      {processor, "public class MethodValidationPostProcessor {}"},
      {"app.Main",
       "#{@configuration} public class Main { #{@bean} public #{processor} p() " <>
         "{ return new #{processor}(); } }"}
      | Enum.flat_map(1..n, fn i ->
          next = if i < n, do: "@jakarta.validation.Valid public D#{i + 1} next;"

          [
            {"app.Ok#{i}",
             "import java.lang.annotation.*; @Retention(RetentionPolicy.RUNTIME) " <>
               "@jakarta.validation.Constraint(validatedBy = V#{i}.class) " <>
               "public @interface Ok#{i} {}"},
            {"app.V#{i}",
             "import jakarta.validation.*; " <>
               "public class V#{i} implements ConstraintValidator<Ok#{i}, String> { " <>
               "public boolean isValid(String s, ConstraintValidatorContext c) " <>
               "{ return s != null && s.length() > #{rem(i, 9)}; } }"},
            {"app.D#{i}", "public class D#{i} { @Ok#{i} public String s; #{next} }"},
            {"app.S#{i}",
             "#{@service} @#{@spring}.validation.annotation.Validated public class S#{i} { " <>
               "public void put(@jakarta.validation.Valid D#{i} d) { System.out.println(d); } }"}
          ]
        end)
    ]
  end

  # Beans that depend on a profile, each with the one that runs without it.
  defp sources(:conditional, n) do
    context = "#{@spring}.context.annotation"

    Enum.flat_map(1..n, fn i ->
      [
        {"app.I#{i}", "public interface I#{i} { void run(int x); }"},
        {"app.A#{i}",
         "#{@service} @#{context}.Primary @#{context}.Profile(\"p#{i}\") " <>
           "public class A#{i} implements I#{i} { " <>
           "public void run(int x) { System.out.println(x); } }"},
        {"app.B#{i}",
         "#{@service} public class B#{i} implements I#{i} { " <>
           "public void run(int x) { System.err.println(x); } }"},
        {"app.C#{i}",
         "#{@service} public class C#{i} { final I#{i} i; public C#{i}(I#{i} i) { this.i = i; } " <>
           "public void go(int x) { i.run(x); } }"},
        # Beans whose type is one of the JDK, chosen by name or by type arguments.
        {"app.R#{i}",
         ~s"""
         import java.util.function.Function;
         #{@configuration} public class R#{i} {
           #{@bean} public Runnable job#{i}(#{@spring}.jdbc.core.JdbcTemplate jdbc) { return () -> jdbc.update("insert into j#{i} values (1)"); }
           #{@bean} public Function<I#{i}, C#{i}> f#{i}() { return x -> new C#{i}(x); }
         }
         """},
        {"app.U#{i}",
         ~s"""
         import java.util.function.Function;
         #{@service} public class U#{i} {
           #{@autowired} Runnable job#{i};
           #{@autowired} Function<I#{i}, C#{i}> make;
           #{@autowired} #{@spring}.jdbc.core.JdbcTemplate jdbc;
           @#{@spring}.beans.factory.annotation.Value("${table#{i}:t#{i}}") String table;
           public void go() { job#{i}.run(); make.apply(null); jdbc.update("insert into " + table + " values (1)"); }
         }
         """}
      ]
    end)
  end

  # Controllers, each with a parameter that a resolver of its own gives and
  # one that is converted, and with methods that run before, which an aspect
  # intercepts.
  defp sources(:arguments, n) do
    web = "#{@spring}.web.bind.annotation"
    resolver = "#{@spring}.web.method.support.HandlerMethodArgumentResolver"
    configurer = "#{@spring}.web.servlet.config.annotation.WebMvcConfigurer"

    [
      {"app.Main", "@#{@spring}.boot.autoconfigure.SpringBootApplication public class Main {}"},
      {"app.Audit",
       "@org.aspectj.lang.annotation.Aspect #{@service} public class Audit { " <>
         "@org.aspectj.lang.annotation.Before(\"@annotation(#{web}.ModelAttribute)\") " <>
         "public void log() {} }"},
      {"app.H",
       "#{@service} public class H implements " <>
         "#{@spring}.web.servlet.HandlerExceptionResolver { " <>
         "public #{@spring}.web.servlet.ModelAndView resolveException(" <>
         "jakarta.servlet.http.HttpServletRequest q, " <>
         "jakarta.servlet.http.HttpServletResponse r, Object h, Exception e) " <>
         "{ return null; } }"}
      | Enum.flat_map(1..n, fn i ->
          [
            {"app.T#{i}", "public class T#{i} {}"},
            {"app.Z#{i}", "public class Z#{i} {}"},
            {"app.J#{i}",
             "public class J#{i} { public J#{max(i - 1, 1)} getBefore() { return null; } " <>
               "public boolean isGone() { return new java.io.File(\"j\").delete(); } }"},
            {"app.R#{i}",
             "public class R#{i} implements #{resolver} { " <>
               "public boolean supportsParameter(#{@spring}.core.MethodParameter p) " <>
               "{ return p.getParameterType() == T#{i}.class; } " <>
               "public Object resolveArgument(#{@spring}.core.MethodParameter p) " <>
               "{ return new T#{i}(); } }"},
            {"app.A#{i}",
             "#{@configuration} public class A#{i} implements #{configurer} { " <>
               "public void addArgumentResolvers(java.util.List<#{resolver}> r) " <>
               "{ r.add(new R#{i}()); } }"},
            {"app.V#{i}",
             "#{@service} public class V#{i} " <>
               "implements #{@spring}.core.convert.converter.Converter<String, Z#{i}> { " <>
               "public Z#{i} convert(String s) { return new Z#{i}(); } }"},
            {"app.C#{i}",
             "@#{web}.RestController public class C#{i} { " <>
               "@#{web}.ModelAttribute public void model() {} " <>
               "@#{web}.InitBinder public void binder() {} " <>
               "@#{web}.GetMapping(\"/c#{i}\") " <>
               "public J#{i} get(T#{i} t, @#{web}.PathVariable Z#{i} z) { return new J#{i}(); } }"}
          ]
        end)
    ]
  end

  # Filter chains whose rules other methods add, and the endpoints of each.
  defp sources(:security, n) do
    web = "#{@spring}.web.bind.annotation"
    http = "#{@spring}.security.config.annotation.web.builders.HttpSecurity"

    registry =
      "#{@spring}.security.config.annotation.web.configurers." <>
        "AuthorizeHttpRequestsConfigurer.AuthorizationManagerRequestMatcherRegistry"

    Enum.flat_map(1..n, fn i ->
      [
        {"app.S#{i}",
         ~s"""
         #{@configuration} public class S#{i} {
           #{@bean} @#{@spring}.core.annotation.Order(#{i})
           public #{@spring}.security.web.SecurityFilterChain chain#{i}(#{http} http) {
             return http.securityMatcher("/s#{i}/**").authorizeHttpRequests(a -> {
               open(a); admin(a, "/s#{i}/keys"); admin(a, "/s#{i}/vault"); a.anyRequest().authenticated();
             }).build();
           }
           static void open(#{registry} a) { a.requestMatchers("/s#{i}/open").permitAll(); }
           static void admin(#{registry} a, String p) { a.requestMatchers(p).hasRole("ADMIN"); }
         }
         """},
        {"app.C#{i}",
         "@#{web}.RestController public class C#{i} { " <>
           for(
             p <- ~w(open keys vault rest),
             into: "",
             do: ~s|@#{web}.GetMapping("/s#{i}/#{p}") public String #{p}() { return ""; } |
           ) <>
           "}"}
      ]
    end)
  end

  # gRPC services with what protoc generates for them (the order API of the
  # fixture of the `jar` analyzer under other names, of the same length for
  # the descriptor), an implementation, a client that builds its channel and
  # a method that gets the stub from elsewhere.
  # Listeners that assign a topic, match topics or bind a queue themselves, and one
  # whose factory hands its failures to a bean and to a dead letter topic, every fourth
  # one behind a filter. Clients of Kafka itself. Events that Spring Modulith sends to a
  # topic and may send again.
  defp sources(:messaging, n) do
    kafka = "#{@spring}.kafka.annotation"
    rabbit = "#{@spring}.amqp.rabbit.annotation"

    Enum.map(1..n, fn i ->
      {"app.L#{i}",
       ~s"""
       #{@service} public class L#{i} {
         @#{kafka}.KafkaListener(topicPartitions = @#{kafka}.TopicPartition(topic = "t#{i}"))
         public void assigned(String m) { System.out.println(m); }
         @#{kafka}.KafkaListener(topicPattern = "t#{i}.*")
         public void matching(String m) { System.out.println(m); }
         @#{rabbit}.RabbitListener(bindings = @#{rabbit}.QueueBinding(value = @#{rabbit}.Queue("q#{i}")))
         public void bound(String m) { System.out.println(m); }
         @#{kafka}.KafkaListener(topics = "failing#{i}", containerFactory = "f#{i}")
         public void failing(String m) { throw new IllegalStateException(m); }
       }
       """}
    end) ++
      Enum.flat_map(1..n, &kafka/1) ++
      [
        {"app.Again",
         "#{@service} public class Again { #{@modulith}.IncompleteEventPublications open; " <>
           "public void again() { open.resubmitIncompletePublications(p -> true); } }"},
        {"app.Routes",
         "import #{@modulith}.*; #{@configuration} public class Routes { " <>
           "#{@bean} public EventExternalizationConfiguration routes() { return " <>
           "EventExternalizationConfiguration.externalizing()" <>
           ".select(EventExternalizationConfiguration.annotatedAsExternalized())" <>
           ".route(O1.Out.class, o -> RoutingTarget.forTarget(\"t1\").withoutKey()).build(); } }"}
      ]
  end

  # Statements of plain JDBC, prepared in place and by a helper that all use.
  defp sources(:jdbc, n) do
    helper =
      {"app.Db",
       ~s"""
       import java.sql.*;
       public class Db {
         static int update(Connection c, String sql) throws SQLException {
           try (PreparedStatement p = c.prepareStatement(sql)) { return p.executeUpdate(); }
         }
         static int run(PreparedStatement p) throws SQLException { return p.executeUpdate(); }
       }
       """}

    [
      helper
      | for i <- 1..n do
          {"app.Dao#{i}",
           ~s"""
           import java.sql.*;
           public class Dao#{i} {
             void add(Connection c) throws SQLException {
               PreparedStatement p = c.prepareStatement("insert into t#{i} (id) values (?)");
               p.setInt(1, #{i});
               p.executeUpdate();
             }
             void close(Connection c, boolean paid) throws SQLException {
               Db.update(c, paid ? "update t#{i} set a = 1" : "delete from t#{other(i)}");
               Db.run(c.prepareStatement("update t#{i} set b = 1"));
             }
             void move(Connection c, boolean paid) throws SQLException {
               c.setAutoCommit(false);
               try { add(c); #{Enum.map_join(1..5, " ", fn _ -> "if (paid) add(c);" end)} c.commit(); }
               catch (SQLException e) { c.rollback(); throw e; }
             }
             void drop(Connection c) throws SQLException { end(c, true); }
             void keep(Connection c) throws SQLException { end(c, false); }
             void end(Connection c, boolean drop) throws SQLException {
               if (drop) Db.update(c, "delete from t#{i}"); else add(c);
               #{if i > 1, do: "new Dao#{other(i)}().end(c, drop);"}
             }
           }
           """}
        end
    ]
  end

  # Queries of JPA: many in one method, also one of two, one with many parameters, and those that
  # a helper that all use creates or executes, or that a field keeps, also one of an object that
  # all create.
  defp sources(:queries, n) do
    many =
      Enum.map_join(1..n, "\n", fn i ->
        ~s|q = em.createNativeQuery("delete from t#{i}"); q.executeUpdate();|
      end)

    # Few enough that Mermaid draws the diagram in one go.
    either =
      Enum.map_join(1..div(n, 2), "\n", fn i ->
        create = &~s|em.createNativeQuery("delete from #{&1} where a = #{i}")|
        ~s|(on#{i} ? #{create.("t1")} : #{create.("t2")}).executeUpdate();|
      end)

    flags = Enum.map_join(1..div(n, 2), " ", &"boolean on#{&1};")
    long = Enum.map_join(1..n, &~s|.setParameter("p#{&1}", #{&1})|)

    all =
      {"app.All",
       ~s"""
       import jakarta.persistence.*;
       #{@service} public class All {
         EntityManager em;
         public Query make(String sql) { return em.createNativeQuery(sql); }
         public int run(Query q) { return q.executeUpdate(); }
         public void many() { Query q; #{many} }
         #{flags} public void either() { #{either} }
         public int one() { return em.createNativeQuery("delete from t1")#{long}.executeUpdate(); }
       }
       """}

    held =
      {"app.Held",
       "public record Held(jakarta.persistence.Query q) { public void go() { q.executeUpdate(); } }"}

    [
      all,
      held
      | for i <- 1..n do
          {"app.Dao#{i}",
           ~s"""
           import jakarta.persistence.*;
           #{@service} public class Dao#{i} {
             final All all; EntityManager em; Object kept;
             public Dao#{i}(All a) { all = a; }
             public void made() { all.make("update t#{i} set a = 1").executeUpdate(); }
             public void given() { all.run(em.createNativeQuery("delete from t#{i}")); }
             public void keep() { kept = em.createNativeQuery("delete from t#{other(i)}"); }
             public void held() { new Held(em.createNativeQuery("delete from t#{i}")).go(); }
             public void each() {
               java.util.List.of(em.createNativeQuery("delete from t#{i}")).forEach(Query::executeUpdate);
             }
           }
           """}
        end
    ]
  end

  # Requests to other services by name, and messages to them: the
  # contracts that meet those of other maps.
  defp sources(:clients, n) do
    exchange = "#{@spring}.web.service.annotation"

    Enum.flat_map(1..n, fn i ->
      [
        {"app.Client#{i}",
         ~s"""
         @#{exchange}.HttpExchange(url = "http://svc#{i}")
         public interface Client#{i} {
           @#{exchange}.PostExchange("/pay/{id}")
           void pay(@#{@spring}.web.bind.annotation.PathVariable("id") Long id);
         }
         """},
        {"app.Payer#{i}",
         ~s"""
         #{@service} public class Payer#{i} {
           Client#{i} client; #{@spring}.kafka.core.KafkaTemplate<String, String> kafka;
           public void pay(Long id) { client.pay(id); kafka.send("paid.#{i}", "" + id); }
           void ask() {
             #{@spring}.web.client.RestClient.create("http://svc#{i}").get().uri(b -> b.path("/ask").build());
           }
         }
         """},
        {"app.Page#{i}",
         ~s"""
         import #{@spring}.web.bind.annotation.GetMapping;
         @#{@spring}.stereotype.Controller public class Page#{i} {
           @GetMapping("/old#{i}") public String old() { return "forward:/new#{i}"; }
           @GetMapping("/new#{i}") public String shown() { return "shown"; }
         }
         """}
      ]
    end)
  end

  defp sources(:grpc, n) do
    api = java_files(Path.join(@grpc, "api/src"))

    services =
      Enum.flat_map(1..n, fn i ->
        name = "ord" <> String.pad_leading("#{i}", 3, "0")
        rename = &String.replace(&1, "orders", name)
        stub = "OrderServiceGrpc.OrderServiceBlockingStub"
        uses = "import io.grpc.*; import io.grpc.stub.*; import #{rename.(@api)}.*;"
        target = "ManagedChannelBuilder.forTarget(\"dns:///#{name}.shop:80\").build()"

        for({class, code} <- api, do: {rename.(class), rename.(code)}) ++
          [
            {"app.Service#{i}",
             ~s"""
             #{uses}
             public class Service#{i} extends OrderServiceGrpc.OrderServiceImplBase {
               final Client#{other(i)} client = new Client#{other(i)}();
               @Override public void getOrder(GetOrderRequest q, StreamObserver<PlaceOrderReply> o) {
                 #{if other(i) != i, do: "client.find(\"1\");"}
                 o.onCompleted();
               }
             }
             """},
            {"app.Client#{i}",
             ~s"""
             #{uses}
             public class Client#{i} {
               final #{stub} stub = OrderServiceGrpc.newBlockingStub(#{target});
               void find(String id) { stub.getOrder(GetOrderRequest.of(id)); }
               void place(#{stub} s, PlaceOrderRequest q) { s.placeOrder(q); }
             }
             """},
            {"app.Audit#{i}", "public class Audit#{i} implements io.grpc.ServerInterceptor {}"}
          ]
      end)

    servers =
      for group <- Enum.chunk_every(1..n, 10), first = hd(group) do
        added =
          for i <- group,
              do: ".addService(ServerInterceptors.intercept(new Service#{i}(), new Audit#{i}()))"

        {"app.Server#{first}",
         "import io.grpc.*; public class Server#{first} { public static void main(String[] a) throws Exception " <>
           "{ io.grpc.ServerBuilder.forPort(#{first})#{added}.build().start(); } }"}
      end

    servers ++ services
  end

  # A handler of the group `g`, and a caller that gives the keys for it.
  defp keyed(i, g) do
    [
      {"app.O#{i}", "public class O#{i} {}"},
      {"app.H#{i}",
       ~s"""
       #{@service} public class H#{i} implements Handler#{g} {
         public String type() { return "h#{i}"; }
         public boolean supports(Object o) { return o instanceof O#{i}; }
         public void handle() { System.getProperty("h#{i}"); }
       }
       """},
      {"app.C#{i}",
       ~s"""
       #{@service} public class C#{i} {
         #{@autowired} private Jobs#{g} jobs;
         public void go() {
           jobs.named("j#{i}"); jobs.typed("h#{i}"); jobs.bean("h#{i}");
           jobs.asked(new O#{i}()); Mode#{g}.M#{i}.run();
         }
       }
       """}
    ]
  end

  # What the i-th entity and service refer to: the one before, or the first
  # of the ten before. The first of ten refers to itself, so that no chain
  # gets longer with the application.
  defp other(i) when rem(i, 10) == 0, do: i
  defp other(i) when rem(i, 3) == 0, do: max(1, i - rem(i, 10) - 10)
  defp other(i), do: max(1, i - 1)

  # The classes of a source folder without their package, a string literal
  # over several lines as one.
  defp java_files(dir) do
    for path <- dir |> Path.join("**/*.java") |> Path.wildcard() do
      class = path |> Path.relative_to(dir) |> Path.rootname() |> String.replace("/", ".")
      code = path |> File.read!() |> String.replace(~r/^package .*$/m, "")
      {class, String.replace(code, ~r/" \+\s*"/, "")}
    end
  end

  defp kafka(i) do
    listener = "#{@spring}.kafka.listener"
    publisher = "#{@spring}.context.ApplicationEventPublisher"
    clients = "org.apache.kafka.clients"

    [
      {"app.K#{i}",
       ~s"""
       import #{listener}.*;
       #{@configuration} public class K#{i} {
         #{@bean} public ConsumerRecordRecoverer r#{i}() { return (r, e) -> System.out.println(r); }
         #{@bean} public #{@spring}.kafka.config.ConcurrentKafkaListenerContainerFactory<String, String> f#{i}(ConsumerRecordRecoverer r#{i}) {
           var f = new #{@spring}.kafka.config.ConcurrentKafkaListenerContainerFactory<String, String>();
           f.setCommonErrorHandler(new DefaultErrorHandler(r#{i}));
           f.setCommonErrorHandler(new DefaultErrorHandler(new DeadLetterPublishingRecoverer(null)));
           #{if rem(i, 4) == 0, do: "f.setRecordFilterStrategy(r -> r == null);"}
           return f;
         }
       }
       """},
      {"app.P#{i}",
       ~s"""
       public class P#{i} {
         #{clients}.producer.KafkaProducer<String, String> producer = new #{clients}.producer.KafkaProducer<>(new java.util.Properties());
         #{clients}.consumer.KafkaConsumer<String, String> consumer = new #{clients}.consumer.KafkaConsumer<>(new java.util.Properties());
         public void send(String m) { producer.send(new #{clients}.producer.ProducerRecord<>("plain#{i}", m)); }
         public void run() {
           consumer.subscribe(java.util.List.of("plain#{i}"));
           while (true) System.out.println(consumer.poll(1));
         }
       }
       """},
      {"app.O#{i}",
       ~s"""
       #{@service} public class O#{i} {
         @#{@modulith}.Externalized("t#{i}") public record Out(int x) { }
         #{publisher} events;
         public void run(int x) { events.publishEvent(new Out(x)); }
       }
       """}
    ]
  end

  # What the shapes use of the frameworks, as far as SDMap reads it.
  defp frameworks(:grpc), do: java_files(Path.join(@grpc, "stubs"))

  defp frameworks(_shape) do
    simple =
      for {package, names} <- [
            {"#{@spring}.stereotype", ~w(Controller Service)},
            {"#{@spring}.context.annotation", ~w(Configuration Bean Primary)},
            {"#{@spring}.beans.factory.annotation", ~w(Autowired)},
            {"#{@spring}.boot.autoconfigure", ~w(SpringBootApplication)},
            {"#{@spring}.scheduling.annotation", ~w(Async EnableAsync)},
            {"#{@spring}.transaction.annotation", ~w(Transactional EnableTransactionManagement)},
            {@modulith, ~w(ApplicationModuleListener)},
            {"#{@spring}.retry.annotation", ~w(Retryable Recover EnableRetry)},
            {"#{@spring}.validation.annotation", ~w(Validated)},
            {"#{@spring}.web.bind.annotation",
             ~w(RestController RequestBody ModelAttribute InitBinder)},
            {"jakarta.persistence", ~w(Entity Id ElementCollection)},
            {"jakarta.validation", ~w(Valid)},
            {"org.aspectj.lang.annotation", ~w(Aspect)}
          ],
          name <- names,
          do: annotation("#{package}.#{name}", "")

    web =
      for name <- ~w(RequestMapping GetMapping PostMapping),
          do: annotation("#{@spring}.web.bind.annotation.#{name}", "String[] value() default {};")

    simple ++
      web ++
      [
        annotation("#{@spring}.beans.factory.annotation.Value", "String value();"),
        annotation("#{@spring}.data.repository.NoRepositoryBean", ""),
        annotation(
          "#{@spring}.data.jpa.repository.config.EnableJpaRepositories",
          "Class<?> repositoryFactoryBeanClass();"
        ),
        annotation("#{@spring}.context.annotation.Profile", "String[] value();"),
        annotation("#{@spring}.core.annotation.Order", "int value();"),
        annotation("#{@modulith}.Externalized", "String value();"),
        annotation(
          "#{@spring}.core.annotation.AliasFor",
          "Class<?> annotation(); String attribute();"
        ),
        {"#{@modulith}.RoutingTarget",
         "public class RoutingTarget { public static To forTarget(String target) { return null; } " <>
           "public static class To { public RoutingTarget withoutKey() { return null; } } }"},
        {"#{@modulith}.EventExternalizationConfiguration",
         "import java.util.function.*; public interface EventExternalizationConfiguration { " <>
           "static Selector externalizing() { return null; } " <>
           "static Predicate<Object> annotatedAsExternalized() { return null; } " <>
           "class Selector { public Router select(Predicate<Object> events) { return null; } } " <>
           "class Router { public EventExternalizationConfiguration build() { return null; } " <>
           "public <T> Router route(Class<T> type, Function<T, RoutingTarget> to) " <>
           "{ return this; } } }"},
        {"#{@modulith}.IncompleteEventPublications",
         "public interface IncompleteEventPublications { void resubmitIncompletePublications(" <>
           "java.util.function.Predicate<Object> filter); }"},
        {"#{@spring}.context.ApplicationEventPublisher",
         "public interface ApplicationEventPublisher { void publishEvent(Object e); }"},
        {"#{@spring}.core.task.TaskDecorator",
         "public interface TaskDecorator { Runnable decorate(Runnable r); }"},
        {@pool,
         "public class ThreadPoolTaskExecutor implements java.util.concurrent.Executor { " <>
           "public void setTaskDecorator(#{@spring}.core.task.TaskDecorator d) {} " <>
           "public void execute(Runnable r) {} }"},
        {"#{@spring}.transaction.event.TransactionPhase",
         "public enum TransactionPhase { AFTER_COMMIT }"},
        annotation(
          "#{@spring}.transaction.event.TransactionalEventListener",
          "TransactionPhase phase() default TransactionPhase.AFTER_COMMIT;"
        ),
        {"#{@spring}.transaction.support.TransactionSynchronization",
         "public interface TransactionSynchronization { default void afterCommit() {} }"},
        {"#{@spring}.transaction.support.TransactionSynchronizationManager",
         "public class TransactionSynchronizationManager { " <>
           "public static void registerSynchronization(TransactionSynchronization s) {} }"},
        {"#{@spring}.util.ErrorHandler",
         "public interface ErrorHandler { void handleError(Throwable t); }"},
        {@multicaster,
         "public class SimpleApplicationEventMulticaster { " <>
           "public void setErrorHandler(#{@spring}.util.ErrorHandler h) {} }"},
        {"#{@spring}.transaction.support.TransactionTemplate",
         "public class TransactionTemplate { " <>
           "public void executeWithoutResult(java.util.function.Consumer<Object> c) {} }"},
        {"reactor.core.publisher.Sinks",
         "public abstract class Sinks { public static ManySpec many() { return null; } " <>
           "public interface ManySpec { MulticastSpec multicast(); } " <>
           "public interface MulticastSpec { <T> Many<T> onBackpressureBuffer(); } " <>
           "public interface Many<T> { Object tryEmitNext(T t); Flux<T> asFlux(); } }"},
        {"reactor.core.publisher.Flux",
         "public abstract class Flux<T> { " <>
           "public final Flux<T> doOnNext(java.util.function.Consumer<? super T> c) { return null; } " <>
           "public final void subscribe(java.util.function.Consumer<? super T> c) {} }"},
        {"#{@spring}.web.util.UriBuilder",
         "public interface UriBuilder { UriBuilder path(String p); java.net.URI build(Object... v); }"},
        {"#{@spring}.web.client.RestClient",
         "public interface RestClient { static RestClient create(String u) { return null; } " <>
           "RequestHeadersUriSpec get(); interface RequestHeadersUriSpec { " <>
           "Object uri(java.util.function.Function<#{@spring}.web.util.UriBuilder, java.net.URI> f); } }"},
        {"#{@spring}.security.web.SecurityFilterChain",
         "public interface SecurityFilterChain {}"},
        {"#{@spring}.security.config.Customizer",
         "public interface Customizer<T> { void customize(T t); }"},
        {"#{@spring}.security.config.annotation.web.builders.HttpSecurity",
         "public interface HttpSecurity { HttpSecurity securityMatcher(String... p); " <>
           "HttpSecurity authorizeHttpRequests(#{@spring}.security.config.Customizer<" <>
           "#{@spring}.security.config.annotation.web.configurers.AuthorizeHttpRequestsConfigurer" <>
           ".AuthorizationManagerRequestMatcherRegistry> c); " <>
           "#{@spring}.security.web.SecurityFilterChain build(); }"},
        {"#{@spring}.security.config.annotation.web.configurers.AuthorizeHttpRequestsConfigurer",
         "public interface AuthorizeHttpRequestsConfigurer { " <>
           "interface AuthorizationManagerRequestMatcherRegistry { " <>
           "AuthorizedUrl requestMatchers(String... p); AuthorizedUrl anyRequest(); } " <>
           "interface AuthorizedUrl { void permitAll(); void authenticated(); void hasRole(String r); } }"},
        annotation("#{@spring}.kafka.annotation.TopicPartition", "String topic();"),
        annotation(
          "#{@spring}.kafka.annotation.KafkaListener",
          "TopicPartition[] topicPartitions() default {}; String[] topics() default {}; " <>
            ~s|String topicPattern() default ""; String containerFactory() default "";|
        ),
        {"#{@spring}.kafka.listener.adapter.RecordFilterStrategy",
         "public interface RecordFilterStrategy { boolean filter(Object r); }"},
        {"#{@spring}.kafka.listener.CommonErrorHandler",
         "public interface CommonErrorHandler {}"},
        {"#{@spring}.kafka.listener.ConsumerRecordRecoverer",
         "public interface ConsumerRecordRecoverer { void accept(Object record, Exception e); }"},
        {"#{@spring}.kafka.listener.DefaultErrorHandler",
         "public class DefaultErrorHandler implements CommonErrorHandler { " <>
           "public DefaultErrorHandler(ConsumerRecordRecoverer r) {} }"},
        {"#{@spring}.kafka.listener.DeadLetterPublishingRecoverer",
         "public class DeadLetterPublishingRecoverer implements ConsumerRecordRecoverer { " <>
           "public DeadLetterPublishingRecoverer(Object template) {} " <>
           "public void accept(Object record, Exception e) {} }"},
        {"#{@spring}.kafka.config.ConcurrentKafkaListenerContainerFactory",
         "public class ConcurrentKafkaListenerContainerFactory<K, V> { " <>
           "public void setCommonErrorHandler(#{@spring}.kafka.listener.CommonErrorHandler h) {} " <>
           "public void setRecordFilterStrategy(#{@spring}.kafka.listener.adapter.RecordFilterStrategy f) {} }"},
        {"org.apache.kafka.clients.producer.ProducerRecord",
         "public class ProducerRecord<K, V> { public ProducerRecord(String t, V v) {} }"},
        {"org.apache.kafka.clients.producer.KafkaProducer",
         "public class KafkaProducer<K, V> { public KafkaProducer(java.util.Properties p) {} " <>
           "public Object send(ProducerRecord<K, V> r) { return null; } }"},
        {"org.apache.kafka.clients.consumer.KafkaConsumer",
         "public class KafkaConsumer<K, V> { public KafkaConsumer(java.util.Properties p) {} " <>
           "public void subscribe(java.util.Collection<String> t) {} " <>
           "public Object poll(long ms) { return null; } }"},
        annotation("#{@spring}.amqp.rabbit.annotation.Queue", ~s|String value() default "";|),
        annotation("#{@spring}.amqp.rabbit.annotation.QueueBinding", "Queue value();"),
        annotation(
          "#{@spring}.amqp.rabbit.annotation.RabbitListener",
          "QueueBinding[] bindings() default {};"
        ),
        annotation("#{@spring}.web.bind.annotation.PathVariable", ~s|String value() default "";|),
        annotation(
          "#{@spring}.web.service.annotation.HttpExchange",
          ~s|String value() default ""; String url() default "";|
        ),
        annotation(
          "#{@spring}.web.service.annotation.PostExchange",
          ~s|String value() default "";|
        ),
        {"#{@spring}.kafka.core.KafkaTemplate",
         "public class KafkaTemplate<K, V> { public Object send(String t, V v) { return null; } }"},
        annotation("org.aspectj.lang.annotation.Before", "String value();"),
        annotation("org.aspectj.lang.annotation.Around", "String value();"),
        {"org.aspectj.lang.ProceedingJoinPoint",
         "public interface ProceedingJoinPoint { Object proceed() throws Throwable; }"},
        annotation("jakarta.persistence.Table", ~s|String name() default "";|),
        annotation("jakarta.validation.Constraint", "Class<?>[] validatedBy();"),
        {"jakarta.validation.ConstraintValidatorContext",
         "public interface ConstraintValidatorContext {}"},
        {"jakarta.validation.ConstraintValidator",
         "public interface ConstraintValidator<A, T> " <>
           "{ boolean isValid(T t, ConstraintValidatorContext c); }"},
        {"#{@spring}.core.MethodParameter",
         "public interface MethodParameter { Class<?> getParameterType(); }"},
        {"#{@spring}.web.servlet.ModelAndView", "public class ModelAndView {}"},
        {"jakarta.servlet.http.HttpServletRequest", "public interface HttpServletRequest {}"},
        {"jakarta.servlet.http.HttpServletResponse", "public interface HttpServletResponse {}"},
        {"#{@spring}.web.servlet.HandlerExceptionResolver",
         "public interface HandlerExceptionResolver { ModelAndView resolveException(" <>
           "jakarta.servlet.http.HttpServletRequest q, " <>
           "jakarta.servlet.http.HttpServletResponse r, Object h, Exception e); }"},
        {"#{@spring}.core.convert.converter.Converter",
         "public interface Converter<S, T> { T convert(S s); }"},
        {"#{@spring}.web.method.support.HandlerMethodArgumentResolver",
         "public interface HandlerMethodArgumentResolver { " <>
           "boolean supportsParameter(#{@spring}.core.MethodParameter p); " <>
           "Object resolveArgument(#{@spring}.core.MethodParameter p); }"},
        {"#{@spring}.web.servlet.config.annotation.WebMvcConfigurer",
         "public interface WebMvcConfigurer { void addArgumentResolvers(java.util.List<" <>
           "#{@spring}.web.method.support.HandlerMethodArgumentResolver> r); }"},
        {"jakarta.persistence.FetchType", "public enum FetchType { LAZY, EAGER }"},
        {"jakarta.persistence.CascadeType", "public enum CascadeType { ALL }"},
        annotation("jakarta.persistence.ManyToOne", "FetchType fetch() default FetchType.EAGER;"),
        annotation(
          "jakarta.persistence.OneToMany",
          "String mappedBy() default \"\"; CascadeType[] cascade() default {};"
        ),
        annotation(
          "#{@spring}.data.jpa.repository.EntityGraph",
          "String[] attributePaths() default {};"
        ),
        {"#{@spring}.data.domain.Sort",
         "public class Sort { public static Sort by(String... p) { return null; } }"},
        {"#{@spring}.data.jpa.domain.Specification",
         "import jakarta.persistence.criteria.*; public interface Specification<T> { " <>
           "Predicate toPredicate(Root<T> r, CriteriaQuery<?> q, CriteriaBuilder b); }"},
        {"jakarta.persistence.criteria.Path",
         "public interface Path<X> { <Y> Path<Y> get(String name); }"},
        {"jakarta.persistence.criteria.Root", "public interface Root<X> extends Path<X> {}"},
        {"jakarta.persistence.criteria.CriteriaQuery", "public interface CriteriaQuery<T> {}"},
        {"jakarta.persistence.criteria.Predicate", "public interface Predicate {}"},
        {"jakarta.persistence.criteria.CriteriaBuilder",
         "public interface CriteriaBuilder { Predicate equal(Path<?> p, Object v); }"},
        {"jakarta.persistence.EntityManager",
         "public interface EntityManager { Query createNativeQuery(String sql); void remove(Object e); }"},
        {"jakarta.persistence.Query",
         "public interface Query { Query setParameter(String n, Object v); int executeUpdate(); }"},
        {"#{@spring}.jdbc.core.JdbcTemplate",
         "public class JdbcTemplate { public int update(String sql, Object... args) { return 0; } }"},
        {@simple,
         "public class SimpleJpaRepository<T, I> implements " <>
           "#{@spring}.data.jpa.repository.JpaRepository<T, I> { " <>
           "public <S extends T> S save(S t) { return t; } " <>
           "public java.util.Optional<T> findById(I i) { return null; } " <>
           "public java.util.List<T> findAll() { return null; } public void delete(T t) { } }"},
        {"#{@spring}.data.jpa.repository.JpaRepository",
         "public interface JpaRepository<T, I> { <S extends T> S save(S t); java.util.Optional<T> findById(I i); " <>
           "java.util.List<T> findAll(); void delete(T t); }"}
      ]
  end

  defp annotation(class, members) do
    name = class |> String.split(".") |> List.last()

    {class,
     "import java.lang.annotation.*; @Retention(RetentionPolicy.RUNTIME) " <>
       "public @interface #{name} { #{members} }"}
  end
end
