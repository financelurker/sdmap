// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.messaging;

/** Uses the topic it is given. */
public interface HandedTopic {
  void use(String topic);
}
