// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.ext.api;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

/** Gets objects of the app. */
public class Registry {
  /** Marks methods that the library finds by reflection. */
  @Retention(RetentionPolicy.RUNTIME)
  public @interface Hook {}

  public static void add(Gateway gateway) {}
}
