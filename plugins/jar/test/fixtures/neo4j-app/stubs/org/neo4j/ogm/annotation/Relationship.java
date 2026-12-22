// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.neo4j.ogm.annotation;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

@Retention(RetentionPolicy.RUNTIME)
public @interface Relationship {
  String value() default "";

  String type() default "";

  Direction direction() default Direction.OUTGOING;

  enum Direction { INCOMING, OUTGOING, UNDIRECTED }
}
