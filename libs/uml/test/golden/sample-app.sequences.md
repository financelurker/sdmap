<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Sample app: sequence diagrams, 3 levels deep

Golden file of `libs/uml/test/sequence_test.exs`.

## Sequences / CleanupJob.run

```mermaid
sequenceDiagram
  %% Calls in the order of the code: branches and loops are not shown.
  participant p0 as CleanupJob.run
  participant p1 as CleanupJob
  p0->>p1: run#40;#41;
```

## Sequences / GET /api/owners

```mermaid
sequenceDiagram
  %% Calls in the order of the code: branches and loops are not shown.
  participant p0 as GET /api/owners
  participant p1 as OwnerApi
  participant p2 as OwnerService
  participant p3 as OwnerRepository
  p0->>p1: list#40;#41;
  p1->>p2: all#40;#41;
  p2->>p3: findAll#40;#41;
```

## Sequences / GET /api/owners/

```mermaid
sequenceDiagram
  %% Calls in the order of the code: branches and loops are not shown.
  participant p0 as GET /api/owners/
  participant p1 as OwnerApi
  participant p2 as OwnerService
  participant p3 as OwnerRepository
  p0->>p1: list#40;#41;
  p1->>p2: all#40;#41;
  p2->>p3: findAll#40;#41;
```

## Sequences / GET /api/ping

```mermaid
sequenceDiagram
  %% Calls in the order of the code: branches and loops are not shown.
  participant p0 as GET /api/ping
  participant p1 as OwnerApi
  p0->>p1: ping#40;#41;
```

## Sequences / GET /owners/{id}

```mermaid
sequenceDiagram
  %% Calls in the order of the code: branches and loops are not shown.
  participant p0 as GET /owners/#123;id#125;
  participant p1 as OwnerController
  participant p2 as OwnerService
  participant p3 as OwnerRepository
  participant p4 as Owner
  p0->>p1: show#40;long#41;
  p1->>p2: welcome#40;long#41;
  p2->>p3: findById#40;long#41;
  p3->>p4: id#40;#41;
  p2->>p4: name#40;#41;
```

## Sequences / POST /api/owners/archive

```mermaid
sequenceDiagram
  %% Calls in the order of the code: branches and loops are not shown.
  participant p0 as POST /api/owners/archive
  participant p1 as OwnerApi
  participant p2 as OwnerService
  participant p3 as OwnerRepository
  participant p4 as Owner
  p0->>p1: archive#40;#41;
  p1->>p2: archive#40;#41;
  p2->>p3: archiveInactive#40;#41;
  p3->>p4: id#40;#41;
  p3->>p4: name#40;#41;
  p3->>p4: Owner#40;long, String, Owner#36;Status#41;
```
