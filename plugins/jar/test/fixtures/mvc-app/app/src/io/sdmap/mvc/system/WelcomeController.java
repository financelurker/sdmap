// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.mvc.system;

import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.servlet.ModelAndView;

/** The welcome page. */
@Controller
public class WelcomeController {
    @GetMapping("/")
    public String welcome() {
        return "welcome";
    }

    @GetMapping("/home")
    public String home() {
        return "forward:/";
    }

    @GetMapping("/about")
    public ModelAndView about(boolean detailed) {
        ModelAndView mav = new ModelAndView();
        mav.setViewName(detailed ? "about/details" : "about/summary");
        mav.addObject("version", "1.0");
        return mav;
    }

    @GetMapping("/about/legal.html")
    public void legal() {
    }

    @GetMapping("/about/{page}")
    public void page() {
    }
}
