// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package org.springframework.amqp.rabbit.annotation;

public @interface RabbitListener {
    String[] queues() default {};
    String containerFactory() default "";
}
