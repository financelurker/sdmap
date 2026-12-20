// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.paths;

import java.util.List;

/** Methods that return views on different paths. */
public class Views {
    private static final String FORM = "owners/form";

    public String constant() {
        return "owners/list";
    }

    public String checked(Owner owner, Errors result, Model model) {
        if (result.hasErrors()) {
            return FORM;
        }
        model.addAttribute("owner", owner);
        return "redirect:/owners/" + owner.getId();
    }

    public String negated(Errors result) {
        if (!result.hasErrors()) {
            return "redirect:/done";
        }
        return FORM;
    }

    public String stored(Errors result) {
        boolean bad = result.hasErrors();
        String view = bad ? FORM : "owners/done";
        return view;
    }

    public String rejected(Owner owner, Errors result, int id) {
        if (owner.getId() != id) {
            result.rejectValue("id", "mismatch");
            return "redirect:/owners/{id}/edit";
        }
        return "redirect:/owners/{id}";
    }

    public String helper(List<Owner> owners, Model model) {
        if (owners.isEmpty()) {
            return "owners/find";
        }
        return paginate(owners, model);
    }

    private String paginate(List<Owner> owners, Model model) {
        model.addAttribute("listOwners", owners);
        model.addAttribute("total", owners.size());
        return "owners/list";
    }

    public String caught(Owner owner, Errors result) {
        try {
            save(owner);
        } catch (IllegalStateException e) {
            result.rejectValue("name", "duplicate");
            return FORM;
        }
        return "redirect:/owners";
    }

    private void save(Owner owner) {
        if (owner.getId() == null) {
            throw new IllegalStateException();
        }
    }

    public Page page(Owner owner) {
        Page page = new Page("owners/details");
        page.add("owner", owner);
        return page;
    }

    public Page named(boolean edit) {
        Page page = new Page();
        page.setName(edit ? "owners/edit" : "owners/show");
        return page;
    }

    public String switched(int kind) {
        switch (kind) {
            case 1:
                return "a";
            case 2:
                return "b";
            default:
                return "c";
        }
    }

    public String looped(List<String> names) {
        String last = "none";
        for (String name : names) {
            if (name.isEmpty()) {
                return "empty";
            }
        }
        return last;
    }

    public String recursive(int n) {
        if (n > 0) {
            return recursive(n - 1);
        }
        return "end";
    }
}
