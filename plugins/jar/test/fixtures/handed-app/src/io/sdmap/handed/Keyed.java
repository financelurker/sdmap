// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Function;
import java.util.stream.Collectors;

/** Keeps code and objects by keys, so that a key that is known picks one of them. */
public class Keyed {
  /** Each constant has code of its own. */
  public enum Mode {
    OPEN(Keyed::open),
    CLOSE(Keyed::close);

    private final Runnable code;

    Mode(Runnable code) {
      this.code = code;
    }

    void run() {
      code.run();
    }
  }

  /** Says itself what it is for. */
  public interface Handler {
    String type();

    boolean supports(Object message);

    void handle();
  }

  /** For mails. */
  public static class Mail implements Handler {
    public String type() {
      return "mail";
    }

    public boolean supports(Object message) {
      return message instanceof Task;
    }

    public void handle() {
      open();
    }
  }

  /** For texts. */
  public static class Sms implements Handler {
    public String type() {
      return "sms";
    }

    public boolean supports(Object message) {
      return message instanceof Store;
    }

    public void handle() {
      close();
    }
  }

  private static final Map<String, Runnable> JOBS =
      Collections.unmodifiableMap(Map.of("open", Keyed::open, "close", Keyed::close));

  private static final Map<Class<?>, Runnable> BY_CLASS =
      Map.ofEntries(
          Map.entry(Task.class, Keyed::open), Map.entry(Store.class, (Runnable) Keyed::close));

  private final Map<String, Runnable> registered = new ConcurrentHashMap<>();
  private final Map<String, Runnable> unknown = new HashMap<>();
  private final Map<String, Runnable> twice = new HashMap<>();
  private final List<Handler> handlers = List.of(new Mail(), new Sms());
  private final Map<String, Handler> byType;

  public Keyed(String name) {
    register("open", Keyed::open);
    register("close", Keyed::close);
    unknown.put(name, Keyed::open);
    unknown.put("close", Keyed::close);
    twice.put("open", Keyed::open);
    twice.put("open", Keyed::close);
    byType = handlers.stream().collect(Collectors.toMap(Handler::type, Function.identity()));
  }

  private void register(String name, Runnable job) {
    registered.put(name, job);
  }

  public void constant() {
    JOBS.get("close").run();
  }

  public void given() {
    job("open");
  }

  private void job(String name) {
    JOBS.get(name).run();
  }

  public void ofClass() {
    BY_CLASS.get(Store.class).run();
  }

  public void ofRegistered() {
    registered.get("open").run();
  }

  /** Any of the two may have this key. */
  public void ofUnknown() {
    unknown.get("close").run();
  }

  /** The second took the place of the first, which the map of calls does not tell. */
  public void ofTwice() {
    twice.get("open").run();
  }

  public void ofEnum() {
    Mode.CLOSE.run();
  }

  public void ofType() {
    byType.get("sms").handle();
  }

  public void ofHandled() {
    handle(new Store());
  }

  private void handle(Object message) {
    for (Handler handler : handlers) {
      if (handler.supports(message)) {
        handler.handle();
      }
    }
  }

  static void open() {
    Store.class.getName();
  }

  static void close() {
    Task.class.getName();
  }
}
