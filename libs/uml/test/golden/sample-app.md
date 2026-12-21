<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Sample app: UML diagrams

Golden file of `libs/uml/test/mermaid_test.exs`.

## sample-app 0.1.0

```mermaid
%% Mermaid has no component or package diagrams: approximated as a flowchart.
flowchart TB
  n0["«interface»<br/>HTTP API"]
  subgraph n1["Code"]
    n8["io.sdmap.sample"]
  end
  subgraph n2["Database"]
    n9["«table»<br/>owners"]
  end
  n3["«properties»<br/>Configuration"]
  subgraph n4["Templates"]
    n10["owners"]
  end
  n5["«scheduled»<br/>Jobs"]
  subgraph n6["Resources"]
    n11["static/css"]
    n12["«file»<br/>application.properties"]
    n13["«file»<br/>schema.sql"]
  end
  subgraph n7["Libraries"]
    n14["«library»<br/>greeting-lib 1.0.0"]
  end
  n1 -.->|"realizes"| n0
  n1 -.->|"read"| n3
  n1 -.->|"handle"| n5
  n1 -.->|"render #40;heuristic#41;"| n4
  i0(("provides HTTP API #40;4#41;")) --- n0
  i1(("requires Database #40;1#41;")) --- n2
  i2(("requires Configuration #40;3#41;")) --- n3
```

## sample-app 0.1.0 / HTTP API

```mermaid
classDiagram
  class n0["HTTP API"] {
    <<interface>>
    GET /api/owners()
    POST /api/owners/archive()
    GET /api/ping()
    GET /owners/#123;id#125;()
  }
```

## sample-app 0.1.0 / Code

```mermaid
%% Mermaid has no component or package diagrams: approximated as a flowchart.
flowchart TB
  subgraph n0["io.sdmap.sample"]
    n1["jobs"]
    n2["owner"]
    n3["«application»<br/>SampleApplication"]
    n4["«configuration_properties»<br/>SampleProperties"]
  end
```

## sample-app 0.1.0 / Code / io.sdmap.sample

```mermaid
%% Mermaid has no component or package diagrams: approximated as a flowchart.
flowchart TB
  subgraph n0["jobs"]
    n4["«component»<br/>CleanupJob"]
  end
  subgraph n1["owner"]
    n5["«record»<br/>Owner"]
    n6["«enum»<br/>Owner.Status"]
    n7["«rest_controller»<br/>OwnerApi"]
    n8["«controller»<br/>OwnerController"]
    n9["«repository»<br/>OwnerRepository"]
    n10["«service»<br/>OwnerService"]
  end
  n2["«application»<br/>SampleApplication"]
  n3["«configuration_properties»<br/>SampleProperties"]
  n10 -.->|"use"| n5
  n10 -.->|"call, inject, use"| n9
  n5 -.->|"use"| n6
  n8 -.->|"call, inject, use"| n10
  n6 -.->|"use"| n5
  n6 -->|"nested in"| n5
  n9 -.->|"use"| n5
  n9 -.->|"use"| n6
  n7 -.->|"call, inject, use"| n10
```

## sample-app 0.1.0 / Code / io.sdmap.sample / jobs

```mermaid
classDiagram
  class n0["CleanupJob"] {
    <<component>>
    -cleanup : Runnable
    +«create» CleanupJob()
    +«scheduled» run()
  }
```

## sample-app 0.1.0 / Code / io.sdmap.sample / owner

