// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

import java.util.function.Consumer;

/** Calls of a sink with arguments of different origins, for argument types. */
public class Arguments {
  private final Consumer<Object> sink;
  private Owner owner;

  public Arguments(Consumer<Object> sink) {
    this.sink = sink;
  }

  static Owner named(String name) {
    Owner o = new Owner();
    o.setName(name);
    return o;
  }

  /** A new object, an object from a call, a field, a cast, a parameter. */
  public void origins(Object given, long count, NotFound missing) {
    sink.accept(new Owner());
    sink.accept(named("x"));
    sink.accept(owner);
    sink.accept((NotFound) given);
    sink.accept(missing);
    sink.accept(count);
  }

  /** Variables: one stored from a new object, one declared as a super type. */
  public void variables() {
    Owner created = new Owner();
    sink.accept(created);
    Object declared = named("y");
    sink.accept(declared);
  }

  /** Class constants: the types a method names as X.class. */
  public boolean supports(Class<?> type) {
    return Owner.class.isAssignableFrom(type) || type == NotFound.class || type == int.class;
  }

  /** A method reference, handed owners; its object is a field. */
  public void references(java.util.List<Owner> owners) {
    owners.forEach(sink::accept);
  }

  /** A method that the interface of the object inherits. */
  public void inherited(java.util.List<Owner> owners, Owners known) {
    owners.forEach(known::add);
  }

  /** Inherits its methods. */
  public interface Owners extends java.util.List<Owner> {}
}
