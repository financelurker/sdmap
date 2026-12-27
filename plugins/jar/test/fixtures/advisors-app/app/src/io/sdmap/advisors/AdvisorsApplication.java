// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors;

import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.context.annotation.ImportResource;

/** A Spring Boot application with advisors as beans, in Java and in XML. */
@SpringBootApplication
@ImportResource("classpath:advisors.xml")
public class AdvisorsApplication {
}
