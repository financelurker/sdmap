// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.ext.api;

/** An interface of a library that the app implements. */
public interface Gateway {
  String charge(String order);
}
