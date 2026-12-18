// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package org.sdm.web;

import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.web.servlet.ServletComponentScan;

/** The application; scans for @WebFilter classes. */
@SpringBootApplication
@ServletComponentScan
public class WebApplication {
}
