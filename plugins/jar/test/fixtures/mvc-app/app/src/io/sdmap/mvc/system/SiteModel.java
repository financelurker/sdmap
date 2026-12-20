// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.mvc.system;

import io.sdmap.mvc.owner.Owner;
import org.springframework.ui.Model;
import org.springframework.web.bind.annotation.ControllerAdvice;
import org.springframework.web.bind.annotation.ModelAttribute;

/** Adds the site's attributes to the model of the controllers of this package. */
@ControllerAdvice(basePackageClasses = WelcomeController.class)
public class SiteModel {
    @ModelAttribute("featured")
    public Owner featured() {
        return new Owner();
    }

    @ModelAttribute
    public void site(Model model) {
        model.addAttribute("siteName", "Pet clinic");
    }
}
