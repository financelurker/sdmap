// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.movies;

import org.springframework.data.neo4j.core.schema.Id;
import org.springframework.data.neo4j.core.schema.Node;

/** The labels of a class are its own and those of its super classes. */
@Node
public abstract class Work {
  @Id protected String title;
  protected Integer released;
}
