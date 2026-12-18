## UI › petclinic-thymeleaf-app 1.0.0 › templates

[templates-cd4cb93f2b03.mmd](diagrams/templates-cd4cb93f2b03.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Welcome<br/>+ layout" as s0
  state "«area»<br/>layout<br/>#9888; 3<br/>in templates/fragments" as s1
  state "«screen»<br/>Find owners<br/>+ layout<br/>in templates/owners" as s2
  state "«screen»<br/>Veterinarians<br/>+ layout<br/>in templates/vets" as s3
  s1 --> s0 : Home
  s1 --> s2 : Find owners
  s1 --> s3 : Veterinarians
```

Screens and areas are states, the interactions offered on them transitions.

### Screen Welcome

templates/welcome.html · page · includes layout

No structure was recognized.

No interactions are offered here.

## UI › petclinic-thymeleaf-app 1.0.0 › templates/fragments

[templates-fragments-37136ffaab94.mmd](diagrams/templates-fragments-37136ffaab94.mmd)

```mermaid
stateDiagram-v2
  state "«area»<br/>layout<br/>#9888; 3" as s0
  state "«screen»<br/>Find owners<br/>+ layout<br/>in templates/owners" as s1
  state "«screen»<br/>Veterinarians<br/>+ layout<br/>in templates/vets" as s2
  state "«screen»<br/>Welcome<br/>+ layout<br/>in templates" as s3
  s0 --> s1 : Find owners
  s0 --> s2 : Veterinarians
  s0 --> s3 : Home
```

Screens and areas are states, the interactions offered on them transitions.

### Shared area layout ⚠

templates/fragments/layout.html &gt; layout · fragment · ⚠ 3 diagnostics

Structure:

- navigation main-navbar
  - link home → GET /
  - link findOwners “Find owners” → GET /owners/find
  - link vets “Veterinarians” → GET /vets.html

Diagnostics:

- ⚠ style\_not\_analyzed at BOOT-INF/classes/templates/fragments/layout.html:9:74 (html)
- ⚠ malformed\_markup: non\_void\_html\_element\_start\_tag\_with\_trailing\_solidus at BOOT-INF/classes/templates/fragments/layout.html:18:3 (html)
- ⚠ malformed\_markup: unclosed\_element at BOOT-INF/classes/templates/fragments/layout.html:18:3 (html)

### Interactions

| Interaction | Offered at | Requests | Served by | Outcomes |
|---|---|---|---|---|
| GET / | layout › link home | http GET / | WelcomeController.welcome\(\) | unspecified (heuristic) → Welcome (heuristic) |
| GET /owners/find | layout › link findOwners | http GET /owners/find | OwnerController.initFindForm\(\) | unspecified (heuristic) → Find owners (heuristic) |
| GET /vets.html | layout › link vets | http GET /vets.html | VetController.showVetList\(\) | unspecified (heuristic) → Veterinarians (heuristic) |

## UI › petclinic-thymeleaf-app 1.0.0 › templates/owners

[templates-owners-0dea8ff22160.mmd](diagrams/templates-owners-0dea8ff22160.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Edit owner<br/>+ layout<br/>#9888; 1" as s0
  state "«screen»<br/>Find owners<br/>+ layout" as s1
  state "«screen»<br/>Owner details<br/>+ layout<br/>#9888; 2" as s2
  state "«screen»<br/>Owners<br/>+ layout<br/>#9888; 1" as s3
  state "«area»<br/>layout<br/>#9888; 3<br/>in templates/fragments" as s4
  state "«screen»<br/>Veterinarians<br/>+ layout<br/>in templates/vets" as s5
  state "«screen»<br/>Welcome<br/>+ layout<br/>in templates" as s6
  s0 --> s2 : Cancel
  s1 --> s1 : Find Owner
  s1 --> s2 : Add Owner
  s1 --> s3 : Find Owner
  s2 --> s0 : Edit Owner
  s3 --> s1 : Next
  s3 --> s2 : George Franklin
  s3 --> s3 : Next
  s4 --> s1 : Find owners
  s4 --> s5 : Veterinarians
  s4 --> s6 : Home
```

Screens and areas are states, the interactions offered on them transitions.

### Screen Edit owner ⚠

templates/owners/createOrUpdateOwnerForm.html · page · includes layout · ⚠ 1 diagnostic

Structure:

- form add-owner-form
  - field firstName “First Name”
  - field lastName “Last Name”
  - field telephone
  - button Update Owner
- link cancel → GET /owners/\{\}

Diagnostics:

- ⚠ unresolved\_address at BOOT-INF/classes/templates/owners/createOrUpdateOwnerForm.html:17:3 (html)

### Screen Find owners

templates/owners/findOwners.html · page · includes layout

Structure:

- form search-owner-form
  - field lastName
  - button findOwner “Find Owner” → GET /owners
- link addOwner “Add Owner” → GET /owners/new

### Screen Owner details ⚠

templates/owners/ownerDetails.html · page · includes layout · ⚠ 2 diagnostics

Structure:

- link editOwner “Edit Owner” → GET /owners/\{\}/edit
- link addNewPet “Add New Pet”
- button Print

Diagnostics:

- ⚠ unresolved\_address: @\{\_\_$\{owner.id\}\_\_/pets/new\} at BOOT-INF/classes/templates/owners/ownerDetails.html:11:4 (thymeleaf)
- ⚠ script\_not\_analyzed: onclick at BOOT-INF/classes/templates/owners/ownerDetails.html:12:32 (html)

### Screen Owners ⚠

templates/owners/ownersList.html · page · includes layout · ⚠ 1 diagnostic

Structure:

- link George Franklin (repeated) → GET /owners/\{\}
- link Next (conditional) → GET /owners

Diagnostics:

- ⚠ unknown\_dialect\_attribute: th:hx-boost at BOOT-INF/classes/templates/owners/ownersList.html:15:76 (thymeleaf)

### Interactions

| Interaction | Offered at | Requests | Served by | Outcomes |
|---|---|---|---|---|
| GET /owners | Find owners › button findOwner; Owners › link Next | http GET /owners | OwnerController.processFindForm\(String\) | unspecified (heuristic) → Find owners (heuristic), Owners (heuristic) |
| GET /owners/new | Find owners › link addOwner | http GET /owners/new | OwnerController.showOwner\(int\) (heuristic) | unspecified (heuristic) → Owner details (heuristic) |
| GET /owners/\{\} | Edit owner › link cancel; Owners › link George Franklin | http GET /owners/\{\} | OwnerController.showOwner\(int\) | unspecified (heuristic) → Owner details (heuristic) |
| GET /owners/\{\}/edit | Owner details › link editOwner | http GET /owners/\{\}/edit | OwnerController.initUpdateOwnerForm\(int\) | unspecified (heuristic) → Edit owner (heuristic) |

## UI › petclinic-thymeleaf-app 1.0.0 › templates/vets

[templates-vets-a9104878b484.mmd](diagrams/templates-vets-a9104878b484.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Veterinarians<br/>+ layout" as s0
  state "«area»<br/>layout<br/>#9888; 3<br/>in templates/fragments" as s1
  state "«screen»<br/>Find owners<br/>+ layout<br/>in templates/owners" as s2
  state "«screen»<br/>Welcome<br/>+ layout<br/>in templates" as s3
  s1 --> s0 : Veterinarians
  s1 --> s2 : Find owners
  s1 --> s3 : Home
```

Screens and areas are states, the interactions offered on them transitions.

### Screen Veterinarians

templates/vets/vetList.html · page · includes layout

No structure was recognized.

No interactions are offered here.
