<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Web map output (`sdm_webmap`)

Output `webmap`: renders the map as a static web page that works offline,
opened straight from disk. No server and no network access are needed. The
page has two views.

## UML view (default)

The map as nested UML diagrams (built by [`sdm_uml`](../../libs/uml)): a
component diagram of the artifact, a package diagram of its code, a class
diagram per package, down to the members of each class.

The component diagram shows the artifact's interfaces in UML notation: the
HTTP API and the gRPC API it provides as balls on the left border, the database and the
configuration it requires as sockets on the right, each with its name and
count. A click on one selects the area inside the component that lists its
content. Each level of structure (component, part, bean) has ports of its
own, a square on its border with a stem and a ball or socket, sized to
that level, and the levels open one after the other as you zoom in: first
a line from the component's port to the border of the part that uses it;
then the part's own ball or socket and its beans as boxes, with a line
from the part's port to each bean behind it; then the whole of the bean's
own level at once: its own port, a line inside it to the contracts the
interface lists (such as the request a gRPC method takes and the
response it gives back), the contracts beside it and its methods, wired
to those contracts. Only the flow inside a method waits for more zoom.
Parts are as wide and as high as their content, and each line from or to
a port starts and ends at the edge of the port's square. Beside each
port lies the box of its interface (its card) once the component's text
is readable, with a dotted line from the port's name to it: the
configuration as a list of its keys, the database as a class diagram of
its tables with their columns, types and primary keys.

- **Zoom** goes from one diagram into the next; the more you zoom in, the
  more details become readable. Small boxes show their name as a label,
  which gives way to the box's own text once that is readable.
