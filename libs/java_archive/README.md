<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Java archive library (`sdmap_java_archive`)

Defensive readers for Java archives, shared by the SDMap plugins that analyze
Java artifacts: the JAR plugin (`plugins/jar`) and framework plugins built on
it, such as Spring. It is a library, not a plugin: it has no connector,
analyzer or output of its own.

| Module | Does |
|---|---|
| `SdmapJavaArchive.Zip` | Lists and reads the entries of a JAR, WAR or EAR by [`SdmapFiles.Zip`](../files/), and tells where the classes and files of the application are in it |
| `SdmapJavaArchive.ClassFile` | Parses class files: classes, fields, methods, annotations, calls, string constants |
| `SdmapJavaArchive.Applications` | Says which JARs are analyzed as one with the application that bundles them, and moves what an analyzer finds there to the JAR that it comes from |
| `SdmapJavaArchive.Descriptor` | Decodes field and method descriptors into Java types |
| `SdmapJavaArchive.ModifiedUtf8` | Decodes the modified UTF-8 of class files |
| `SdmapJavaArchive.Properties` | Reads `.properties` files and JAR manifests |
| `SdmapJavaArchive.Weaving` | Reads a class that the compiler of AspectJ wove aspects into as it was before, with the advice round each method; finds the places within a method where AspectJ can weave |

Nothing is executed or loaded, and nothing is unpacked to disk.

The tests use the sample app of the JAR plugin
(`plugins/jar/test/fixtures/sample-app/`), whose class files are built by
`javac`.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
