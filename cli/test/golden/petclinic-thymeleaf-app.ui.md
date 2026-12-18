## UI › petclinic-thymeleaf-app 1.0.0 › templates

[templates-cd4cb93f2b03.mmd](diagrams/templates-cd4cb93f2b03.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Welcome<br/>+ layout" as s0
  state "«area»<br/>layout<br/>#9888; 3<br/>in templates/fragments" as s1
  state "«screen»<br/>Find owners<br/>+ layout<br/>in templates/owners" as s2
  state "«screen»<br/>Veterinarians<br/>+ layout<br/>in templates/vets" as s3
  s1 --> s0 : Home #183; ok
  s1 --> s2 : Find owners #183; ok
  s1 --> s3 : Veterinarians #183; ok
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
  s0 --> s1 : Find owners #183; ok
  s0 --> s2 : Veterinarians #183; ok
  s0 --> s3 : Home #183; ok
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

| Interaction | Offered at | Requests | Served by | Carries | Outcomes |
|---|---|---|---|---|---|
| GET / | layout › link home | http GET / | WelcomeController.welcome\(\) | — | ok (heuristic) → Welcome (heuristic) |
| GET /owners/find | layout › link findOwners | http GET /owners/find | OwnerController.initFindForm\(\) | — | ok (heuristic) → Find owners (heuristic) |
| GET /vets.html | layout › link vets | http GET /vets.html | VetController.showVetList\(\) | — | ok (heuristic) → Veterinarians (heuristic) |

## UI › petclinic-thymeleaf-app 1.0.0 › templates/owners

[templates-owners-0dea8ff22160.mmd](diagrams/templates-owners-0dea8ff22160.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Edit owner<br/>+ layout" as s0
  state "«screen»<br/>Find owners<br/>+ layout" as s1
  state "«screen»<br/>Owner details<br/>+ layout<br/>#9888; 2" as s2
  state "«screen»<br/>Owners<br/>+ layout<br/>#9888; 1" as s3
  state "«area»<br/>layout<br/>#9888; 3<br/>in templates/fragments" as s4
  state "«screen»<br/>Veterinarians<br/>+ layout<br/>in templates/vets" as s5
  state "«screen»<br/>Welcome<br/>+ layout<br/>in templates" as s6
  s0 --> s0 : Update Owner #183; error
  s0 --> s2 : Cancel #183; ok
  s0 --> s2 : Update Owner #183; ok
  s1 --> s1 : Find Owner #183; error
  s1 --> s2 : Add Owner #183; ok
  s1 --> s2 : Find Owner #183; ok
  s1 --> s3 : Find Owner #183; ok
  s2 --> s0 : Edit Owner #183; ok
  s3 --> s1 : Next #183; error
  s3 --> s2 : George Franklin #183; ok
  s3 --> s2 : Next #183; ok
  s3 --> s3 : Next #183; ok
  s4 --> s1 : Find owners #183; ok
  s4 --> s5 : Veterinarians #183; ok
  s4 --> s6 : Home #183; ok
```

Screens and areas are states, the interactions offered on them transitions; 1 interaction has no known next state and no transition.

### Screen Edit owner

templates/owners/createOrUpdateOwnerForm.html · page · includes layout

Structure:

- form add-owner-form · Owner: errors lastName (heuristic)
  - field firstName “First Name” · Owner: edits firstName (heuristic)
  - field lastName “Last Name” · Owner: edits lastName; errors lastName (heuristic)
  - field telephone · Owner: edits telephone (heuristic)
  - button Update Owner → POST /owners/\{\}/edit
- link cancel → GET /owners/\{\}

### Screen Find owners

templates/owners/findOwners.html · page · includes layout

Structure:

- form search-owner-form · Owner: errors lastName (heuristic)
  - field lastName · Owner: edits lastName (heuristic)
  - button findOwner “Find Owner” → GET /owners
- link addOwner “Add Owner” → GET /owners/new

### Screen Owner details ⚠

templates/owners/ownerDetails.html · page · includes layout · ⚠ 2 diagnostics

Information:

- Owner: shows firstName, lastName, pets.name, telephone (heuristic)

Structure:

- link editOwner “Edit Owner” → GET /owners/\{\}/edit
- link addNewPet “Add New Pet” → GET /owners/\{\}/pets/new
- button Print

Diagnostics:

- ⚠ unserved\_request: GET /owners/\{\}/pets/new at BOOT-INF/classes/templates/owners/ownerDetails.html:18:1 (ui)
- ⚠ script\_not\_analyzed: onclick at BOOT-INF/classes/templates/owners/ownerDetails.html:19:32 (html)

### Screen Owners ⚠

templates/owners/ownersList.html · page · includes layout · ⚠ 1 diagnostic

Structure:

- link George Franklin (repeated) → GET /owners/\{\}
- link Next (conditional) → GET /owners

Diagnostics:

- ⚠ unknown\_dialect\_attribute: th:hx-boost at BOOT-INF/classes/templates/owners/ownersList.html:15:76 (thymeleaf)

### Interactions

| Interaction | Offered at | Requests | Served by | Carries | Outcomes |
|---|---|---|---|---|---|
| GET /owners | Find owners › button findOwner; Owners › link Next | http GET /owners | OwnerController.processFindForm\(Owner, BindingResult, Model\) | Owner as owner in: lastName (heuristic) | error (heuristic) (feedback: validation from the backend) → Find owners (heuristic); ok (heuristic) → Owner details (heuristic), Owners (heuristic) |
| GET /owners/new | Find owners › link addOwner | http GET /owners/new | OwnerController.showOwner\(int\) (heuristic) | — | ok (heuristic) → Owner details (heuristic) |
| GET /owners/\{\} | Edit owner › link cancel; Owners › link George Franklin | http GET /owners/\{\} | OwnerController.showOwner\(int\) | — | ok (heuristic) → Owner details (heuristic) |
| GET /owners/\{\}/edit | Owner details › link editOwner | http GET /owners/\{\}/edit | OwnerController.initUpdateOwnerForm\(\) | — | ok (heuristic) → Edit owner (heuristic) |
| GET /owners/\{\}/pets/new | Owner details › link addNewPet | http GET /owners/\{\}/pets/new | not served by code of the map | — | next state not known |
| POST /owners/\{\}/edit | Edit owner › button Update Owner | http POST /owners/\{\}/edit | OwnerController.processUpdateOwnerForm\(Owner, BindingResult, int, RedirectAttributes\) | Owner as owner in: firstName, lastName, telephone (heuristic) | error (heuristic) (feedback: validation from the backend) → Edit owner (heuristic); ok (heuristic) → Owner details (heuristic) |

## UI › petclinic-thymeleaf-app 1.0.0 › templates/vets

[templates-vets-a9104878b484.mmd](diagrams/templates-vets-a9104878b484.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Veterinarians<br/>+ layout" as s0
  state "«area»<br/>layout<br/>#9888; 3<br/>in templates/fragments" as s1
  state "«screen»<br/>Find owners<br/>+ layout<br/>in templates/owners" as s2
  state "«screen»<br/>Welcome<br/>+ layout<br/>in templates" as s3
  s1 --> s0 : Veterinarians #183; ok
  s1 --> s2 : Find owners #183; ok
  s1 --> s3 : Home #183; ok
```

Screens and areas are states, the interactions offered on them transitions.

### Screen Veterinarians

templates/vets/vetList.html · page · includes layout

No structure was recognized.

No interactions are offered here.