- **Views** of the map (see the spec's
  [configuration](../../spec/docs/configuration.md#views)) are chosen in
  the toolbar when there is more than one: for a Spring application
  `code`, the classes as they are, and `spring`, where each bean stands in
  place of its class, framed by its stereotype (Web, gRPC, Services,
  Persistence, Setup, Components), with the links of its class drawn
  between the beans. Each view has its own layout. A bean's details name
  the class it represents in the other view, and the class names its bean;
  a click jumps there.
- **Select** with a click whatever is shown, at every zoom level: a box,
  a member (anywhere on its row), a port, a behaviour, or a node, step or
  message of its activity or sequence (see below). The details panel
  shows where it sits, its details and its links in and out; links to
  what is on screen are drawn as lines. A click only selects; a double
  click goes there: it zooms to a box or member, follows a call, or zooms
  into a step. Following a link or a search result flies to that element.
- **Large package diagrams:** more than 40 packages are laid out as a
  nearly square grid by dependency layer and draw no edges, which would be
  unreadable at that number. Selecting a package draws arrows to the
  packages it uses and that use it, and lists both in the details panel.
- **Mermaid:** a selected diagram shows its Mermaid text, to copy into other
  documents.
- **Behaviours:** in the `spring` view a bean shows its state (its
  properties from plain getters and setters, shaded green) and a box for
  each of its behaviours: the methods that offer its entries (endpoints,
  jobs, …) and its public operations, one below the other, from seven on
  inside one box "Behaviour (n)". Beside the bean lie two regions: left
  "Triggers", what starts its behaviours, right "Uses & effects",
  everything else they use or bring about: what they read, need, write,
  send or call. A served operation that carries messages (such as a gRPC
  method) shows as its request with its fields and, right below, its
  response, whose line runs back to it from the behaviour. Each contract
  is there once, drawn by its shape (a table as a cylinder, a channel as
  a pipe, a call as a box with a ball, …) and coloured by its category
  (data, control, configuration), with its technology, the number of
  behaviours that use it, and a line to a port of each: solid for what
  starts a behaviour, dashed for data and effects, dotted for what lies
  only deeper in its flow ("deeper"). A behaviour with more than six
  contracts on one side, or more than its height holds ports for, takes
  them in through one port: their lines meet on a bus beside it, which
  leads into the port with their number. Behaviours that use the same
  contracts lie next to each other, and each contract as near them as
  room allows. Selecting a behaviour leaves its own contracts and lines
  strong and fades the others; a click on a contract selects it, a double
  click goes there. Zooming into a behaviour shows its activity (below) or
  its sequence diagram: the toolbar's "behaviours show" switches all boxes,
  the dot at the top right of a box this box alone, and the link keeps
  both (`behaviours=sequence`, `switched=<box>:<element>,…`). The
  sequence diagram is drawn in the page from the calls of the map: the
  bean and the beans it calls as lifelines; a call of another bean's
  method, or of one of the bean's own behaviours, as a `ref` frame with
  that method's flow drawn small inside, to zoom into; the bean's private
  helpers followed into; getters and setters as marks of the state they
  read (◇) or write (◆), on the lifeline of their bean, or of the bean
  itself for objects that are no beans. Branches and loops are not shown.
  A flow longer than 22 steps goes on in sections side by side, and stops
  after 200 steps. The java level of a bean shows its classes instead.
- **Same data:** if the map has estimates of the `similarity` inferencer,
  a class, table or protobuf message that they name gets two more levels
  beside its own (`fields`), named in its header and chosen there or, for
  all such boxes, in the toolbar ("fields boxes show"): `similar ≈`
  ("compare all") draws a table with a column for the structure and for up
  to two others that hold the same data, proven ones first, then estimated
  ones by value (`~ 0.83` in the column head and at each field pair), and
  a row per field; `family` draws the matrix of its family, a column per
  structure and a row per meaning (`–` where a structure has none). Both
  are drawn in the box's own rectangle, smaller, like the java level of a
  bean: zoom in to read them. The panel of such a structure lists "Same
  data, proven" and "Similar, estimated".
- **Preview cards:** such a box shows the edges of cards behind its right
  side. Selected, the cards lie beside it, one per level, the shown one
  marked: `fields` (the number of fields), `similar ≈` (the partners,
  proven ones and estimated ones with `~ 0.83`, at most four) and the
  family with its value, its size and its findings (a meaning that a
  structure lacks, or a field whose type differs in kind from the others',
  such as `total: double in OrderPlaced` where the others have a decimal
  type). A click on a card shows its level; Esc or a click beside the box
  deselects it. Where the box fills the screen, the cards lie over its
  right side.
- **Activities:** the activity of a behaviour is the control flow of its
  method (of an entry: of the method that serves it), as the JAR analyzer
  reads it from bytecode, drawn as a UML activity diagram inside a frame
  with the method's parameters on its left border and its result on its
  right one. A call of another bean or of a behaviour of the bean is an
  action with the rake symbol; a click on it selects the method it calls,
  and a double click flies to that method's behaviour box (or to the
  method), and the browser's Back button returns. A click on any other
  node, or beside the nodes, selects the method of the activity; on a
  lambda or on a step that calls a helper, the lambda or the helper. In a
  sequence diagram, a click on a lifeline's head selects its bean, on a
  message or `ref` frame the method called. The node clicked is marked. Calls of
  the bean's helpers, of classes that are no beans, of libraries and of
  the JDK are folded into "internal" steps, one for each chain of them
  without a branch, which name what they call and the beans and resources
  that the helpers reach. Fields of an instance that a step reads stand
  left of it, those it writes right of it (also through getters and
  setters); reading an injected bean only names whom a call goes to and is
  left out. Decisions show their condition, or "computed" with the source
  line where the condition is computed; protected regions have dashed
  outlines and a zigzag edge down to their handler, which stands below
  them, named by the exceptions it catches; loops return in lanes
  right of the whole. The page lays each activity out once, in layers, and
  keeps the layout; the same activity has the same layout in every
  browser. A lambda is an action of its own. Calls that only prepare a
  message with its generated builder (`newBuilder()`, setters, `build()`
  of a gRPC message that the map knows as a data type) make such a step
  "Prepare <message>", in blue, with the message as its output (or its
  builder, if no call builds it); in a sequence they are one step
  "Prepare <message>" on the caller's lifeline.
- **Zooming into calls:** once a node of an activity is large enough on
  screen, its text becomes a small tag at its top and the node shows,
  small, what it calls: an action the activity of the other bean's
  method, a lambda the activity of its body, an internal step its calls
  one below the other, each name broken into lines that fit, where each helper, and each method of a class
  that is no bean, shows its activity again; such code that calls a bean
  again shows that call as an action. So on as deep as the calls go,
  without a limit: once what a node holds fills the screen, the camera
  works in its units, and the link (`in=`) and the Back button keep where
  it is. A call of another bean's method that is no behaviour (such as a
  package-private or protected one) opens too: its activity is in that
  bean's file. A call where the application leaves itself by a contract
  (it `requests` an operation, `publishes` to a channel, `writes` or
  `reads` a dataset) opens nothing further, unless the method also calls
  further code of the application; a recursive call shows "↻".
