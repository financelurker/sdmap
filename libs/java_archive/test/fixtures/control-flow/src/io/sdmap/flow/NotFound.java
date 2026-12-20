// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.flow;

public class NotFound extends RuntimeException {
  public NotFound(String message) {
    super(message);
  }
}
