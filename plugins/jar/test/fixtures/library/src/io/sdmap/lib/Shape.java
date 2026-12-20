// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.lib;

/** An interface with an abstract and a default method. */
public interface Shape {
  double area();

  default String describe() {
    return "area " + area();
  }
}
