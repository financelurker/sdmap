// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Jakarta Persistence annotation. Only the name ends up in
// the bytecode of the shop app; this file is never packaged.
package jakarta.persistence;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;

@Retention(RetentionPolicy.RUNTIME)
public @interface JoinTable {
  String name() default "";

  String schema() default "";

  JoinColumn[] joinColumns() default {};

  JoinColumn[] inverseJoinColumns() default {};
}
