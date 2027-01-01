// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.kafka.annotation;

public @interface KafkaListener {
    String[] topics() default {};

    String containerFactory() default "";

    String errorHandler() default "";

    String filter() default "";
}
