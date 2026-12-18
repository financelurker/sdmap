// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in
// the bytecode of the app; this file is never packaged.
package org.springframework.web.servlet;

public class ModelAndView {
    public ModelAndView() {
    }

    public ModelAndView(String viewName) {
    }

    public ModelAndView addObject(Object value) {
        return this;
    }

    public ModelAndView addObject(String name, Object value) {
        return this;
    }

    public void setViewName(String viewName) {
    }
}