- **Dispatched calls:** a call of an interface method, or of one that
  other methods override, is a decision with a branch per implementation
  in the map, named by its class. A lambda or method reference that
  implements the method is a branch too; a lambda's branch is named by
  its class and the line of its code (`[ImportController λ:60]`) and
  opens like any lambda. Which lambda reaches the call at run time the map
  cannot tell, so every lambda of the interface in the map is a branch.
- **Where the map ends:** a call of the application's own code that the
  map cannot follow is hatched and says why in red, after "⊣": `not in
  the map` (the method is not in the map, for example because a library
  type declares it), `no code in the map` (an abstract or native method)
  or `not followed` (the map has the code but no activity for it here).
  So does a lambda whose body does not open, and the branch of a
  dispatched call that nothing implements (`⊣ no implementation in the
  map`). A node is hatched only when the map ends at all of its calls,
  and then it opens nothing: hatched means there is nothing further to
  zoom into. A step with some calls that end the map and others that open
  is drawn as usual, says how many calls end the map, and hatches those
  calls when it opens. A click on such a call says the same in the panel, under "End
  of the map". Calls of libraries and the JDK end the map as expected and
  are not marked.
- **Data structures:** where a data structure is passed, zooming in
  shows it as one flat class diagram: the message, or the method's
  parameters and result as a box «parameters», on top, and below it
  every class it reaches, once, with its fields, associations (role and
  multiplicity next to the arrow head), enum constants and
  generalizations. A class that refers back up has a dashed edge right of
  the diagram, marked `↻`. At most 60 classes are shown, with a note on
  how many more there are. In a sequence diagram the class diagram of a
  called method stands in a frame "Data structure of …" under the
  message and in a `ref` frame under its name; in an activity, in the
  envelope of a gRPC message. Text still too small to read is a grey
  bar.
- **Data flow:** a table, topic, call or message drawn in an activity is
  picked as a whole with a click, and so is a class in a data structure;
  a double click flies to its own box. The details panel then shows who
  produces it and who consumes it: for a table who writes and reads it,
  for a topic who publishes to and consumes it, for a call who calls and
  serves it, for a message who sends and receives it (a response the
  other way round). Each is listed with the entry it is reached from (an
  endpoint, a gRPC method, a job, a listener) and the chain of calls from
  the entry's method down to it, every name a link; "no entry in the
  map" where no entry reaches it. The search goes at most 12 calls up and
  stops after 50 entries. A class lists the messages and methods whose
  data structure it is used in. These come from a file of the element's
  own (`uml/e/<number>.js`), loaded when it is selected, which also holds
  the element, so that the panel shows it even where its diagram is not
  loaded.
- **Parameters and results:** a click on a parameter or the result on
  the frame of an activity shows that value, not every use of its type:
  the method it belongs to, the entry it comes from or goes to (a path
  variable of the same name, marked "by name", the request, or the
  response body), and for a type that is a class of the map, the class
  and the data structures it is used in. Built-in types (primitives,
  `String`, dates, collections …) have no list of uses.
- **Effects outside the application:** what a call takes from outside
  (a table it reads) stands left of its node, what it gives out (a table
  it writes, a message, a request) right of it, in the shape of its
  kind: a table a standing cylinder, other datasets a stack of records, a
  topic, queue or channel a lying cylinder, an HTTP operation a box with
  a port, a file a sheet, a folder (with the patterns of its files) a
  folder. A gRPC call also shows the messages it carries
  as envelopes: the request it sends right of it, the response it takes
  left of it. A method that serves a gRPC method has them on the frame of
  its activity the other way round: the request coming in on the left,
  the response going out on the right. A method started by files
  arriving in a folder (a file trigger) has that folder with the
  patterns of its files on the left of its frame, as an accept event
  action. An envelope whose message the
  map knows field by field (a gRPC message) holds its data structure
  below its name (see above). Each kind has a solid colour of
  its own: data petrol, messages amber, calls green, channels violet. A
  call's own effects are filled in that colour; the effects of what it
  calls further in, down to where the application leaves itself, are a
  lighter tint, dashed, and say "deeper". A method's own
  code with effects that no call accounts for (such as a repository
  method it inherits) shows them on the borders of its activity.

