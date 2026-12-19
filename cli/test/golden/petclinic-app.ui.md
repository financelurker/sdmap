## UI › petclinic-app 1.0.0 › templates

[templates-cd4cb93f2b03.mmd](diagrams/templates-cd4cb93f2b03.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Welcome" as s0
  state "«screen»<br/>Find owners<br/>#9888; 1<br/>in templates/owners" as s1
  state "«screen»<br/>Veterinarians<br/>in templates/vets" as s2
  s0 --> s0 : Home #183; ok
  s0 --> s1 : Find owners #183; ok
  s0 --> s2 : Veterinarians #183; ok
```

Screens and areas are states, the interactions offered on them transitions.

### Screen Welcome

templates/welcome.html · page

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html

### Interactions

| Interaction | Offered at | Requests | Served by | Carries | Outcomes |
|---|---|---|---|---|---|
| GET / | Welcome › link Home | http GET / | WelcomeController.welcome\(\) | — | ok (heuristic) → Welcome (heuristic) |
| GET /owners/find | Welcome › link Find owners | http GET /owners/find | OwnerController.initFindForm\(\) | — | ok (heuristic) → Find owners (heuristic) |
| GET /vets.html | Welcome › link Veterinarians | http GET /vets.html | VetController.showVetList\(\) | — | ok (heuristic) → Veterinarians (heuristic) |

## UI › petclinic-app 1.0.0 › templates/owners

[templates-owners-0dea8ff22160.mmd](diagrams/templates-owners-0dea8ff22160.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Edit owner" as s0
  state "«screen»<br/>Find owners<br/>#9888; 1" as s1
  state "«screen»<br/>Owner details<br/>#9888; 3" as s2
  state "«screen»<br/>Owners" as s3
  state "«screen»<br/>Veterinarians<br/>in templates/vets" as s4
  state "«screen»<br/>Welcome<br/>in templates" as s5
  s0 --> s0 : Update Owner
  s0 --> s1 : Find owners #183; ok
  s0 --> s2 : Cancel #183; ok
  s0 --> s2 : Update Owner
  s0 --> s4 : Veterinarians #183; ok
  s0 --> s5 : Home #183; ok
  s1 --> s1 : Find Owner
  s1 --> s1 : Find owners #183; ok
  s1 --> s3 : Find Owner
  s1 --> s4 : Veterinarians #183; ok
  s1 --> s5 : Home #183; ok
  s2 --> s0 : Edit Owner #183; ok
  s2 --> s1 : Back to search #183; ok
  s2 --> s1 : Find owners #183; ok
  s2 --> s4 : Veterinarians #183; ok
  s2 --> s5 : Home #183; ok
  s3 --> s1 : Find owners #183; ok
  s3 --> s2 : George Franklin #183; ok
  s3 --> s4 : Veterinarians #183; ok
  s3 --> s5 : Home #183; ok
```

Screens and areas are states, the interactions offered on them transitions; 4 interactions have no known next state and no transition.

### Screen Edit owner

templates/owners/createOrUpdateOwnerForm.html · page

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html
- form add-owner-form
  - field firstName “First Name”
  - field lastName “Last Name”
  - field telephone
  - button Update Owner → POST /owners/1/edit
- link Cancel → GET /owners/1

### Screen Find owners ⚠

templates/owners/findOwners.html · page · ⚠ 1 diagnostic

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html
- form search-owner-form
  - field lastName “Last name”
  - button Find Owner → GET /owners
- link Add Owner → GET /owners/new

Diagnostics:

- ⚠ unserved\_request: GET /owners/new at BOOT-INF/classes/templates/owners/findOwners.html:20:1 (ui)

### Screen Owner details ⚠

templates/owners/ownerDetails.html · page · ⚠ 3 diagnostics

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html
- link Edit Owner → GET /owners/1/edit
- link Add New Pet → GET /owners/1/pets/new
- button Print
- button Delete Owner → script confirmDelete (on click)
- button Back to search → GET /owners/find (on click)
- button Show visits → GET /owners/1/visits (on click, target \#visits, swap outerHTML)

Diagnostics:

- ⚠ unserved\_request: GET /owners/1/pets/new at BOOT-INF/classes/templates/owners/ownerDetails.html:16:1 (ui)
- ⚠ unserved\_request: GET /owners/1/visits at BOOT-INF/classes/templates/owners/ownerDetails.html:20:1 (ui)
- ⚠ script\_not\_analyzed at BOOT-INF/classes/templates/owners/ownerDetails.html:22:9 (js)

### Screen Owners

templates/owners/ownersList.html · page

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html
- link George Franklin → GET /owners/1

### Interactions

| Interaction | Offered at | Requests | Served by | Carries | Outcomes |
|---|---|---|---|---|---|
| GET / | Edit owner › link Home; Find owners › link Home; Owner details › link Home; Owners › link Home | http GET / | WelcomeController.welcome\(\) | — | ok (heuristic) → Welcome (heuristic) |
| GET /owners | Find owners › button Find Owner | http GET /owners | OwnerController.processFindForm\(String\) | — | unspecified (heuristic) → Find owners (heuristic), Owners (heuristic) |
| GET /owners/1 | Edit owner › link Cancel; Owners › link George Franklin | http GET /owners/1 | OwnerController.showOwner\(int\) (heuristic) | — | ok (heuristic) → Owner details (heuristic) |
| GET /owners/1/edit | Owner details › link Edit Owner | http GET /owners/1/edit | OwnerController.initUpdateOwnerForm\(int\) (heuristic) | — | ok (heuristic) → Edit owner (heuristic) |
| GET /owners/1/pets/new | Owner details › link Add New Pet | http GET /owners/1/pets/new | not served by code of the map | — | next state not known |
| GET /owners/1/visits | Owner details › button Show visits | http GET /owners/1/visits | not served by code of the map | — | next state not known |
| GET /owners/find | Edit owner › link Find owners; Find owners › link Find owners; Owner details › button Back to search; Owner details › link Find owners; Owners › link Find owners | http GET /owners/find | OwnerController.initFindForm\(\) | — | ok (heuristic) → Find owners (heuristic) |
| GET /owners/new | Find owners › link Add Owner | http GET /owners/new | not served by code of the map | — | next state not known |
| GET /vets.html | Edit owner › link Veterinarians; Find owners › link Veterinarians; Owner details › link Veterinarians; Owners › link Veterinarians | http GET /vets.html | VetController.showVetList\(\) | — | ok (heuristic) → Veterinarians (heuristic) |
| POST /owners/1/edit | Edit owner › button Update Owner | http POST /owners/1/edit | OwnerController.processUpdateOwnerForm\(int, boolean\) (heuristic) | — | unspecified (heuristic) → Edit owner (heuristic), Owner details (heuristic) |
| script confirmDelete | Owner details › button Delete Owner | — | a script in the browser (its body is not analyzed) | — | next state not known |

## UI › petclinic-app 1.0.0 › templates/vets

[templates-vets-a9104878b484.mmd](diagrams/templates-vets-a9104878b484.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Veterinarians" as s0
  state "«screen»<br/>Find owners<br/>#9888; 1<br/>in templates/owners" as s1
  state "«screen»<br/>Welcome<br/>in templates" as s2
  s0 --> s0 : Veterinarians #183; ok
  s0 --> s1 : Find owners #183; ok
  s0 --> s2 : Home #183; ok
```

Screens and areas are states, the interactions offered on them transitions.

### Screen Veterinarians

templates/vets/vetList.html · page

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html

### Interactions

| Interaction | Offered at | Requests | Served by | Carries | Outcomes |
|---|---|---|---|---|---|
| GET / | Veterinarians › link Home | http GET / | WelcomeController.welcome\(\) | — | ok (heuristic) → Welcome (heuristic) |
| GET /owners/find | Veterinarians › link Find owners | http GET /owners/find | OwnerController.initFindForm\(\) | — | ok (heuristic) → Find owners (heuristic) |
| GET /vets.html | Veterinarians › link Veterinarians | http GET /vets.html | VetController.showVetList\(\) | — | ok (heuristic) → Veterinarians (heuristic) |
