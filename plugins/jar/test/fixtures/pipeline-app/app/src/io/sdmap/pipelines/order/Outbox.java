// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.pipelines.order;

import org.springframework.stereotype.Service;

@Service
public class Outbox {
  public void publish(Object event) {}
}