Large maps stay fast: the build computes the layout once; the page starts
with the outer boxes only and loads each inner diagram from its own file
when it is zoomed into. A box shows its inner diagram as soon as it is
large enough on screen to make out the boxes inside, long before their text
is readable, with a grey placeholder while the file loads. The page keeps
at most 200 diagrams in memory, dropping those used longest ago, and draws
only boxes and edges in view plus a margin around it. While you pan and
zoom, the browser only moves and scales the picture it has already drawn;
the SVG is rebuilt when the view leaves the margin, the zoom has changed by
more than 1.6 times, or the view comes to rest. When you close in on a few
boxes, their inner diagrams load ahead of time; over many boxes at once,
such as a long row of packages, only the diagrams actually drawn load.

## Tile view

The map like a geographic map (a squarified treemap of the containment
tree, drawn with Leaflet), from the artifact over its areas and packages
down to classes and methods. Its files load only when you switch to it.

Both layouts are computed during the build with integer coordinates, so
every element stays in the same place from build to build.

## Files

| Path | Content |
|---|---|
| `index.html` | The page |
| `uml/map.js` | Start of the UML view (of the first view of the map): the outer boxes, the views and the sources |
| `uml/d/<id>.js` | One inner diagram each, loaded when zoomed into |
| `uml/f/<id>.js` | The activities of the behaviours of one bean and of the helpers they reach, loaded when one of them is drawn |
| `uml/c/<id>.js` | The activities of the methods of one class that is no bean and that the behaviours reach, loaded when one of them is drawn |
| `uml/search.js` | The search index, loaded on first search; also names the ends of links |
| `uml/v/<view>/` | `map.js`, `d/`, `f/` and `search.js` of each further view, loaded when it is chosen |
| `data.js` | The data of the tile view |
| `assets/uml-lod.js`, `assets/uml-draw.js`, `assets/uml.js`, `assets/map.js`, `assets/map.css` | The page's scripts and style: what shows at which zoom, the pieces it is drawn of, the UML view, the tile view |
| `assets/leaflet/` | [Leaflet](https://leafletjs.com) 1.9.4 with its license |

Data files are scripts rather than JSON, because browsers do not let pages
opened from disk fetch files. Only attributes meant for display reach the
page.

## Tests

Besides the ExUnit tests, [`test/browser/`](test/browser/) opens built maps
in Chromium and Firefox with [Playwright](https://playwright.dev) and checks
how they render: no script errors, text inside its boxes, boxes apart from
each other, inner diagrams inside their parents, every zoom level crisp at
rest; hostile
names stay text; long names show in full, broken into lines; behaviours of beans lie in their bean with their flows
inside them, one below the other and in sections where there are many,
with the contracts they use beside the bean; activities
show their nodes apart from each other, with the same layout in every
browser (`test/browser/golden/activity-layouts.json`, updated with
`SDM_UPDATE_GOLDEN=1`), jump from an action and back, and switch to the
sequence in the link; a map of
20,000 classes stays under fixed limits of loaded
diagrams and drawn SVG elements. Playwright is a test tool only and never
part of SDM. To run the tests locally:

```sh
SDM_BROWSER_FIXTURES=/tmp/maps mix test --only browser_fixtures   # builds the test maps
cd test/browser
npm ci --ignore-scripts && npx playwright install chromium firefox
SDM_BROWSER_MAPS=/tmp/maps npx playwright test
```

`SDM_BROWSER_SCREENSHOTS` sets where screenshots go (default
`test/browser/test-results/screenshots`), `SDM_CHROMIUM` a Chromium
binary to use instead of Playwright's own, `SDM_BROWSER_ENGINES` the
browsers to run in (default `chromium,firefox`), and `SDM_BROWSER_WORKERS`
how many tests run side by side (default half the CPU cores; CI uses 4,
one per core).

## Third-party code

`priv/vendor/leaflet/` holds Leaflet 1.9.4 (BSD-2-Clause, © 2010-2023
Volodymyr Agafonkin, © 2010-2011 CloudMade), unchanged, from the npm package
`leaflet-1.9.4.tgz` (sha1 `23fae724e282fa25745aff82ca4d394748db7d8d`):
`dist/leaflet.js`, `dist/leaflet.css`, `LICENSE` and the layer control
images.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt) for this package; Leaflet keeps
its BSD-2-Clause license.
