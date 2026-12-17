// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Placeholder with the name of a Spring type. Only the name ends up in the
// bytecode of the file app; this file is never packaged.
package org.springframework.integration.file;

import java.io.File;
import org.springframework.integration.core.MessageSource;

public class FileReadingMessageSource implements MessageSource<File> {
    public void setDirectory(File directory) {}

    public void setFilter(Object filter) {}

    public File receive() {
        throw new UnsupportedOperationException();
    }
}
