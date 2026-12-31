// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.handed;

import java.beans.PropertyChangeListener;
import java.beans.PropertyChangeSupport;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** What is still there when the code goes on to run what it kept. */
public class Lasting {
    void first() {}

    void second() {}

    void overwritten() {
        Runnable task = () -> first();
        task = () -> second();
        task.run();
    }

    void overwrittenInTry(String text) {
        Runnable task = () -> first();
        try {
            Integer.parseInt(text);
            task = () -> second();
        } catch (NumberFormatException e) {
            text = null;
        }
        task.run();
    }

    void cleared() {
        List<Runnable> tasks = new ArrayList<>();
        tasks.add(() -> first());
        tasks.clear();
        tasks.add(() -> second());
        tasks.forEach(Runnable::run);
    }

    void clearedMaybe(boolean all) {
        List<Runnable> tasks = new ArrayList<>();
        tasks.add(() -> first());
        if (all) {
            tasks.clear();
        }
        tasks.forEach(Runnable::run);
    }

    void clearedAfter() {
        List<Runnable> tasks = new ArrayList<>();
        List<Runnable> view = Collections.unmodifiableList(tasks);
        tasks.add(() -> first());
        view.forEach(Runnable::run);
        tasks.clear();
    }

    void removed() {
        List<Runnable> tasks = new ArrayList<>();
        Runnable task = () -> first();
        tasks.add(task);
        tasks.remove(task);
        tasks.forEach(Runnable::run);
    }

    void removedOnce() {
        List<Runnable> tasks = new ArrayList<>();
        Runnable task = () -> first();
        tasks.add(task);
        tasks.add(task);
        tasks.remove(task);
        tasks.forEach(Runnable::run);
    }

    void removedObject() {
        List<Runnable> tasks = new ArrayList<>();
        Task task = new Task(new Store());
        tasks.add(task);
        tasks.remove(task);
        tasks.forEach(Runnable::run);
    }

    void replaced() {
        Map<String, Runnable> tasks = new HashMap<>();
        tasks.put("a", () -> first());
        tasks.put("a", () -> second());
        tasks.values().forEach(Runnable::run);
    }

    void silenced() {
        PropertyChangeSupport changes = new PropertyChangeSupport(this);
        PropertyChangeListener listener = change -> first();
        changes.addPropertyChangeListener(listener);
        changes.removePropertyChangeListener(listener);
        changes.firePropertyChange("a", 1, 2);
    }
}
