## UI › petclinic-app 1.0.0 › templates

[templates-cd4cb93f2b03.mmd](diagrams/templates-cd4cb93f2b03.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Welcome" as s0
  state "«screen»<br/>Find owners<br/>in templates/owners" as s1
  state "«screen»<br/>Veterinarians<br/>in templates/vets" as s2
  s0 --> s0 : Home
  s0 --> s1 : Find owners
  s0 --> s2 : Veterinarians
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

| Interaction | Offered at | Requests | Served by | Outcomes |
|---|---|---|---|---|
| GET / | Welcome › link Home | http GET / | WelcomeController.welcome\(\) | unspecified (heuristic) → Welcome (heuristic) |
| GET /owners/find | Welcome › link Find owners | http GET /owners/find | OwnerController.initFindForm\(\) | unspecified (heuristic) → Find owners (heuristic) |
| GET /vets.html | Welcome › link Veterinarians | http GET /vets.html | VetController.showVetList\(\) | unspecified (heuristic) → Veterinarians (heuristic) |

## UI › petclinic-app 1.0.0 › templates/owners

[templates-owners-0dea8ff22160.mmd](diagrams/templates-owners-0dea8ff22160.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Edit owner" as s0
  state "«screen»<br/>Find owners" as s1
  state "«screen»<br/>Owner details<br/>#9888; 2" as s2
  state "«screen»<br/>Owners" as s3
  state "«screen»<br/>Veterinarians<br/>in templates/vets" as s4
  state "«screen»<br/>Welcome<br/>in templates" as s5
  s0 --> s0 : Update Owner
  s0 --> s1 : Find owners
  s0 --> s2 : Cancel
  s0 --> s4 : Veterinarians
  s0 --> s5 : Home
  s1 --> s1 : Find Owner
  s1 --> s1 : Find owners
  s1 --> s2 : Add Owner
  s1 --> s3 : Find Owner
  s1 --> s4 : Veterinarians
  s1 --> s5 : Home
  s2 --> s0 : Edit Owner
  s2 --> s1 : Find owners
  s2 --> s4 : Veterinarians
  s2 --> s5 : Home
  s3 --> s1 : Find owners
  s3 --> s2 : George Franklin
  s3 --> s4 : Veterinarians
  s3 --> s5 : Home
```

Screens and areas are states, the interactions offered on them transitions; 1 interaction has no known next state and no transition.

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

### Screen Find owners

templates/owners/findOwners.html · page

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html
- form search-owner-form
  - field lastName “Last name”
  - button Find Owner → GET /owners
- link Add Owner → GET /owners/new

### Screen Owner details ⚠

templates/owners/ownerDetails.html · page · ⚠ 2 diagnostics

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html
- link Edit Owner → GET /owners/1/edit
- link Add New Pet → GET /owners/1/pets/new
- button Print

Diagnostics:

- ⚠ unserved\_request: GET /owners/1/pets/new at BOOT-INF/classes/templates/owners/ownerDetails.html:16:1 (ui)
- ⚠ script\_not\_analyzed: onclick at BOOT-INF/classes/templates/owners/ownerDetails.html:17:32 (html)

### Screen Owners

templates/owners/ownersList.html · page

Structure:

- navigation 1
  - link Home → GET /
  - link Find owners → GET /owners/find
  - link Veterinarians → GET /vets.html
- link George Franklin → GET /owners/1

### Interactions

| Interaction | Offered at | Requests | Served by | Outcomes |
|---|---|---|---|---|
| GET / | Edit owner › link Home; Find owners › link Home; Owner details › link Home; Owners › link Home | http GET / | WelcomeController.welcome\(\) | unspecified (heuristic) → Welcome (heuristic) |
| GET /owners | Find owners › button Find Owner | http GET /owners | OwnerController.processFindForm\(String\) | unspecified (heuristic) → Find owners (heuristic), Owners (heuristic) |
| GET /owners/1 | Edit owner › link Cancel; Owners › link George Franklin | http GET /owners/1 | OwnerController.showOwner\(int\) (heuristic) | unspecified (heuristic) → Owner details (heuristic) |
| GET /owners/1/edit | Owner details › link Edit Owner | http GET /owners/1/edit | OwnerController.initUpdateOwnerForm\(int\) (heuristic) | unspecified (heuristic) → Edit owner (heuristic) |
| GET /owners/1/pets/new | Owner details › link Add New Pet | http GET /owners/1/pets/new | not served by code of the map | next state not known |
| GET /owners/find | Edit owner › link Find owners; Find owners › link Find owners; Owner details › link Find owners; Owners › link Find owners | http GET /owners/find | OwnerController.initFindForm\(\) | unspecified (heuristic) → Find owners (heuristic) |
| GET /owners/new | Find owners › link Add Owner | http GET /owners/new | OwnerController.showOwner\(int\) (heuristic) | unspecified (heuristic) → Owner details (heuristic) |
| GET /vets.html | Edit owner › link Veterinarians; Find owners › link Veterinarians; Owner details › link Veterinarians; Owners › link Veterinarians | http GET /vets.html | VetController.showVetList\(\) | unspecified (heuristic) → Veterinarians (heuristic) |
| POST /owners/1/edit | Edit owner › button Update Owner | http POST /owners/1/edit | OwnerController.processUpdateOwnerForm\(int, boolean\) (heuristic) | unspecified (heuristic) → Edit owner (heuristic) |

## UI › petclinic-app 1.0.0 › templates/vets

[templates-vets-a9104878b484.mmd](diagrams/templates-vets-a9104878b484.mmd)

```mermaid
stateDiagram-v2
  state "«screen»<br/>Veterinarians" as s0
  state "«screen»<br/>Find owners<br/>in templates/owners" as s1
  state "«screen»<br/>Welcome<br/>in templates" as s2
  s0 --> s0 : Veterinarians
  s0 --> s1 : Find owners
  s0 --> s2 : Home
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

| Interaction | Offered at | Requests | Served by | Outcomes |
|---|---|---|---|---|
| GET / | Veterinarians › link Home | http GET / | WelcomeController.welcome\(\) | unspecified (heuristic) → Welcome (heuristic) |
| GET /owners/find | Veterinarians › link Find owners | http GET /owners/find | OwnerController.initFindForm\(\) | unspecified (heuristic) → Find owners (heuristic) |
| GET /vets.html | Veterinarians › link Veterinarians | http GET /vets.html | VetController.showVetList\(\) | unspecified (heuristic) → Veterinarians (heuristic) |
