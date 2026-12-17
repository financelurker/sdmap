// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
//
// The UML view of the Software Documentation Map web page.
//
// The layout comes from the build (uml/map.js and one uml/d/<box>.js per
// diagram); this script only draws it. A box holds the diagram of its
// contents at 1/scale of its size. Zooming in reveals one level after the
// other: a diagram's file is loaded when its box is large enough on screen,
// its boxes show once they are large enough to make out (Fit shows the
// component diagram alone), its edges once lines can be told apart, its
// text once it is readable, and diagrams that have long been out of
// sight are dropped again (at most MAX_DIAGRAMS are kept).
// Only boxes in view and larger than a few pixels are drawn.
//
// The page also switches to the tile view, loading Leaflet, data.js and
// map.js the first time.
(function () {
  "use strict";

  var SVG = "http://www.w3.org/2000/svg";
  var MAX_DIAGRAMS = 200;
  var MAX_LOADING = 6;
  var MAX_BOXES = 4000;
  var MIN_BOX_PX = 2;
  // The cards of a data structure with estimates: the offset of each edge
  // behind its box, and the font, line, padding, gap and longest line of
  // the cards beside a selected box, in pixels and characters.
  var CARD_EDGE_PX = 4;
  var CARD_FONT_PX = 12;
  var CARD_LINE_PX = 16;
  var CARD_PAD_PX = 8;
  var CARD_GAP_PX = 10;
  var CARD_MAX_CHARS = 40;
  // Nothing fades: whatever shows is drawn at full opacity, so that every
  // zoom level at which the camera rests is crisp. A box's text shows from
  // TEXT_PX (font size on screen) on. Until TEXT_FULL_PX its name also
  // shows as a small label of fixed size, which covers the header below:
  // a name once readable stays readable when zooming in further.
  var TEXT_PX = 5.5;
  var TEXT_FULL_PX = 8;
  // Below TEXT_PX, from BAR_PX on, each line of text is a grey bar of its
  // width: the box shows how much it holds before it can be read.
  var BAR_PX = 1.5;
  // A line that has just appeared is a hairline until the zoom has grown
  // by HAIRLINE_SPAN over the level at which it appeared.
  var HAIRLINE_SPAN = 1.5;
  // An inner diagram loads once its text would be this large on screen
  // (in pixels), which is shortly before its boxes are large enough to show.
  var LOAD_PX = 0.2;
  // A loaded inner diagram shows once its typical box (the median width)
  // is CHILD_PX wide on screen: smaller boxes are only grey noise and cost
  // drawing time. The diagram of the component itself (its areas with
  // names and counts) always shows.
  var CHILD_PX = 12;
  // Diagrams inside the component's areas show only from this zoom factor
  // over Fit on, so that Fit shows the component diagram alone.
  var FIT_ZOOM = 1.5;
  // The secondary ports of a component (an interface used by parts in
  // several rows has a port at each) and their delegations show from the
  // zoom at which the diagrams inside the component's areas show
  // (FIT_ZOOM), and so do all delegations and the ports of the parts they
  // end at: at Fit no line runs from a port into the component. They are
  // hairlines until the zoom has grown by HAIRLINE_SPAN over FIT_ZOOM. The
  // interfaces' own boxes show beside their ports once the text of the
  // component's diagram is readable (TEXT_PX).
  // Each level of structure takes its turn (component, part, bean): while
  // the delegations are hairlines, they run on to the border of their
  // part, which has no port yet and shows no beans; from then on the part
  // has its own ports and shows its beans as boxes, with a line from its
  // port to each bean behind it. A bean shows the whole of its own level
  // at once, once its text is BEAN_PORT_PX large: its ports, the lines
  // from them, the contracts beside it and its behaviours, wired to the
  // contracts. Only the next level, the flow inside a behaviour, waits for
  // more zoom (FLOW_PX).
  var BEAN_PORT_PX = 8;
  // A box whose inner diagram is loading is shaded once its inner area is
  // this wide on screen.
  var PENDING_PX = 160;
  // Edges show once the typical box of their diagram is this wide, and an
  // edge only if it is at least EDGE_MIN_PX long on screen.
  var EDGE_CHILD_PX = 60;
  var EDGE_MIN_PX = 12;
  // Boxes narrower than this on screen are drawn as plain outlines.
  var OUTLINE_PX = 40;
  // Boxes more than this many times as large as the drawn area are cut to it.
  // Deep inside a large component the frames of the outer boxes are about a
  // thousand times as large as the drawn area; left whole, they stalled the
  // browser's paint for seconds.
  var HUGE_BOX = 200;
  var LABEL_PX = 11;
  // The header of a box whose inner diagram shows is left out once its
  // font is this large on screen; the inner diagram's text has taken over.
  var HEADER_GONE_PX = 100;
  var RENDER_MS = 60;
  var MAX_HITS = 30;
  var MAX_EDGES = 1500;
  // Each redraw covers this much more than the screen on every side, so
  // panning and small zoom steps only move what is drawn already; the
  // inner diagrams of boxes in that margin load ahead of time.
  var OVERSCAN = 0.5;
  // A redraw is due once the zoom has changed by this factor since the
  // last one, or the screen has left the drawn area.
  var LOD_STEP = 1.6;
  // After the last move, one redraw at the exact zoom.
  var IDLE_MS = 150;
  // Whether the camera at rest is the SVG's viewBox (see camera): only in
  // Firefox, recognized by a property that only it supports.
  var VIEWBOX_AT_REST = !!(window.CSS && CSS.supports && CSS.supports("-moz-appearance", "none"));
  // Inner diagrams start loading a little before they are drawn, while at
  // most this share of MAX_DIAGRAMS is in memory.
  var PREFETCH_SHARE_OF_THRESHOLD = 0.4;
  var PREFETCH_SHARE = 0.75;
  // Prefetching only pays when the camera closes in on a few boxes. When
  // more boxes than this are near, as over many packages at once, none is
  // prefetched and diagrams load once they are drawn.
  var PREFETCH_MAX_NEAR = 12;
  // Between the names of the levels of a box, in its line of them (as the
  // layout writes it).
  var LEVEL_SEPARATOR = " | ";

  var data = null;
  var metrics = null;
  var diagrams = {};
  var diagramCount = 0;
  var loading = {};
  var loadingCount = 0;
  var queue = [];
  var failed = {};
  var frame = 0;
  // What a selection shows, kept while it is selected even if the diagram
  // it came from is dropped.
  var kept = { element: null, name: null, mermaid: null, crumbs: [] };
  // The view shown and the folder of its files; switching views loads the
  // other view's map.js and starts over.
  var base = "uml/";
  var started = false;
  // After a switch, what to do once the view's map has arrived.
  var afterSwitch = null;
  var searchIndex = null;
  var selected = null;
  // The node of a behaviour (a node of an activity, a step, a message of a
  // sequence) that the selection was picked on, by its path, or null.
  var picked = null;
  // The level shown in boxes that have lower levels. By default a box
  // shows the level chosen for all boxes of its own level (levelDefault,
  // by the name of that level, such as spring: the name of the level to
  // show; none means the box's own). A box can be switched on its own
  // (levelChoice, by box file: 0 for its own level, n for its n-th lower
  // one; levelOwner, by box file: the name of its own level); choosing a
  // level for all boxes of a kind drops those single choices. Single
  // choices hold while the view is shown.
  var levelDefault = {};
  var levelChoice = {};
  var levelOwner = {};
  var positions = {};
  var drawnBoxes = 0;
  // The selected box with cards (see drawCards), found while drawing.
  var cardsAt = null;
  var drawnEdges = 0;
  // The boxes (by file) that are interfaces shown as cards beside the
  // ports of their component, outside its frame.
  var cardBoxes = {};
  var wanted = [];
  var near = [];
  // The zoom of Fit, for the current size of the screen.
  var fitZoom = 1;
  var drawn = null;
  var dirty = true;
  var idleTimer = null;

  var svg, viewport, overlay, panel, status;
  // The layer of activities drawn inside nodes (see "Zooming into calls"):
  // its own SVG over the map, in screen units.
  var deepSvg, deep;
  // The current redraw (see el): its number, whether it runs, and the
  // elements it made or kept.
  var gen = 0;
  var redrawing = false;
  var made = [];
  var cam = { x: 0, y: 0, k: 1 };
  var pending = false;
  // performance.now() counts from the page's start: a 0 here made a
  // diagram that arrived in the first IDLE_MS look like it came during a
  // move, and refresh() then left it undrawn until the camera moved.
  var lastMove = -Infinity;
  var moving = false;
  var lastRender = 0;

  // Data scripts call these.
  window.SDM_UML = {
    map: function (d) { data = d; flowFiles = null; elementFlows = {}; if (started) switched(); else start(); },
    diagram: function (h, d) { if (loading[h]) received(h, d); },
    search: function (index) { searchIndex = index; searchLoaded(); },
    flows: function (h, d, t) { receivedStructures(t); receivedActivities(h, d); },
    structure: function (h, d) { receivedStructure(h, d); },
    element: function (n, d) { receivedFlow(n, d); },
    // For tests: the class diagram of a data structure by its key.
    structureOf: function (k) { return structures[k] || null; },
    // For tests: the selected element and the node it was picked on.
    selection: function () {
      return selected ? { h: selected.h, element: has(selected.element) ? selected.element : null, member: has(selected.member) ? selected.member : null, node: picked } : null;
    },
    stats: function () {
      // redraw: a redraw is still due, after the last move (idleTimer)
      // or for what has arrived (pending).
      return { diagrams: diagramCount, loading: loadingCount, activities: Object.keys(activityLoading).length + Object.keys(structureLoading).length + Object.keys(flowLoading).length, queued: queue.length, flying: flying, redraw: idleTimer !== null || pending, boxes: drawnBoxes, edges: drawnEdges, frame: frame, camera: cam };
    },
    flyTo: function (path, member, done) { flyTo(path, member, done); },
    // The path of the room the camera is in (see enterRoom), or null.
    room: function () { return room ? room.path : null; },
    switchView: function (name, done) { switchView(name, done); },
    view: function () { return data.view; },
    level: function (h, n) {
      var b = boxOf(h);
      if (b && has(n)) { setLevel(b, n); render(true); }
      return b ? levelIndex(b) : (levelChoice[h] || 0);
    },
    levelAll: function (own, name) { setLevelDefault(own, name); },
    zoomTo: function (x, y, k) { cam.x = x; cam.y = y; cam.k = k; render(true); },
    loadSearch: function () { loadSearch(); },
    searchIndex: function () { return searchIndex; },
    place: function (n) { return place(n); },
    flowMode: function (mode) { if (mode) setFlowMode(mode); return flowMode; },
    // The loaded bean files and their activities, for tests.
    activityFiles: function () {
      var out = {};
      Object.keys(activities).forEach(function (h) { out[h] = Object.keys(activities[h]).sort(); });
      return out;
    },
    // The layout of an activity of a loaded bean file, rounded, for tests.
    activityLayout: function (h, m) {
      var a = activities[h] && activities[h][m];
      return a ? JSON.parse(JSON.stringify(activityLayout(a), function (k, v) { return typeof v === "number" ? Math.round(v * 100) / 100 : v; })) : null;
    }
  };

  // Makes an element. Inside a redraw (see draw), an element under the
  // camera is the one the last redraw made at the same place, if there is
  // one: same parent, same tag and the same key (by default its number
  // among the elements of that tag in the parent). Only the attributes that
  // changed are set again, and it is put in order. Rebuilding the whole SVG
  // for every redraw made the browser lay out and paint all its text again,
  // which was most of a redraw's time deep inside a diagram, and left much
  // garbage to collect.
  function el(name, attrs, parent, key) {
    if (!redrawing || !parent || !parent.__live) {
      var e = document.createElementNS(SVG, name);
      for (var a in attrs) if (attrs[a] !== null && attrs[a] !== undefined) e.setAttribute(a, attrs[a]);
      if (parent) parent.appendChild(e);
      return e;
    }
    if (parent.__tgen !== gen) {
      parent.__tgen = gen;
      parent.__last = null;
      parent.__seqs = {};
      var old = new Map();
      for (var c = parent.firstChild; c; c = c.nextSibling) if (c.__key !== undefined) old.set(c.__key, c);
      parent.__old = old;
    }
    if (key === undefined) key = parent.__seqs[name] = (parent.__seqs[name] || 0) + 1;
    var k = name + ":" + key;
    var node = parent.__old.get(k);
    if (node) parent.__old.delete(k);
    else {
      node = document.createElementNS(SVG, name);
      node.__key = k;
      node.__live = true;
      node.__attrs = {};
    }
    node.__gen = gen;
    // What a click on it acts on is set anew by whoever draws it: a node
    // can be reused for another part (a group of ports as the group of a
    // box's text), and a click must not act on what it was before.
    node.__pick = node.__line = node.__box = node.__port = node.__outline = node.__level = node.__flowSwitch = null;
    made.push(node);
    setAttrs(node, attrs);
    var next = parent.__last ? parent.__last.nextSibling : parent.firstChild;
    if (next !== node) parent.insertBefore(node, next);
    parent.__last = node;
    return node;
  }

  // Sets the attributes of an element that the last redraw may have made,
  // touching only those that changed.
  function setAttrs(node, attrs) {
    var before = node.__attrs, now = {};
    for (var a in attrs) {
      var v = attrs[a];
      if (v === null || v === undefined) continue;
      v = String(v);
      now[a] = v;
      if (before[a] !== v) node.setAttribute(a, v);
    }
    for (var b in before) if (!(b in now)) node.removeAttribute(b);
    node.__attrs = now;
  }

  // Sets the text of an element, unless it has it already. Text replaces
  // the element's children, so it is set before any child (a title).
  function setText(node, text) {
    if (node.__text === text) return;
    node.textContent = text;
    node.__text = text;
  }

  // Removes what the last redraw made and this one did not make again.
  function sweep() {
    made.forEach(function (node) {
      var c = node.firstChild;
      while (c) {
        var next = c.nextSibling;
        if (c.__key !== undefined && c.__gen !== gen) node.removeChild(c);
        c = next;
      }
    });
  }

  function has(v) { return v !== null && v !== undefined; }

  function escapeHtml(s) {
    return String(s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  // ---- Start ----

  function start() {
    metrics = data.metrics;
    svg = document.getElementById("uml");
    panel = document.getElementById("uml-panel");
    status = document.getElementById("uml-status");
    defs();
    svg.setAttribute("preserveAspectRatio", "xMinYMin meet");
    viewport = el("g", { "class": "camera", "font-size": metrics.font_size }, svg);
    viewport.__live = true;
    overlay = el("g", { "class": "overlay" }, svg);
    deepSvg = document.createElementNS(SVG, "svg");
    deepSvg.id = "uml-deep";
    deepSvg.setAttribute("aria-hidden", "true");
    deepSvg.style.display = "none";
    svg.parentNode.insertBefore(deepSvg, svg.nextSibling);
    deep = el("g", { "class": "deep", "font-size": metrics.font_size }, deepSvg);
    deep.__live = true;


    document.getElementById("title").textContent = data.name;
    document.getElementById("sources").textContent = "Sources: " + data.sources.map(function (s) {
      return s.id + " (" + s.type + ", " + s.mode + ", snapshot " + s.snapshot.slice(0, 12) + ")";
    }).join("; ");

    started = true;
    viewControl();
    interaction();
    searchControl();
    viewSwitch();
    window.addEventListener("resize", function () { stage = null; render(true); });
    window.addEventListener("popstate", function (e) { readHash(e.state && e.state.cam ? (e.state.rooms && e.state.rooms.length ? { cam: e.state.cam, rooms: e.state.rooms } : e.state.cam) : null); });
    var flowSelect = document.getElementById("uml-flow-mode");
    if (flowSelect) flowSelect.addEventListener("change", function () { setFlowMode(flowSelect.value); });
    flowModeControl();
    fit();
    readHash();
  }

  // Element, box and Mermaid data live in the start file and in the loaded
  // diagrams only, so dropping a diagram frees them. Lookups go through the
  // at most MAX_DIAGRAMS loaded diagrams.
  function elementOf(n) {
    if (data.elements[n]) return data.elements[n];
    for (var h in diagrams) if (diagrams[h].data.elements[n]) return diagrams[h].data.elements[n];
    return null;
  }

  function boxOf(h) {
    var found = null;
    data.roots.forEach(function (b) { if (b.h === h) found = b; });
    for (var d in diagrams) {
      if (found) break;
      diagrams[d].data.boxes.forEach(function (b) { if (b.h === h) found = b; });
    }
    return found;
  }

  function mermaidOf(h) {
    if (diagrams[h] && diagrams[h].data.mermaid) return diagrams[h].data.mermaid;
    if (data.mermaid[h]) return data.mermaid[h];
    for (var d in diagrams) if (diagrams[d].data.children_mermaid[h]) return diagrams[d].data.children_mermaid[h];
    return null;
  }

  // Fills in what the selection shows from data loaded since it was made.
  function keep() {
    if (!selected) return false;
    var changed = false;
    if (!kept.element && has(selected.element)) {
      var f = elementFlows[selected.element];
      kept.element = elementOf(selected.element) || (f ? f.element : null);
      changed = changed || !!kept.element;
    }
    if (!kept.name) { var b = boxOf(selected.h); if (b) { kept.name = nameOf(b); changed = true; } }
    if (!kept.mermaid && !has(selected.member)) { kept.mermaid = mermaidOf(selected.h); changed = changed || !!kept.mermaid; }
    return changed;
  }

  function nameOf(box) {
    var name = null;
    box.lines.forEach(function (l) {
      if (l[4] === "name" || l[4] === "abstract_name") name = l[5] || l[3];
    });
    return name || "";
  }

  function defs() {
    var d = el("defs", {}, svg);
    // Hollow triangle (generalization, realization), open arrow
    // (dependency), circle with a cross (nesting, at the outer class).
    var tri = el("marker", { id: "m-triangle", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 12, markerHeight: 12, orient: "auto-start-reverse", markerUnits: "userSpaceOnUse" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-hollow" }, tri);
    var arrow = el("marker", { id: "m-arrow", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 12, markerHeight: 12, orient: "auto-start-reverse", markerUnits: "userSpaceOnUse" }, d);
    el("path", { d: "M0,0 L12,6 L0,12", "class": "marker-open" }, arrow);
    // Filled arrows of a delegation from a port and of an event between
    // parts of a component.
    var deleg = el("marker", { id: "m-delegation", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 12, markerHeight: 12, orient: "auto", markerUnits: "userSpaceOnUse" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-delegation" }, deleg);
    // The arrow of a line from a part's port to a contract beside one of
    // its beans: at the contract, or back at the port (auto-start-reverse).
    var feed = el("marker", { id: "m-feed", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 24, markerHeight: 24, orient: "auto-start-reverse", markerUnits: "userSpaceOnUse" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-delegation" }, feed);
    var event = el("marker", { id: "m-event", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 12, markerHeight: 12, orient: "auto", markerUnits: "userSpaceOnUse" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-event" }, event);
    // Arrow of a selected box's edges, sized by the stroke.
    var rel = el("marker", { id: "m-rel", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 6, markerHeight: 6, orient: "auto", markerUnits: "strokeWidth" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-rel" }, rel);
    // Arrows of the lines between a bean and the regions beside it, one
    // per category.
    ["data", "control", "configuration"].forEach(function (cat) {
      var m = el("marker", { id: "m-region-" + cat, viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 10, markerHeight: 10, orient: "auto", markerUnits: "userSpaceOnUse" }, d);
      el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-region cat-" + cat }, m);
    });
    // Arrow of a call in a flow.
    var flow = el("marker", { id: "m-flow", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 12, markerHeight: 12, orient: "auto", markerUnits: "userSpaceOnUse" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-flow" }, flow);
    // Arrow of data flow in an activity.
    var dataFlow = el("marker", { id: "m-data", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 10, markerHeight: 10, orient: "auto", markerUnits: "userSpaceOnUse" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-data" }, dataFlow);
    // Arrow of an effect outside the application.
    var ext = el("marker", { id: "m-ext", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 10, markerHeight: 10, orient: "auto", markerUnits: "userSpaceOnUse" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-ext" }, ext);
    // Hatching of a call where the map ends (see "Where the map ends").
    var hatch = el("pattern", { id: "p-ends", width: 8, height: 8, patternUnits: "userSpaceOnUse", patternTransform: "rotate(45)" }, d);
    el("rect", { width: 8, height: 8, "class": "hatch-ground" }, hatch);
    el("line", { x1: 0, y1: 0, x2: 0, y2: 8, "class": "hatch-line" }, hatch);
    var nest = el("marker", { id: "m-nest", viewBox: "0 0 14 14", refX: 14, refY: 7, markerWidth: 14, markerHeight: 14, orient: "auto", markerUnits: "userSpaceOnUse" }, d);
    el("circle", { cx: 7, cy: 7, r: 6, "class": "marker-hollow" }, nest);
    el("path", { d: "M1,7 H13 M7,1 V13", "class": "marker-open" }, nest);
  }

  // ---- Camera ----

  // The size of the stage, measured again only after a resize: measuring
  // right after a redraw would make the browser lay out the new picture
  // at once, in the middle of a wheel or pointer event.
  var stage = null;

  function size() {
    if (!stage) {
      var r = svg.parentNode.getBoundingClientRect();
      stage = { w: Math.max(r.width, 1), h: Math.max(r.height, 1), left: r.left, top: r.top };
    }
    return stage;
  }

  function fitRect(x, y, w, h, pad) {
    var s = size();
    var k = Math.min((s.w - 2 * pad) / w, (s.h - 2 * pad) / h);
    return { k: k, x: x + w / 2 - s.w / 2 / k, y: y + h / 2 - s.h / 2 / k };
  }

  function fit() {
    toMap();
    var c = fitRect(0, 0, Math.max(data.world[0], 1), Math.max(data.world[1], 1), 24);
    cam = c;
    render(true);
  }

  function zoomAt(sx, sy, factor) {
    land();
    var k = Math.min(Math.max(cam.k * factor, 1e-4), MAP_MAX_K);
    var wx = cam.x + sx / cam.k;
    var wy = cam.y + sy / cam.k;
    cam = { k: k, x: wx - sx / k, y: wy - sy / k };
    render(false);
  }

  // The running flight; a new flight, a drag or a wheel zoom ends it, and
  // an ended flight does not call back.
  var flight = 0;
  var flying = false;

  function land() { flight++; flying = false; }

  function animateTo(target, done) { animate(target, done); }

  function animate(target, done) {
    toMap();
    var id = ++flight;
    flying = true;
    var from = { x: cam.x, y: cam.y, k: cam.k };
    var s = size();
    var t0 = performance.now();
    var duration = 600;
    var fromCenter = { x: from.x + s.w / 2 / from.k, y: from.y + s.h / 2 / from.k };
    var toCenter = { x: target.x + s.w / 2 / target.k, y: target.y + s.h / 2 / target.k };
    function step(now) {
      if (id !== flight) return;
      var t = Math.min((now - t0) / duration, 1);
      var e = t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2;
      var k = Math.exp(Math.log(from.k) + (Math.log(target.k) - Math.log(from.k)) * e);
      var cx = fromCenter.x + (toCenter.x - fromCenter.x) * e;
      var cy = fromCenter.y + (toCenter.y - fromCenter.y) * e;
      // The flight runs in the map's units, but a redraw between two
      // frames may have entered a room again.
      toMap();
      cam = { k: k, x: cx - s.w / 2 / k, y: cy - s.h / 2 / k };
      render(t === 1);
      if (t < 1) { requestAnimationFrame(step); return; }
      flying = false;
      if (done) done();
    }
    requestAnimationFrame(step);
  }

  // ---- Rendering ----

  // Between redraws the browser only moves and scales the picture it has
  // already rasterized (a CSS transform on the SVG element, which it
  // composites without painting again); a redraw then sets the camera in
  // the SVG itself (see camera).
  function render(now) {
    if (now) { draw(); return; }
    lastMove = performance.now();
    // While the camera moves, the picture is not hit-tested: the browser
    // would look through all of it for every wheel and pointer event.
    if (!moving) { moving = true; svg.classList.add("moving"); }
    follow();
    clearTimeout(idleTimer);
    // The camera rests once this fires (every move restarts it), so it ends
    // the moving state itself: Firefox can fire it a little before IDLE_MS
    // by performance.now(), and draw() alone would then keep the picture
    // moving, and not hit-tested, until the next move.
    idleTimer = setTimeout(function () {
      idleTimer = null;
      if (moving) { moving = false; svg.classList.remove("moving"); }
      draw();
    }, IDLE_MS);
    // Diagrams that arrived while the camera moves wait for the redraw
    // after the last move.
    if (covered()) return;
    if (pending) return;
    pending = true;
    var wait = Math.max(0, RENDER_MS - (performance.now() - lastRender));
    setTimeout(function () { pending = false; draw(); }, wait);
  }

  // Draws what has arrived: at once (at most every RENDER_MS) while the
  // camera rests, otherwise with the redraw after the last move.
  function refresh() {
    if (!dirty || pending || performance.now() - lastMove < IDLE_MS) return;
    pending = true;
    var wait = Math.max(0, RENDER_MS - (performance.now() - lastRender));
    setTimeout(function () { pending = false; if (dirty) draw(); }, wait);
  }

  // Draws everything in view. A box at level scale s (world units per
  // box unit) at world offset (ox, oy) has its rect at ox + x * s, ...
  function follow() {
    if (!drawn) return;
    var r = cam.k / drawn.k;
    var tx = (drawn.cx - cam.x) * cam.k, ty = (drawn.cy - cam.y) * cam.k;
    var t = "translate(" + tx + "px," + ty + "px) scale(" + r + ")";
    svg.style.transform = t;
    // The layer of inner activities moves along only while it shows.
    if (deep.firstChild) deepSvg.style.transform = t;
  }

  // Whether the last redraw still serves the camera.
  function covered() {
    if (!drawn) return false;
    var s = size();
    var w = s.w / cam.k, h = s.h / cam.k, r = cam.k / drawn.k;
    return r < LOD_STEP && r > 1 / LOD_STEP && cam.x >= drawn.x && cam.y >= drawn.y &&
      cam.x + w <= drawn.x + drawn.w && cam.y + h <= drawn.y + drawn.h;
  }

  // Sets the camera of a redraw: a transform of the drawing, which the
  // browser applies cheaply. In Firefox, once the camera rests, it is the
  // SVG's viewBox instead: Firefox kept a transformed drawing as a scaled
  // bitmap even at rest, which looked blurred, and lays it out anew at the
  // current zoom for a viewBox. Chromium paints a transformed drawing
  // crisply, and a viewBox, even only at rest, made it lay out the whole
  // drawing again and miss frames, so it keeps the transform.
  function camera(w, h) {
    if (moving || !VIEWBOX_AT_REST) {
      var t = "scale(" + cam.k + ") translate(" + (-cam.x) + "," + (-cam.y) + ")";
      svg.removeAttribute("viewBox");
      viewport.setAttribute("transform", t);
      overlay.setAttribute("transform", t);
    } else {
      viewport.removeAttribute("transform");
      overlay.removeAttribute("transform");
      svg.setAttribute("viewBox", cam.x + " " + cam.y + " " + w + " " + h);
    }
    svg.style.transform = "";
    if (deepSvg.style.transform) deepSvg.style.transform = "";
    svg.classList.toggle("deep-only", room !== null);
  }

  function draw() {
    lastRender = performance.now();
    if (moving && lastRender - lastMove >= IDLE_MS) { moving = false; svg.classList.remove("moving"); }
    frame++;
    dirty = false;
    // Loads that nothing waits for are wanted again only if this frame
    // still needs them.
    queue = queue.filter(function (h) { return waiting[h]; });
    gen++;
    redrawing = true;
    made = [viewport, deep];
    leaveRooms();
    entering = null;
    nodeRects = {};
    positions = {};
    drawnBoxes = 0;
    cardsAt = null;
    drawnEdges = 0;
    flowNodes = 0;
    var s = size();
    var w = s.w / cam.k, h = s.h / cam.k;
    var view = { x: cam.x - w * OVERSCAN, y: cam.y - h * OVERSCAN, w: w * (1 + 2 * OVERSCAN), h: h * (1 + 2 * OVERSCAN) };
    drawn = { x: view.x, y: view.y, w: view.w, h: view.h, k: cam.k, cx: cam.x, cy: cam.y };
    camera(w, h);
    near = [];
    fitZoom = fitRect(0, 0, Math.max(data.world[0], 1), Math.max(data.world[1], 1), 24).k;
    if (room) drawTarget(room.target, [0, 0, room.w, room.h], { h: room.target.h, chain: room.target.chain, path: room.path, unit: 1, at: { x: 0, y: 0 }, view: view });
    else data.roots.forEach(function (b) { drawBox(b, 0, 0, 1, viewport, view, []); });
    // Over all boxes, nested ones too.
    linePorts.splice(0).forEach(function (draw) { draw(); });
    redrawing = false;
    sweep();
    // An empty layer is not laid out or painted at all.
    var none = deep.firstChild ? "" : "none";
    if (deepSvg.style.display !== none) deepSvg.style.display = none;
    // Into an opened node that fills the screen: draw again in its units.
    if (entering && !restoring) { enterRoom(entering); draw(); return; }
    made = [];
    if (near.length <= PREFETCH_MAX_NEAR) near.forEach(prefetch);
    // Loads start after the frame, so that making room for them cannot drop
    // a diagram that this frame still draws.
    evict();
    var wants = wanted;
    wanted = [];
    // Middle of the screen first: over a grid of packages, the ones looked
    // at fill in before those at the edge.
    var mx = cam.x + w / 2, my = cam.y + h / 2;
    var away = function (h) {
      var p = positions[h];
      return p ? Math.pow(p.x + p.w / 2 - mx, 2) + Math.pow(p.y + p.h / 2 - my, 2) : Infinity;
    };
    wants.sort(function (a, b) { return away(a) - away(b); });
    wants.forEach(load);
    drawSelection();
    status.hidden = loadingCount === 0;
    status.textContent = loadingCount ? "Loading " + loadingCount + " diagram" + (loadingCount > 1 ? "s" : "") + "…" : "";
  }

  function drawBox(b, ox, oy, s, parent, view, path, inComponent) {
    var r = b.rect;
    var wx = ox + r[0] * s, wy = oy + r[1] * s, ww = r[2] * s, wh = r[3] * s;
    var px = ww * cam.k;
    if (px < MIN_BOX_PX || r[3] * s * cam.k < MIN_BOX_PX) return;
    // The ports of a component lie left and right of its box.
    var ext = portExtent(b);
    if (wx - ext[0] * s > view.x + view.w || wy > view.y + view.h || wx + ww + ext[1] * s < view.x || wy + wh < view.y) return;
    if (drawnBoxes >= MAX_BOXES) return;
    drawnBoxes++;

    var here = path.concat([b.h]);
    // A lower level keeps the box's frame and header and shows its own
    // inner diagram, which has a file of its own, below the box's.
    var level = levelOf(b);
    var lines = level ? b.lines.slice(0, level.head) : b.lines;
    var inner = level ? level.inner : b.inner;
    var ih = level ? level.h : b.h;
    var innerPath = level ? here.concat([level.h]) : here;
    // No transform on the box: each transformed element is a node of its
    // own for the browser's compositing, which made redraws with hundreds
    // of boxes slow. Its parts are placed at the box's offset instead.
    var g = el("g", { "class": "box kind-" + b.kind + (cardBoxes[b.h] ? " card" : ""), "data-h": b.h }, parent, b.h);
    var isSelected = selected && selected.h === b.h && !has(selected.member);
    // A box much larger than the drawn area is cut to it: deep inside a
    // diagram, the frames of the outer boxes are millions of pixels wide,
    // and the browser's compositor spent seconds on such huge shapes.
    var lv = [(view.x - ox) / s, (view.y - oy) / s, (view.x + view.w - ox) / s, (view.y + view.h - oy) / s];
    // Only boxes far larger than the drawn area are cut: cutting all that
    // reach beyond it made the browser's layer work (Layerize) three times
    // slower at ordinary zoom levels.
    var huge = r[2] > HUGE_BOX * (lv[2] - lv[0]) || r[3] > HUGE_BOX * (lv[3] - lv[1]);
    var pad = huge ? (lv[2] - lv[0]) * 0.02 : Infinity;
    var fx = Math.max(r[0], lv[0] - pad), fy = Math.max(r[1], lv[1] - pad);
    // A huge box that lies beside the drawn area keeps an empty frame.
    var fx2 = Math.max(fx, Math.min(r[0] + r[2], lv[2] + pad)), fy2 = Math.max(fy, Math.min(r[1] + r[3], lv[3] + pad));
    var clipped = fx > r[0] || fy > r[1] || fx2 < r[0] + r[2] || fy2 < r[1] + r[3];
    // A bean with regions beside it (see drawRegions) holds them in its
    // frame, with its ports on the frame's sides.
    // A box with cards shows their edges behind its right side at rest;
    // selected, the cards lie beside it (see drawCards).
    if (b.cards && !clipped) {
      var edge = CARD_EDGE_PX / (s * cam.k);
      for (var c = Math.min(b.cards.length - 1, 2); c >= 1; c--) {
        el("rect", { x: r[0] + c * edge, y: r[1] + c * edge, width: r[2], height: r[3], "class": "card-edge" }, g, "edge" + c);
      }
    }
    if (isSelected && b.cards) cardsAt = { box: b, x: wx + ww, y: wy };
    el("rect", {
      x: fx, y: fy, width: Math.max(0, fx2 - fx), height: fy2 - fy,
      "class": (isSelected ? "frame selected" : "frame") + (clipped ? " clipped" : ""),
      "data-rect": clipped ? r.join(",") : null
    }, g);
    if (!level && b.state && r[1] + b.state[0] < fy2 && r[1] + b.state[0] + b.state[1] > fy) {
      el("rect", { x: fx, y: Math.max(fy, r[1] + b.state[0]), width: fx2 - fx, height: Math.min(fy2, r[1] + b.state[0] + b.state[1]) - Math.max(fy, r[1] + b.state[0]), "class": "state" }, g);
    }
    (level ? [] : b.separators).forEach(function (y) {
      if (r[1] + y >= fy && r[1] + y <= fy2) el("line", { x1: fx, y1: r[1] + y, x2: fx2, y2: r[1] + y, "class": "separator" }, g);
    });
    g.__box = { box: b, path: here };
    positions[b.h] = { x: wx, y: wy, w: ww, h: wh };
    if (has(b.element) && !positions["e:" + b.element]) positions["e:" + b.element] = positions[b.h];

    // Text shows once it is readable; the header of a box whose inner
    // diagram is shown goes again once it is huge.
    var fontPx = metrics.font_size * s * cam.k;
    var textShown = fontPx >= TEXT_PX && !(inner && fontPx >= HEADER_GONE_PX);
    if (textShown) {
      var t = el("g", { "class": "text" }, g);
      lines.forEach(function (l, n) { drawLine(l, n, t, b, here, wx, wy, s, view); });
    } else if (fontPx >= BAR_PX && fontPx < TEXT_PX) {
      drawBars(b, lines, g);
    }
    // The small name label goes only once the text is large enough to
    // read, so there is no zoom level without a readable name. For a
    // while both show; the label's background covers the header below it.
    if (!level && b.behaviours && fontPx >= BEAN_PORT_PX) drawBehaviours(b, g, wx, wy, s, view, here);
    if (!level && b.regions && fontPx >= BEAN_PORT_PX) drawRegions(b, g, s, fontPx >= TEXT_PX);
    // A bean's lines from its ports to its contracts, in its own units.
    if (!b.inner && b.feeds && fontPx >= BEAN_PORT_PX) {
      drawFeeds(b, el("g", { transform: "translate(" + r[0] + "," + r[1] + ")", "class": "bean-feeds" }, g, "bean-feeds"), false, false, squareHalf(b));
    }
    if (fontPx < TEXT_FULL_PX) tinyLabel(b, g, s, textShown);
    var secondary = cam.k / fitZoom >= FIT_ZOOM;
    // The cards of a component's interfaces show with the text of its
    // inner diagram (see drawBox), and so do the lines to them.
    if (b.ports) drawPorts(b, g, here, fontPx >= TEXT_PX, secondary, fontPx >= BEAN_PORT_PX, !!(inner && fontPx / inner[4] >= TEXT_PX));

    if (inner) {
      var i = inner;
      var innerS = s / i[4];
      var innerPx = metrics.font_size * innerS * cam.k;
      if (innerPx < LOAD_PX && path.length > 0) {
        if (innerPx >= LOAD_PX * PREFETCH_SHARE_OF_THRESHOLD) near.push(ih);
        return;
      }
      var d = diagrams[ih];
      if (!d) {
        // Shows that something is on its way, in a box large enough to
        // see it.
        if (i[2] * innerS * cam.k >= PENDING_PX) {
          var px0 = Math.max(r[0] + i[0], lv[0] - pad), py0 = Math.max(r[1] + i[1], lv[1] - pad);
          var px1 = Math.min(r[0] + i[0] + i[2] / i[4], lv[2] + pad), py1 = Math.min(r[1] + i[1] + i[3] / i[4], lv[3] + pad);
          if (px1 > px0 && py1 > py0) el("rect", { x: px0, y: py0, width: px1 - px0, height: py1 - py0, "class": "pending" }, g);
        }
        wanted.push(ih);
        return;
      }
      d.used = frame;
      var childPx = typicalWidth(d) * innerS * cam.k;
      // A part of a component shows its content once the parts that use
      // its interfaces have their own ports; until then it shows only its
      // name.
      var part = inComponent || !!(b.ports && b.ports.length && b.ports[0].inner && !b.ports[0].bean);
      var from = part ? FIT_ZOOM * HAIRLINE_SPAN : FIT_ZOOM;
      if (path.length > 0 && (childPx < CHILD_PX || cam.k / fitZoom < from)) return;
      var ig = el("g", { transform: "translate(" + (r[0] + i[0]) + "," + (r[1] + i[1]) + ") scale(" + (1 / i[4]) + ")", "class": "inner" }, g);
      var ox2 = wx + i[0] * s, oy2 = wy + i[1] * s;
      // The component's own diagram always shows its lines.
      // A component's ports lie on its border; a part's (inner) where
      // delegations end.
      var comp = !!(b.ports && !b.ports[0].inner);
      if (childPx >= EDGE_CHILD_PX || comp) {
        var thin = comp ? cam.k / fitZoom < FIT_ZOOM * HAIRLINE_SPAN : childPx < EDGE_CHILD_PX * HAIRLINE_SPAN;
        var meets = comp && thin ? partBorders(d.data.boxes) : null;
        var geo = partPortGeo(d.data.boxes);
        d.data.paths.forEach(function (p, n) {
          var delegation = p[2] === "delegation";
          // PROTOTYPE: the events between two parts are one line until
          // the lines of each event lie far enough apart to tell them
          // apart (a track of EVENT_SPLIT_PX), then a line each.
          var trackPx = metrics.line_height * 1.46 * innerS * cam.k;
          var level = !secondary ? 0 : trackPx < EVENT_SPLIT_PX ? 0 : trackPx < 2 * EVENT_SPLIT_PX ? 1 : 2;
          if (p[7]) {
            // A corridor splits only once its lines lie SPLIT_GAP_PX apart.
            var own = level, gapPx = innerS * cam.k;
            if (p[9] && own >= 2 && p[9][1] * gapPx < SPLIT_GAP_PX) own = 1;
            if (p[9] && own >= 1 && p[9][0] * gapPx < SPLIT_GAP_PX) own = 0;
            if (own < p[7][0] || own > p[7][1]) return;
            p.level = own;
            // Ports show exactly when the parts' other ports do (see drawPorts).
            p.portsShown = secondary && !(cam.k / fitZoom < FIT_ZOOM * HAIRLINE_SPAN);
            p.portGeo = geo;
          }
          else if ((p[6] === 1 || delegation) && !secondary) return;
          p.thin = thin && (delegation || !comp);
          // While the parts have no ports, a delegation runs on to the
          // part's border.
          if (delegation && meets) p = toBorder(p, meets);
          // A delegation ends, and starts, at the edge of the square of the
          // component's port, as a part's lines do at their ports.
          if (delegation && comp) p = withPoints(p, toSquareEdges(p[4], portSquares(b, i)));
          if (drawnEdges < MAX_EDGES && pathShown(p, ox2, oy2, innerS, view)) { drawnEdges++; drawPath(p, n, ig, innerPx >= TEXT_PX, ox2, oy2, innerS, view); }
        });
      }
      // A part's lines from its ports to the contracts of its beans: thin
      // until the names of the beans can be read.
      if (b.feeds && secondary) drawFeeds(b, ig, innerPx < TEXT_PX, innerPx >= BEAN_PORT_PX, squareHalf(b) * i[4]);
      // Boxes too small for any text are only outlines, one path for each
      // kind of box instead of an element group each: hundreds of small
      // groups made every redraw slow to lay out and paint.
      var outlines = {};
      // The boxes of a component's interfaces lie beside its ports, as
      // cards, until their text is readable.
      var cards = {};
      if (comp) b.ports.forEach(function (p) { if (p.card) { cards[p.h] = true; cardBoxes[p.h] = true; } });
      d.data.boxes.forEach(function (c) {
        if (cards[c.h] && innerPx < TEXT_PX) return;
        if (c.rect[2] * innerS * cam.k < OUTLINE_PX) outlineBox(c, ox2, oy2, innerS, view, innerPath, outlines);
        else drawBox(c, ox2, oy2, innerS, ig, view, innerPath, comp);
      });
      Object.keys(outlines).sort().forEach(function (kind) {
        var og = el("g", { "class": "outlines kind-" + kind }, ig, kind);
        var o = outlines[kind];
        var path = el("path", { d: o.d.join(""), "class": "frame" }, og);
        path.__outline = o;
        o.selected.forEach(function (r) { el("rect", { x: r[0], y: r[1], width: r[2], height: r[3], "class": "frame selected" }, og); });
      });
    }
  }

  // The lines from the inner ports of a part to the contracts beside its
  // beans, in the units of its inner diagram (see drawBox), under the
  // beans: the arrow at the contract for what comes in through a provided
  // port, back at the port for a response and for what a required port
  // takes out.
  // A part's line ends at the bean's ball or socket (f[4]) once the bean's
  // ports show (`glyphs`), else at the bean's border.
  // Half the side of the squares of a box's ports, in the box's units.
  function squareHalf(b) {
    var p = (b.ports || []).find(function (p) { return p.bean || p.inner; });
    return p ? p.circle[2] / 2 : 0;
  }

  // A line starts at the edge of its port's square, `inset` (half its
  // side) from where the port meets the border, so that an arrow there
  // ends at the square (see toSquareEdges).
  function drawFeeds(b, g, thin, glyphs, inset) {
    var fg = el("g", { "class": "feeds" + (thin ? " hairline" : "") }, g, "feeds");
    b.feeds.forEach(function (f, n) {
      // PROTOTYPE: a line from the end of an event line between parts
      // shows once the beans can be read; until then the line ends at the
      // part's port.
      if (thin && f[5] === 1) return;
      var pts = f[3].slice();
      if (glyphs && f[4]) { pts[pts.length - 2] = f[4][0]; pts[pts.length - 1] = f[4][1]; }
      if (inset) pts = toSquareEdges(pts, [[pts[0], pts[1], inset]]);
      var d = "M" + pts[0] + "," + pts[1];
      for (var i = 2; i < pts.length; i += 2) d += "L" + pts[i] + "," + pts[i + 1];
      var into = f[0] === "provided" && !f[1];
      el("path", {
        d: d,
        "class": "feed kind-" + f[0] + (f[1] ? " back" : ""),
        "marker-end": !thin && into ? "url(#m-feed)" : null,
        "marker-start": !thin && !into ? "url(#m-feed)" : null
      }, fg, "f" + n);
    });
  }

  // The lines of a box's text as grey bars, one path for the box.
  function drawBars(b, lines, g) {
    var r = b.rect, f = metrics.font_size, d = [];
    lines.forEach(function (l) {
      if (l[4] === "levels" || !(l[2] > 0)) return;
      d.push("M" + (r[0] + l[0]) + "," + (r[1] + l[1] - 0.7 * f) + "h" + l[2] + "v" + 0.5 * f + "h" + (-l[2]) + "z");
    });
    if (d.length) el("path", { d: d.join(""), "class": "bars" }, g, "bars");
  }

  // Adds a box to the outlines of its kind, with the same checks as drawBox.
  function outlineBox(c, ox, oy, s, view, path, outlines) {
    var r = c.rect;
    var wx = ox + r[0] * s, wy = oy + r[1] * s, ww = r[2] * s, wh = r[3] * s;
    if (ww * cam.k < MIN_BOX_PX || wh * cam.k < MIN_BOX_PX) return;
    if (wx > view.x + view.w || wy > view.y + view.h || wx + ww < view.x || wy + wh < view.y) return;
    if (drawnBoxes >= MAX_BOXES) return;
    drawnBoxes++;
    positions[c.h] = { x: wx, y: wy, w: ww, h: wh };
    if (has(c.element) && !positions["e:" + c.element]) positions["e:" + c.element] = positions[c.h];
    var o = outlines[c.kind] = outlines[c.kind] || { d: [], boxes: [], selected: [], path: path };
    o.d.push("M" + r[0] + "," + r[1] + "h" + r[2] + "v" + r[3] + "h" + (-r[2]) + "z");
    o.boxes.push(c);
    if (selected && selected.h === c.h && !has(selected.member)) o.selected.push(r);
  }

  // The level a box shows: 0 for its own, n for its n-th lower one.
  function levelIndex(b) {
    if (!b.levels) return 0;
    if (has(levelChoice[b.h])) {
      // A choice read from a link does not know the box's kind until the
      // box is seen.
      levelOwner[b.h] = b.level;
      return levelChoice[b.h];
    }
    return defaultIndex(b);
  }

  // The level a box shows when it is not switched on its own.
  function defaultIndex(b) {
    var name = levelDefault[b.level];
    if (!name) return 0;
    for (var k = 0; k < b.levels.length; k++) if (b.levels[k].name === name) return k + 1;
    return 0;
  }

  // The lower level a box shows, or null for its own.
  function levelOf(b) {
    var n = levelIndex(b);
    return n > 0 && n <= b.levels.length ? b.levels[n - 1] : null;
  }

  // Switches one box to a level; the level all its kind shows is no
  // single choice. Returns whether anything changed.
  function setLevel(b, n) {
    if (!b.levels || levelIndex(b) === n) return false;
    if (n === defaultIndex(b)) { delete levelChoice[b.h]; delete levelOwner[b.h]; }
    else { levelChoice[b.h] = n; levelOwner[b.h] = b.level; }
    return true;
  }

  // Shows a level in all boxes whose own level is `own`, and drops their
  // single choices.
  function setLevelDefault(own, name) {
    if (name === own) delete levelDefault[own]; else levelDefault[own] = name;
    Object.keys(levelOwner).forEach(function (h) {
      if (levelOwner[h] === own) { delete levelChoice[h]; delete levelOwner[h]; }
    });
    levelControl();
    if (selected) renderPanel();
    writeHash();
    draw();
  }

  // For each kind of box with levels (by its own level), a choice of the
  // level that all of them show.
  function levelControl() {
    var box = document.getElementById("uml-levels");
    if (!box) return;
    box.innerHTML = "";
    var kinds = Object.keys(data.levels || {}).sort();
    kinds.forEach(function (own) {
      var label = document.createElement("label");
      label.textContent = own + " boxes show ";
      var select = document.createElement("select");
      select.dataset.own = own;
      data.levels[own].forEach(function (name) {
        var option = document.createElement("option");
        option.value = name;
        option.textContent = name;
        select.appendChild(option);
      });
      select.value = levelDefault[own] || own;
      select.addEventListener("change", function () { setLevelDefault(own, select.value); });
      label.appendChild(select);
      box.appendChild(label);
    });
    box.hidden = kinds.length === 0;
  }

  // The lower level of some loaded box that has this file, with its box.
  function levelByFile(h) {
    var found = null;
    function scan(boxes) {
      boxes.forEach(function (b) {
        if (b.levels) b.levels.forEach(function (l, n) { if (l.h === h) found = { box: b, level: l, n: n + 1 }; });
      });
    }
    scan(data.roots);
    for (var d in diagrams) { if (found) break; scan(diagrams[d].data.boxes); }
    return found;
  }

  // The names of the levels of a box, its own first, each to switch to:
  // the names are those of the line, cut where they are separated.
  function drawLevels(l, n, parent, box, wx, wy, s, view) {
    var y = wy + (l[1] - metrics.font_size) * s, h = metrics.line_height * s;
    if (y > view.y + view.h || y + h < view.y) return;
    var shown = levelIndex(box);
    var x = l[0];
    // A box switched on its own is marked by a dot before the names.
    if (has(levelChoice[box.h])) {
      el("circle", { cx: box.rect[0] + x - metrics.char_width * 0.7, cy: box.rect[1] + l[1] - metrics.font_size * 0.35, r: metrics.char_width * 0.3, "class": "level-own" }, parent, n + ".dot");
    }
    l[3].split(LEVEL_SEPARATOR).forEach(function (name, k) {
      // The separator is drawn without its spaces, in the middle of its
      // place: a text of spaces has a box on screen as well, which Firefox
      // finds overlapping the ink of the next name (the hook of a "j").
      if (k > 0) {
        var bar = LEVEL_SEPARATOR.trim();
        var pad = LEVEL_SEPARATOR.indexOf(bar);
        setText(el("text", { x: box.rect[0] + x + pad * metrics.char_width, y: box.rect[1] + l[1], "class": "line levels-separator" }, parent, n + ".s" + k), bar);
        x += LEVEL_SEPARATOR.length * metrics.char_width;
      }
      var t = el("text", {
        x: box.rect[0] + x, y: box.rect[1] + l[1],
        "class": "line levels" + (k === shown ? " shown" : ""),
        "data-level": k
      }, parent, n + "." + k);
      setText(t, name);
      t.__level = { box: box, n: k };
      x += name.length * metrics.char_width;
    });
  }

  // ---- Behaviours ----

  // A bean shows a box for each of its behaviours (the methods that offer
  // its entries and its public operations, see SdmUml.Layout.Box), one
  // below the other, with the contracts they use in regions beside the
  // bean (see drawRegions), and in each box the behaviour's flow as
  // a sequence diagram, made here from the calls of the map. Its lifelines
  // are beans: the caller, the bean itself, then the beans it calls. A
  // call of another bean's method, or of one of the bean's own behaviours,
  // is a "ref" frame with that method's flow drawn small inside; calls of
  // the bean's other methods (its private helpers) are followed into, and
  // calls of classes that are not beans are left to the java level. A
  // plain getter or setter is a mark of the state it reads (◇) or writes
  // (◆). A dispatched call of an extension point (an interface or
  // overridden method) is an alt fragment that names the called method,
  // with a row per method it may reach (a ref, guarded by its class),
  // also of only one. A long flow goes on in sections side by side.
  //
  // A flow is drawn once its area is FLOW_PX wide on screen; its text, as
  // all text, once it is readable.
  var FLOW_PX = 60;
  // A flow is drawn only once a step of it is FLOW_ROW_PX high on screen:
  // a long flow in a small box would be hundreds of lines of a pixel. And
  // a redraw makes at most FLOW_MAX_NODES elements of flows: zoomed into a
  // long flow, each ref frame on screen draws the flow of its method.
  var FLOW_ROW_PX = 8;
  var FLOW_MAX_NODES = 6000;
  var flowNodes = 0;
  var FLOW_SECTION = 22;
  var FLOW_MAX = 200;
  // How deep calls of a bean's own helpers are followed, and refs are
  // drawn inside refs.
  var FLOW_INLINE_DEPTH = 4;
  var FLOW_REF_DEPTH = 3;
  // Columns of a lifeline's name at most, and of a lifeline at least.
  var FLOW_NAME_COLS = 24;
  var FLOW_MIN_COLS = 12;
  // Names of elements from the files loaded, for the flows (by number).
  var knownNames = {};
  var flowCache = {};
  // The calls of methods whose diagram is not loaded, and the methods
  // whose calls are being fetched.
  var callsOf = {};
  var fetching = {};
  var flowVersion = 0;

  function nameFor(n) {
    var e = elementOf(n);
    if (e) return e.name;
    if (has(knownNames[n])) return knownNames[n];
    if (searchIndex && searchIndex.entries[n]) return searchIndex.entries[n][0];
    return null;
  }

  // How a flow names a method: as the code reads it (with parameter
  // names and result, see SdmUml.Signature), where its element is loaded.
  function labelFor(n) {
    var e = elementOf(n);
    return e && e.label ? e.label : nameFor(n);
  }

  // The calls of a method, if they are known yet.
  function callsFor(n) {
    var e = elementOf(n);
    if (e) return e.calls || [];
    if (callsOf.hasOwnProperty(n)) return callsOf[n];
    return null;
  }

  // A text broken into lines of at most `cols` characters, at most `limit`
  // of them (12 by default), the last one cut with "…" if the text is
  // longer. A line ends at the last good break that keeps at least half
  // of it, as in the layout of the boxes (SdmUml.Layout.Text.wrap/3):
  // after ".", "$", "#", "/", "," or a space, or before "(" or a space;
  // then at a camelCase hump or after "_" or "-"; else at the limit.
  function wrap(text, cols, limit) {
    limit = limit || WRAP_LINES;
    if (cols < 2) return [""];
    var lines = [];
    while (text.length > cols && lines.length < limit - 1) {
      var at = breakAt(text, cols);
      var line = text.slice(0, at).replace(/ +$/, "");
      lines.push(line === "" ? text.slice(0, at) : line);
      text = text.slice(at).replace(/^ +/, "");
    }
    if (text !== "" || !lines.length) lines.push(cut(text, cols));
    return lines;
  }

  var WRAP_LINES = 12;

  function breakAt(text, cols) {
    var strong = function (a, b) { return ".$#/, ".indexOf(a) >= 0 || b === "(" || b === " "; };
    var weak = function (a, b) { return a === "_" || a === "-" || (/[a-z0-9]/.test(a) && /[A-Z]/.test(b)); };
    var tries = [[strong, true], [weak, true], [strong, false], [weak, false]];
    for (var k = 0; k < tries.length; k++) {
      for (var i = cols; i >= 1; i--) {
        if (tries[k][1] && 2 * i < cols) break;
        if (tries[k][0](text.charAt(i - 1), text.charAt(i))) return i;
      }
    }
    return cols;
  }

  function cut(text, cols) {
    if (cols < 2) return "";
    return text.length > cols ? text.slice(0, cols - 1) + "…" : text;
  }

  // A text of a flow, cut to `cols`, with the full text as its title if cut.
  function flowText(attrs, parent, text, cols) {
    var t = el("text", attrs, parent);
    var shown = cut(text, cols);
    setText(t, shown);
    if (shown !== text) setText(el("title", {}, t), text);
    return t;
  }

  // The flow of a method of `own` (a bean number), started by the calls in
  // `starts` ([method, class, bean]): its lanes (lifeline numbers, after
  // the caller) and steps. `behaviours` holds the bean's own behaviours.
  function flowModel(starts, own, behaviours) {
    var lanes = [own], steps = [], more = false, complete = true;
    // Each helper is followed into once, and the walk stops once the flow
    // is full: helpers that call each other must not make it exponential.
    var followed = {}, known = {};
    var lane = function (b) { if (lanes.indexOf(b) < 0) lanes.push(b); return b; };
    var full = function () { return steps.length >= FLOW_MAX; };
    var push = function (s) { if (full()) more = true; else steps.push(s); };
    var calls = function (n) { if (!known.hasOwnProperty(n)) known[n] = callsFor(n); return known[n]; };
    function follow(method, depth) {
      var list = calls(method);
      if (list === null) { complete = false; return; }
      for (var i = 0; i < list.length && !more; i++) {
        var c = list[i];
        // A dispatched call of an extension point: an alt fragment, a row
        // that names the called method (and says so if the map has no
        // method it may reach), then a ref per method it may reach, on
        // the lane of its bean (or class), also of only one.
        if (c[0] === "alt") {
          var alts = c[2];
          push({ kind: "alt", to: own, alt: { text: c[1], head: true, none: !alts.length, last: !alts.length } });
          for (var j = 0; j < alts.length && !more; j++) {
            var a = alts[j];
            push({ kind: "ref", to: lane(has(a[2]) ? a[2] : a[1]), method: a[0],
              alt: { guard: a[1], first: j === 0, last: j === alts.length - 1 } });
          }
          continue;
        }
        // Calls that only prepare a message: one step on the caller's lane.
        if (c[0] === "prepare") { push({ kind: "prepare", to: own, text: c[1] }); continue; }
        if (typeof c[0] === "string") {
          if (has(c[3])) push({ kind: c[0], to: lane(c[3]), text: c[1] });
          else push({ kind: c[0], to: own, text: (nameFor(c[2]) || "?") + "." + c[1] });
          continue;
        }
        if (!has(c[2])) continue;
        if (c[2] === own && !behaviours[c[0]]) {
          if (depth < FLOW_INLINE_DEPTH && !followed[c[0]]) { followed[c[0]] = true; follow(c[0], depth + 1); }
          continue;
        }
        push({ kind: "ref", to: lane(c[2]), method: c[0] });
      }
    }
    starts.forEach(function (st) {
      if (more) return;
      push({ kind: "call", to: own, method: st[0] });
      followed[st[0]] = true;
      follow(st[0], 0);
    });
    return { lanes: lanes, steps: steps, more: more, complete: complete };
  }

  // The flow of a behaviour box, cached until more data arrives.
  function behaviourFlow(b, n) {
    var key = b.h + ":" + n;
    var c = flowCache[key];
    if (c && c.version === flowVersion) return c.model;
    var e = elementOf(n);
    if (!e) return null;
    var own = has(b.element) ? b.element : null;
    var mine = {};
    b.behaviours.items.forEach(function (it) { if (has(it[4][6])) mine[it[4][6]] = true; });
    var starts = [[n, e["class"], own]];
    var model = flowModel(starts, own, mine);
    flowCache[key] = { version: flowVersion, model: model };
    return model;
  }

  // How many characters of a name fit in a lifeline's head.
  function headCols(lw) { return Math.floor((lw - 4 * metrics.padding) / metrics.char_width); }

  // Sizes of a flow, in units of the layout's text: lane width, rows,
  // sections and the whole.
  function flowSize(m) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding;
    var cols = FLOW_MIN_COLS;
    m.lanes.forEach(function (l) { cols = Math.max(cols, Math.min(FLOW_NAME_COLS, (nameFor(l) || "").length + 2)); });
    var lw = cols * cw + 2 * p;
    var sections = Math.max(1, Math.ceil(m.steps.length / FLOW_SECTION));
    var rows = Math.min(m.steps.length, FLOW_SECTION) + (m.more ? 1 : 0);
    var title = sections > 1 ? lh : 0;
    // Heads are as high as the longest name needs (see wrap).
    var headLines = 1;
    m.lanes.forEach(function (l) { headLines = Math.max(headLines, wrap(nameFor(l) || "…", headCols(lw)).length); });
    var head = headLines * lh + 2 * p;
    var laneW = (m.lanes.length + 1) * lw;
    var gap = lw / 2;
    // Rows are as high as the longest name of a ref frame needs.
    var refLines = 1;
    m.steps.forEach(function (st) {
      if (st.kind === "ref") refLines = Math.max(refLines, wrap(refLabel(st, m.lanes[0]), refCols(laneW, lw)).length);
    });
    var row = (refLines + 1) * lh;
    return {
      lw: lw, title: title, head: head, row: row, sections: sections, laneW: laneW, gap: gap,
      w: sections * laneW + (sections - 1) * gap,
      h: title + head + lh + Math.max(rows, 1) * row
    };
  }

  // Draws a flow into the area [x, y, w, h] of `parent` (in its units),
  // whose units are `unit` world units, as large as fits but no larger than
  // its own units. `at` maps the parent's units to world units for culling.
  function drawFlow(m, parent, area, unit, at, view, depth, key, owner) {
    var z = flowSize(m);
    var fs = Math.min(area[2] / z.w, area[3] / z.h, 1);
    if (!(fs > 0)) return;
    var x0 = area[0] + (area[2] - z.w * fs) / 2, y0 = area[1];
    var k = unit * fs;
    var px = k * cam.k;
    if (z.row * px < FLOW_ROW_PX || flowNodes >= FLOW_MAX_NODES) return;
    var g = el("g", { transform: "translate(" + x0 + "," + y0 + ") scale(" + fs + ")", "class": "flow" }, parent);
    g.__pick = pickOf(null, owner, null);
    var showText = metrics.font_size * px >= TEXT_PX;
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var wx = at.x + x0 * unit, wy = at.y + y0 * unit;
    var visible = function (ux, uy, uw, uh) {
      var X = wx + ux * k, Y = wy + uy * k;
      return !(X > view.x + view.w || Y > view.y + view.h || X + uw * k < view.x || Y + uh * k < view.y);
    };
    var names = [null].concat(m.lanes);
    var cx = function (i, ox) { return ox + (i + 0.5) * z.lw; };
    var labelOf = function (n) { return nameFor(n) || "…"; };
    for (var s = 0; s < z.sections; s++) {
      var ox = s * (z.laneW + z.gap);
      if (!visible(ox, 0, z.laneW, z.h)) continue;
      var top = z.title;
      if (z.sections > 1 && showText) {
        setText(el("text", { x: ox, y: f, "class": "line flow-section" }, g), "Section " + (s + 1) + "/" + z.sections);
      }
      flowNodes += 3 * names.length;
      names.forEach(function (l, i) {
        var c = cx(i, ox);
        // A head stands for its bean; the caller's for the flow's method.
        var head = pickOf(key + "/h" + s + "." + i, has(l) ? l : owner, has(l) ? "jump" : null);
        el("rect", { x: c - z.lw / 2 + p, y: top, width: z.lw - 2 * p, height: z.head - p, "class": "flow-head" + mark(head) }, g).__pick = head;
        el("line", { x1: c, y1: top + z.head - p, x2: c, y2: z.h, "class": "lifeline" }, g);
        if (showText) {
          var names = wrap(l === null ? "Caller" : labelOf(l), headCols(z.lw));
          names.forEach(function (name, q) {
            flowText({ x: c, y: top + (z.head - p + f * 0.7) / 2 + (q - (names.length - 1) / 2) * lh, "class": "line flow-head-text", "text-anchor": "middle" }, g,
              name, headCols(z.lw)).__pick = head;
          });
        }
      });
      var part = m.steps.slice(s * FLOW_SECTION, (s + 1) * FLOW_SECTION);
      part.forEach(function (st, i) {
        var y = top + z.head + lh + i * z.row;
        if (!visible(ox, y - z.row / 2, z.laneW, z.row) || flowNodes >= FLOW_MAX_NODES) return;
        flowNodes += 3;
        var from = st.kind === "call" ? 0 : 1;
        var to = names.indexOf(st.to);
        var xa = cx(from, ox), xb = cx(to, ox);
        var here = key + "/" + (s * FLOW_SECTION + i);
        if (st.kind === "call") {
          var call = pickOf(here, st.method, "jump");
          // A wide transparent line under the message, so that it is easy
          // to hit.
          el("line", { x1: xa, y1: y, x2: xb, y2: y, "class": "flow-hit" }, g).__pick = call;
          el("line", { x1: xa, y1: y, x2: xb - 2, y2: y, "class": "flow-msg" + mark(call), "marker-end": "url(#m-flow)" }, g).__pick = call;
          if (showText) flowText({ x: (xa + xb) / 2, y: y - p / 2, "class": "line flow-text", "text-anchor": "middle" }, g,
            labelFor(st.method) || "…", Math.floor((xb - xa - 2 * p) / cw)).__pick = call;
          // The data structure the method takes and gives, under the arrow.
          drawStructureFrame(st.method, [xa + p, y + p / 4, xb - xa - 2 * p, z.row / 2 - p / 2], { x: wx, y: wy, k: k }, here + "/s");
        } else if (st.kind === "prepare") {
          var pcols = Math.min(st.text.length + 2, Math.floor((z.lw - 2 * p) / cw));
          var pw = pcols * cw + 2 * p;
          el("rect", { x: xb - pw / 2, y: y - lh / 2, width: pw, height: lh, rx: p, "class": "flow-prepare" }, g);
          if (showText) flowText({ x: xb, y: y + f / 2 - 3, "class": "line flow-prepare-text", "text-anchor": "middle" }, g,
            st.text, pcols);
        } else if (st.kind === "get" || st.kind === "set") {
          var cols = Math.min(st.text.length + 2, Math.floor((z.lw - 2 * p) / cw));
          var w = cols * cw + 2 * p;
          if (to !== from) el("line", { x1: xa, y1: y, x2: xb - w / 2, y2: y, "class": "flow-state-access" }, g);
          el("rect", { x: xb - w / 2, y: y - lh / 2, width: w, height: lh, rx: lh / 2, "class": "flow-state " + st.kind }, g);
          if (showText) flowText({ x: xb, y: y + f / 2 - 3, "class": "line flow-state-text", "text-anchor": "middle" }, g,
            (st.kind === "get" ? "◇ " : "◆ ") + st.text, cols);
        } else {
          if (st.alt) altRow(st, g, ox, y, z, showText, here);
          if (st.kind === "ref") refFrame(st, g, ox, y, z, names, unit * fs, { x: wx, y: wy }, view, depth, showText, here);
        }
      });
      if (m.more && s === z.sections - 1 && showText) {
        setText(el("text", { x: ox + p, y: top + z.head + lh + part.length * z.row, "class": "line flow-more" }, g),
          "… more calls not shown");
      }
    }
  }

  // A row of an alt fragment (a dispatched call, see flowModel): the
  // fragment's frame round all its rows, solid, with a dashed line between
  // two alternatives. Its first row names the called method across the
  // whole width, or says that the map has no method it may reach; each
  // other row has the class of its method as the guard, in the caller's
  // column.
  function altRow(st, g, ox, y, z, showText, key) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var a = st.alt;
    var x = ox + p / 4, w = z.laneW - p / 2, top = y - z.row / 2, bottom = y + z.row / 2 - (a.last ? p / 4 : 0);
    if (a.head) top += p / 4;
    var pick = st.kind === "ref" ? pickOf(key + "a", st.method, "jump") : null;
    var d = "M" + x + "," + top + "V" + bottom + (a.last ? "H" + (x + w) : "M" + (x + w) + "," + bottom) + "V" + top + (a.head ? "H" + x : "");
    var frame = el("path", { d: d, "class": "flow-alt" }, g);
    if (pick) frame.__pick = pick;
    if (!a.head && !a.first) el("line", { x1: x, y1: top, x2: x + w, y2: top, "class": "flow-alt-sep" }, g);
    if (!showText) return;
    if (a.head) {
      flowText({ x: x + p / 2, y: top + f, "class": "line flow-alt-text" }, g, "alt " + a.text, Math.floor((w - p) / cw));
      if (a.none) flowText({ x: x + p / 2, y: top + f + lh, "class": "line flow-alt-guard" }, g, "no implementation in the map", Math.floor((w - p) / cw));
      return;
    }
    flowText({ x: x + p / 2, y: y + f / 2 - 3, "class": "line flow-alt-guard" }, g,
      "[" + (nameFor(a.guard) || "…") + "]", Math.floor((z.lw - 2 * p) / cw)).__pick = pick;
  }

  // The name of a ref frame: the method, after its bean unless that is the
  // flow's own (`own`).
  function refLabel(st, own) {
    return (st.to === own ? "" : (nameFor(st.to) || "…") + ".") + (labelFor(st.method) || "…");
  }

  // How many characters of its name fit in a line of a ref frame: two
  // thirds of the frame beside its tag.
  function refCols(laneW, lw) {
    var cw = metrics.char_width, p = metrics.padding, w = laneW - lw - p;
    return Math.max(0, Math.floor((w - 4 * cw - 2 * p) * 2 / 3 / cw));
  }

  // A call of a method with a flow of its own: a frame across the lanes
  // from the bean to the right end, named "ref" and the method, with that
  // method's flow drawn small in it.
  function refFrame(st, g, ox, y, z, names, unit, at, view, depth, showText, key) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var x = ox + z.lw + p / 2, w = z.laneW - z.lw - p, h = z.row - p, top = y - h / 2;
    var call = pickOf(key, st.method, "jump");
    el("rect", { x: x, y: top, width: w, height: h, "class": "flow-ref" + mark(call) }, g).__pick = call;
    var tag = 4 * cw;
    el("path", { d: "M" + x + "," + top + "h" + tag + "v" + (lh * 0.6) + "l-" + (p / 2) + "," + (p / 2) + "h-" + (tag - p / 2) + "z", "class": "flow-ref-tag" }, g).__pick = call;
    // The name takes up to two thirds of the frame, in as many lines as it
    // needs (see wrap and flowSize); the nested flow the rest.
    var lines = wrap(refLabel(st, names[1]), refCols(z.laneW, z.lw));
    var cols = lines.reduce(function (n, l) { return Math.max(n, l.length); }, 0);
    if (showText) {
      var rt = el("text", { x: x + p / 2, y: top + f * 0.8, "class": "line flow-ref-tag-text" }, g);
      setText(rt, "ref");
      rt.__pick = call;
      lines.forEach(function (l, q) {
        flowText({ x: x + tag + p, y: top + f * 0.8 + q * lh, "class": "line flow-ref-text" }, g, l, cols).__pick = call;
      });
    }
    // The data structure the method takes and gives, under its name.
    var below = top + lines.length * lh + p / 2;
    drawStructureFrame(st.method, [x + tag + p, below, cols * cw, top + h - p / 2 - below], { x: at.x, y: at.y, k: unit }, key + "/s");
    // The nested flow, right of the name.
    var nx = x + tag + p + cols * cw + p, area = [nx, top + 2, x + w - p - nx, h - 4];
    if (depth >= FLOW_REF_DEPTH || area[2] * unit * cam.k < FLOW_PX) return;
    var calls = callsFor(st.method);
    if (calls === null) { fetchFlowCalls(st.method); return; }
    var key = "ref:" + st.to + ":" + st.method, c = flowCache[key];
    var inner = c && c.version === flowVersion ? c.model : flowModel([[st.method, null, st.to]], st.to, {});
    flowCache[key] = { version: flowVersion, model: inner };
    if (!inner.steps.length) return;
    drawFlow(inner, g, area, unit, at, view, depth + 1, key, st.method);
  }

  // The world rect of a bean's behaviour box, and its scale, or null.
  function behaviourRect(found, member) {
    var bs = found.box.behaviours, sc = bs.inner[2];
    for (var i = 0; i < bs.items.length; i++) {
      var it = bs.items[i];
      if (it[4][6] !== member) continue;
      var is = found.s / sc;
      return { x: found.x + bs.inner[0] * found.s + it[0] * is, y: found.y + bs.inner[1] * found.s + it[1] * is, w: it[2] * is, h: it[3] * is, s: is };
    }
    return null;
  }

  // Loads the file that holds a method, for its calls, without moving or
  // switching anything: the search index says where it is.
  function fetchFlowCalls(n) {
    if (fetching[n] || callsFor(n) !== null) return;
    if (!searchIndex) { loadSearch(); return; }
    var path = place(n)[0];
    if (!path || path.length < 2) { callsOf[n] = []; return; }
    fetching[n] = true;
    whenLoaded(path[path.length - 2], function () {
      var e = elementOf(n);
      callsOf[n] = e && e.calls ? e.calls : [];
      delete fetching[n];
      flowVersion++; flowCache = {};
      dirty = true;
      refresh();
    });
  }

  // ---- Regions beside a bean ----

  // Left of a bean what starts its behaviours and what they read or
  // require, right of it their effects: each contract once, drawn by its
  // shape, coloured by its category (data, control, configuration), with
  // the number of behaviours that use it if more than one, and a straight
  // line to a port of each behaviour that uses it. Solid: it starts the
  // behaviour; dashed: data or effect; dotted: only deeper in its flow.
  // With a behaviour of the bean selected, the rest is faint. The
  // contracts, the behaviours and the lines between them show together.
  function drawRegions(b, g, s, textShown) {
    var r = b.rect, bs = b.behaviours, sc = bs.inner[2];
    var p = metrics.padding, lh = metrics.line_height;
    var sel = selected && selected.h === b.h && has(selected.member) ? selected.member : null;
    var users = {};
    if (sel !== null) bs.items.forEach(function (it, n) { if (it[4][6] === sel) users[n] = true; });
    var anySel = Object.keys(users).length > 0;
    var rg = el("g", { "class": "regions" }, g);
    var sides = { "in": b.regions.left, "out": b.regions.right };
    ["in", "out"].forEach(function (side) {
      var reg = sides[side];
      if (!reg) return;
      el("rect", { x: r[0] + reg[0], y: r[1] + reg[1], width: reg[2], height: reg[3], rx: p, "class": "region" }, rg);
      if (textShown) setText(el("text", { x: r[0] + reg[0] + reg[2] / 2, y: r[1] + reg[1] + lh, "class": "line region-title" }, rg), reg[4]);
      reg[5].forEach(function (c) {
        var used = !anySel || c[11].some(function (n) { return users[n]; });
        drawContract(c, r, rg, textShown, used);
      });
    });
    // The buses on each side so far, so that those of the behaviours one
    // above the other lie side by side.
    var buses = { "in": 0, "out": 0 };
    bs.items.forEach(function (it, n) {
      var faint = anySel && !users[n];
      var bussed = { "in": [], "out": [] };
      (it[7] || []).forEach(function (port) {
        var reg = sides[port[0]], c = reg && reg[5][port[1]];
        if (!c) return;
        if (port[3]) { bussed[port[0]].push([port, c]); return; }
        var py = r[1] + bs.inner[1] + port[2] / sc;
        var px = r[0] + bs.inner[0] + (port[0] === "in" ? it[0] : it[0] + it[2]) / sc;
        // A message's line meets it at its name, above its fields.
        var cx = r[0] + c[0] + (port[0] === "in" ? c[2] : 0);
        var cy = r[1] + c[1] + ((c[13] || []).length ? 0.75 * metrics.line_height : c[3] / 2);
        // Into the behaviour from what starts it; out of it to what it
        // uses, and to the response that goes back to the caller.
        var inward = port[0] === "in" && !c[12];
        var from = inward ? [cx, cy] : [px, py], to = inward ? [px, py] : [cx, cy];
        var cls = "region-link cat-" + c[8] + (c[9] && port[0] === "in" ? " start" : "") + (c[10] ? " deep" : "") + (faint ? " faint" : "") + (users[n] ? " selected" : "");
        el("line", { x1: from[0], y1: from[1], x2: to[0], y2: to[1], "class": cls, "marker-end": "url(#m-region-" + c[8] + ")" }, rg);
        el("circle", { cx: px, cy: py, r: p / 2, "class": "region-port cat-" + c[8] + (faint ? " faint" : "") }, rg);
      });
      ["in", "out"].forEach(function (side) {
        if (bussed[side].length) drawBus(it, n, side, bussed[side], buses[side]++, faint);
      });
    });

    // The contracts of one side of a behaviour that share its port: a line
    // from each to a bus beside the behaviour, the bus, and one line from
    // it into the port, with their number. The `k`-th bus of a side lies
    // further out, apart from the others.
    function drawBus(it, n, side, list, k, faint) {
      var left = side === "in";
      var py = r[1] + bs.inner[1] + list[0][0][2] / sc;
      var px = r[0] + bs.inner[0] + (left ? it[0] : it[0] + it[2]) / sc;
      var bx = px + (left ? -1 : 1) * (1.5 + k) * p;
      var cats = list.map(function (e) { return e[1][8]; });
      var cat = cats.every(function (c) { return c === cats[0]; }) ? cats[0] : "mixed";
      var start = left && list.every(function (e) { return e[1][9]; });
      var state = (faint ? " faint" : "") + (users[n] ? " selected" : "");
      var ys = [py];
      list.forEach(function (e) {
        var c = e[1];
        var cx = r[0] + c[0] + (left ? c[2] : 0);
        var cy = r[1] + c[1] + ((c[13] || []).length ? 0.75 * metrics.line_height : c[3] / 2);
        ys.push(cy);
        // An arrow at the contract for what the behaviour brings about and
        // for a response that goes back to the caller.
        var toContract = !left || c[12];
        var cls = "region-link cat-" + c[8] + (c[9] && left ? " start" : "") + (c[10] ? " deep" : "") + state;
        el("line", toContract ? { x1: bx, y1: cy, x2: cx, y2: cy, "class": cls, "marker-end": "url(#m-region-" + c[8] + ")" } : { x1: cx, y1: cy, x2: bx, y2: cy, "class": cls }, rg);
      });
      var bcls = "region-link bus cat-" + cat + (start ? " start" : "") + state;
      el("line", { x1: bx, y1: Math.min.apply(null, ys), x2: bx, y2: Math.max.apply(null, ys), "class": bcls }, rg);
      el("line", left ? { x1: bx, y1: py, x2: px, y2: py, "class": bcls, "marker-end": "url(#m-region-" + (cat === "mixed" ? cats[0] : cat) + ")" } : { x1: px, y1: py, x2: bx, y2: py, "class": bcls }, rg);
      el("circle", { cx: px, cy: py, r: p / 2, "class": "region-port bus cat-" + cat + (faint ? " faint" : "") }, rg);
      if (textShown) {
        var t = el("text", { x: bx + (left ? 0.4 : -0.4) * p, y: py - 0.4 * p, "class": "line bus-count" + (left ? "" : " end") }, rg);
        setText(t, String(list.length));
      }
    }
  }

  // A contract in a region: its shape, its name and its technology, and
  // how many behaviours use it.
  function drawContract(c, r, g, textShown, used) {
    var x = r[0] + c[0], y = r[1] + c[1], w = c[2], h = c[3], lh = metrics.line_height, p = metrics.padding;
    var cg = el("g", { "class": "contract shape-" + c[7] + " cat-" + c[8] + (c[10] ? " deep" : "") + (used ? "" : " faint") }, g);
    // A click selects the contract, a double click goes to it.
    cg.__pick = pickOf(null, c[4], "jump");
    var bh = h - lh, top = y, mid = top + bh / 2;
    switch (c[7]) {
      case "table": case "records":
        var ry = bh / 6;
        el("path", { d: "M" + x + "," + (top + ry) + " a" + w / 2 + "," + ry + " 0 0 1 " + w + ",0 v" + (bh - 2 * ry) + " a" + w / 2 + "," + ry + " 0 0 1 " + (-w) + ",0 z M" + x + "," + (top + ry) + " a" + w / 2 + "," + ry + " 0 0 0 " + w + ",0", "class": "contract-shape" }, cg);
        break;
      case "channel":
        el("rect", { x: x, y: top, width: w, height: bh, rx: bh / 2, "class": "contract-shape" }, cg);
        el("ellipse", { cx: x + bh / 4, cy: mid, rx: bh / 4, ry: bh / 2, "class": "contract-shape" }, cg);
        break;
      case "file": case "folder":
        var k = bh / 3;
        el("path", { d: "M" + x + "," + top + " h" + (w - k) + " l" + k + "," + k + " v" + (bh - k) + " h" + (-w) + " z", "class": "contract-shape" }, cg);
        break;
      case "trigger":
        el("path", { d: "M" + x + "," + top + " h" + w + " v" + bh + " h" + (-w) + " l" + p + "," + (-bh / 2) + " z", "class": "contract-shape" }, cg);
        break;
      case "config":
        el("rect", { x: x, y: top, width: w, height: bh, rx: p, "class": "contract-shape" }, cg);
        break;
      case "message":
        // A message: its name, a separator and a line per field.
        el("rect", { x: x, y: top, width: w, height: bh, rx: 2, "class": "contract-shape" }, cg);
        if ((c[13] || []).length) {
          el("line", { x1: x, y1: top + 1.5 * lh, x2: x + w, y2: top + 1.5 * lh, "class": "contract-shape" }, cg);
          mid = top + 0.75 * lh;
        }
        break;
      default:
        el("rect", { x: x, y: top, width: w, height: bh, rx: 2, "class": "contract-shape" }, cg);
        if (c[7] === "call") el("circle", { cx: x, cy: mid, r: p / 1.5, "class": "contract-shape" }, cg);
    }
    if (c[11].length > 1) {
      el("circle", { cx: x + w, cy: top, r: lh / 2.4, "class": "contract-count" }, cg);
      if (textShown) setText(el("text", { x: x + w, y: top + lh / 6, "class": "line contract-count" }, cg), String(c[11].length));
    }
    var cols = Math.floor((w - 2 * p) / metrics.char_width);
    var fields = c[7] === "message" ? c[13] || [] : [];
    if (!textShown) {
      // The fields of a message as bars until they can be read.
      var d = fields.map(function (f, i) {
        var fy = top + 1.5 * lh + (i + 0.75) * lh, fw = Math.min(f.length, cols) * metrics.char_width;
        return "M" + (x + p) + "," + (fy - 0.7 * metrics.font_size) + "h" + fw + "v" + 0.5 * metrics.font_size + "h" + (-fw) + "z";
      });
      if (d.length) el("path", { d: d.join(""), "class": "bars" }, cg);
      return;
    }
    setText(el("text", { x: x + w / 2, y: mid + lh / 4, "class": "line contract-name" }, cg), columns(c[5], cols));
    fields.forEach(function (f, i) {
      setText(el("text", { x: x + p, y: top + 1.5 * lh + (i + 0.75) * lh, "class": "line contract-field" }, cg), columns(f, cols));
    });
    var tech = [c[6], c[10] ? "deeper" : null].filter(has).join(" · ");
    if (tech) setText(el("text", { x: x + w / 2, y: top + bh + lh * 0.8, "class": "line contract-tech" }, cg), columns(tech, cols));
  }

  // How many lines of name the behaviour boxes of a bean have room for.
  function nameLines(bs) {
    if (bs.nameLines === undefined) bs.nameLines = bs.items.reduce(function (n, it) { return Math.max(n, 1 + it[6].length); }, 1);
    return bs.nameLines;
  }

  // The behaviour boxes of a bean, at the box's offset (see drawBox).
  function drawBehaviours(b, g, wx, wy, s, view, path) {
    var bs = b.behaviours, r = b.rect, f = bs.frame;
    var bg = el("g", { "class": "behaviours" }, g);
    var fontPx = metrics.font_size * s * cam.k;
    if (f) {
      var fy = wy + f[1] * s;
      if (fy > view.y + view.h || fy + f[3] * s < view.y) return;
      el("rect", { x: r[0] + f[0], y: r[1] + f[1], width: f[2], height: f[3], rx: metrics.padding, "class": "behaviours-frame" }, bg);
      if (fontPx >= TEXT_PX) setText(el("text", { x: r[0] + f[0] + f[4][0], y: r[1] + f[1] + f[4][1], "class": "line behaviours" }, bg), f[4][3]);
    }
    var sc = bs.inner[2], is = s / sc;
    var ox = wx + bs.inner[0] * s, oy = wy + bs.inner[1] * s;
    var unitPx = is * cam.k;
    var ig = sc === 1 ? bg : null;
    var lx = sc === 1 ? r[0] + bs.inner[0] : 0, ly = sc === 1 ? r[1] + bs.inner[1] : 0;
    var outline = [];
    var textShown = metrics.font_size * unitPx >= TEXT_PX;
    var p = metrics.padding, lh = metrics.line_height;
    bs.items.forEach(function (it, n) {
      var X = ox + it[0] * is, Y = oy + it[1] * is, W = it[2] * is, H = it[3] * is;
      if (W * cam.k < MIN_BOX_PX) return;
      var line = it[4], member = line[6];
      if (has(member) && !positions["e:" + member]) positions["e:" + member] = { x: X, y: Y, w: W, h: H };
      if (X > view.x + view.w || Y > view.y + view.h || X + W < view.x || Y + H < view.y) return;
      if (!ig) ig = el("g", { transform: "translate(" + (r[0] + bs.inner[0]) + "," + (r[1] + bs.inner[1]) + ") scale(" + (1 / sc) + ")" }, bg);
      var isSel = has(member) && selected && selected.member === member;
      if (W * cam.k < OUTLINE_PX && !isSel) { outline.push("M" + (lx + it[0]) + "," + (ly + it[1]) + "h" + it[2] + "v" + it[3] + "h" + (-it[2]) + "z"); return; }
      var bx = lx + it[0], by = ly + it[1];
      var ng = el("g", { "class": "behaviour kind-" + it[5] }, ig, "b" + n);
      // A click anywhere in the box picks its method.
      ng.__pick = has(member) ? { node: null, element: member, go: null, box: b, path: path } : null;
      el("rect", { x: bx, y: by, width: it[2], height: it[3], rx: p, "class": "behaviour-frame" + (isSel ? " selected" : "") }, ng);
      if (textShown) {
        var t = el("text", { x: bx + line[0], y: by + line[1], "class": "line behaviour" + (isSel ? " selected" : ""), "data-element": has(member) ? member : null }, ng);
        setText(t, line[3]);
        if (line[5]) setText(el("title", {}, t), line[5]);
        t.__line = { member: member, box: b, path: path };
        // A long name goes on in more lines (it[6]).
        it[6].forEach(function (more) {
          var mt = el("text", { x: bx + more[0], y: by + more[1], "class": "line behaviour" + (isSel ? " selected" : ""), "data-element": has(member) ? member : null }, ng);
          setText(mt, more[3]);
          if (more[5]) setText(el("title", {}, mt), more[5]);
          mt.__line = { member: member, box: b, path: path };
        });
      }
      // The flow goes below the name, which all boxes of a bean have room
      // for as many lines of as the longest needs.
      var top = p + nameLines(bs) * lh + p / 2;
      var area = [bx + p, by + top, it[2] - 2 * p, it[3] - top - p];
      if (area[2] * unitPx < FLOW_PX || !has(member)) return;
      var at = { x: ox - lx * is, y: oy - ly * is };
      // The dot that switches this box between activity and sequence.
      if (b.flows && textShown) {
        var dot = el("circle", { cx: bx + it[2] - p - lh / 3, cy: by + p + lh / 2, r: lh / 3, "class": "flow-switch" + (showsActivity(b, member) ? " activity" : "") }, ng);
        dot.__flowSwitch = { box: b, member: member };
        setText(el("title", {}, dot), showsActivity(b, member) ? "Show the sequence" : "Show the activity");
      }
      if (showsActivity(b, member)) {
        var found = activityOf(b, member);
        if (found) drawActivity(found, ng, area, is, at, view, found.name || line[5] || line[3], [], b.h + ":" + member);
        return;
      }
      var model = behaviourFlow(b, member);
      if (!model) return;
      drawFlow(model, ng, area, is, at, view, 0, b.h + ":" + member + "/q", member);
    });
    if (outline.length) el("path", { d: outline.join(""), "class": "behaviour-frame" }, ig);
  }

  // ---- Activities ----

  // A behaviour box shows the activity of its method, from the bean's file f/<box>.js (see
  // SdmWebmap.Activity), or its sequence diagram (see above). Activities
  // show by default; the toolbar switches all boxes, the dot at the top
  // right of a box this box alone. The activity is laid out here, in
  // layers: once per method, then kept (ACTIVITY_LAYOUTS at most).
  //
  // A click on an action (a call of another bean or of a behaviour)
  // selects the method it calls, a double click jumps to the method's
  // behaviour box, and the browser's Back button returns. Internal steps
  // (helpers, libraries, the JDK) name what they call and the beans and
  // resources they reach. Fields that a node reads stand left of it, those
  // it writes right of it; the method's parameters stand on the left
  // border, its result on the right one.
  var flowMode = "activity";
  // By "box file:member": the boxes that show the other one.
  var flowSwitched = {};
  var activities = {};
  var activityUsed = {};
  var activityCount = 0;
  var activityLoading = {};
  var activityFailed = {};
  var activityLayouts = {};
  var activityLayoutCount = 0;
  var MAX_ACTIVITY_FILES = 100;
  var ACTIVITY_LAYOUTS = 400;
  // Columns of a node's text at most, and of a field's.
  var ACTIVITY_COLS = 36;
  // A guard is cut after this many characters; "[no implementation in the
  // map]" fits.
  var ACTIVITY_GUARD_COLS = 32;
  var OBJECT_COLS = 28;

  function flowKey(b, member) { return b.h + ":" + member; }

  function showsActivity(b, member) {
    return !!b.flows && (flowMode === "activity") !== !!flowSwitched[flowKey(b, member)];
  }

  function loadActivities(h) {
    if (activities[h] || activityLoading[h] || activityFailed[h]) return;
    activityLoading[h] = true;
    var script = document.createElement("script");
    // A class that is no bean has a file of its own ("c-…", in c/).
    script.src = base + (h.slice(0, 2) === "c-" ? "c/" + h.slice(2) : "f/" + h) + ".js";
    var finish = function () { script.remove(); delete activityLoading[h]; dirty = true; refresh(); };
    script.onload = finish;
    script.onerror = function () { activityFailed[h] = true; finish(); };
    document.head.appendChild(script);
  }

  function receivedActivities(h, d) {
    if (!activityLoading[h]) return;
    if (!activities[h]) activityCount++;
    activities[h] = d;
    activityUsed[h] = frame;
    if (activityCount <= MAX_ACTIVITY_FILES) return;
    var old = Object.keys(activities).filter(function (k) { return activityUsed[k] < frame; });
    old.sort(function (a, b) { return activityUsed[a] - activityUsed[b]; });
    for (var i = 0; i < old.length && activityCount > MAX_ACTIVITY_FILES; i++) {
      delete activities[old[i]];
      delete activityUsed[old[i]];
      activityCount--;
    }
  }

  // The activity of a behaviour box and its layout, or null while its
  // file loads (or if it has none).
  function activityOf(b, member) {
    var found = activityIn(b.h, member);
    if (found) found.name = nameFor(member);
    return found;
  }

  // The activity with key `m` in file f/<h>.js and its layout, or null
  // while the file loads (or if it has none).
  function activityIn(h, m) {
    var all = activities[h];
    if (!all) { loadActivities(h); return null; }
    activityUsed[h] = frame;
    var a = all[m];
    if (!a) return null;
    var key = h + ":" + m;
    if (!activityLayouts[key]) {
      if (activityLayoutCount >= ACTIVITY_LAYOUTS) { activityLayouts = {}; activityLayoutCount = 0; }
      activityLayouts[key] = activityLayout(a);
      activityLayoutCount++;
    }
    return { activity: a, layout: activityLayouts[key], h: h, m: m, key: key };
  }

  // A text cut to `cols` columns, with an ellipsis.
  function columns(text, cols) { return text.length > cols ? text.slice(0, cols - 1) + "…" : text; }

  // ---- Where the map ends ----

  // A call of code of the application that opens nothing and is no
  // boundary says why the map ends there: as the fourth field of a step or
  // the third of a lambda's extra. It is drawn hatched, with
  // "⊣" and the reason in a line of its own; libraries and the JDK, where
  // the map ends as expected, say nothing.
  var END_TEXT = {
    "unresolved": "⊣ not in the map",
    "no code": "⊣ no code in the map",
    "not opened": "⊣ not followed"
  };
  var END_DETAIL = {
    "unresolved": "The map does not hold the called method, for example because a library type declares it, so it cannot follow the call.",
    "no code": "The called method has no code in the map (it is abstract or native), so there is nothing to follow.",
    "not opened": "The map holds the code of the called method, but has no activity for it here."
  };
  function endText(reason) { return END_TEXT[reason] || "⊣ " + reason; }

  // Why the map ends at each call of a node that ends it.
  function nodeEnds(nd) {
    var x = nd[6];
    if ((nd[0] === "internal" || nd[0] === "prepare") && x && x[2]) {
      return x[2].map(function (st) { return st[3]; }).filter(has);
    }
    if (nd[0] === "lambda" && x && has(x[2])) return [x[2]];
    return [];
  }

  // Whether the map ends at every call of a node, so that nothing opens
  // in it: only such a node is hatched, and it stays closed.
  function endsAll(nd) {
    var ends = nodeEnds(nd);
    if (!ends.length) return false;
    return nd[0] === "lambda" || nd[6][2].every(function (st) { return has(st[3]); });
  }

  // The line of a node that ends the map: the reason, if it is its only
  // call, otherwise how many of its calls end it.
  function endLine(nd) {
    var ends = nodeEnds(nd);
    if (!ends.length) return null;
    var calls = nd[0] === "lambda" ? 1 : nd[6][2].length;
    if (calls === 1) return endText(ends[0]);
    return "⊣ " + ends.length + (ends.length === 1 ? " call ends" : " calls end") + " the map";
  }

  // The lines of text of a node, each broken into lines that fit (see
  // wrap), with the class of each: the first line is the node's text, the
  // lines below say where it reaches, leaves or ends.
  function nodeRows(nd) {
    var lines = nodeText(nd), end = endLine(nd), rows = [];
    (end ? lines.concat([end]) : lines).forEach(function (l, q) {
      var cls = q ? (l.charAt(0) === "⊣" ? " act-ends" : l.charAt(0) === "→" ? " act-leaves" : " act-reaches") : "";
      wrap(l, ACTIVITY_COLS).forEach(function (text) { rows.push({ text: text, cls: cls }); });
    });
    return rows;
  }

  function nodeLines(nd) { return nodeRows(nd).map(function (r) { return r.text; }); }

  function nodeText(nd) {
    switch (nd[0]) {
      case "create": case "object": case "step": return [nd[2] || ""];
      case "action": return [nd[2] || ""];
      case "lambda": return ["λ"];
      case "throw": return ["throw"];
      case "internal":
        var lines = ["internal: " + (nd[6][0].length ? nd[6][0].join(", ") : "…")];
        if (nd[6][1].length) lines.push("reaches " + nd[6][1].join(", "));
        return lines;
      case "prepare":
        var plines = [nd[2] || ""];
        if (nd[6][0].length) plines.push("also " + nd[6][0].join(", "));
        if (nd[6][1].length) plines.push("reaches " + nd[6][1].join(", "));
        return plines;
      default: return [];
    }
  }

  // ---- Effects outside the application ----

  // What a call reads from outside the application (a table it reads)
  // stands left of its node as an input, what it gives to the outside (a
  // table it writes, a message, a request) right of it as a result, each
  // drawn in the shape of its kind: `[name, technology, shape, direction,
  // deep]`. A direct effect is the call's own; a deep one (deep 1) that of
  // something it calls, further in, drawn lighter. At most
  // EFFECTS_PER_SIDE on each side, then "+ n more".
  var EFFECTS_PER_SIDE = 4;

  // The effects of a node (as JSON, see effectSides).
  function effectsOf(nd) {
    var x = nd[6];
    if (nd[0] === "action" || nd[0] === "lambda") return x && x[1];
    if (nd[0] === "internal" || nd[0] === "prepare") return x && x[3];
    return null;
  }

  // Effects as JSON (each, then the number of all if there are more) to
  // their sides: what is taken in (ins) and given out (outs), at most
  // EFFECTS_PER_SIDE each, then "+ n more" on the right.
  function effectSides(list, ins, outs) {
    if (!list || !list.length) return;
    var nIn = 0, nOut = 0, total = 0, items = 0;
    list.forEach(function (e) {
      if (typeof e === "number") { total = e; return; }
      items++;
      if (e[3] === "in") { if (nIn < EFFECTS_PER_SIDE) { ins.push({ effect: e }); nIn++; } }
      else if (nOut < EFFECTS_PER_SIDE) { outs.push({ effect: e }); nOut++; }
    });
    var shown = nIn + nOut;
    if (Math.max(total, items) > shown) outs.push({ more: Math.max(total, items) - shown });
  }

  // What stands left (ins) and right (outs) of a node: its object nodes,
  // then its effects.
  function sides(nd) {
    var ins = nd[4].slice(), outs = nd[5].slice();
    effectSides(effectsOf(nd), ins, outs);
    return { ins: ins, outs: outs };
  }

  function effectTech(e) { return (e[1] || "") + (e[4] ? (e[1] ? " · " : "") + "deeper" : ""); }

  // The size of what stands beside a node. A message whose structure the
  // map knows is as large as its structure needs (see structureSize).
  function sideSize(t) {
    if (typeof t === "string") return objectSize(t);
    if (t.more) return objectSize("+ " + t.more + " more");
    var cw = metrics.char_width, lh = metrics.line_height;
    var cols = Math.max(Math.min(OBJECT_COLS, t.effect[0].length), Math.ceil(effectTech(t.effect).length * 0.8));
    var size = [(cols + 4) * cw, 2.9 * lh], st = structureSize(t.effect);
    if (st) size = [Math.max(size[0], st[0]), size[1] + st[1]];
    return size;
  }

  // ---- Data structures ----

  // The data structure that a message carries, or that a method takes and
  // gives (SdmUml.Structure), is one flat class diagram, laid out on the
  // server (SdmUml.Structure.Layout, see SdmWebmap.Uml.structure_json/2):
  // every class of the map it reaches once, all at one size, with
  // associations (role and multiplicity at the target), generalizations
  // and dashed back edges for cycles. It is drawn at its place, small, and
  // becomes readable by zooming in, like the inner diagram of a box. Text
  // too small to read is a grey bar, and smaller still nothing.
  //
  // A message's structure stands in its envelope, below its name, at
  // STRUCT_SCALE of the activity's units; the file of the activity brings
  // it (by the key of its data type). A method's structure stands under
  // each message to that method in a sequence, in a frame "Data structure
  // of …"; it has a file of its own (s/<file>.js, named by the method's
  // element as "structure"), loaded once the frame could be seen.
  var STRUCT_SCALE = 0.45;
  var STRUCT_BAR_PX = 0.8;
  var STRUCT_PAD = 20;
  var STRUCT_TITLE = 40;
  var STRUCT_LABEL = 0.62;
  // The smallest a frame under a message is loaded and drawn at, in pixels.
  var STRUCT_FRAME_PX = 6;
  var structures = {};
  var methodStructures = {};
  var structureLoading = {};
  var structureFailed = {};

  function receivedStructures(t) {
    if (!t) return;
    Object.keys(t).forEach(function (k) { structures[k] = t[k]; });
  }

  function receivedStructure(h, d) {
    if (!structureLoading[h]) return;
    methodStructures[h] = d;
  }

  function loadStructure(h) {
    if (methodStructures[h] || structureLoading[h] || structureFailed[h]) return;
    structureLoading[h] = true;
    var script = document.createElement("script");
    script.src = base + "s/" + h + ".js";
    var finish = function () { script.remove(); delete structureLoading[h]; dirty = true; refresh(); if (paramNote && selected) renderPanel(); };
    script.onload = finish;
    script.onerror = function () { structureFailed[h] = true; finish(); };
    document.head.appendChild(script);
  }

  // The structure an effect names, or null.
  function structureOf(e) {
    return e && e[2] === "message" && typeof e[5] === "string" && structures[e[5]] || null;
  }

  // What a structure adds to the size of its message: [width of the
  // envelope, height of its body], in units; null without a structure.
  function structureSize(e) {
    var s = structureOf(e), f = metrics.font_size;
    if (!s) return null;
    return [(s.size[0] + 2 * STRUCT_PAD + 2 * f) * STRUCT_SCALE, (s.size[1] + 2 * STRUCT_PAD + f) * STRUCT_SCALE];
  }

  // A line of a structure at font size fs (in its units), made of parts
  // ([text, class] each), or a grey bar where it is too small to read at
  // px pixels per unit, or nothing.
  function structLine(g, x, y, parts, fs, cls, px, anchor) {
    var text = parts.map(function (q) { return q[0]; }).join("");
    if (!text) return;
    var w = text.length * metrics.char_width * fs / metrics.font_size;
    var left = anchor === "middle" ? x - w / 2 : x;
    if (fs * px >= TEXT_PX) {
      var attrs = { x: x, y: y, "font-size": fs, "class": cls };
      if (anchor) attrs["text-anchor"] = anchor;
      var t = el("text", attrs, g);
      if (parts.length === 1) setText(t, text);
      else {
        // A text the last redraw made may be reused: its own text goes
        // before its parts are made.
        setText(t, "");
        parts.forEach(function (q) { if (q[0]) setText(el("tspan", { "class": q[1] }, t), q[0]); });
      }
    } else if (fs * px >= STRUCT_BAR_PX) {
      el("rect", { x: left, y: y - 0.62 * fs, width: w, height: 0.45 * fs, "class": "struct-bar" }, g);
    }
  }

  // A laid out structure, its top left at (x, y) of g, k units of g per
  // unit of the structure, px pixels per unit of g.
  function drawStructure(g, s, x, y, k, px) {
    var q = k * px, f = metrics.font_size, lh = metrics.line_height;
    if (s.size[0] * q < 2 || flowNodes >= FLOW_MAX_NODES) return;
    var sg = el("g", { transform: "translate(" + x + "," + y + ") scale(" + k + ")", "class": "struct" }, g);
    s.edges.forEach(function (e) {
      flowNodes++;
      var pts = [];
      for (var i = 0; i + 1 < e[1].length; i += 2) pts.push(e[1][i] + "," + e[1][i + 1]);
      el("polyline", { points: pts.join(" "), "class": "struct-edge " + e[0],
        "marker-end": e[0] === "generalization" ? "url(#m-triangle)" : "url(#m-arrow)" }, sg);
      if (e[2]) structLine(sg, e[2][1], e[2][2], [[e[2][0], ""]], STRUCT_LABEL * f, "struct-label " + e[0], q);
    });
    s.boxes.forEach(function (b) {
      if (flowNodes >= FLOW_MAX_NODES) return;
      flowNodes += 3;
      var bx = b[0], by = b[1], bw = b[2], bh = b[3], head = 2.4 * f;
      // A class of the map is picked as itself (see "Data flow").
      var pick = has(b[9]) ? pickOf("data:" + b[9], b[9], "jump") : null;
      var bg = el("g", { "class": "struct-class" }, sg);
      bg.__pick = pick;
      el("rect", { x: bx, y: by, width: bw, height: bh, rx: 0.2 * f, "class": "struct-box kind-" + (b[4] || "class") + (b[7] ? " root" : "") + mark(pick) }, bg);
      el("rect", { x: bx, y: by, width: bw, height: head, "class": "struct-head kind-" + (b[4] || "class") }, bg);
      el("line", { x1: bx, y1: by + head, x2: bx + bw, y2: by + head, "class": "struct-sep" }, bg);
      if (b[4]) structLine(bg, bx + bw / 2, by + 0.95 * f, [["«" + b[4] + "»", ""]], 0.7 * f, "struct-stereotype", q, "middle");
      structLine(bg, bx + bw / 2, by + 2.0 * f, [[b[5], ""]], 0.95 * f, "struct-name", q, "middle");
      b[6].forEach(function (m, i) {
        var at = m.indexOf(": "), ref = b[8].indexOf(i) >= 0;
        var parts = at < 0 ? [[m, "struct-member-name"]] : [[m.slice(0, at + 2), "struct-member-name"], [m.slice(at + 2), ref ? "struct-type ref" : "struct-type"]];
        structLine(bg, bx + 0.5 * f, by + head + lh * (i + 1) - 7, parts, f, "struct-member", q);
      });
    });
    if (s.more) structLine(sg, 0, s.size[1] + 1.4 * f, [["+" + s.more + " more classes not shown", ""]], f, "struct-more", q);
  }

  // The frame of a method's structure under a message to it, in the area
  // [x, y, w, h] of a flow's group, whose units are k world units from
  // (x, y) in `place` ({ x, y, k }): as large as fits, at the area's left;
  // loaded first if need be. It is read only deep inside a flow, where a
  // drawing in the map's units outruns the precision of the browser's
  // numbers and blurs, so it is drawn in the layer of inner activities,
  // placed in screen units worked out in double precision (see "Opening
  // nodes").
  function drawStructureFrame(n, area, place, key) {
    var px = place.k * cam.k;
    var e = elementOf(n);
    if (!e || !e.structure || area[2] * px < STRUCT_FRAME_PX || area[3] * px < 2) return;
    var s = methodStructures[e.structure];
    if (!s) { loadStructure(e.structure); return; }
    var fw = s.size[0] + 2 * STRUCT_PAD, fh = s.size[1] + STRUCT_TITLE + STRUCT_PAD;
    var k = Math.min(area[2] / fw, area[3] / fh);
    var X = place.x + area[0] * place.k, Y = place.y + area[1] * place.k;
    var g = el("g", { transform: "translate(" + (X - cam.x) * cam.k + "," + (Y - cam.y) * cam.k + ") scale(" + px + ")", "class": "struct-place" }, deep, key);
    g.__pick = pickOf(null, n, null);
    flowNodes += 2;
    el("rect", { x: 0, y: 0, width: fw * k, height: fh * k, rx: 6 * k, "class": "struct-frame" }, g);
    structLine(g, STRUCT_PAD * k, 26 * k, [["Data structure of " + s.title, ""]], 18 * k, "struct-title", px);
    if (k * px * metrics.font_size >= STRUCT_BAR_PX) drawStructure(g, s, STRUCT_PAD * k, STRUCT_TITLE * k, k, px);
  }

  // ---- Data flow ----
  //
  // A data element (a dataset, channel, operation or message) is picked
  // as a whole where an activity draws it, and a class where a structure
  // shows it. The panel then shows who produces it and who consumes it,
  // each from the entries they are reached from, and the structures a
  // class is used in, from a file of the element's own (uml/e/<n>.js,
  // see SdmWebmap.Lineage), loaded when it is selected. The file also
  // holds the element, which the page may not have loaded otherwise.

  // The numbers of the elements that have such a file, as a set.
  var flowFiles = null;
  var elementFlows = {};
  var flowLoading = {};
  var flowFailed = {};
  var FLOW_TITLES = {
    dataset: ["Written by", "Read by"],
    channel: ["Published by", "Consumed by"],
    operation: ["Called by", "Served by"],
    data_type: ["Sent by", "Received by"]
  };

  function hasFlowFile(n) {
    if (!flowFiles) {
      flowFiles = {};
      (data.element_files || []).forEach(function (k) { flowFiles[k] = true; });
    }
    return flowFiles.hasOwnProperty(n);
  }

  function receivedFlow(n, d) { if (flowLoading[n]) elementFlows[n] = d; }

  function loadFlow(n) {
    if (elementFlows[n] || flowLoading[n] || flowFailed[n]) return;
    flowLoading[n] = true;
    var script = document.createElement("script");
    script.src = base + "e/" + n + ".js";
    var finish = function () {
      script.remove();
      delete flowLoading[n];
      if (selected && (selected.element === n || paramNote)) { keep(); renderPanel(); }
    };
    script.onload = finish;
    script.onerror = function () { flowFailed[n] = true; finish(); };
    document.head.appendChild(script);
  }

  // The data flow of element n in the panel.
  function flowSection(n, e) {
    if (!has(n) || !hasFlowFile(n)) return "";
    var f = elementFlows[n];
    if (!f) return '<h3>Data flow</h3><p class="hint">Loading…</p>';
    if (!searchIndex) { loadSearch(); return '<h3>Data flow</h3><p class="hint">Loading…</p>'; }
    var t = FLOW_TITLES[e.type] || ["Produced by", "Consumed by"];
    var html = flowList(t[0], f.produced, "produced") + flowList(t[1], f.consumed, "consumed");
    if (f.used_in.length) {
      html += '<h3 class="flow-used">Used in (' + f.used_in.length + ")</h3><ul>" +
        f.used_in.map(function (r) { return "<li>" + refLink(r) + "</li>"; }).join("") + "</ul>";
    }
    if (f.truncated) html += '<p class="hint">Some are left out: the search stops 12 calls up and after 50 entries.</p>';
    return html;
  }

  // Producers or consumers: each entry, how it is linked, and the chain
  // of calls from the entry's method down to the element.
  function flowList(title, items, cls) {
    if (!items.length) return "";
    return '<h3 class="flow-dir ' + cls + '">' + escapeHtml(title) + " (" + items.length + ')</h3><ul class="flow-items ' + cls + '">' +
      items.map(function (it) {
        return "<li>" + (it[1] ? refLink(it[1]) : '<span class="type">no entry in the map</span>') +
          ' <span class="type">' + escapeHtml(it[0]) + '</span><div class="chain">' +
          it[2].map(refLink).join(" › ") + "</div></li>";
      }).join("") + "</ul>";
  }

  // An element named in a data flow ([number, label]): a link to it, or
  // its label if the output does not show it.
  function refLink(r) {
    return has(r[0]) && searchIndex.entries[r[0]] ? jump(r[1], place(r[0])) : escapeHtml(r[1]);
  }

  // ---- Parameters and results ----

  // Types whose uses the panel does not list: a list of every String in
  // the project would tell nothing.
  var BUILT_IN = /^(byte|short|int|long|float|double|boolean|char|void|String|Object|Integer|Long|Short|Byte|Double|Float|Boolean|Character|Number|CharSequence|BigDecimal|BigInteger|UUID|LocalDate|LocalDateTime|LocalTime|Instant|OffsetDateTime|ZonedDateTime|Duration|Period|Date|Optional|List|Set|Map|Collection|Iterable|Stream|Timestamp|string|int32|int64|uint32|uint64|bool|bytes)\b/;

  // The names of the parameters in a method's label ("show(id: long):
  // String"), in order; [] if it has none.
  function paramNames(label) {
    var open = label.indexOf("("), out = [], depth = 0, start = open + 1;
    if (open < 0) return out;
    for (var i = open + 1; i < label.length; i++) {
      var c = label[i];
      if (c === "<" || c === "(") depth++;
      else if (c === ">" || (c === ")" && depth > 0)) depth--;
      else if ((c === "," && depth === 0) || c === ")") {
        var part = label.slice(start, i).trim(), colon = part.indexOf(":");
        if (part) out.push(colon > 0 ? part.slice(0, colon).trim() : "");
        start = i + 1;
        if (c === ")") break;
      }
    }
    return out;
  }

  // The element number of the class of a parameter (i) or the result (-1)
  // of a method, from its structure, or null; loads the structure first.
  function pinClass(m, i) {
    if (!m || !m.structure) return null;
    var s = methodStructures[m.structure];
    if (!s) { loadStructure(m.structure); return null; }
    var root = s.boxes.filter(function (b) { return b[7]; })[0];
    if (!root || !root[10]) return null;
    var members = root[6], at = i;
    if (i < 0) at = members.length && members[members.length - 1].indexOf("→ ") === 0 ? members.length - 1 : -1;
    var hit = root[10].filter(function (t) { return t[0] === at; })[0];
    return hit ? hit[1] : null;
  }

  // The panel of a parameter or result: the value at that place, not
  // every use of its type.
  function paramPanel(q) {
    var n = selected.element, f = elementFlows[n];
    var m = elementOf(n) || (f ? f.element : null);
    var label = m ? (m.label || m.name) : "…", result = q.i < 0;
    var name = result ? "result" : (paramNames(label)[q.i] || "parameter " + (q.i + 1));
    if (!searchIndex) loadSearch();
    var link = function (num, text) { return searchIndex && searchIndex.entries[num] ? jump(text || searchIndex.entries[num][0], place(num)) : escapeHtml(text || "…"); };
    var html = '<h2 class="pin">' + escapeHtml(name) + '</h2><div class="type">' + (result ? "result" : "parameter") + " · " + escapeHtml(q.type) + "</div>";
    html += "<h3>Belongs to</h3><p>" + link(n, label) + "</p>";
    // The entries the method serves: where the value comes from or goes.
    var ops = m ? m.links.filter(function (l) { return l[0] === "out" && l[2] === "exposes"; }).map(function (l) { return l[1]; }) : [];
    if (ops.length) {
      html += '<h3 class="pin-flow">' + (result ? "Goes to" : "Comes from") + "</h3><ul>";
      ops.forEach(function (op) {
        var oe = elementOf(op) || (elementFlows[op] ? elementFlows[op].element : null);
        if (!oe && hasFlowFile(op)) loadFlow(op);
        var path = oe && oe.attributes && oe.attributes.http && oe.attributes.http.path;
        var how = result ? "response body" : path && name && path.indexOf("{" + name + "}") >= 0 ? "path variable {" + name + '} <span class="heuristic">by name</span>' : "request";
        html += "<li>" + link(op) + ' <span class="type">' + how + "</span></li>";
      });
      html += "</ul>";
    }
    var cls = pinClass(m, q.i);
    if (has(cls)) {
      html += '<h3>Type</h3><p>' + link(cls) + "</p>";
      if (hasFlowFile(cls)) {
        var cf = elementFlows[cls];
        if (!cf) loadFlow(cls);
        else if (cf.used_in.length) {
          html += '<h3 class="flow-used">Used in (' + cf.used_in.length + ")</h3><ul>" +
            cf.used_in.map(function (r) { return "<li>" + (searchIndex ? refLink(r) : escapeHtml(r[1])) + "</li>"; }).join("") + "</ul>";
        }
      }
    } else {
      html += '<p class="hint pin-type">' + escapeHtml(q.type) + (BUILT_IN.test(q.type) ? " is a built-in type: its uses across the project are not listed." : " is not in the map.") + "</p>";
    }
    return html;
  }

  // An effect beside its node, in the shape of its kind.
  function drawEffect(o, g, showText, px) {
    var e = o.text.effect, lh = metrics.line_height, f = metrics.font_size;
    var x = o.x, y = o.y, w = o.w, h = 1.9 * lh, cls = "act-effect shape-" + e[2] + (e[4] ? " deep" : "");
    // With a structure, the envelope grows below its name (see
    // structureSize); its flap and name stay where they are.
    var body = structureSize(e), top = h;
    if (body) h += body[1];
    var d;
    switch (e[2]) {
      case "table":
        var ry = h * 0.14;
        d = "M" + x + "," + (y + ry) + "v" + (h - 2 * ry) + "a" + w / 2 + "," + ry + " 0 0 0 " + w + ",0v" + (-(h - 2 * ry)) +
          "a" + w / 2 + "," + ry + " 0 0 0 " + (-w) + ",0a" + w / 2 + "," + ry + " 0 0 0 " + w + ",0";
        break;
      case "channel":
        var rx = h * 0.22;
        d = "M" + (x + rx) + "," + y + "h" + (w - 2 * rx) + "a" + rx + "," + h / 2 + " 0 0 1 0," + h + "h" + (-(w - 2 * rx)) +
          "a" + rx + "," + h / 2 + " 0 0 1 0," + (-h) + "a" + rx + "," + h / 2 + " 0 0 1 0," + h;
        break;
      case "file":
        var c = h * 0.3;
        d = "M" + x + "," + y + "h" + (w - c) + "l" + c + "," + c + "v" + (h - c) + "h" + (-w) + "zM" + (x + w - c) + "," + y + "v" + c + "h" + c;
        break;
      case "folder":
        var t = h * 0.2;
        d = "M" + x + "," + (y + t) + "h" + w * 0.35 + "l" + t + "," + (-t) + "h" + (w * 0.65 - t) + "v" + h + "h" + (-w) + "z";
        break;
      case "trigger":
        // An accept event action: what arrives starts the behaviour.
        var nt = h * 0.35;
        d = "M" + x + "," + y + "h" + w + "v" + h + "h" + (-w) + "l" + nt + "," + (-h / 2) + "z";
        break;
      case "records":
        var s = h * 0.12;
        d = "M" + (x + 2 * s) + "," + (y + s) + "v" + (-s) + "h" + (w - 2 * s) + "v" + (h - 2 * s) + "h" + (-s) +
          "M" + (x + s) + "," + (y + 2 * s) + "v" + (-s) + "h" + (w - 2 * s) + "v" + (h - 2 * s) + "h" + (-s) +
          "M" + x + "," + (y + 2 * s) + "h" + (w - 2 * s) + "v" + (h - 2 * s) + "h" + (-(w - 2 * s)) + "z";
        break;
      case "message":
        // An envelope.
        d = "M" + x + "," + y + "h" + w + "v" + h + "h" + (-w) + "zM" + x + "," + y + "l" + w / 2 + "," + top * 0.35 + "l" + w / 2 + "," + (-top * 0.35);
        break;
      default:
        d = "M" + x + "," + y + "h" + w + "v" + h + "h" + (-w) + "z";
    }
    // The element it stands for is picked as a whole (see "Data flow");
    // a class in its structure as itself.
    var pick = has(e[6]) ? pickOf("data:" + e[6], e[6], "jump") : null;
    el("path", { d: d, "class": cls + mark(pick) }, g).__pick = pick;
    // A call has a port on the side of the node that makes it.
    if (e[2] === "call") el("circle", { cx: o.input ? x + w : x, cy: y + h / 2, r: lh * 0.22, "class": cls + " port" }, g).__pick = pick;
    if (body && px) {
      var sf = STRUCT_SCALE * metrics.font_size, st = structureOf(e);
      el("rect", { x: x + sf, y: y + top, width: w - 2 * sf, height: body[1] - 0.6 * sf, "class": "struct-body" }, g).__pick = pick;
      drawStructure(g, st, x + (w - st.size[0] * STRUCT_SCALE) / 2, y + top + STRUCT_PAD * STRUCT_SCALE, STRUCT_SCALE, px);
    }
    if (!showText) return;
    var tx = x + (e[2] === "records" ? w / 2 - h * 0.12 : e[2] === "channel" || e[2] === "trigger" ? w / 2 + h * 0.11 : w / 2);
    var ty = y + (e[2] === "table" || e[2] === "folder" ? h * 0.6 : e[2] === "message" ? top * 0.64 : h / 2) + f / 2 - 2;
    flowText({ x: tx, y: ty, "class": "line act-effect-text" + (e[4] ? " deep" : ""), "text-anchor": "middle" }, g, e[0], OBJECT_COLS).__pick = pick;
    var tech = effectTech(e);
    if (tech) flowText({ x: x + w / 2, y: y + h + 0.85 * lh, "class": "line act-effect-tech", "text-anchor": "middle" }, g, tech, OBJECT_COLS).__pick = pick;
  }

  // The size of a node alone ([w, h]) in units of the layout's text.
  function nodeSize(nd) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding;
    switch (nd[0]) {
      case "initial": case "final": case "merge": return [lh, lh];
      case "decision": return [1.6 * lh, 1.6 * lh];
      default:
        var cols = 4;
        nodeLines(nd).forEach(function (l) { cols = Math.max(cols, Math.min(ACTIVITY_COLS, l.length)); });
        return [(cols + 4) * cw + 2 * p, (nodeLines(nd).length + 1.4) * lh];
    }
  }

  // An object or parameter is as wide as its longest line and as high as
  // its lines need (see wrap).
  function objectSize(text) {
    var cw = metrics.char_width, lh = metrics.line_height, lines = wrap(text, OBJECT_COLS);
    var cols = lines.reduce(function (n, l) { return Math.max(n, l.length); }, 0);
    return [(cols + 2) * cw, (lines.length + 0.5) * lh];
  }

  // The lines of an object or parameter, centred in it.
  function objectText(o, g, pick) {
    var lh = metrics.line_height, f = metrics.font_size, lines = wrap(o.text, OBJECT_COLS);
    lines.forEach(function (l, q) {
      var t = flowText({ x: o.x + o.w / 2, y: o.y + o.h / 2 + f / 2 - 2 + (q - (lines.length - 1) / 2) * lh, "class": "line act-text", "text-anchor": "middle" }, g, l, OBJECT_COLS);
      if (pick) t.__pick = pick;
    });
  }

  // The layout of an activity, in units of the layout's text: layers by
  // the longest path (back edges reversed by a depth-first search from the
  // initial node, each exception handler below the nodes it protects),
  // helper points for edges over several layers, the order
  // in each layer by barycenters, then each node as near the mean of its
  // predecessors as its neighbours let it. Depends on the activity alone.
  function activityLayout(a) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding;
    var GAP_X = 5 * cw, GAP_Y = 4 * lh, OBJ_GAP = 3 * cw, M = 3 * cw, LANE = 2 * cw;
    var nodes = a.nodes, n = nodes.length, i, j, k;
    var info = nodes.map(function (nd) {
      var s = nodeSize(nd);
      var stack = function (list) {
        var w = 0, h = 0;
        list.forEach(function (t, q) { var o = sideSize(t); w = Math.max(w, o[0]); h += o[1] + (q ? p : 0); });
        return [w, h];
      };
      var sd = sides(nd), ins = stack(sd.ins), outs = stack(sd.outs);
      var cond = nd[0] === "decision" ? Math.min(ACTIVITY_COLS, (nd[2] || "computed").length + 2) * cw + p : 0;
      return {
        w: s[0], h: s[1],
        L: s[0] / 2 + (sd.ins.length ? ins[0] + OBJ_GAP : 0),
        R: s[0] / 2 + Math.max(cond, sd.outs.length ? outs[0] + OBJ_GAP : 0),
        H: Math.max(s[1], ins[1], outs[1]),
        sides: sd
      };
    });
    var edges = a.edges;
    var out = [];
    for (i = 0; i < n; i++) out.push([]);
    edges.forEach(function (e, q) { if (e[0] !== e[1]) out[e[0]].push([e[1], q]); });
    // A handler comes below the nodes it protects: each of them leads to
    // it, for the layers only, after the edges of the flow.
    var guards = [];
    a.regions.forEach(function (r) {
      r[0].forEach(function (v) {
        if (v === r[1]) return;
        out[v].push([r[1], "g" + guards.length]);
        guards.push([v, r[1], "g" + guards.length]);
      });
    });

    // Back edges: depth first from the initial node, then from every node
    // not reached yet, in order.
    var state = new Int8Array(n), back = {};
    for (var s0 = 0; s0 < n; s0++) {
      if (state[s0]) continue;
      var stack = [[s0, 0]];
      state[s0] = 1;
      while (stack.length) {
        var top = stack[stack.length - 1], u = top[0];
        if (top[1] >= out[u].length) { state[u] = 2; stack.pop(); continue; }
        var vq = out[u][top[1]++], v = vq[0];
        if (!state[v]) { state[v] = 1; stack.push([v, 0]); }
        else if (state[v] === 1) back[vq[1]] = true;
      }
    }
    var dag = [];
    edges.forEach(function (e, q) { if (e[0] !== e[1]) dag.push(back[q] ? [e[1], e[0], q] : [e[0], e[1], q]); });
    // A handler that leads back into what it protects (a loop) stays where
    // the flow puts it.
    var below = guards.filter(function (gd) { return !back[gd[2]]; });

    // Layers by the longest path.
    var succ = [], indeg = new Int32Array(n), layer = [];
    for (i = 0; i < n; i++) { succ.push([]); layer.push(0); }
    dag.concat(below).forEach(function (d) { succ[d[0]].push(d[1]); indeg[d[1]]++; });
    var fifo = [];
    for (i = 0; i < n; i++) if (!indeg[i]) fifo.push(i);
    for (var head = 0; head < fifo.length; head++) {
      var x = fifo[head];
      for (j = 0; j < succ[x].length; j++) {
        var y = succ[x][j];
        if (layer[x] + 1 > layer[y]) layer[y] = layer[x] + 1;
        if (--indeg[y] === 0) fifo.push(y);
      }
    }

    // Helper points of edges over more than one layer.
    var segs = [], chains = {}, total = n;
    dag.forEach(function (d) {
      var la = layer[d[0]], lb = layer[d[1]];
      // A back edge goes round the right of the whole; it needs no points.
      if (back[d[2]]) { chains[d[2]] = [d[0], d[1]]; return; }
      var chain = [d[0]];
      for (var q = 1; q < lb - la; q++) { layer.push(la + q); info.push({ w: 0, h: 0, L: cw, R: cw, H: 0 }); chain.push(total++); }
      chain.push(d[1]);
      for (q = 0; q + 1 < chain.length; q++) segs.push([chain[q], chain[q + 1]]);
      chains[d[2]] = chain;
    });
    // The edge of an exception leaves the lowest protected node (the last
    // of them on a tie) and runs down to its handler like any edge; only a
    // handler above it is reached round the right.
    var raised = a.regions.map(function (r) {
      var low = -1;
      r[0].forEach(function (v) { if (v !== r[1] && (low < 0 || layer[v] >= layer[low])) low = v; });
      if (low < 0 || layer[low] >= layer[r[1]]) return { low: low, chain: null };
      var chain = [low];
      for (var q = 1; q < layer[r[1]] - layer[low]; q++) { layer.push(layer[low] + q); info.push({ w: 0, h: 0, L: cw, R: cw, H: 0 }); chain.push(total++); }
      chain.push(r[1]);
      for (q = 0; q + 1 < chain.length; q++) segs.push([chain[q], chain[q + 1]]);
      return { low: low, chain: chain };
    });
    var preds = [], succs = [];
    for (i = 0; i < total; i++) { preds.push(null); succs.push(null); }
    segs.forEach(function (sg) {
      (preds[sg[1]] || (preds[sg[1]] = [])).push(sg[0]);
      (succs[sg[0]] || (succs[sg[0]] = [])).push(sg[1]);
    });
    var maxLayer = 0;
    for (i = 0; i < total; i++) if (layer[i] > maxLayer) maxLayer = layer[i];
    var rows = [];
    for (i = 0; i <= maxLayer; i++) rows.push([]);
    for (i = 0; i < total; i++) rows[layer[i]].push(i);

    // Order in the layers: four sweeps down and up by barycenters.
    var pos = new Float64Array(total);
    var order = function (row, other, adj) {
      for (var q = 0; q < other.length; q++) pos[other[q]] = q;
      var keyed = row.map(function (v, q) {
        var ns = adj[v], key = q;
        if (ns) { var sum = 0; for (var r = 0; r < ns.length; r++) sum += pos[ns[r]]; key = sum / ns.length; }
        return [key, q, v];
      });
      keyed.sort(function (a1, b1) { return a1[0] - b1[0] || a1[1] - b1[1]; });
      return keyed.map(function (t) { return t[2]; });
    };
    for (k = 0; k < 4; k++) {
      for (i = 1; i <= maxLayer; i++) rows[i] = order(rows[i], rows[i - 1], preds);
      for (i = maxLayer - 1; i >= 0; i--) rows[i] = order(rows[i], rows[i + 1], succs);
    }
    // Then neighbours in a layer swap places while that removes crossings
    // with the layers above and below.
    var crossings = function (u, v, adj) {
      // Crossings of the edges of u and v with u left of v.
      var c = 0, nu = adj[u], nv = adj[v];
      if (!nu || !nv) return 0;
      for (var a1 = 0; a1 < nu.length; a1++) for (var b1 = 0; b1 < nv.length; b1++) if (pos[nu[a1]] > pos[nv[b1]]) c++;
      return c;
    };
    for (var sweep = 0, swapped = true; swapped && sweep < 8; sweep++) {
      swapped = false;
      for (i = 0; i <= maxLayer; i++) {
        var row = rows[i];
        if (i > 0) rows[i - 1].forEach(function (v, q) { pos[v] = q; });
        var gain = function (u, v) {
          var c = 0;
          if (i > 0) c += crossings(u, v, preds) - crossings(v, u, preds);
          return c;
        };
        var below = function (u, v) {
          if (i >= maxLayer) return 0;
          rows[i + 1].forEach(function (w, q) { pos[w] = q; });
          var c = crossings(u, v, succs) - crossings(v, u, succs);
          if (i > 0) rows[i - 1].forEach(function (w, q) { pos[w] = q; });
          return c;
        };
        for (j = 0; j + 1 < row.length; j++) {
          if (gain(row[j], row[j + 1]) + below(row[j], row[j + 1]) > 0) {
            var t0 = row[j]; row[j] = row[j + 1]; row[j + 1] = t0; swapped = true;
          }
        }
      }
    }

    // Places: x at the mean of the neighbours in the layer above, then of
    // those below, then above again, as near as the nodes beside it let
    // it; y by the tallest node of the layer.
    var xs = new Float64Array(total), ys = new Float64Array(total);
    var placeRow = function (row, adj, first) {
      var right = -Infinity;
      row.forEach(function (v) {
        var f = info[v], ns = adj[v], desired = first ? -Infinity : xs[v];
        if (ns) { var sum = 0; for (var q = 0; q < ns.length; q++) sum += xs[ns[q]]; desired = sum / ns.length; }
        var xv = right === -Infinity ? Math.max(desired, f.L) : Math.max(desired, right + f.L);
        xs[v] = xv;
        right = xv + f.R + GAP_X;
      });
    };
    for (i = 0; i <= maxLayer; i++) placeRow(rows[i], preds, true);
    for (i = maxLayer - 1; i >= 0; i--) placeRow(rows[i], succs, false);
    for (i = 1; i <= maxLayer; i++) placeRow(rows[i], preds, false);
    // The outlines of protected regions: wider round the regions they
    // hold (see "A protected region" below).
    var sets = a.regions.map(function (r) {
      var m = {};
      r[0].forEach(function (v) { m[v] = true; });
      return m;
    });
    var holds = function (big, small) {
      if (a.regions[small][0].length >= a.regions[big][0].length) return false;
      return a.regions[small][0].every(function (v) { return sets[big][v]; });
    };
    var regionPad = a.regions.map(function (r, ri) {
      var inner = 0;
      a.regions.forEach(function (o, oi) { if (oi !== ri && holds(ri, oi)) inner++; });
      return p / 2 + inner * p;
    });
    var nodePad = {};
    a.regions.forEach(function (r, ri) { r[0].forEach(function (v) { nodePad[v] = Math.max(nodePad[v] || 0, regionPad[ri]); }); });
    // A gap between layers grows by the outlines round the nodes above
    // and below it, and by the edges that turn in it, so that each has a
    // track of its own (see "Tracks" below).
    var turning = [];
    for (i = 0; i <= maxLayer; i++) turning.push(0);
    segs.forEach(function (sg) { if (Math.abs(xs[sg[0]] - xs[sg[1]]) > 1e-6) turning[layer[sg[0]]]++; });
    var padIn = function (row) {
      var m2 = 0;
      row.forEach(function (v) { if (v < n) m2 = Math.max(m2, nodePad[v] || 0); });
      return m2;
    };
    var y0 = 0, rowTop = [], rowBottom = [];
    for (i = 0; i <= maxLayer; i++) {
      var rowH = 0;
      rows[i].forEach(function (v) { rowH = Math.max(rowH, info[v].H); });
      rows[i].forEach(function (v) { ys[v] = y0 + rowH / 2; });
      rowTop.push(y0);
      rowBottom.push(y0 + rowH);
      var more = padIn(rows[i]) + (i < maxLayer ? padIn(rows[i + 1]) : 0) + Math.max(0, turning[i] - 2) * lh / 2;
      y0 += rowH + GAP_Y + more;
    }
    var minX = Infinity, maxX = -Infinity;
    for (i = 0; i < total; i++) { minX = Math.min(minX, xs[i] - info[i].L); maxX = Math.max(maxX, xs[i] + info[i].R); }
    if (!(minX < Infinity)) { minX = 0; maxX = 0; }

    // The frame, its title and on its borders the parameters, the
    // messages of the contracts the method offers and its own effects that
    // it takes in (left), its result and those it gives out (right).
    var own = { ins: [], outs: [] };
    effectSides(a.messages, own.ins, own.outs);
    effectSides(a.effects, own.ins, own.outs);
    var params = a.params.map(function (t) { return { text: t, s: objectSize(t) }; })
      .concat(own.ins.map(function (t) { return { text: t, s: sideSize(t) }; }));
    var results = (a.result ? [{ text: a.result, s: objectSize(a.result) }] : [])
      .concat(own.outs.map(function (t) { return { text: t, s: sideSize(t) }; }));
    var pw = 0, rw = 0;
    params.forEach(function (q) { pw = Math.max(pw, q.s[0]); });
    results.forEach(function (q) { rw = Math.max(rw, q.s[0]); });
    var result = results.length ? { s: [rw, 0] } : null;
    var fx = pw / 2, fy = 0;
    // Back edges and the edges of exceptions to a handler above go round
    // the whole, each in a lane of its own: on the side of their source.
    // Edges from further out take the inner lanes, which turn nearer
    // their source and their target, so that no two of them cross.
    var middle = (minX + maxX) / 2, laneOf = {}, rightAsks = [], leftAsks = [];
    var ask = function (key, u) { (xs[u] < middle ? leftAsks : rightAsks).push([key, xs[u], layer[u]]); };
    edges.forEach(function (e, q) { if (chains[q] && back[q]) ask("e" + q, e[0]); });
    raised.forEach(function (rs, ri) { if (!rs.chain && rs.low >= 0) ask("r" + ri, rs.low); });
    rightAsks.sort(function (a1, b1) { return b1[1] - a1[1] || b1[2] - a1[2] || (a1[0] < b1[0] ? -1 : 1); });
    leftAsks.sort(function (a1, b1) { return a1[1] - b1[1] || b1[2] - a1[2] || (a1[0] < b1[0] ? -1 : 1); });
    rightAsks.forEach(function (t, q) { laneOf[t[0]] = q + 1; });
    leftAsks.forEach(function (t, q) { laneOf[t[0]] = -(q + 1); });
    var backs = rightAsks.length + leftAsks.length;
    var lanes = rightAsks.length ? (rightAsks.length + 1) * LANE : 0;
    var leftLanes = leftAsks.length ? (leftAsks.length + 1) * LANE : 0;
    var cx0 = fx + M + pw / 2 + leftLanes - minX, cy0 = fy + 2 * lh + M;
    var contentH = Math.max(0, y0 - GAP_Y);
    var stackH = function (list) { var t = 0; list.forEach(function (q, r) { t += q.s[1] + (r ? p : 0); }); return t; };
    contentH = Math.max(contentH, stackH(params), stackH(results));
    if (backs) contentH += GAP_Y;
    var fw = M + pw / 2 + leftLanes + (maxX - minX) + lanes + M + (result ? result.s[0] / 2 : 0);
    var fh = 2 * lh + M + contentH + M;
    var lay = {
      w: fx + fw + (result ? result.s[0] / 2 : 0), h: fh,
      frame: [fx, fy, fw, fh],
      nodes: [], edges: [], objects: [], regions: [], borders: []
    };
    for (i = 0; i < n; i++) {
      var f = info[i], nd = nodes[i], X = cx0 + xs[i], Y = cy0 + ys[i];
      lay.nodes.push({ x: X, y: Y, w: f.w, h: f.h });
      var side = function (list, left) {
        var hh = 0;
        list.forEach(function (t, q) { hh += sideSize(t)[1] + (q ? p : 0); });
        var oy = Y - hh / 2;
        list.forEach(function (t) {
          var o = sideSize(t);
          var ox = left ? X - f.w / 2 - OBJ_GAP - o[0] : X + f.w / 2 + OBJ_GAP;
          lay.objects.push({ x: ox, y: oy, w: o[0], h: o[1], text: t, node: i, input: left });
          oy += o[1] + p;
        });
      };
      side(f.sides.ins, true);
      side(f.sides.outs, false);
    }
    var py0 = cy0;
    params.forEach(function (q) {
      lay.borders.push({ x: fx - q.s[0] / 2, y: py0, w: q.s[0], h: q.s[1], text: q.text, input: true });
      py0 += q.s[1] + p;
    });
    var ry0 = cy0;
    results.forEach(function (q) {
      lay.borders.push({ x: fx + fw - q.s[0] / 2, y: ry0, w: q.s[0], h: q.s[1], text: q.text, input: false });
      ry0 += q.s[1] + p;
    });

    // Edges run vertically through the layers and horizontally only in the
    // gaps between them, where no node is.
    var top = function (v) { return v < n ? cy0 + ys[v] - info[v].h / 2 : cy0 + ys[v]; };
    var bottom = function (v) { return v < n ? cy0 + ys[v] + info[v].h / 2 : cy0 + ys[v]; };
    var laneRoute = function (u, v, sx, key) {
      var k = laneOf[key], f2 = 0.25 + 0.5 * Math.abs(k) / (backs + 1);
      var X = k > 0 ? cx0 + maxX + k * LANE : cx0 + minX + k * LANE, gs = cy0 + rowBottom[layer[u]] + GAP_Y * f2, gt = cy0 + rowTop[layer[v]] - GAP_Y * f2;
      var tx = cx0 + xs[v];
      var pts = [[sx, bottom(u)], [sx, gs], [X, gs], [X, gt], [tx, gt], [tx, top(v)]];
      flat(pts, 1, layer[u], true, false, 0);
      flat(pts, 3, layer[v] - 1, false, true, 0);
      return pts;
    };
    // The horizontal pieces of edges, by the gap between layers they run
    // in: piece `i` to `i + 1` of `pts`, whether the edge comes into it
    // from above and leaves it downwards, and how high it may run at most
    // (`first`). See "Tracks" below.
    var flats = [];
    var flat = function (pts, i, gap, inAbove, outDown, first) {
      flats.push({ pts: pts, i: i, gap: gap, xi: pts[i][0], xo: pts[i + 1][0], inAbove: inAbove, outDown: outDown, first: first, y: pts[i][1], n: flats.length });
    };
    // Down a chain from (sx, sy), turning in the gaps at `frac` of their
    // height (a first guess, see "Tracks"), the first time not before
    // `first`.
    var chainRoute = function (chain, sx, sy, frac, first) {
      var pts = [[sx, sy]];
      for (var c = 1; c < chain.length; c++) {
        var u = chain[c - 1], v = chain[c], ux = c === 1 ? sx : cx0 + xs[u], vx = cx0 + xs[v];
        var mid = cy0 + rowBottom[layer[u]] + GAP_Y * frac;
        if (c === 1 && first) mid = Math.min(Math.max(mid, first), top(v) - lh / 2);
        if (Math.abs(ux - vx) > 1e-9) {
          pts.push([ux, mid]);
          pts.push([vx, mid]);
          flat(pts, pts.length - 2, layer[u], true, true, c === 1 && first ? first : 0);
        }
        pts.push([vx, top(v)]);
        if (c < chain.length - 1) pts.push([vx, bottom(v)]);
      }
      return pts;
    };
    edges.forEach(function (e, q) {
      var chain = chains[q];
      if (!chain) return;
      var pts = back[q] ? laneRoute(e[0], e[1], cx0 + xs[e[0]], "e" + q) : chainRoute(chain, cx0 + xs[chain[0]], bottom(chain[0]), 0.5);
      lay.edges.push({ pts: pts, guard: e[2] });
    });

    // A protected region: dashed outlines round its nodes, wider round the
    // regions it holds; one outline for as many of them as no other node
    // lies among (top to bottom, each joins the first outline it can).
    // And the exception's edge from its lowest node, beside the flow that
    // leaves it, to the handler.
    // An exception's edge leaves its node on the side of the handler (where
    // the handler is straight below, away from the flow), and turns below
    // the edges of the flow. Of the edges that leave one side of a node,
    // the one to the nearest handler leaves nearest the middle and turns
    // lowest, so that none of them crosses another.
    var sideOf = {}, rankOf = {}, bySide = {};
    raised.forEach(function (rs, ri) {
      if (rs.low < 0) return;
      var x0 = xs[rs.low], dx = rs.chain ? xs[rs.chain[1]] - x0 : 1, side = dx < -1e-6 ? -1 : 1;
      if (Math.abs(dx) <= 1e-6) {
        var right = false;
        edges.forEach(function (e, q) { if (e[0] === rs.low && !back[q] && chains[q] && xs[chains[q][1]] > x0 + 1e-6) right = true; });
        side = right ? -1 : 1;
      }
      sideOf[ri] = side;
      var k3 = rs.low + ":" + side;
      (bySide[k3] || (bySide[k3] = [])).push([Math.abs(dx), ri]);
    });
    Object.keys(bySide).forEach(function (k3) {
      bySide[k3].sort(function (a1, b1) { return a1[0] - b1[0] || a1[1] - b1[1]; }).forEach(function (t, q) { rankOf[t[1]] = q; });
    });
    a.regions.forEach(function (r, ri) {
      var pad = regionPad[ri];
      var rect = function (v) { var nn = lay.nodes[v]; return [nn.x - nn.w / 2 - pad, nn.y - nn.h / 2 - pad, nn.w + 2 * pad, nn.h + 2 * pad]; };
      var clear = function (b) {
        for (var v = 0; v < n; v++) {
          if (sets[ri][v]) continue;
          var nn = lay.nodes[v];
          if (nn.x + nn.w / 2 > b[0] && nn.x - nn.w / 2 < b[2] && nn.y + nn.h / 2 > b[1] && nn.y - nn.h / 2 < b[3]) return false;
        }
        return true;
      };
      var groups = [];
      r[0].slice().sort(function (u, v) { return lay.nodes[u].y - lay.nodes[v].y || lay.nodes[u].x - lay.nodes[v].x || u - v; }).forEach(function (v) {
        var b = rect(v), c = [b[0], b[1], b[0] + b[2], b[1] + b[3]];
        for (var q = 0; q < groups.length; q++) {
          var gq = groups[q], u = [Math.min(gq[0], c[0]), Math.min(gq[1], c[1]), Math.max(gq[2], c[2]), Math.max(gq[3], c[3])];
          if (clear(u)) { groups[q] = u; return; }
        }
        groups.push(c);
      });
      var boxes = groups.map(function (c) { return [c[0], c[1], c[2] - c[0], c[3] - c[1]]; });
      var rs = raised[ri], low = lay.nodes[rs.low], rank = rankOf[ri] || 0;
      var sx = low.x + (sideOf[ri] || 1) * Math.min(low.w / 4 + rank * 2 * cw, low.w / 2 - p);
      var sy = low.y + low.h / 2 + pad;
      groups.forEach(function (c) { if (c[0] <= sx && sx <= c[2] && c[1] <= sy && sy <= c[3]) sy = c[3]; });
      // Room for the zigzag where the edge leaves the region.
      var pts = rs.chain ? chainRoute(rs.chain, sx, sy, Math.max(0.55, 0.75 - 0.1 * rank), sy + 1.5 * lh) : laneRoute(rs.low, r[1], sx, "r" + ri);
      if (!rs.chain) pts[0] = [sx, sy];
      // The exceptions go above the handler, on the side of its edge that
      // no turn of it comes from (left where it comes straight down, and
      // where guards of other edges or the condition of a decision stand on
      // the right), as far as the next node or edge on that side.
      var hx = pts[pts.length - 1][0], from = pts.length >= 3 ? pts[pts.length - 3][0] : hx;
      var guarded = edges.some(function (e) { return e[1] === r[1] && e[2]; });
      var left = guarded || nodes[r[1]][0] === "decision" || !(from < hx - 1e-6);
      var room = left ? hx - (cx0 + minX - leftLanes) : cx0 + maxX + lanes - hx;
      rows[layer[r[1]]].forEach(function (v) {
        if (v >= n || v === r[1]) return;
        if (left && xs[v] < xs[r[1]]) room = Math.min(room, hx - (cx0 + xs[v] + info[v].R));
        if (!left && xs[v] > xs[r[1]]) room = Math.min(room, cx0 + xs[v] - info[v].L - hx);
      });
      // Nor past an edge that runs down beside the handler.
      var ty = pts[pts.length - 1][1] - lh / 2;
      lay.edges.concat(lay.regions).forEach(function (e) {
        for (var q = 0; q + 1 < e.pts.length; q++) {
          var a1 = e.pts[q], b1 = e.pts[q + 1];
          if (Math.abs(a1[0] - b1[0]) > 1e-6 || Math.min(a1[1], b1[1]) > ty || Math.max(a1[1], b1[1]) < ty) continue;
          var d = left ? hx - a1[0] : a1[0] - hx;
          if (d > 1e-6) room = Math.min(room, d);
        }
      });
      lay.regions.push({ boxes: boxes, pts: pts, text: r[2], left: left, cols: Math.max(8, Math.floor((room - 2 * p - lh / 2) / cw)) });
    });

    // Tracks: in each gap between layers, the horizontal pieces of edges
    // run at heights of their own, except pieces that leave the same point
    // (a fork) or reach the same point (a join), which share one. The
    // order of the tracks from top to bottom is the one with the fewest
    // crossings: a piece crosses a lower one where its way down passes
    // through it, and a higher one where its way in from above does.
    var inside = function (x, sg) {
      var lo = Math.min(sg.xi, sg.xo), hi = Math.max(sg.xi, sg.xo);
      return x > lo + 1e-6 && x < hi - 1e-6;
    };
    var crossing = function (A, B) {
      return (A.outDown && inside(A.xo, B) ? 1 : 0) + (!A.inAbove && inside(A.xi, B) ? 1 : 0) +
        (B.inAbove && inside(B.xi, A) ? 1 : 0) + (!B.outDown && inside(B.xo, A) ? 1 : 0);
    };
    var byGap = {};
    flats.forEach(function (sg) { (byGap[sg.gap] || (byGap[sg.gap] = [])).push(sg); });
    Object.keys(byGap).forEach(function (gk) {
      var list = byGap[gk], parent = list.map(function (sg, q) { return q; });
      var find = function (q) { while (parent[q] !== q) q = parent[q] = parent[parent[q]]; return q; };
      for (var q1 = 0; q1 < list.length; q1++) {
        for (var q2 = q1 + 1; q2 < list.length; q2++) {
          var A = list[q1], B = list[q2];
          var fork = A.inAbove === B.inAbove && Math.abs(A.xi - B.xi) < 1e-6;
          var join = A.outDown === B.outDown && Math.abs(A.xo - B.xo) < 1e-6;
          if (fork || join) parent[find(q2)] = find(q1);
        }
      }
      var groups = [], at = {};
      list.forEach(function (sg, q) {
        var r0 = find(q);
        if (at[r0] === undefined) { at[r0] = groups.length; groups.push({ segs: [], y: sg.y, n: sg.n }); }
        var gr = groups[at[r0]];
        gr.segs.push(sg);
        gr.y = Math.min(gr.y, sg.y);
      });
      groups.sort(function (a1, b1) { return a1.y - b1.y || a1.n - b1.n; });
      var m = groups.length, cost = [];
      for (var g1 = 0; g1 < m; g1++) {
        cost.push([]);
        for (var g2 = 0; g2 < m; g2++) {
          var cc = 0;
          if (g1 !== g2) groups[g1].segs.forEach(function (A) { groups[g2].segs.forEach(function (B) { cc += crossing(A, B); }); });
          cost[g1].push(cc);
        }
      }
      var total = function (ord) {
        var t = 0;
        for (var i1 = 0; i1 < ord.length; i1++) for (var i2 = i1 + 1; i2 < ord.length; i2++) t += cost[ord[i1]][ord[i2]];
        return t;
      };
      var best = groups.map(function (gr, q) { return q; }), bestCost = total(best);
      if (m <= 6) {
        // Every order, the first one found with the fewest crossings.
        var perm = function (pre, rest) {
          if (!rest.length) { var t = total(pre); if (t < bestCost) { bestCost = t; best = pre; } return; }
          rest.forEach(function (x, q) { perm(pre.concat([x]), rest.slice(0, q).concat(rest.slice(q + 1))); });
        };
        perm([], best.slice());
      } else {
        // Neighbours swapped while that removes crossings.
        for (var better = true; better;) {
          better = false;
          for (var i3 = 0; i3 + 1 < m; i3++) {
            if (cost[best[i3 + 1]][best[i3]] < cost[best[i3]][best[i3 + 1]]) {
              var tmp = best[i3]; best[i3] = best[i3 + 1]; best[i3 + 1] = tmp; better = true;
            }
          }
        }
      }
      // Between the outlines of regions that reach into the gap.
      var b0 = cy0 + rowBottom[+gk], b1 = +gk < maxLayer ? cy0 + rowTop[+gk + 1] : b0 + GAP_Y;
      var base = b0, end = b1 - 0.25 * GAP_Y;
      lay.regions.forEach(function (rg) {
        rg.boxes.forEach(function (b) {
          var low = b[1] + b[3];
          if (low > b0 && low < b1) base = Math.max(base, low + p / 2);
          if (b[1] > b0 && b[1] < b1) end = Math.min(end, b[1] - p / 2);
        });
      });
      if (end - base < lh / 2) { base = b0; end = b1 - 0.25 * GAP_Y; }
      best.forEach(function (gi, t) {
        // The lowest quarter of the gap stays free for the guards above
        // the nodes below.
        var y = base + (end - base) * (t + 1) / (m + 1);
        groups[gi].segs.forEach(function (sg) {
          var ys2 = Math.min(Math.max(y, sg.first || -Infinity), b1 - lh / 2);
          sg.pts[sg.i][1] = ys2;
          sg.pts[sg.i + 1][1] = ys2;
        });
      });
    });
    return lay;
  }

  // Draws an activity into the area [x, y, w, h] of `parent`, as drawFlow
  // draws a sequence: as large as fits but no larger than its own units.
  // `chain` holds the activities it is drawn in and `path` the place of
  // its node in them (see "Zooming into calls").
  function drawActivity(found, parent, area, unit, at, view, title, chain, path) {
    chain = (chain || []).concat([found.key]);
    path = path || "";
    var a = found.activity, lay = found.layout;
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var fs = Math.min(area[2] / lay.w, area[3] / lay.h, 1);
    if (!(fs > 0)) return;
    var x0 = area[0] + (area[2] - lay.w * fs) / 2, y0 = area[1];
    var k = unit * fs, px = k * cam.k;
    if (2 * lh * px < FLOW_ROW_PX || flowNodes >= FLOW_MAX_NODES) return;
    var g = el("g", { transform: "translate(" + x0 + "," + y0 + ") scale(" + fs + ")", "class": "activity" }, parent);
    // A click on the activity outside its nodes picks its method.
    var owner = keyElement(found.m);
    g.__pick = pickOf(null, owner, null);
    var showText = f * px >= TEXT_PX;
    var wx = at.x + x0 * unit, wy = at.y + y0 * unit;
    var visible = function (ux, uy, uw, uh) {
      var X = wx + ux * k, Y = wy + uy * k;
      return !(X > view.x + view.w || Y > view.y + view.h || X + uw * k < view.x || Y + uh * k < view.y);
    };
    // Shapes around the whole screen are left out: deep inside, the outer
    // ones are millions of pixels large, and their dashes and strokes cost
    // the browser seconds.
    var around = function (ux, uy, uw, uh) {
      var X = wx + ux * k, Y = wy + uy * k;
      return X <= view.x && Y <= view.y && X + uw * k >= view.x + view.w && Y + uh * k >= view.y + view.h;
    };
    var fr = lay.frame;
    if (!around(fr[0], fr[1], fr[2], fr[3])) el("rect", { x: fr[0], y: fr[1], width: fr[2], height: fr[3], rx: p, "class": "act-frame" }, g);
    if (showText && visible(fr[0], fr[1], fr[2], 2 * lh)) {
      flowText({ x: fr[0] + p, y: fr[1] + lh, "class": "line act-title" }, g, "act " + title, Math.floor((fr[2] - 2 * p) / cw));
    }
    flowNodes += 2;
    lay.regions.forEach(function (r) {
      r.boxes.forEach(function (b) {
        if (visible(b[0], b[1], b[2], b[3]) && !around(b[0], b[1], b[2], b[3])) el("rect", { x: b[0], y: b[1], width: b[2], height: b[3], rx: p, "class": "act-region" }, g);
      });
      // The exception's edge, with a zigzag where it leaves the region.
      var q0 = r.pts[0], q1 = r.pts[1], dz = Math.min(q1[1] - q0[1], 2 * lh), my = q0[1] + dz / 2, z = dz / 4;
      var pts = [q0, [q0[0], my - z], [q0[0] + z, my], [q0[0] - z, my], [q0[0], my + z]].concat(r.pts.slice(1));
      el("polyline", { points: pts.map(function (q) { return q[0] + "," + q[1]; }).join(" "), "class": "act-exception", "marker-end": "url(#m-flow)" }, g);
      // The exceptions beside the last piece, just above the handler.
      var last = r.pts[r.pts.length - 1];
      if (showText) {
        var at = r.left ? { x: last[0] - p - lh / 2, y: last[1] - p, "text-anchor": "end" } : { x: last[0] + p + lh / 2, y: last[1] - p };
        at["class"] = "line act-guard";
        flowText(at, g, r.text, r.cols);
      }
      flowNodes += 3 + r.boxes.length;
    });
    lay.edges.forEach(function (e) {
      if (flowNodes >= FLOW_MAX_NODES) return;
      var x1 = Infinity, y1 = Infinity, x2 = -Infinity, y2 = -Infinity;
      e.pts.forEach(function (q) { x1 = Math.min(x1, q[0]); y1 = Math.min(y1, q[1]); x2 = Math.max(x2, q[0]); y2 = Math.max(y2, q[1]); });
      if (!visible(x1, y1, x2 - x1, y2 - y1)) return;
      flowNodes++;
      el("polyline", { points: e.pts.map(function (q) { return q[0] + "," + q[1]; }).join(" "), "class": "act-edge", "marker-end": "url(#m-flow)" }, g);
      if (e.guard && showText) {
        // Beside the last piece, just above the node it leads to.
        flowNodes++;
        var end = e.pts[e.pts.length - 1];
        flowText({ x: end[0] + p, y: end[1] - p, "class": "line act-guard" }, g, "[" + e.guard + "]", ACTIVITY_GUARD_COLS);
      }
    });
    lay.nodes.forEach(function (nn, i) {
      if (flowNodes >= FLOW_MAX_NODES || !visible(nn.x - nn.w / 2, nn.y - nn.h / 2, nn.w, nn.h)) return;
      flowNodes += 2;
      var inner = { h: found.h, chain: chain, path: path + "/" + i, unit: k, at: { x: wx, y: wy }, view: view };
      inner.pick = nodePick(a.nodes[i], inner.path, owner);
      var oa = openArea(nn);
      nodeRects[inner.path] = [wx + oa[0] * k, wy + oa[1] * k, oa[2] * k, oa[3] * k];
      var open = showText ? opening(a.nodes[i], nn, inner) : null;
      if (!open || !around(nn.x - nn.w / 2, nn.y - nn.h / 2, nn.w, nn.h)) {
        drawActivityNode(a.nodes[i], nn, g, showText && !open, inner.pick);
        if (open) drawTag(a.nodes[i], nn, g).__pick = inner.pick;
      }
      if (open) open();
    });
    lay.objects.forEach(function (o) {
      if (flowNodes >= FLOW_MAX_NODES || !visible(o.x, o.y, o.w, o.h)) return;
      flowNodes += 3;
      var nn = lay.nodes[o.node], ef = o.text.effect, cy = o.y + (ef ? 0.95 * metrics.line_height : o.h / 2);
      var line = o.input ? [o.x + o.w, cy, nn.x - nn.w / 2, cy] : [nn.x + nn.w / 2, cy, o.x, cy];
      if (ef) {
        el("line", { x1: line[0], y1: line[1], x2: line[2], y2: line[3], "class": "act-ext" + (ef[4] ? " deep" : ""), "marker-end": "url(#m-ext)" }, g);
        drawEffect(o, g, showText, px);
      } else if (o.text.more) {
        if (showText) flowText({ x: o.x + o.w / 2, y: cy + f / 2 - 2, "class": "line act-effect-tech", "text-anchor": "middle" }, g, "+ " + o.text.more + " more", OBJECT_COLS);
      } else {
        el("line", { x1: line[0], y1: line[1], x2: line[2], y2: line[3], "class": "act-data", "marker-end": "url(#m-data)" }, g);
        el("rect", { x: o.x, y: o.y, width: o.w, height: o.h, "class": "act-object" }, g);
        if (showText) objectText(o, g);
      }
    });
    // A parameter (left, in order) or the result (right) is picked as
    // itself: the panel shows that value (see paramPanel).
    var lefts = 0;
    lay.borders.forEach(function (o) {
      var isParam = typeof o.text === "string";
      var index = isParam && o.x + o.w / 2 < fr[0] + fr[2] / 2 ? lefts++ : -1;
      if (!visible(o.x, o.y, o.w, o.h)) return;
      flowNodes += 2;
      if (o.text.effect) { drawEffect(o, g, showText, px); return; }
      if (o.text.more) {
        if (showText) flowText({ x: o.x + o.w / 2, y: o.y + o.h / 2 + f / 2 - 2, "class": "line act-effect-tech", "text-anchor": "middle" }, g, "+ " + o.text.more + " more", OBJECT_COLS);
        return;
      }
      var pick = has(owner) ? { node: path + ":" + found.h + ":" + found.m + "/pin" + index, element: owner, go: null, param: { i: index, type: o.text } } : null;
      el("rect", { x: o.x, y: o.y, width: o.w, height: o.h, "class": "act-param" + mark(pick) }, g).__pick = pick;
      if (showText) objectText(o, g, pick);
    });
  }

  function drawActivityNode(nd, nn, g, showText, pick) {
    var lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var x = nn.x, y = nn.y, w = nn.w, h = nn.h, kind = nd[0];
    if (kind === "initial") { el("circle", { cx: x, cy: y, r: h / 2, "class": "act-initial" }, g).__pick = pick; return; }
    if (kind === "final") {
      el("circle", { cx: x, cy: y, r: h / 2, "class": "act-final" + mark(pick) }, g).__pick = pick;
      el("circle", { cx: x, cy: y, r: h / 4, "class": "act-initial" }, g).__pick = pick;
      return;
    }
    if (kind === "merge" || kind === "decision") {
      el("path", { d: "M" + x + "," + (y - h / 2) + "l" + w / 2 + "," + h / 2 + "l" + (-w / 2) + "," + h / 2 + "l" + (-w / 2) + "," + (-h / 2) + "z", "class": "act-decision" + mark(pick) }, g).__pick = pick;
      if (kind === "decision" && showText) {
        var cond = nd[6] ? "computed" + (has(nd[1]) ? " (line " + nd[1] + ")" : "") : nd[2];
        flowText({ x: x + w / 2 + p, y: y - p, "class": "line act-guard" + (nd[6] ? " computed" : "") }, g, cond, ACTIVITY_COLS).__pick = pick;
      }
      return;
    }
    var cls = kind === "object" ? "act-object" : "act-node kind-" + kind + (endsAll(nd) ? " ends" : "");
    el("rect", { x: x - w / 2, y: y - h / 2, width: w, height: h, rx: kind === "object" ? 0 : p, "class": cls + mark(pick) }, g).__pick = pick;
    var rows = nodeRows(nd);
    if (showText) {
      rows.forEach(function (r, q) {
        flowText({ x: x, y: y - (rows.length * lh) / 2 + lh * (q + 1) + f * 0.15 - lh / 2, "class": "line act-text" + r.cls, "text-anchor": "middle" }, g, r.text, ACTIVITY_COLS).__pick = pick;
      });
    }
    // A call behaviour action has the rake.
    if (kind === "action") {
      var rx = x + w / 2 - p, ry = y + h / 2 - p;
      el("path", { d: "M" + (rx - 6) + "," + ry + "v-4h8v4M" + (rx - 2) + "," + (ry - 4) + "v-4", "class": "act-rake" }, g).__pick = pick;
    }
  }

  // ---- Zooming into calls ----

  // Once a node is large enough on screen, an action draws the activity of
  // the method it calls, a lambda that of its body, and an internal step
  // its calls one after the other, each helper among them with its
  // activity. They are drawn small in the node as it is (the layout around
  // it does not change): its text becomes a small tag at its top, and the
  // rest of the node holds what it calls; so on inside those, as deep as
  // one zooms. A call of an activity that the node is already inside of
  // shows "↻" instead.
  //
  // What a node holds is drawn in a layer of its own (deepSvg), each part
  // placed in screen units by a transform worked out here in double
  // precision. Once what a node holds fills the screen, the camera enters
  // it as a room: from then on its units are the room's (see enterRoom),
  // and only the room is drawn, so that no zoom is too deep for the
  // precision of numbers. Zoomed out until the room no longer fills the
  // screen, the camera leaves it again. A node where the application
  // leaves itself by a contract (a request, a message, a table) names it
  // and holds nothing.
  var MAP_MAX_K = 1e5;
  // The room the camera is in, or null for the map: its place and size in
  // the units of the room around it (ox, oy, unit; w, h), the path of the
  // node that opened it, and what it holds.
  var room = null;
  // The deepest opened node that fills the screen in this redraw.
  var entering = null;
  // The world rects of the drawn nodes of activities, by path.
  var nodeRects = {};
  // The tag's text, as a share of the text's size.
  var TAG_SCALE = 0.4;

  // The area of a node below its tag, in its activity's units.
  function openArea(nn) {
    var lh = metrics.line_height, p = metrics.padding;
    var top = TAG_SCALE * lh + p / 4;
    return [nn.x - nn.w / 2 + p / 2, nn.y - nn.h / 2 + top, nn.w - p, nn.h - top - p / 2];
  }

  // Whether a node opens: once its area is FLOW_PX wide on screen and the
  // tag that its text becomes is readable.
  function bigEnough(area, unit) {
    return area[2] * unit * cam.k >= FLOW_PX && area[3] > 0 && metrics.font_size * TAG_SCALE * unit * cam.k >= TEXT_PX;
  }

  // Whether something of `size` ([w, h]) fitted into `area` has rows of
  // FLOW_ROW_PX on screen.
  function rowsShown(size, area, unit) {
    var fs = Math.min(area[2] / size[0], area[3] / size[1], 1);
    return 2 * metrics.line_height * unit * fs * cam.k >= FLOW_ROW_PX;
  }

  // What node `nd` (at `nn`) draws inside: a function that draws it, or
  // null if it stays closed.
  function opening(nd, nn, inner) {
    var kind = nd[0], area = openArea(nn);
    if (!bigEnough(area, inner.unit)) return null;
    if (kind === "action" && has(nd[6][0]) && has(nd[3])) return activityOpening(nd[6][0], String(nd[3]), nd[2] || "", area, inner);
    if (kind === "lambda" && has(nd[6][0])) return activityOpening(refFile(inner.h, nd[6][0]), refKey(nd[6][0]), "λ", area, inner);
    if ((kind === "internal" || kind === "prepare") && nd[6][2] && nd[6][2].length && !endsAll(nd)) {
      var steps = nd[6][2];
      if (!rowsShown(stepsSize(steps).size, area, inner.unit)) return null;
      var t = { type: "steps", h: inner.h, steps: steps, chain: inner.chain };
      return function () { drawTarget(t, area, inner); };
    }
    return null;
  }

  // The activity with key `m` in file `h`, drawn into `area`.
  function activityOpening(h, m, title, area, inner) {
    var t = { type: "activity", h: h, m: m, title: title, chain: inner.chain };
    if (inner.chain.indexOf(h + ":" + m) >= 0) t.type = "recursive";
    else {
      var found = activityIn(h, m);
      if (!found || !rowsShown([found.layout.w, found.layout.h], area, inner.unit)) return null;
    }
    return function () { drawTarget(t, area, inner); };
  }

  // Draws what an opened node holds (`t`) into `area`, in a group of the
  // layer with its origin at the area's corner.
  function drawTarget(t, area, inner) {
    var X = inner.at.x + area[0] * inner.unit, Y = inner.at.y + area[1] * inner.unit;
    var W = area[2] * inner.unit, H = area[3] * inner.unit;
    if (t.type !== "recursive" && !(room && inner.path === room.path) && fillsScreen(X, Y, W, H)) {
      entering = { ox: X, oy: Y, unit: inner.unit, w: area[2], h: area[3], path: inner.path, target: t };
    }
    var g = el("g", { transform: "translate(" + (X - cam.x) * cam.k + "," + (Y - cam.y) * cam.k + ") scale(" + inner.unit * cam.k + ")", "class": "act-inner" }, deep, inner.path);
    g.__pick = inner.pick || null;
    var local = { h: inner.h, chain: inner.chain, path: inner.path, unit: inner.unit, at: { x: X, y: Y }, view: inner.view };
    if (t.type === "recursive") {
      var f = metrics.font_size;
      flowText({ x: area[2] / 2, y: Math.min(area[3], f) * 0.9, "class": "line act-recursive", "text-anchor": "middle" }, g, "↻", 2);
    } else if (t.type === "steps") {
      drawSteps(t.steps, g, [0, 0, area[2], area[3]], local);
    } else {
      var found = activityIn(t.h, t.m);
      if (found) drawActivity(found, g, [0, 0, area[2], area[3]], inner.unit, local.at, inner.view, t.title, t.chain, inner.path);
    }
  }

  // Whether a rect (in the camera's units) covers the whole screen.
  function fillsScreen(x, y, w, h) {
    var s = size();
    return x <= cam.x && y <= cam.y && x + w >= cam.x + s.w / cam.k && y + h >= cam.y + s.h / cam.k;
  }

  // The camera enters a room: its units become the room's.
  function enterRoom(r) {
    r.parent = room;
    room = r;
    cam = { x: (cam.x - r.ox) / r.unit, y: (cam.y - r.oy) / r.unit, k: cam.k * r.unit };
    drawn = null;
    writeHash();
  }

  // The camera leaves the rooms that no longer fill the screen.
  function leaveRooms() {
    var left = false;
    while (room && !fillsScreen(0, 0, room.w, room.h)) { leaveRoom(); left = true; }
    if (left) { drawn = null; writeHash(); }
  }

  function leaveRoom() {
    var r = room;
    cam = { x: r.ox + cam.x * r.unit, y: r.oy + cam.y * r.unit, k: cam.k / r.unit };
    room = r.parent;
  }

  // Back to the map's units, as before a flight.
  function toMap() {
    if (!room) return;
    while (room) leaveRoom();
    drawn = null;
  }

  // The rooms from the outermost in, for the browser's history, and back.
  function roomList() {
    var list = [];
    for (var r = room; r; r = r.parent) list.unshift({ ox: r.ox, oy: r.oy, unit: r.unit, w: r.w, h: r.h, path: r.path, target: r.target });
    return list;
  }

  function setRooms(list) {
    room = null;
    (list || []).forEach(function (r) { room = { parent: room, ox: r.ox, oy: r.oy, unit: r.unit, w: r.w, h: r.h, path: r.path, target: r.target }; });
    drawn = null;
  }

  // Enters the rooms of `path` (see writeHash) from the behaviour box on
  // screen: zooms onto each node on the way until the camera is in it, as
  // files load.
  //
  // A node opens only once the file with what it holds has loaded, which
  // can take a while on a busy machine; until then a step does not get
  // the camera further in. Only steps that wait for nothing count against
  // the limit, and the whole descent gives up after DESCEND_MS.
  var DESCEND_MS = 30000;
  function descend(path, done) {
    var tries = 0, start = performance.now();
    var step = function () {
      var here = room ? room.path : null;
      if (here === path || tries > 200 || performance.now() - start > DESCEND_MS) { if (done) done(); return; }
      var parts = path.split("/"), next = null;
      for (var i = 2; i <= parts.length; i++) {
        var p = parts.slice(0, i).join("/");
        if (here === null || p.length > here.length) { next = p; break; }
      }
      var r = next && nodeRects[next];
      if (r) {
        var s = size(), k = Math.max(s.w / r[2], s.h / r[3]) * 1.02;
        cam = { k: k, x: r[0] + r[2] / 2 - s.w / 2 / k, y: r[1] + r[3] / 2 - s.h / 2 / k };
      }
      draw();
      var moved = (room ? room.path : null) !== here;
      var waits = loadingCount > 0 || Object.keys(activityLoading).length > 0;
      if (!moved && !waits) tries++;
      setTimeout(step, moved ? 0 : 50);
    };
    step();
  }


  // A node's text as a small tag at its top left.
  function drawTag(nd, nn, g) {
    var p = metrics.padding, f = metrics.font_size, cw = metrics.char_width;
    var cols = Math.floor((nn.w - p) / (cw * TAG_SCALE));
    var tg = el("g", { transform: "translate(" + (nn.x - nn.w / 2 + p / 2) + "," + (nn.y - nn.h / 2) + ") scale(" + TAG_SCALE + ")" }, g);
    return flowText({ x: 0, y: f, "class": "line act-text act-tag" }, tg, nodeText(nd)[0] || "", cols);
  }

  // The calls of an internal step, top to bottom: each as wide as the
  // widest, as high as its lines (its label broken into lines that fit,
  // then why the map ends there or how it leaves), and their size together.
  function stepsSize(steps) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding;
    var gap = 1.5 * lh, cols = 0, boxes = [], y = 0;
    steps.forEach(function (st) {
      var rows = stepRows(st);
      rows.forEach(function (r) { cols = Math.max(cols, r.text.length); });
      var h = Math.max(2, rows.length + 0.6) * lh;
      boxes.push({ y: y, h: h, rows: rows });
      y += h + gap;
    });
    var w = (Math.min(ACTIVITY_COLS, cols) + 2) * cw + 2 * p;
    return { w: w, boxes: boxes, gap: gap, size: [w, y - gap] };
  }

  // The lines of a call of an internal step, each with its class.
  function stepRows(st) {
    var rows = [], two = stepSecond(st);
    wrap(st[0], ACTIVITY_COLS).forEach(function (t) { rows.push({ text: t, cls: "" }); });
    if (two) wrap(two, ACTIVITY_COLS).forEach(function (t) { rows.push({ text: t, cls: has(st[3]) ? " act-ends" : " act-leaves" }); });
    return rows;
  }

  // The second line of a call of an internal step: why the map ends there,
  // if it does, else the contracts by which it leaves.
  function stepSecond(st) { return has(st[3]) ? endText(st[3]) : stepLeaves(st); }

  // The contracts by which a call of an internal step leaves, as a line.
  // "→" for its own effects, "⇣" for those further in, and how many more.
  function stepLeaves(st) {
    var list = st[2];
    if (!list || !list.length) return "";
    var items = list.filter(function (e) { return typeof e !== "number"; });
    var total = list.length > items.length ? list[list.length - 1] : items.length;
    var first = items[0], text = (first[4] ? "⇣ " : "→ ") + first[0] + (first[1] ? " (" + first[1] + ")" : "");
    return total > 1 ? text + " +" + (total - 1) : text;
  }

  // The calls of an internal step, top to bottom, as large as fits.
  function drawSteps(steps, g, area, inner) {
    var lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var z = stepsSize(steps), w = z.size[0], h = z.size[1], gap = z.gap, sw = z.w;
    var fs = Math.min(area[2] / w, area[3] / h, 1);
    var k = inner.unit * fs;
    var x0 = area[0] + (area[2] - w * fs) / 2, y0 = area[1];
    var sg = el("g", { transform: "translate(" + x0 + "," + y0 + ") scale(" + fs + ")", "class": "act-steps" }, g);
    var wx = inner.at.x + x0 * inner.unit, wy = inner.at.y + y0 * inner.unit, view = inner.view;
    var showText = f * k * cam.k >= TEXT_PX;
    steps.forEach(function (st, q) {
      var bx = z.boxes[q], y = bx.y, sh = bx.h, Y = wy + y * k;
      var shown = !(wx > view.x + view.w || Y > view.y + view.h || wx + sw * k < view.x || Y + sh * k < view.y);
      if (q > 0 && shown) el("line", { x1: sw / 2, y1: y - gap + 2, x2: sw / 2, y2: y - 2, "class": "act-edge", "marker-end": "url(#m-flow)" }, sg);
      if (shown && flowNodes < FLOW_MAX_NODES) {
        flowNodes += 3;
        var nn = { x: sw / 2, y: y + sh / 2, w: sw, h: sh };
        var sub = { h: inner.h, chain: inner.chain, path: inner.path + "/s" + q, unit: k, at: { x: wx, y: wy }, view: view };
        // A call of a helper picks the helper, any other the method that
        // makes it.
        var helper = has(st[1]) ? keyElement(refKey(st[1])) : null;
        sub.pick = pickOf(sub.path, has(helper) ? helper : ownerOf(inner.chain), has(st[1]) ? "zoom" : null);
        var sa = openArea(nn);
        nodeRects[sub.path] = [wx + sa[0] * k, wy + sa[1] * k, sa[2] * k, sa[3] * k];
        var open = showText && has(st[1]) && bigEnough(sa, k) ? activityOpening(refFile(inner.h, st[1]), refKey(st[1]), st[0], sa, sub) : null;
        var big = wx <= view.x && Y <= view.y && wx + sw * k >= view.x + view.w && Y + sh * k >= view.y + view.h;
        if (has(st[3]) && sub.pick) sub.pick.ends = [{ label: st[0], reason: st[3] }];
        if (!big) el("rect", { x: 0, y: y, width: sw, height: sh, rx: p, "class": "act-node kind-step" + (has(st[1]) ? " helper" : "") + (has(st[3]) ? " ends" : "") + mark(sub.pick) }, sg).__pick = sub.pick;
        if (open) {
          if (!big) drawTag(["step", null, st[0]], nn, sg).__pick = sub.pick;
          open();
        } else if (showText) {
          bx.rows.forEach(function (r, i) {
            flowText({ x: sw / 2, y: y + sh / 2 - (bx.rows.length * lh) / 2 + lh * (i + 1) + f * 0.15 - lh / 2, "class": "line act-text" + r.cls, "text-anchor": "middle" }, sg, r.text, ACTIVITY_COLS).__pick = sub.pick;
          });
        }
      }
    });
  }

  // The topmost element of the layer at a point of the screen that a click
  // picks something on (see "Picking in behaviours"), or null. The layer
  // lets pointer events through to the map, so it is looked at only here.
  function deepAt(x, y) {
    if (deepSvg.style.display === "none") return null;
    deepSvg.classList.add("hit");
    var all = document.elementsFromPoint(x, y);
    deepSvg.classList.remove("hit");
    for (var i = 0; i < all.length; i++) {
      if (all[i] === svg) break;
      if (!deepSvg.contains(all[i])) continue;
      for (var n = all[i]; n && n !== deepSvg; n = n.parentNode) if (n.__pick) return all[i];
    }
    return null;
  }

  // ---- Picking in behaviours ----

  // A click in a behaviour (its activity or sequence, at any depth) picks
  // an element, set as __pick on what is drawn: { node, element, go }. The
  // node is the path of the node, step or message clicked (null for the
  // background of an activity), which is marked while selected; the
  // element is what the panel shows; go is what a double click does:
  // "jump" to the element, "zoom" onto the node, or nothing.

  // The element number of an activity's key ("12"), or null for one without
  // a number ("~…").
  function keyElement(k) { return /^\d+$/.test(String(k)) ? Number(k) : null; }

  // Where the activity that a node opens is: a key in the file `h` of the
  // node's own activity, or [file, key] in the file of a class.
  function refFile(h, r) { return Array.isArray(r) ? r[0] : h; }
  function refKey(r) { return Array.isArray(r) ? r[1] : r; }

  // The method of the innermost activity of a chain ("file:key", …).
  function ownerOf(chain) {
    var last = chain && chain.length ? chain[chain.length - 1] : "";
    return keyElement(last.slice(last.indexOf(":") + 1));
  }

  function pickOf(node, element, go) {
    return has(element) ? { node: node, element: element, go: go } : null;
  }

  // What a node of an activity picks: an action the method it calls, a
  // lambda its body, any other node the activity's method.
  function nodePick(nd, node, owner) {
    var p = nodePickOf(nd, node, owner), ends = endsOf(nd);
    if (p && ends.length) p.ends = ends;
    return p;
  }

  // The calls of a node that end the map, as [{ label, reason }].
  function endsOf(nd) {
    var x = nd[6];
    if (nd[0] === "lambda") return x && has(x[2]) ? [{ label: "λ", reason: x[2] }] : [];
    if ((nd[0] === "internal" || nd[0] === "prepare") && x && x[2]) {
      return x[2].filter(function (st) { return has(st[3]); }).map(function (st) { return { label: st[0], reason: st[3] }; });
    }
    return [];
  }

  function nodePickOf(nd, node, owner) {
    var kind = nd[0], extra = nd[6];
    if (kind === "action" && has(nd[3])) return pickOf(node, nd[3], "jump");
    if (kind === "lambda") {
      var body = extra && has(extra[0]) ? keyElement(refKey(extra[0])) : null;
      return pickOf(node, has(body) ? body : owner, "zoom");
    }
    if (kind === "internal" || kind === "prepare") return pickOf(node, owner, extra && extra[2] && extra[2].length ? "zoom" : null);
    return pickOf(node, owner, null);
  }

  // " selected" for the node that the selection was picked on.
  function mark(p) { return p && has(p.node) && p.node === picked ? " selected" : ""; }

  // What a click picks in a room where it hits nothing drawn: the method
  // of the activity that fills the screen.
  function roomPick() {
    var t = room && room.target;
    if (!t) return null;
    return pickOf(null, t.type === "activity" ? keyElement(t.m) : ownerOf(t.chain), null);
  }

  // Why the map ends at the node last picked, if it does: { node, label,
  // reason }, shown in the panel while that node is selected.
  var endNote = null;
  // The parameter or result last picked: { node, param: { i, type } }, i
  // -1 for the result, shown in the panel while that node is selected.
  var paramNote = null;

  // Selects a picked element; on a double click, also goes where it says.
  function choose(p, zoom) {
    endNote = p.ends && has(p.node) ? { node: p.node, ends: p.ends } : null;
    paramNote = p.param && has(p.node) ? { node: p.node, param: p.param } : null;
    if (p.box) select({ h: p.box.h, element: p.element, member: p.element, path: p.path }, p.node);
    else selectElement(p.element, p.node);
    if (!zoom) return;
    var r = has(p.node) ? nodeRects[p.node] : null;
    if (p.go === "jump") jumpTo(p.element);
    else if (p.go === "zoom" && r) {
      // A flight starts from the map's units; in a room, whose units are
      // too fine for them, the camera moves at once instead.
      var to = fitRect(r[0], r[1], r[2], r[3], 20);
      if (room) { land(); cam = to; render(true); } else animateTo(to);
    }
    else if (p.box) flyTo(p.path, p.element);
  }

  // Selects element n wherever it is, as found in the search index, without
  // moving the camera. Its details show once the diagram that holds it is
  // loaded.
  var picking = 0;
  function selectElement(n, node) {
    var mine = ++picking;
    whenSearch(function () {
      if (mine !== picking) return;
      if (!searchIndex.entries[n]) { select(null); return; }
      var p = place(n), path = p[0];
      select({ h: path[path.length - 1], element: n, member: p[1], path: path }, node);
      if (kept.element) return;
      kept.name = searchIndex.entries[n][0];
      renderPanel();
      if (path.length > 1) whenLoaded(path[path.length - 2], function () {
        if (selected && selected.element === n && !kept.element && keep()) renderPanel();
      });
    });
  }

  // Switches the boxes between activity and sequence: all of them, or one.
  function setFlowMode(mode) {
    flowMode = mode === "sequence" ? "sequence" : "activity";
    flowSwitched = {};
    flowModeControl();
    writeHash();
    draw();
  }

  function switchFlow(b, member) {
    var key = flowKey(b, member);
    if (flowSwitched[key]) delete flowSwitched[key]; else flowSwitched[key] = true;
    writeHash();
    draw();
  }

  function flowModeControl() {
    var select = document.getElementById("uml-flow-mode");
    if (!select) return;
    select.value = flowMode;
    select.parentNode.hidden = !data.activities;
  }

  // Jumps to an element (the method of an action), as a link would, so
  // that the browser's Back button returns to where the click was.
  function jumpTo(n) {
    whenSearch(function () {
      if (!searchIndex.entries[n]) return;
      var p = place(n);
      history.replaceState({ cam: { x: cam.x, y: cam.y, k: cam.k }, rooms: roomList() }, "", location.href);
      history.pushState(null, "", location.href);
      flyTo(p[0], p[1]);
    });
  }

  // How far the ports of a box reach past its left and right border, in
  // the box's units; computed once.
  function portExtent(b) {
    if (!b.ports) return [0, 0];
    if (!b.ext) {
      var left = 0, right = 0, w = b.rect[2];
      b.ports.forEach(function (p) {
        var c = p.circle, l = p.label || [c[0], 0, 0], k = p.card;
        left = Math.max(left, -Math.min(l[0], c[0] - c[2], k ? k[0] : 0));
        right = Math.max(right, Math.max(l[0] + l[2], c[0] + c[2], k ? k[0] + k[2] : 0) - w);
      });
      b.ext = [left, right];
    }
    return b.ext;
  }

  // Where each delegation would meet its part without the part's port:
  // the point on the border by part and interface.
  function partBorders(boxes) {
    var at = {};
    boxes.forEach(function (c) {
      (c.ports || []).forEach(function (p) {
        if (p.inner && !p.bean) at[c.h + " " + p.h] = { x: c.rect[0] + p.at[0], y: c.rect[1] + p.at[1], cx: c.rect[0] + p.circle[0], cy: c.rect[1] + p.circle[1] };
      });
    });
    return at;
  }

  // A delegation that ends at a part's port, running on to the part's
  // border instead: the end nearer the port's ball or socket goes on to
  // where the port meets the border. A copy, so that the diagram keeps its
  // own path.
  function toBorder(p, meets) {
    var m = meets[p[0] + " " + p[1]] || meets[p[1] + " " + p[0]];
    if (!m) return p;
    var pts = p[4], n = pts.length;
    var d0 = Math.abs(pts[0] - m.cx) + Math.abs(pts[1] - m.cy);
    var d1 = Math.abs(pts[n - 2] - m.cx) + Math.abs(pts[n - 1] - m.cy);
    var q = p.slice();
    q.thin = p.thin;
    q[4] = d1 <= d0 ? pts.concat([m.x, m.y]) : [m.x, m.y].concat(pts);
    return q;
  }

  // The squares of a component's own ports, as [x, y, half side] in the
  // units of its inner diagram `i`.
  function portSquares(b, i) {
    return b.ports.filter(function (q) { return !q.inner && !q.bean; }).map(function (q) {
      return [(q.at[0] - i[0]) * i[4], (q.at[1] - i[1]) * i[4], q.circle[2] / 2 * i[4]];
    });
  }

  // A line's points with each end that lies in one of the squares ([x, y,
  // half side]) moved along its segment to the square's edge, so that a
  // line starts, and its arrow ends, at the edge of a port's square
  // rather than inside it. A copy; the points are flat [x0, y0, x1, y1, ...].
  function toSquareEdges(points, squares) {
    var pts = points.slice(), n = pts.length;
    if (n < 4) return pts;
    [[0, 2], [n - 2, n - 4]].forEach(function (e) {
      var a = e[0], o = e[1], x = pts[a], y = pts[a + 1];
      squares.forEach(function (q) {
        var h = q[2] * (1 + 1e-9);
        if (Math.abs(x - q[0]) > h || Math.abs(y - q[1]) > h) return;
        var dx = pts[o] - x, dy = pts[o + 1] - y;
        // How far along the segment (0 to 1) it leaves the square.
        var t = Infinity;
        if (dx) t = Math.min(t, ((dx > 0 ? q[0] + q[2] : q[0] - q[2]) - x) / dx);
        if (dy) t = Math.min(t, ((dy > 0 ? q[1] + q[2] : q[1] - q[2]) - y) / dy);
        if (!(t > 0 && t < 1)) return;
        pts[a] = x + dx * t; pts[a + 1] = y + dy * t;
      });
    });
    return pts;
  }

  // A copy of a path with other points.
  function withPoints(p, points) {
    var q = p.slice();
    q.thin = p.thin;
    q[4] = points;
    return q;
  }

  // The interfaces of a component in UML notation: a provided one as a
  // ball on a stub, a required one as a socket (the half circle facing the
  // component). A click selects the box inside that holds its content.
  // A part of a component has a port where a delegation ends (inner, with
  // no label), on its bottom with a vertical stub; it shows with the
  // delegations.
  // A port has a square where it meets the border, half as wide as its
  // ball. A part's port shows once its delegations are no longer
  // hairlines; a bean's (`bean`) once its contracts show (`beanShown`).
  var EVENT_SPLIT_PX = 10, SPLIT_GAP_PX = 7;
  // The ports at the ends of the lines between parts, drawn after the parts.
  var linePorts = [];

  // A port: a stub from where it meets the border (x, y) out along u to
  // a ball (provided) or a socket (required) whose centre lies `dist`
  // from the border, the socket open away from its box; and a square on
  // the border.
  function portGlyph(pg, x, y, u, dist, r, kind) {
    var cx = x + u[0] * dist, cy = y + u[1] * dist;
    el("line", { x1: x, y1: y, x2: x + u[0] * (dist - r), y2: y + u[1] * (dist - r), "class": "stub" }, pg);
    if (kind === "provided") el("circle", { cx: cx, cy: cy, r: r, "class": "ball" }, pg);
    else {
      var a0 = Math.atan2(-u[1], -u[0]);
      var p0 = [cx + r * Math.cos(a0 - Math.PI / 2), cy + r * Math.sin(a0 - Math.PI / 2)];
      var p1 = [cx + r * Math.cos(a0 + Math.PI / 2), cy + r * Math.sin(a0 + Math.PI / 2)];
      el("path", { d: "M" + p0[0] + "," + p0[1] + " A" + r + "," + r + " 0 0 1 " + p1[0] + "," + p1[1], "class": "socket" }, pg);
    }
    el("rect", { x: x - r / 2, y: y - r / 2, width: r, height: r, "class": "square" }, pg);
  }

  function drawPorts(b, g, path, textShown, secondary, beanShown, cardsShown) {
    var thin = cam.k / fitZoom < FIT_ZOOM * HAIRLINE_SPAN;
    // Ports are placed relative to the box, which has no transform itself.
    var host = el("g", { transform: "translate(" + b.rect[0] + "," + b.rect[1] + ")", "class": "ports" }, g);
    b.ports.forEach(function (p, n) {
      // A bean's port shows with the bean's contents, at its own size;
      // the others wait for their level.
      if (p.bean ? !beanShown : ((p.secondary || p.inner) && !secondary) || (p.inner && thin)) return;
      var c = p.circle, cx = c[0], cy = c[1], r = c[2];
      var down = cx === p.at[0];
      var isSelected = selected && selected.h === p.h && !has(selected.member);
      var late = !p.bean && (p.secondary || p.inner);
      var pg = el("g", { "class": "port " + p.kind + (isSelected ? " selected" : "") + (p.secondary ? " secondary" : "") + (p.inner ? " inner" : "") + (p.bean ? " bean" : "") + (late && thin ? " hairline" : ""), "data-h": p.h, "font-size": p.scale ? metrics.font_size * p.scale : null }, host, p.h + "." + n);
      pg.__port = { h: p.h, path: path.concat([p.h]) };
      var dist = Math.sqrt(Math.pow(cx - p.at[0], 2) + Math.pow(cy - p.at[1], 2));
      portGlyph(pg, p.at[0], p.at[1], unitOf(p.at[0], p.at[1], cx, cy), dist, r, p.kind);
      // A transparent target, so that the thin shapes are easy to hit.
      if (down) el("rect", { x: cx - r, y: p.at[1], width: 2 * r, height: cy + r - p.at[1], "class": "hit" }, pg);
      else el("rect", { x: Math.min(p.at[0], cx - r), y: cy - r, width: Math.abs(cx - p.at[0]) + r, height: 2 * r, "class": "hit" }, pg);
      if (textShown && p.label) {
        var l = p.label;
        var t = el("text", { x: l[0], y: l[1], "class": "line label port-label" }, pg);
        setText(t, l[3]);
        if (l[5]) setText(el("title", {}, t), l[5]);
        // "+2 more" while the other ports of the interface are hidden.
        if (p.note && !secondary) setText(el("text", { x: p.note[0], y: p.note[1], "class": "line label port-note" }, pg), p.note[3]);
        // Its row's share of the entries ("15 of 23") once all show.
        if (p.share && secondary) setText(el("text", { x: p.share[0], y: p.share[1], "class": "line label port-note" }, pg), p.share[3]);
      }
      // A dotted line, with no arrow, from the port's name to its card,
      // once the card shows, so that it is plain which interface a card
      // describes when several ports lie close together.
      if (cardsShown && p.card && p.label) drawCardLink(p, pg);
    });
  }

  // The line from a port's name to its card (both in the component's
  // units): across from the name's end, then up or down to the card if
  // the card lies higher or lower than the port, and on into its side.
  function drawCardLink(p, g) {
    var l = p.label, c = p.card, gap = metrics.padding / 2;
    var right = c[0] > p.circle[0];
    var x0 = right ? l[0] + l[2] + gap : l[0] - gap;
    var x1 = right ? c[0] : c[0] + c[2];
    var y0 = p.circle[1];
    var inset = Math.min(metrics.line_height, c[3] / 2);
    var y1 = y0 >= c[1] && y0 <= c[1] + c[3] ? y0 : Math.max(c[1] + inset, Math.min(c[1] + c[3] - inset, y0));
    if (right ? x1 <= x0 : x1 >= x0) return;
    var xm = (x0 + x1) / 2;
    var pts = y1 === y0 ? [x0, y0, x1, y1] : [x0, y0, xm, y0, xm, y1, x1, y1];
    var d = "M" + pts[0] + "," + pts[1];
    for (var i = 2; i < pts.length; i += 2) d += "L" + pts[i] + "," + pts[i + 1];
    el("path", { d: d, "class": "card-link" }, g);
  }

  // The median width of the boxes of a loaded diagram, in its own units.
  function typicalWidth(d) {
    if (d.typical === undefined) {
      var ws = d.data.boxes.map(function (c) { return c.rect[2]; }).sort(function (a, b) { return a - b; });
      d.typical = ws.length ? ws[ws.length >> 1] : 0;
    }
    return d.typical;
  }

  // Loads an inner diagram that is about to be drawn, while there is room.
  function prefetch(h) {
    if (diagrams[h]) { diagrams[h].used = frame; return; }
    if (diagramCount + loadingCount + queue.length + wanted.length < MAX_DIAGRAMS * PREFETCH_SHARE) wanted.push(h);
  }

  // Whether an edge (with its label) lies in view and is longer than a
  // pixel. Its bounds are computed once per loaded diagram.
  function pathShown(p, ox, oy, s, view) {
    if (!p.bounds) {
      var b = [Infinity, Infinity, -Infinity, -Infinity];
      var pts = p[4];
      for (var i = 0; i < pts.length; i += 2) {
        b[0] = Math.min(b[0], pts[i]); b[1] = Math.min(b[1], pts[i + 1]);
        b[2] = Math.max(b[2], pts[i]); b[3] = Math.max(b[3], pts[i + 1]);
      }
      if (p[5]) {
        var l = p[5], fs = metrics.font_size;
        b[0] = Math.min(b[0], l[0]); b[1] = Math.min(b[1], l[1] - fs);
        b[2] = Math.max(b[2], l[0] + l[2]); b[3] = Math.max(b[3], l[1] + fs);
      }
      p.bounds = b;
    }
    var x0 = ox + p.bounds[0] * s, y0 = oy + p.bounds[1] * s;
    var x1 = ox + p.bounds[2] * s, y1 = oy + p.bounds[3] * s;
    if (x1 < view.x || y1 < view.y || x0 > view.x + view.w || y0 > view.y + view.h) return false;
    if ((x1 - x0 + y1 - y0) * cam.k < EDGE_MIN_PX) return false;
    // An edge that only passes through, with neither of its boxes in the
    // drawn area, is a line without context; deep inside a large diagram
    // there were over a thousand of them, and they made redraws slow.
    var pts2 = p[4], n = pts2.length;
    return inView(ox + pts2[0] * s, oy + pts2[1] * s, view) || inView(ox + pts2[n - 2] * s, oy + pts2[n - 1] * s, view);
  }

  function inView(x, y, view) {
    return x >= view.x && x <= view.x + view.w && y >= view.y && y <= view.y + view.h;
  }

  // The parts of a polyline [x0, y0, x1, y1, ...] inside rect [x0, y0, x1,
  // y1], each as { points, offset: the polyline's length before the part,
  // end: whether the part keeps the polyline's last point }. Each segment is
  // cut with the Liang-Barsky algorithm; parts that meet are joined.
  function clipPolyline(pts, rect) {
    var pieces = [];
    var current = null;
    var before = 0;
    var last = pts.length / 2 - 1;
    for (var i = 0; i < last; i++) {
      var x0 = pts[2 * i], y0 = pts[2 * i + 1], x1 = pts[2 * i + 2], y1 = pts[2 * i + 3];
      var dx = x1 - x0, dy = y1 - y0;
      var len = Math.sqrt(dx * dx + dy * dy);
      var t = clipSegment(x0, y0, dx, dy, rect);
      if (t) {
        var ax = x0 + t[0] * dx, ay = y0 + t[0] * dy, bx = x0 + t[1] * dx, by = y0 + t[1] * dy;
        if (!current || t[0] > 0) {
          current = { points: [ax, ay], offset: before + t[0] * len, end: false };
          pieces.push(current);
        }
        current.points.push(bx, by);
        if (t[1] < 1) current = null;
        else if (i === last - 1) current.end = true;
      } else {
        current = null;
      }
      before += len;
    }
    return pieces;
  }

  // [t0, t1] of the part of the segment from (x, y) along (dx, dy) that lies
  // in rect, or null.
  function clipSegment(x, y, dx, dy, rect) {
    var t0 = 0, t1 = 1;
    var p = [-dx, dx, -dy, dy];
    var q = [x - rect[0], rect[2] - x, y - rect[1], rect[3] - y];
    for (var i = 0; i < 4; i++) {
      if (p[i] === 0) {
        if (q[i] < 0) return null;
      } else {
        var r = q[i] / p[i];
        if (p[i] < 0) { if (r > t1) return null; if (r > t0) t0 = r; }
        else { if (r < t0) return null; if (r < t1) t1 = r; }
      }
    }
    return [t0, t1];
  }

  // The frame of a box: its rect, or for a bean with regions beside it
  // only the middle of it.
  function frameOf(b) {
    var r = b.rect;
    return b.frame ? [r[0] + b.frame[0], r[1], b.frame[1], r[3]] : r;
  }

  // Before its text is readable, a box large enough on screen shows its
  // name at a fixed small size, cut to the box's width, like a map label.
  // While the text shows as well, a strip in the box's colour covers the
  // top of the box, so the header below does not shine through.
  function tinyLabel(b, g, s, overText) {
    // Until a bean's regions show, its label may use the bean's whole width.
    var unit = s * cam.k, fr = metrics.font_size * unit < BEAN_PORT_PX ? b.rect : frameOf(b);
    var wpx = fr[2] * unit, hpx = fr[3] * unit;
    if (wpx < 40 || hpx < LABEL_PX + 6) return;
    var name = nameOf(b);
    var maxChars = Math.floor((wpx - 8) / (LABEL_PX * metrics.char_width / metrics.font_size));
    if (maxChars < 3) return;
    if (name.length > maxChars) name = name.slice(0, maxChars - 1) + "…";
    var lg = el("g", { "class": "tiny-label" }, g);
    var x0 = fr[0], y0 = fr[1];
    if (overText) el("rect", { x: x0 + 1 / unit, y: y0 + 1 / unit, width: fr[2] - 2 / unit, height: Math.min(LABEL_PX + 6, hpx - 2) / unit, "class": "cover" }, lg);
    // Centred, as the name in the box's header is.
    var lw = name.length * LABEL_PX * metrics.char_width / metrics.font_size + 4;
    var lx = x0 + (fr[2] - lw / unit) / 2;
    el("rect", { x: lx, y: y0 + 2 / unit, width: lw / unit, height: (LABEL_PX + 4) / unit }, lg);
    var t = el("text", { x: lx + 2 / unit, y: y0 + (LABEL_PX + 2) / unit, "font-size": LABEL_PX / unit }, lg);
    setText(t, name);
  }

  // A line outside the drawn area is left out (a class can have hundreds),
  // but its member keeps its place for the lines of a selection.
  function drawLine(l, n, parent, box, path, wx, wy, s, view) {
    if (l[4] === "levels") { drawLevels(l, n, parent, box, wx, wy, s, view); return; }
    var cls = "line " + l[4];
    var member = l[6];
    var y = wy + (l[1] - metrics.font_size) * s, h = metrics.line_height * s;
    if (has(member) && !positions["e:" + member]) positions["e:" + member] = { x: wx + l[0] * s, y: y, w: l[2] * s, h: h };
    if (y > view.y + view.h || y + h < view.y) return;
    if (has(member) && selected && selected.member === member) cls += " selected";
    var t = el("text", { x: box.rect[0] + l[0], y: box.rect[1] + l[1], "class": cls, "data-element": has(member) ? member : null }, parent, n);
    setText(t, l[3]);
    if (l[5]) setText(el("title", {}, t), l[5]);
    t.__line = { member: member, box: box, path: path, row: true };
  }

  // An edge is cut to the drawn area (view, in world units, mapped into the
  // diagram at offset ox, oy and scale s) before it is drawn. Deep inside a
  // diagram an edge of an outer one can be millions of pixels long, and the
  // browser would draw every dash of it, freezing for seconds. Each piece
  // starts its dashes where the whole edge would have them, and only the
  // piece that keeps the edge's end gets the arrow.
  function drawPath(p, n, parent, labels, ox, oy, s, view) {
    var kind = p[2];
    var marker = { generalization: "m-triangle", realization: "m-triangle", dependency: "m-arrow", nesting: "m-nest", delegation: "m-delegation", event: "m-event" }[kind];
    var cls = "edge " + kind + (p[3] ? " heuristic" : "") + (p.thin ? " hairline" : "");
    var rect = [(view.x - ox) / s, (view.y - oy) / s, (view.x + view.w - ox) / s, (view.y + view.h - oy) / s];
    // Every line between parts has its ports from the first split level
    // on, also one that still stands for several.
    var withPorts = !!p[7] && p.portsShown && p.portGeo;
    clipPolyline(withPorts ? betweenPorts(p[4], p.portGeo) : p[4], rect).forEach(function (piece, m) {
      var pts = [];
      for (var i = 0; i < piece.points.length; i += 2) pts.push(piece.points[i] + "," + piece.points[i + 1]);
      el("polyline", {
        points: pts.join(" "),
        "class": cls,
        "stroke-dashoffset": piece.offset > 0 ? piece.offset * s * cam.k : null,
        "marker-end": piece.end && !withPorts ? "url(#" + marker + ")" : null
      }, parent, n + "." + m);
    });
    // PROTOTYPE: a line per event ends in ports, as the parts' other
    // contracts do: a socket where it is emitted, a ball where it is
    // consumed (an assembly connector, so no arrow).
    // Drawn after the parts, on their borders as the parts' own ports are.
    if (withPorts) linePorts.push(function () { drawLinePorts(p[4], parent, n, p.portGeo, kind); });
    if (p[5] && labels) {
      var t = el("text", { x: p[5][0], y: p[5][1], "class": "line label" + (p[3] ? " heuristic" : "") }, parent, n);
      setText(t, p[5][3]);
      if (p[5][5] || p[3]) setText(el("title", {}, t), (p[5][5] || p[5][3]) + (p[3] ? " (heuristic)" : ""));
    }
  }

  // PROTOTYPE: each end of a line between two parts is a port of its
  // part, drawn by portGlyph like the part's other ports and as large as
  // they are (partPortGeo): a socket where the line starts, a ball where
  // it ends. The line runs between them.
  function unitOf(x0, y0, x1, y1) { var dx = x1 - x0, dy = y1 - y0, l = Math.sqrt(dx * dx + dy * dy) || 1; return [dx / l, dy / l]; }

  // The radius of the ports of a component's parts and how far a port's
  // centre lies from the border.
  function partPortGeo(boxes) {
    for (var i = 0; i < boxes.length; i++) {
      var q = (boxes[i].ports || []).find(function (q) { return q.inner && !q.bean; });
      if (q) return { r: q.circle[2], dist: Math.sqrt(Math.pow(q.circle[0] - q.at[0], 2) + Math.pow(q.circle[1] - q.at[1], 2)) };
    }
    return { r: 16, dist: 64 };
  }

  // The points of a line between its ports.
  function betweenPorts(pts, geo) {
    var q = pts.slice(), n2 = q.length;
    var u = unitOf(q[0], q[1], q[2], q[3]);
    q[0] += u[0] * geo.dist; q[1] += u[1] * geo.dist;
    var v = unitOf(q[n2 - 2], q[n2 - 1], q[n2 - 4], q[n2 - 3]);
    q[n2 - 2] += v[0] * (geo.dist + geo.r); q[n2 - 1] += v[1] * (geo.dist + geo.r);
    return q;
  }

  function drawLinePorts(pts, parent, n, geo, kind) {
    var n2 = pts.length;
    // The arrow at the ball, as large as the ports: a marker of fixed
    // size would be tiny beside ports that grow with the component.
    var q = betweenPorts(pts, geo), m = q.length;
    var a = unitOf(q[m - 4], q[m - 3], q[m - 2], q[m - 1]), len = geo.r * 1.4, half = geo.r * 0.55;
    var tip = [q[m - 2], q[m - 1]], base = [tip[0] - a[0] * len, tip[1] - a[1] * len];
    var head = "M" + (base[0] - a[1] * half) + "," + (base[1] + a[0] * half) + " L" + tip[0] + "," + tip[1] + " L" + (base[0] + a[1] * half) + "," + (base[1] - a[0] * half);
    el("path", { d: kind === "dependency" ? head : head + " z", "class": "line-head " + (kind === "event" ? "marker-event" : kind === "dependency" ? "marker-open" : "marker-delegation") }, parent, n + ".head");
    var u = unitOf(pts[0], pts[1], pts[2], pts[3]);
    var v = unitOf(pts[n2 - 2], pts[n2 - 1], pts[n2 - 4], pts[n2 - 3]);
    portGlyph(el("g", { "class": "port required inner" }, parent, n + ".from"), pts[0], pts[1], u, geo.dist, geo.r, "required");
    portGlyph(el("g", { "class": "port provided inner" }, parent, n + ".to"), pts[n2 - 2], pts[n2 - 1], v, geo.dist, geo.r, "provided");
  }

  // ---- Loading diagrams ----

  function load(h) {
    if (diagrams[h] || loading[h] || failed[h]) return;
    if (loadingCount >= MAX_LOADING) { if (queue.indexOf(h) < 0) queue.push(h); return; }
    // Make room first. If every loaded diagram is drawn now, only a load
    // that a flight waits for goes ahead; the others are asked for again
    // by a later frame.
    evict(loadingCount + 1);
    if (diagramCount + loadingCount >= MAX_DIAGRAMS && !waiting[h]) return;
    loading[h] = true;
    loadingCount++;
    var script = document.createElement("script");
    script.src = base + "d/" + h + ".js";
    script.onload = function () { script.remove(); done(h); };
    script.onerror = function () { script.remove(); failed[h] = true; done(h); };
    document.head.appendChild(script);
  }

  function done(h) {
    if (loading[h]) { delete loading[h]; loadingCount--; }
    dirty = true;
    while (queue.length && loadingCount < MAX_LOADING) load(queue.shift());
    refresh();
    var waiters = waiting[h] || [];
    delete waiting[h];
    waiters.forEach(function (f) { f(); });
  }

  function received(h, d) {
    if (!diagrams[h]) diagramCount++;
    diagrams[h] = { data: d, used: frame };
    if (d.names) for (var k in d.names) knownNames[k] = d.names[k];
    flowVersion++; flowCache = {};
    evict();
    if (keep()) renderPanel();
  }

  // Drops the diagrams used longest ago, never those drawn now.
  // Keeps room for `room` more diagrams (none by default).
  function evict(room) {
    var limit = MAX_DIAGRAMS - (room || 0);
    if (diagramCount <= limit) return;
    var old = Object.keys(diagrams).filter(function (h) { return diagrams[h].used < frame; });
    old.sort(function (a, b) { return diagrams[a].used - diagrams[b].used; });
    for (var i = 0; i < old.length && diagramCount > limit; i++) {
      delete diagrams[old[i]];
      diagramCount--;
    }
  }

  var waiting = {};

  function whenLoaded(h, f) {
    if (diagrams[h]) { f(); return; }
    if (failed[h]) { f(); return; }
    (waiting[h] = waiting[h] || []).push(f);
    load(h);
  }

  // ---- Finding boxes ----

  // The world rect of the box at the end of a path of box files, once the
  // diagrams along it are loaded.
  function locate(path, cb) {
    var i = 0;
    var ox = 0, oy = 0, s = 1;
    var boxes = data.roots;
    function step() {
      var b = null;
      for (var j = 0; j < boxes.length; j++) if (boxes[j].h === path[i]) b = boxes[j];
      if (!b) { cb(null); return; }
      var r = b.rect;
      var x = ox + r[0] * s, y = oy + r[1] * s;
      // The path goes through the level of the box that it names next,
      // or the box's own; the box shows that level from now on.
      var level = null;
      if (b.levels) {
        b.levels.forEach(function (l) { if (l.h === path[i + 1]) level = l; });
        if (setLevel(b, level ? b.levels.indexOf(level) + 1 : 0)) dirty = true;
        if (level) i++;
      }
      if (i === path.length - 1) { cb({ box: b, x: x, y: y, w: r[2] * s, h: r[3] * s, s: s }); return; }
      var inner = level ? level.inner : b.inner, ih = level ? level.h : b.h;
      whenLoaded(ih, function () {
        var d = diagrams[ih];
        if (!d) { cb(null); return; }
        ox = x + inner[0] * s; oy = y + inner[1] * s; s = s / inner[4];
        boxes = d.data.boxes;
        i++;
        step();
      });
    }
    step();
  }

  function flyTo(path, member, done) {
    toMap();
    locate(path, function (found) {
      if (!found) { if (done) done(false); return; }
      // A behaviour of a bean is flown to itself, the box around it.
      var beh = has(member) && found.box.behaviours && !levelOf(found.box) ? behaviourRect(found, member) : null;
      if (beh) found = { box: found.box, x: beh.x, y: beh.y, w: beh.w, h: beh.h, s: beh.s };
      var target = fitRect(found.x, found.y, found.w, found.h, 40);
      // Zoom in far enough to read the box's text.
      var readable = TEXT_FULL_PX / (metrics.font_size * found.s);
      if (target.k < readable) {
        var sz = size();
        target = { k: readable, x: found.x + found.w / 2 - sz.w / 2 / readable, y: found.y + found.h / 2 - sz.h / 2 / readable };
      }
      select({ h: found.box.h, element: has(member) ? member : found.box.element, member: has(member) ? member : null, path: path });
      animateTo(target, function () { if (done) done(true); });
    });
  }

  // ---- Interaction ----

  function interaction() {
    var drag = null;
    svg.addEventListener("wheel", function (e) {
      e.preventDefault();
      var r = size();
      zoomAt(e.clientX - r.left, e.clientY - r.top, Math.exp(-e.deltaY * 0.0015));
    }, { passive: false });
    svg.addEventListener("pointerdown", function (e) {
      land();
      drag = { x: e.clientX, y: e.clientY, cx: cam.x, cy: cam.y, moved: false };
      svg.setPointerCapture(e.pointerId);
    });
    svg.addEventListener("pointermove", function (e) {
      if (!drag) return;
      var dx = e.clientX - drag.x, dy = e.clientY - drag.y;
      if (Math.abs(dx) + Math.abs(dy) > 3) drag.moved = true;
      cam.x = drag.cx - dx / cam.k;
      cam.y = drag.cy - dy / cam.k;
      render(false);
    });
    svg.addEventListener("pointerup", function (e) {
      var moved = drag && drag.moved;
      drag = null;
      if (!moved) click(e, false);
    });
    svg.addEventListener("dblclick", function (e) { click(e, true); });
    document.getElementById("uml-fit").addEventListener("click", fit);
    document.getElementById("uml-in").addEventListener("click", function () { var s = size(); zoomAt(s.w / 2, s.h / 2, 2); });
    document.getElementById("uml-out").addEventListener("click", function () { var s = size(); zoomAt(s.w / 2, s.h / 2, 0.5); });
    svg.addEventListener("keydown", function (e) {
      var s = size();
      if (e.key === "+" || e.key === "=") zoomAt(s.w / 2, s.h / 2, 1.5);
      if (e.key === "-") zoomAt(s.w / 2, s.h / 2, 1 / 1.5);
      if (e.key === "Escape" && selected) select(null);
    });
    svg.setAttribute("tabindex", "0");
    panel.addEventListener("click", panelClick);
  }

  // A click selects what is under it and shows it in the panel; a double
  // click (zoom) also goes to it. Only the switches of a box act at once.
  function click(e, zoom) {
    if (moving) { moving = false; svg.classList.remove("moving"); }
    var target = deepAt(e.clientX, e.clientY) || document.elementFromPoint(e.clientX, e.clientY);
    var line = null, boxG = null, port = null, picks = null;
    for (var n = target; n && n !== svg; n = n.parentNode) {
      if (n.__level) { showLevel(n.__level.box, n.__level.n); return; }
      if (n.__flowSwitch) { switchFlow(n.__flowSwitch.box, n.__flowSwitch.member); return; }
      if (!line && n.__line && has(n.__line.member)) line = n.__line;
      if (!line && !picks && n.__pick) picks = n.__pick;
      if (n === deepSvg) break;
      if (!port && n.__port) port = n.__port;
      if (n.__outline) { boxG = outlineAt(n.__outline, e); if (boxG) break; }
      if (n.__box) {
        boxG = n.__box;
        // A row of the box's text is found by its place: Firefox hits a
        // line's text also over its neighbours where a font reaches higher
        // (emoji, CJK), and the gaps between letters and lines hit the box.
        if (!port && !picks && (!line || line.row)) line = rowAt(boxG, n, e) || line;
        break;
      }
    }
    if (!picks && !line && !boxG && room) picks = roomPick();
    if (picks) { choose(picks, zoom); return; }
    if (!boxG) { select(null); return; }
    // A port stands for the box inside its component that holds its content.
    var inner = port && boxOf(port.h);
    if (inner) { line = null; boxG = { box: inner, path: port.path }; }
    if (line) select({ h: boxG.box.h, element: line.member, member: line.member, path: boxG.path });
    else select({ h: boxG.box.h, element: boxG.box.element, member: null, path: boxG.path });
    if (zoom) flyTo(boxG.path, line ? line.member : null);
  }

  // Shows a level of a box (0 for its own) in place of the shown one.
  function showLevel(b, n) {
    if (!setLevel(b, n)) return;
    if (selected) renderPanel();
    writeHash();
    draw();
  }

  // The member whose row of a box's text a click is in, or null.
  function rowAt(boxG, g, e) {
    var b = boxG.box, p = positions[b.h];
    if (!p || levelOf(b) || !g.querySelector(":scope > g.text")) return null;
    var r = svg.parentNode.getBoundingClientRect(), s = p.w / b.rect[2];
    var x = (cam.x + (e.clientX - r.left) / cam.k - p.x) / s, y = (cam.y + (e.clientY - r.top) / cam.k - p.y) / s;
    if (x < 0 || x > b.rect[2]) return null;
    for (var i = 0; i < b.lines.length; i++) {
      var l = b.lines[i], top = l[1] - metrics.font_size;
      if (has(l[6]) && l[4] !== "levels" && y >= top && y < top + metrics.line_height) return { member: l[6], box: b, path: boxG.path };
    }
    return null;
  }

  // The box of a click on outlines, found by its place.
  function outlineAt(o, e) {
    var r = svg.parentNode.getBoundingClientRect();
    var x = cam.x + (e.clientX - r.left) / cam.k, y = cam.y + (e.clientY - r.top) / cam.k;
    for (var i = 0; i < o.boxes.length; i++) {
      var p = positions[o.boxes[i].h];
      if (p && x >= p.x && x <= p.x + p.w && y >= p.y && y <= p.y + p.h) return { box: o.boxes[i], path: o.path.concat([o.boxes[i].h]) };
    }
    return null;
  }

  // ---- Selection and panel ----

  function select(s, node) {
    picking++;
    selected = s;
    picked = s && has(node) ? node : null;
    kept = { element: null, name: null, mermaid: null, crumbs: [] };
    if (s) kept.crumbs = s.path.map(function (h) {
      var b = boxOf(h);
      if (b) return nameOf(b);
      var l = levelByFile(h);
      return l ? nameOf(l.box) + " (" + l.level.name + ")" : null;
    });
    keep();
    if (s && has(s.element) && hasFlowFile(s.element)) loadFlow(s.element);
    draw();
    renderPanel();
  }

  function center(p) { return { x: p.x + p.w / 2, y: p.y + p.h / 2 }; }

  // The edges of the selected box in a diagram laid out as a grid, which
  // draws no edges by itself (too many to read): [other box, out?, kind,
  // heuristic] for each.
  function relationsOf(s) {
    if (!s || has(s.member) || s.path.length < 2) return [];
    var parent = diagrams[s.path[s.path.length - 2]];
    var all = parent ? parent.data.relations : [];
    var found = [];
    all.forEach(function (r) {
      if (r[0] === s.h) found.push([r[1], true, r[2], r[3]]);
      else if (r[1] === s.h) found.push([r[0], false, r[2], r[3]]);
    });
    return found;
  }

  // From the border of one box to the border of the other, towards the
  // other's centre, with an arrow at the target.
  function drawRelations() {
    var from = selected && positions[selected.h];
    if (!from) return;
    var parent = diagrams[selected.path[selected.path.length - 2]];
    if (!parent) return;
    var rects = {};
    parent.data.boxes.forEach(function (b) { rects[b.h] = b.rect; });
    var mine = rects[selected.h];
    if (!mine) return;
    // Boxes of the same diagram, drawn or not, placed relative to the
    // selected one.
    var s = from.w / mine[2];
    relationsOf(selected).forEach(function (r) {
      var o = rects[r[0]];
      if (!o) return;
      var other = { x: from.x + (o[0] - mine[0]) * s, y: from.y + (o[1] - mine[1]) * s, w: o[2] * s, h: o[3] * s };
      var src = r[1] ? from : other, dst = r[1] ? other : from;
      var a = border(src, center(dst)), b = border(dst, center(src));
      overlayLine(a, b, "xref relation " + (r[1] ? "out" : "in") + (r[3] ? " heuristic" : ""), "url(#m-rel)");
    });
  }

  function border(rect, toward) {
    var c = center(rect);
    var dx = toward.x - c.x, dy = toward.y - c.y;
    if (dx === 0 && dy === 0) return c;
    var t = Math.min(dx ? rect.w / 2 / Math.abs(dx) : Infinity, dy ? rect.h / 2 / Math.abs(dy) : Infinity);
    return { x: c.x + dx * t, y: c.y + dy * t };
  }

  // Links of the selected element to elements drawn now, as lines.
  function drawSelection() {
    while (overlay.firstChild) overlay.removeChild(overlay.firstChild);
    drawRelations();
    if (cardsAt) drawCards(cardsAt);
    if (!selected || !has(selected.element)) return;
    var e = kept.element;
    var from = positions["e:" + selected.element];
    if (!e || !from) return;
    e.links.forEach(function (l) {
      var to = positions["e:" + l[1]];
      if (!to) return;
      overlayLine(center(from), center(to), "xref " + l[0] + (l[3] ? " heuristic" : ""), null);
    });
  }

  // The cards of a selected box beside its right side, one per level, the
  // shown one marked; a click on one shows its level. They keep their size
  // on screen.
  function drawCards(at) {
    var u = 1 / cam.k, b = at.box, shown = levelIndex(b);
    var chars = 0;
    b.cards.forEach(function (c) {
      chars = Math.max(chars, c[0].length);
      c[1].forEach(function (l) { chars = Math.max(chars, l[0].length); });
    });
    var w = (Math.min(chars, CARD_MAX_CHARS) * CARD_FONT_PX * 0.6 + 2 * CARD_PAD_PX) * u;
    var heights = b.cards.map(function (c) { return (2 * CARD_PAD_PX + (c[1].length + 1) * CARD_LINE_PX) * u; });
    var all = heights.reduce(function (a, h) { return a + h + CARD_GAP_PX * u; }, 0);
    // Beside the box, from its top (or the screen's, if that is lower),
    // where they fit on screen; else in the screen's lower right corner,
    // over the box but away from its header and its level switch.
    var view = size(), gap = CARD_GAP_PX * u;
    var right = cam.x + view.w * u - gap, bottom = cam.y + view.h * u;
    var x = at.x + gap, y = Math.max(at.y, cam.y + gap);
    if (x + w > right) { x = Math.max(cam.x + gap, right - w); y = Math.max(cam.y + gap, bottom - all); }
    b.cards.forEach(function (c, n) {
      var h = heights[n];
      var g = el("g", { "class": "level-card" + (n === shown ? " shown" : ""), "data-level": n }, overlay);
      g.__level = { box: b, n: n };
      el("rect", { x: x, y: y, width: w, height: h, rx: 4 * u }, g);
      var tx = x + CARD_PAD_PX * u, ty = y + (CARD_PAD_PX + CARD_FONT_PX) * u;
      setText(el("text", { x: tx, y: ty, "font-size": CARD_FONT_PX * u, "class": "card-title" }, g), c[0]);
      c[1].forEach(function (l, k) {
        var t = el("text", { x: tx, y: ty + (k + 1) * CARD_LINE_PX * u, "font-size": CARD_FONT_PX * u, "class": "card-line" + (l[1] ? " " + l[1] : "") }, g);
        setText(t, l[0].length > CARD_MAX_CHARS ? l[0].slice(0, CARD_MAX_CHARS - 1) + "…" : l[0]);
      });
      y += h + CARD_GAP_PX * u;
    });
  }

  // A line of the selection, cut to the drawn area like the edges (see
  // drawPath); its stroke and dashes keep their size on screen.
  function overlayLine(a, b, cls, marker) {
    var rect = [drawn.x, drawn.y, drawn.x + drawn.w, drawn.y + drawn.h];
    var dx = b.x - a.x, dy = b.y - a.y;
    var t = clipSegment(a.x, a.y, dx, dy, rect);
    if (!t) return;
    var dash = cls.indexOf("heuristic") >= 0 ? 6 / cam.k + " " + 6 / cam.k : null;
    el("line", {
      x1: a.x + t[0] * dx, y1: a.y + t[0] * dy, x2: a.x + t[1] * dx, y2: a.y + t[1] * dy,
      "class": cls,
      "stroke-width": 2 / cam.k,
      "stroke-dasharray": dash,
      "stroke-dashoffset": dash && t[0] > 0 ? t[0] * Math.sqrt(dx * dx + dy * dy) : null,
      "marker-end": marker && t[1] === 1 ? marker : null
    }, overlay);
  }

  function value(v) {
    if (v === null) return "";
    if (Array.isArray(v)) return v.map(value).join(", ");
    if (typeof v === "object") {
      if (v.type && v.values) {
        var args = Object.keys(v.values).map(function (k) { return k + "=" + value(v.values[k]); });
        return "@" + v.type.split(".").pop() + (args.length ? "(" + args.join(", ") + ")" : "");
      }
      if (v.enum) return v.enum.split(".").pop() + "." + v.constant;
      if (v["class"]) return v["class"] + ".class";
      if (v.name && v.type) return v.name + ": " + v.type.split(".").pop();
      return Object.keys(v).sort().map(function (k) { return k + ": " + value(v[k]); }).join("; ");
    }
    return String(v);
  }

  var locations = [];

  // The edges of a box in a grid diagram, as links to the boxes at the
  // other end.
  function relationList(title, out) {
    var rels = relationsOf(selected).filter(function (r) { return r[1] === out; });
    if (!rels.length) return "";
    var parentPath = selected.path.slice(0, -1);
    var items = rels.map(function (r) {
      var b = boxOf(r[0]);
      return "<li>" + jump(b ? nameOf(b) : "…", [parentPath.concat([r[0]]), null]) +
        ' <span class="type">' + escapeHtml(r[2]) + (r[3] ? " (heuristic)" : "") + "</span></li>";
    });
    return "<h3>" + title + " (" + rels.length + ")</h3><ul>" + items.join("") + "</ul>";
  }

  function jump(name, location) {
    locations.push(location);
    return '<a class="jump" data-location="' + (locations.length - 1) + '">' + escapeHtml(name) + "</a>";
  }

  function renderPanel() {
    locations = [];
    if (!selected) { panel.innerHTML = panel.dataset.hint || panel.innerHTML; writeHash(); return; }
    if (!panel.dataset.hint) panel.dataset.hint = panel.innerHTML;
    if (paramNote && paramNote.node === picked) { panel.innerHTML = paramPanel(paramNote.param); writeHash(); return; }
    var html = "";
    var e = kept.element;
    if (e) {
      html += "<h2>" + escapeHtml(e.name) + '</h2><div class="type">' + escapeHtml(e.type) +
        (e.layers.length ? " · " + e.layers.map(escapeHtml).join(", ") : "") + "</div>";
      html += '<div class="key">' + escapeHtml(e.key) + "</div>";
    } else {
      html += "<h2>" + escapeHtml(kept.name || "") + "</h2>";
    }

    if (endNote && endNote.node === picked) {
      html += '<h3 class="ends">⊣ End of the map</h3>' + endNote.ends.map(function (en) {
        return '<p class="ends-detail"><code>' + escapeHtml(en.label) + "</code>: " +
          escapeHtml(END_DETAIL[en.reason] || en.reason) + "</p>";
      }).join("");
    }

    var crumbs = selected.path.slice(0, has(selected.member) ? selected.path.length : -1);
    if (crumbs.length) {
      html += "<h3>Inside</h3>" + crumbs.map(function (h, i) {
        return jump(kept.crumbs[i] || "…", [selected.path.slice(0, i + 1), null]);
      }).join(" › ");
    }

    var shownBox = has(selected.member) ? null : boxOf(selected.h);
    if (shownBox && shownBox.levels) html += levelSection(shownBox);

    if (e) {
      var keys = Object.keys(e.attributes).sort().filter(function (k) {
        var v = e.attributes[k];
        return v !== null && v !== "" && !(Array.isArray(v) && v.length === 0);
      });
      if (keys.length) {
        html += "<h3>Details</h3><dl>";
        keys.forEach(function (k) {
          html += "<dt>" + escapeHtml(k) + "</dt><dd>" + escapeHtml(value(e.attributes[k])) + "</dd>";
        });
        html += "</dl>";
      }
      html += flowSection(selected.element, e);
      html += elsewhere(e);
      html += sameData(e);
      html += linkList("Links out", e.links, "out");
      html += linkList("Links in", e.links, "in");
    }

    html += relationList("Uses", true) + relationList("Used by", false);

    var mermaid = kept.mermaid;
    if (mermaid) {
      html += '<h3>Mermaid</h3><button type="button" class="mermaid-toggle">Show Mermaid</button> ' +
        '<button type="button" class="mermaid-copy">Copy</button>' +
        '<pre class="mermaid-text" hidden>' + escapeHtml(mermaid) + "</pre>";
    }
    panel.innerHTML = html;
    writeHash();
  }

  // The level a box shows, and the offer to show it in all boxes of its
  // kind.
  function levelSection(b) {
    var names = [b.level].concat(b.levels.map(function (l) { return l.name; }));
    var name = names[levelIndex(b)];
    var all = levelDefault[b.level] || b.level;
    var html = "<h3>Level</h3><p>Shows " + escapeHtml(name);
    if (name === all) return html + ", as all " + escapeHtml(b.level) + " boxes.</p>";
    return html + ' <button type="button" class="level-all" data-own="' + escapeHtml(b.level) + '" data-name="' + escapeHtml(name) + '">Show ' +
      escapeHtml(name) + " in all " + escapeHtml(b.level) + " boxes</button></p>";
  }

  // ---- The link ----

  // While a link is being followed, the address is left as it is.
  var restoring = false;

  // The address names the view, the selected element (by type and key, so
  // that it holds for later builds of the map) and the levels shown.
  function writeHash() {
    if (!started || restoring || location.hash === "#tiles") return;
    var parts = [];
    if (data.views && data.views.length > 1) parts.push("view=" + encodeURIComponent(data.view));
    // The element's type and key, from its data or, until the file with
    // its data has loaded, from the search index: the address names the
    // selection at once, also for a jump (see jumpTo) right after it.
    var e = selected && has(selected.element) ? (kept.element || elementOf(selected.element)) : null;
    var entry = !e && selected && has(selected.element) && searchIndex ? searchIndex.entries[selected.element] : null;
    if (e) parts.push("element=" + encodeURIComponent(e.type) + ":" + encodeURIComponent(e.key));
    else if (entry) parts.push("element=" + encodeURIComponent(entry[1]) + ":" + encodeURIComponent(entry[2]));
    var all = Object.keys(levelDefault).sort().map(function (k) { return encodeURIComponent(k) + ":" + encodeURIComponent(levelDefault[k]); });
    if (all.length) parts.push("levels=" + all.join(","));
    var single = Object.keys(levelChoice).sort().map(function (h) { return h + ":" + levelChoice[h]; });
    if (single.length) parts.push("boxes=" + single.join(","));
    if (flowMode !== "activity") parts.push("behaviours=" + flowMode);
    var switched = Object.keys(flowSwitched).sort();
    if (switched.length) parts.push("switched=" + switched.join(","));
    if (room) parts.push("in=" + encodeURIComponent(room.path));
    var hash = parts.length ? "#" + parts.join("&") : "";
    if (hash !== location.hash) history.replaceState(null, "", location.pathname + location.search + hash);
  }

  // Follows the address of a link: view, levels, then the element.
  // With `back` (the camera of an entry of the history), the camera
  // returns there rather than flying to the element.
  function readHash(back) {
    // Back into rooms (see enterRoom): no flight, the camera is set there.
    var rooms = back && back.rooms ? back : null;
    var animateTo = function (target, done) {
      if (!rooms) { animate(target, done); return; }
      toMap();
      setRooms(rooms.rooms);
      cam = { x: rooms.cam.x, y: rooms.cam.y, k: rooms.cam.k };
      draw();
      if (done) done();
    };
    var text = location.hash.slice(1);
    if (text === "tiles") return;
    if (!text) {
      if (back) { select(null); animateTo(back); }
      return;
    }
    var q = {};
    text.split("&").forEach(function (p) {
      var i = p.indexOf("=");
      if (i > 0) q[p.slice(0, i)] = p.slice(i + 1);
    });
    var pairs = function (v) {
      return (v || "").split(",").filter(Boolean).map(function (p) {
        var i = p.indexOf(":");
        return i > 0 ? [decodeURIComponent(p.slice(0, i)), decodeURIComponent(p.slice(i + 1))] : null;
      }).filter(Boolean);
    };
    restoring = true;
    var apply = function () {
      levelDefault = {};
      pairs(q.levels).forEach(function (p) { levelDefault[p[0]] = p[1]; });
      levelChoice = {}; levelOwner = {};
      pairs(q.boxes).forEach(function (p) { var n = Number(p[1]); if (n >= 0 && n === Math.floor(n)) levelChoice[p[0]] = n; });
      levelControl();
      flowMode = q.behaviours === "sequence" ? "sequence" : "activity";
      flowSwitched = {};
      (q.switched || "").split(",").forEach(function (k) { if (/^[0-9a-f]+:[0-9]+$/.test(k)) flowSwitched[k] = true; });
      flowModeControl();
      var deeper = q["in"] && decodeURIComponent(q["in"]);
      // The rooms start from a behaviour box ("file:method/…"), which is
      // flown to first; the element selected can be elsewhere, picked in a
      // room (see "Picking in behaviours"), and is selected once the camera
      // is there.
      var home = deeper ? keyElement(deeper.split("/")[0].split(":")[1]) : null;
      var finish = function (then) {
        restoring = false;
        var done = function () { if (typeof then === "function") then(); writeHash(); draw(); };
        if (deeper && !back) descend(deeper, done);
        else done();
      };
      var target = pairs(q.element)[0];
      if (!target && back) { select(null); animateTo(back); finish(); return; }
      // Rooms without a selection start from their behaviour box too.
      if (!target && deeper && has(home)) {
        whenSearch(function () {
          if (!searchIndex.entries[home]) { finish(); return; }
          var h = place(home);
          flyTo(h[0], h[1], function () { finish(); });
        });
        return;
      }
      if (!target) { finish(); return; }
      whenSearch(function () {
        var entries = searchIndex.entries;
        for (var i = 0; i < entries.length; i++) {
          if (entries[i][1] === target[0] && entries[i][2] === target[1]) {
            var p = place(i);
            if (back) {
              var member = p[1];
              locate(p[0], function (found) {
                if (found) select({ h: found.box.h, element: has(member) ? member : found.box.element, member: has(member) ? member : null, path: p[0] });
                animateTo(back, finish);
              });
            } else if (deeper && has(home) && home !== i && searchIndex.entries[home]) {
              var h = place(home), n = i;
              flyTo(h[0], h[1], function () { finish(function () { selectElement(n, null); }); });
            } else flyTo(p[0], p[1], finish);
            return;
          }
        }
        finish();
      });
    };
    var view = q.view && decodeURIComponent(q.view);
    if (view && view !== data.view && viewBase(view) !== null) switchView(view, apply);
    else apply();
  }

  // What the element stands for, or is shown as, in the map's other views.
  function elsewhere(e) {
    if (!e.elsewhere || !e.elsewhere.length) return "";
    var title = e.type === "component" ? "Represents" : "Represented by";
    return "<h3>" + title + "</h3><ul>" + e.elsewhere.map(function (r) {
      return '<li><a href="#" class="elsewhere" data-in-view="' + escapeHtml(r[0]) + '" data-type="' +
        escapeHtml(r[1]) + '" data-key="' + escapeHtml(r[2]) + '">' + escapeHtml(r[3]) + "</a> " +
        '<span class="type">' + escapeHtml(r[1]) + " · view " + escapeHtml(r[0]) + "</span></li>";
    }).join("") + "</ul>";
  }

  // Data structures: those that facts join to this one (maps, copies,
  // represents between classes, tables and messages), then those that an
  // inferencer estimates similar, with the value as "~ 0.83" (how well
  // the fields match, not a probability) and the field pairs.
  var STRUCTURES = { "class": true, dataset: true, data_type: true };
  var SAME_DATA = { maps: true, copies: true, represents: true };

  function sameData(e) {
    if (!STRUCTURES[e.type]) return "";
    var proven = (e.links || []).filter(function (l) { return SAME_DATA[l[2]]; });
    var similar = e.similar || [];
    if (!proven.length && !similar.length) return "";
    if (!searchIndex) { loadSearch(); return '<h3>Same data</h3><p class="hint">Loading…</p>'; }
    var seen = {};
    proven = proven.filter(function (l) {
      var other = searchIndex.entries[l[1]];
      if (!STRUCTURES[other[1]] || seen[l[1]]) return false;
      seen[l[1]] = true;
      return true;
    });
    var html = "";
    if (proven.length) {
      html += "<h3>Same data, proven (" + proven.length + ")</h3><ul>" + proven.map(function (l) {
        var other = searchIndex.entries[l[1]];
        return "<li>" + jump(other[0], place(l[1])) + ' <span class="type">' + escapeHtml(other[1]) +
          " · " + escapeHtml(l[2]) + "</span></li>";
      }).join("") + "</ul>";
    }
    if (similar.length) {
      html += '<h3>Similar, estimated (' + similar.length + ")</h3><ul class=\"similar\">" +
        similar.slice(0, 50).map(function (s) {
          var other = searchIndex.entries[s[0]];
          var pairs = s[2].map(function (p) {
            return escapeHtml(p[0]) + (p[0] === p[1] ? "" : " = " + escapeHtml(p[1]));
          }).join(", ");
          return '<li><span class="estimate" title="Estimated: how well the fields match, not a probability">' +
            approx(s[1]) + "</span> " + jump(other[0], place(s[0])) + ' <span class="type">' +
            escapeHtml(other[1]) + "</span>" + (pairs ? '<div class="pairs">' + pairs + "</div>" : "") + "</li>";
        }).join("") + "</ul>";
    }
    return html;
  }

  // A value of 0..100 as it is shown: "~ 0.83".
  function approx(v) { return "~ " + (v >= 100 ? "1.00" : "0." + (v < 10 ? "0" : "") + v); }

  // Names and places of linked elements come from the search index, which
  // is loaded the first time a link list is shown.
  function linkList(title, links, dir) {
    var list = links.filter(function (l) { return l[0] === dir; });
    if (!list.length) return "";
    var head = "<h3>" + title + " (" + list.length + ")</h3>";
    if (!searchIndex) { loadSearch(); return head + '<p class="hint">Loading…</p>'; }
    var html = head + "<ul>";
    list.slice(0, 200).forEach(function (l) {
      var e = searchIndex.entries[l[1]];
      html += "<li>" + escapeHtml(l[2]) + (l[3] ? " (heuristic)" : "") + " " + jump(e[0], place(l[1])) +
        ' <span class="type">' + escapeHtml(e[1]) + "</span></li>";
    });
    return html + "</ul>";
  }

  // [box path, member element or null] of an element number.
  function place(n) {
    var e = searchIndex.entries[n];
    return [searchIndex.paths[e[3]], e[4] ? n : null];
  }

  function panelClick(e) {
    var all = e.target.closest("button.level-all");
    if (all) { setLevelDefault(all.dataset.own, all.dataset.name); return; }
    var other = e.target.closest("a.elsewhere");
    if (other) {
      e.preventDefault();
      jumpElsewhere(other.dataset.inView, other.dataset.type, other.dataset.key);
      return;
    }
    var a = e.target.closest("a.jump");
    if (a) {
      var loc = locations[Number(a.dataset.location)];
      if (loc) flyTo(loc[0], loc[1]);
      return;
    }
    var pre = panel.querySelector(".mermaid-text");
    if (e.target.closest(".mermaid-toggle") && pre) {
      pre.hidden = !pre.hidden;
      e.target.textContent = pre.hidden ? "Show Mermaid" : "Hide Mermaid";
    }
    if (e.target.closest(".mermaid-copy") && pre) copy(pre.textContent, e.target);
  }

  function copy(text, button) {
    function ok() { button.textContent = "Copied"; setTimeout(function () { button.textContent = "Copy"; }, 1500); }
    if (navigator.clipboard && window.isSecureContext) {
      navigator.clipboard.writeText(text).then(ok, function () { fallbackCopy(text) && ok(); });
    } else if (fallbackCopy(text)) ok();
  }

  function fallbackCopy(text) {
    var area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    var ok = false;
    try { ok = document.execCommand("copy"); } catch (err) { ok = false; }
    area.remove();
    return ok;
  }

  // ---- Views of the map ----

  // A selector of the map's views (such as augmented and code), shown when
  // there is more than one. Each view has its own diagrams.
  function viewControl() {
    var box = document.getElementById("uml-viewsel");
    var select = document.getElementById("uml-view-select");
    (data.views || []).forEach(function (v) {
      var option = document.createElement("option");
      option.value = v.name;
      option.textContent = v.name;
      select.appendChild(option);
    });
    select.value = data.view;
    select.addEventListener("change", function () { switchView(select.value); });
    box.hidden = !data.views || data.views.length < 2;
    levelControl();
  }

  function viewBase(name) {
    var found = null;
    (data.views || []).forEach(function (v) { if (v.name === name) found = v.base; });
    return found;
  }

  function switchView(name, done) {
    var next = viewBase(name);
    if (next === null) { if (done) done(false); return; }
    if (name === data.view) { if (done) done(true); return; }
    land();
    base = next;
    afterSwitch = done || null;
    diagrams = {}; diagramCount = 0; loading = {}; loadingCount = 0; queue = [];
    failed = {}; waiting = {}; searchIndex = null; searchLoading = false; levelChoice = {}; levelOwner = {};
    activities = {}; activityUsed = {}; activityCount = 0; activityLoading = {}; activityFailed = {};
    activityLayouts = {}; activityLayoutCount = 0; flowSwitched = {};
    selected = null; kept = { element: null, name: null, mermaid: null, crumbs: [] };
    document.getElementById("uml-view-select").value = name;
    var script = document.createElement("script");
    script.src = base + "map.js";
    script.onload = function () { script.remove(); };
    document.head.appendChild(script);
  }

  function switched() {
    metrics = data.metrics;
    levelControl();
    flowModeControl();
    drawn = null;
    renderPanel();
    fit();
    var done = afterSwitch;
    afterSwitch = null;
    if (done) done(true);
  }

  // Jumps to an element in another view, found by type and key in that
  // view's search index.
  function jumpElsewhere(view, type, key) {
    switchView(view, function (ok) {
      if (!ok) return;
      whenSearch(function () {
        var entries = searchIndex.entries;
        for (var i = 0; i < entries.length; i++) {
          if (entries[i][1] === type && entries[i][2] === key) { var p = place(i); flyTo(p[0], p[1]); return; }
        }
      });
    });
  }

  var searchWaiters = [];

  function whenSearch(f) {
    if (searchIndex) { f(); return; }
    searchWaiters.push(f);
    loadSearch();
  }

  // ---- Search ----

  var searchInput, searchResults, searchLoading = false;

  function searchControl() {
    searchInput = document.getElementById("uml-search");
    searchResults = document.getElementById("uml-results");
    searchInput.addEventListener("focus", loadSearch);
    searchInput.addEventListener("input", function () { loadSearch(); runSearch(); });
    searchResults.addEventListener("click", pick);
    searchResults.addEventListener("keydown", function (e) { if (e.key === "Enter") pick(e); });
  }

  function loadSearch() {
    if (searchIndex || searchLoading) return;
    searchLoading = true;
    var script = document.createElement("script");
    script.src = base + "search.js";
    script.onload = function () { script.remove(); };
    document.head.appendChild(script);
  }

  var hits = [];

  function searchLoaded() {
    var waiters = searchWaiters;
    searchWaiters = [];
    waiters.forEach(function (f) { f(); });
    flowVersion++; flowCache = {};
    dirty = true;
    refresh();
    runSearch();
    if (selected) renderPanel();
  }

  function runSearch() {
    if (!searchInput) return;
    var q = searchInput.value.trim().toLowerCase();
    if (q.length < 2 || !searchIndex) { searchResults.hidden = true; return; }
    // Exact names first, then names that start with the query, then names
    // that contain it, then keys that contain it; each in index order.
    var ranks = [[], [], [], []];
    var entries = searchIndex.entries;
    for (var i = 0; i < entries.length && ranks[0].length < MAX_HITS; i++) {
      var s = entries[i];
      var name = s[0].toLowerCase();
      var at = name.indexOf(q);
      var rank = at === 0 ? (name.length === q.length ? 0 : 1) : at > 0 ? 2 : s[2].toLowerCase().indexOf(q) >= 0 ? 3 : -1;
      if (rank >= 0 && ranks[rank].length < MAX_HITS) ranks[rank].push(i);
    }
    hits = ranks[0].concat(ranks[1], ranks[2], ranks[3]).slice(0, MAX_HITS);
    searchResults.innerHTML = hits.map(function (n, i) {
      var s = entries[n];
      var where = searchIndex.where && searchIndex.where[s[3]];
      return '<li tabindex="0" data-hit="' + i + '">' + escapeHtml(s[0]) + ' <span class="type">' + escapeHtml(s[1]) + "</span>" +
        (where ? ' <span class="where">in ' + escapeHtml(where) + "</span>" : "") + "</li>";
    }).join("");
    searchResults.hidden = hits.length === 0;
  }

  function pick(e) {
    var li = e.target.closest("li");
    if (!li) return;
    searchResults.hidden = true;
    var p = place(hits[Number(li.dataset.hit)]);
    flyTo(p[0], p[1]);
  }

  // ---- Views ----

  var tiles = null;

  function viewSwitch() {
    var buttons = document.querySelectorAll("#views button");
    buttons.forEach(function (b) {
      b.addEventListener("click", function () { show(b.dataset.view); });
    });
    if (location.hash === "#tiles") show("tiles");
  }

  function show(view) {
    document.querySelectorAll("[data-view]").forEach(function (n) {
      if (n.tagName === "BUTTON") n.setAttribute("aria-pressed", String(n.dataset.view === view));
      else n.hidden = n.dataset.view !== view;
    });
    if (view === "tiles") {
      if (location.hash !== "#tiles") history.replaceState(null, "", "#tiles");
      if (!tiles) startTiles();
      else if (tiles.invalidateSize) tiles.invalidateSize();
    } else {
      if (location.hash) history.replaceState(null, "", location.pathname + location.search);
      writeHash();
      stage = null;
      render(true);
    }
  }

  function startTiles() {
    tiles = "starting";
    var css = document.createElement("link");
    css.rel = "stylesheet";
    css.href = "assets/leaflet/leaflet.css";
    document.head.appendChild(css);
    var scripts = ["assets/leaflet/leaflet.js", "data.js", "assets/map.js"];
    (function next() {
      if (!scripts.length) { tiles = window.SDM_TILES.start(); return; }
      var s = document.createElement("script");
      s.src = scripts.shift();
      s.onload = next;
      document.head.appendChild(s);
    })();
  }
})();