```mermaid
classDiagram
  class n0["Owner"] {
    <<record>>
    -id : long #123;get#125;
    -name : String #123;get#125;
    -status : Owner.Status #123;get#125;
    +«create» Owner(long, String, Owner.Status)
    +equals(Object) boolean
    +hashCode() int
    +toString() String
  }
  class n1["Owner.Status"] {
    <<enum>>
    +ACTIVE : Owner.Status$
    +ARCHIVED : Owner.Status$
    -«create» Status(String, int)
    +valueOf(String) Owner.Status$
    +values() Owner.Status#91;#93;$
  }
  class n2["OwnerApi"] {
    <<rest_controller>>
    -service : OwnerService
    +«create» OwnerApi(OwnerService)
    +«handler» archive() int
    +«handler» list() List#60;Owner#62;
    +«handler» ping() String
  }
  class n3["OwnerController"] {
    <<controller>>
    -service : OwnerService
    +«create» OwnerController(OwnerService)
    +«handler» show(long) String
  }
  class n4["OwnerRepository"] {
    <<repository>>
    -owners : List#60;Owner#62;
    +«create» OwnerRepository()
    +archiveInactive() int
    +findAll() List#60;Owner#62;
    +findById(long) Optional#60;Owner#62;
  }
  class n5["OwnerService"] {
    <<service>>
    -repository : OwnerRepository
    -greeting : String
    +«create» OwnerService(OwnerRepository)
    +all() List#60;Owner#62;
    ~archive() int
    +welcome(long) String
  }
  n5 ..> n0 : use
  n5 ..> n4 : call, inject, use
  n0 ..> n1 : use
  n3 ..> n5 : call, inject, use
  n1 ..> n0 : use
  n1 --> n0 : nested in
  n4 ..> n0 : use
  n4 ..> n1 : use
  n2 ..> n5 : call, inject, use
```

## sample-app 0.1.0 / Code / io.sdmap.sample / SampleApplication

```mermaid
classDiagram
  class n0["SampleApplication"] {
    <<application>>
    +«create» SampleApplication()
    +main(String#91;#93;)$
  }
```

## sample-app 0.1.0 / Code / io.sdmap.sample / SampleProperties

```mermaid
classDiagram
  class n0["SampleProperties"] {
    <<configuration_properties>>
    -pageSize : int #123;get#59; set#125;
    +«create» SampleProperties()
  }
```

## sample-app 0.1.0 / Database

```mermaid
classDiagram
  class n0["owners"] {
    <<table>>
    id : INTEGER #123;PK#125;
    name : VARCHAR#40;80#41;
    status : VARCHAR#40;16#41;
  }
```

## sample-app 0.1.0 / Configuration

```mermaid
classDiagram
  class n0["Configuration"] {
    <<properties>>
    sample.greeting #123;profiles default#125;
    sample.page-size #123;profiles default#125;
    spring.datasource.password #123;profiles default#59; secret#125;
  }
```

## sample-app 0.1.0 / Templates

```mermaid
%% Mermaid has no component or package diagrams: approximated as a flowchart.
flowchart TB
  subgraph n0["owners"]
    n1["«template»<br/>details.html"]
  end
```

## sample-app 0.1.0 / Templates / owners

```mermaid
%% Mermaid has no component or package diagrams: approximated as a flowchart.
flowchart TB
  n0["«template»<br/>details.html"]
```

## sample-app 0.1.0 / Jobs

```mermaid
classDiagram
  class n0["Jobs"] {
    <<scheduled>>
    CleanupJob.run() #123;cron = 0 0 3 #42; #42; #42;#125;
  }
```

## sample-app 0.1.0 / Resources

```mermaid
%% Mermaid has no component or package diagrams: approximated as a flowchart.
flowchart TB
  subgraph n0["static/css"]
    n3["«file»<br/>sample.css"]
  end
  n1["«file»<br/>application.properties"]
  n2["«file»<br/>schema.sql"]
```

## sample-app 0.1.0 / Resources / static/css

```mermaid
%% Mermaid has no component or package diagrams: approximated as a flowchart.
flowchart TB
  n0["«file»<br/>sample.css"]
```

## sample-app 0.1.0 / Libraries

```mermaid
%% Mermaid has no component or package diagrams: approximated as a flowchart.
flowchart TB
  n0["«library»<br/>greeting-lib 1.0.0"]
```
