// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in
// the bytecode of the events app; this file is never packaged.
package org.springframework.core;

public class ResolvableType {
    public boolean isAssignableFrom(Class<?> other) {
        return false;
    }

    public boolean hasGenerics() {
        return false;
    }

    public static ResolvableType forInstance(Object instance) {
        return null;
    }

    public static ResolvableType forClassWithGenerics(Class<?> type, ResolvableType... generics) {
        return null;
    }
}
