// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.function.Supplier;

/** A generic interface of the JDK: javac adds a bridge for get(). */
public class Loader implements Supplier<String> {
  private final Store store;

  public Loader(Store store) {
    this.store = store;
  }

  @Override
  public String get() {
    store.save("loader");
    return "loaded";
  }
}
