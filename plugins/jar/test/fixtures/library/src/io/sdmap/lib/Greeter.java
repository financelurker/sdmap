// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.lib;

import java.util.List;
import java.util.function.Supplier;

/** A public class: its public and protected members are its API. */
public class Greeter {
  private final String prefix;

  public Greeter(String prefix) {
    this.prefix = prefix;
  }

  public String greet(String name) {
    return prefix + name;
  }

  public String greet(List<String> names) {
    Supplier<String> joined = () -> String.join(", ", names);
    return greet(joined.get());
  }

  public static Greeter create() {
    return new Greeter("Hello ");
  }

  @Deprecated
  public String hello() {
    return greet("world");
  }

  protected String prefix() {
    return prefix;
  }

  String packagePrivate() {
    return prefix;
  }

  private String secret() {
    return prefix;
  }

  /** A public nested class: part of the API. */
  public static class Options {
    public boolean loud() {
      return false;
    }
  }

  /** A private nested class: not part of the API. */
  private static class Cache {
    public String get() {
      return "";
    }
  }
}
