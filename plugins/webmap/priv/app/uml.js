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
  // Nothing fades: whatever shows is drawn at full opacity, so that every
  // zoom level at which the camera rests is crisp. A box's text shows from
  // TEXT_PX (font size on screen) on. Until TEXT_FULL_PX its name also
  // shows as a small label of fixed size, which covers the header below:
  // a name once readable stays readable when zooming in further.
  var TEXT_PX = 5.5;
  var TEXT_FULL_PX = 8;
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
  var HUGE_BOX = 2000;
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
  var drawnEdges = 0;
  var wanted = [];
  var near = [];
  // The zoom of Fit, for the current size of the screen.
  var fitZoom = 1;
  var drawn = null;
  var dirty = true;
  var idleTimer = null;

  var svg, viewport, overlay, panel, status;
  // The current redraw (see el): its number, whether it runs, and the
  // elements it made or kept.
  var gen = 0;
  var redrawing = false;
  var made = [];
  var cam = { x: 0, y: 0, k: 1 };
  var pending = false;
  var lastMove = 0;
  var moving = false;
  var lastRender = 0;

  // Data scripts call these.
  window.SDM_UML = {
    map: function (d) { data = d; if (started) switched(); else start(); },
    diagram: function (h, d) { if (loading[h]) received(h, d); },
    search: function (index) { searchIndex = index; searchLoaded(); },
    // For tests: what is loaded and drawn.
    stats: function () {
      return { diagrams: diagramCount, loading: loadingCount, queued: queue.length, flying: flying, boxes: drawnBoxes, edges: drawnEdges, frame: frame, camera: cam };
    },
    flyTo: function (path, member, done) { flyTo(path, member, done); },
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
    place: function (n) { return place(n); }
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
    if (!kept.element && has(selected.element)) { kept.element = elementOf(selected.element); changed = changed || !!kept.element; }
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
    // Arrow of a selected box's edges, sized by the stroke.
    var rel = el("marker", { id: "m-rel", viewBox: "0 0 12 12", refX: 12, refY: 6, markerWidth: 6, markerHeight: 6, orient: "auto", markerUnits: "strokeWidth" }, d);
    el("path", { d: "M0,0 L12,6 L0,12 z", "class": "marker-rel" }, rel);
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
    var c = fitRect(0, 0, Math.max(data.world[0], 1), Math.max(data.world[1], 1), 24);
    cam = c;
    render(true);
  }

  function zoomAt(sx, sy, factor) {
    land();
    var k = Math.min(Math.max(cam.k * factor, 1e-4), 1e5);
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

  function animateTo(target, done) {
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
    idleTimer = setTimeout(function () { idleTimer = null; draw(); }, IDLE_MS);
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
    svg.style.transform = "translate(" + tx + "px," + ty + "px) scale(" + r + ")";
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
    made = [viewport];
    positions = {};
    drawnBoxes = 0;
    drawnEdges = 0;
    var s = size();
    var w = s.w / cam.k, h = s.h / cam.k;
    var view = { x: cam.x - w * OVERSCAN, y: cam.y - h * OVERSCAN, w: w * (1 + 2 * OVERSCAN), h: h * (1 + 2 * OVERSCAN) };
    drawn = { x: view.x, y: view.y, w: view.w, h: view.h, k: cam.k, cx: cam.x, cy: cam.y };
    camera(w, h);
    near = [];
    fitZoom = fitRect(0, 0, Math.max(data.world[0], 1), Math.max(data.world[1], 1), 24).k;
    data.roots.forEach(function (b) { drawBox(b, 0, 0, 1, viewport, view, []); });
    redrawing = false;
    sweep();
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

  function drawBox(b, ox, oy, s, parent, view, path) {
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
    var g = el("g", { "class": "box kind-" + b.kind, "data-h": b.h }, parent, b.h);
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
    var fx2 = Math.min(r[0] + r[2], lv[2] + pad), fy2 = Math.min(r[1] + r[3], lv[3] + pad);
    var clipped = fx > r[0] || fy > r[1] || fx2 < r[0] + r[2] || fy2 < r[1] + r[3];
    el("rect", {
      x: fx, y: fy, width: fx2 - fx, height: fy2 - fy,
      "class": (isSelected ? "frame selected" : "frame") + (clipped ? " clipped" : ""),
      "data-rect": clipped ? r.join(",") : null
    }, g);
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
    }
    // The small name label goes only once the text is large enough to
    // read, so there is no zoom level without a readable name. For a
    // while both show; the label's background covers the header below it.
    if (fontPx < TEXT_FULL_PX) tinyLabel(b, g, s, textShown);
    if (b.ports) drawPorts(b, g, here, fontPx >= TEXT_PX);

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
      if (path.length > 0 && (childPx < CHILD_PX || cam.k / fitZoom < FIT_ZOOM)) return;
      var ig = el("g", { transform: "translate(" + (r[0] + i[0]) + "," + (r[1] + i[1]) + ") scale(" + (1 / i[4]) + ")", "class": "inner" }, g);
      var ox2 = wx + i[0] * s, oy2 = wy + i[1] * s;
      if (childPx >= EDGE_CHILD_PX) {
        d.data.paths.forEach(function (p, n) {
          if (drawnEdges < MAX_EDGES && pathShown(p, ox2, oy2, innerS, view)) { drawnEdges++; drawPath(p, n, ig, innerPx >= TEXT_PX, ox2, oy2, innerS, view); }
        });
      }
      // Boxes too small for any text are only outlines, one path for each
      // kind of box instead of an element group each: hundreds of small
      // groups made every redraw slow to lay out and paint.
      var outlines = {};
      d.data.boxes.forEach(function (c) {
        if (c.rect[2] * innerS * cam.k < OUTLINE_PX) outlineBox(c, ox2, oy2, innerS, view, innerPath, outlines);
        else drawBox(c, ox2, oy2, innerS, ig, view, innerPath);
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

  // How far the ports of a box reach past its left and right border, in
  // the box's units; computed once.
  function portExtent(b) {
    if (!b.ports) return [0, 0];
    if (!b.ext) {
      var left = 0, right = 0, w = b.rect[2];
      b.ports.forEach(function (p) {
        var c = p.circle, l = p.label;
        left = Math.max(left, -Math.min(l[0], c[0] - c[2]));
        right = Math.max(right, Math.max(l[0] + l[2], c[0] + c[2]) - w);
      });
      b.ext = [left, right];
    }
    return b.ext;
  }

  // The interfaces of a component in UML notation: a provided one as a
  // ball on a stub, a required one as a socket (the half circle facing the
  // component). A click selects the box inside that holds its content.
  function drawPorts(b, g, path, textShown) {
    // Ports are placed relative to the box, which has no transform itself.
    var host = el("g", { transform: "translate(" + b.rect[0] + "," + b.rect[1] + ")", "class": "ports" }, g);
    b.ports.forEach(function (p) {
      var c = p.circle, cx = c[0], cy = c[1], r = c[2];
      var isSelected = selected && selected.h === p.h && !has(selected.member);
      var pg = el("g", { "class": "port " + p.kind + (isSelected ? " selected" : ""), "data-h": p.h }, host, p.h);
      pg.__port = { h: p.h, path: path.concat([p.h]) };
      if (p.kind === "provided") {
        el("line", { x1: p.at[0], y1: p.at[1], x2: cx + r, y2: cy, "class": "stub" }, pg);
        el("circle", { cx: cx, cy: cy, r: r, "class": "ball" }, pg);
      } else {
        el("line", { x1: p.at[0], y1: p.at[1], x2: cx - r, y2: cy, "class": "stub" }, pg);
        el("path", { d: "M" + cx + "," + (cy - r) + " A" + r + "," + r + " 0 0 0 " + cx + "," + (cy + r), "class": "socket" }, pg);
      }
      // A transparent target, so that the thin shapes are easy to hit.
      el("rect", { x: Math.min(p.at[0], cx - r), y: cy - r, width: Math.abs(cx - p.at[0]) + r, height: 2 * r, "class": "hit" }, pg);
      if (textShown) {
        var l = p.label;
        var t = el("text", { x: l[0], y: l[1], "class": "line label port-label" }, pg);
        setText(t, l[3]);
        if (l[5]) setText(el("title", {}, t), l[5]);
      }
    });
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

  // Before its text is readable, a box large enough on screen shows its
  // name at a fixed small size, cut to the box's width, like a map label.
  // While the text shows as well, a strip in the box's colour covers the
  // top of the box, so the header below does not shine through.
  function tinyLabel(b, g, s, overText) {
    var unit = s * cam.k;
    var wpx = b.rect[2] * unit, hpx = b.rect[3] * unit;
    if (wpx < 40 || hpx < LABEL_PX + 6) return;
    var name = nameOf(b);
    var maxChars = Math.floor((wpx - 8) / (LABEL_PX * metrics.char_width / metrics.font_size));
    if (maxChars < 3) return;
    if (name.length > maxChars) name = name.slice(0, maxChars - 1) + "…";
    var lg = el("g", { "class": "tiny-label" }, g);
    var x0 = b.rect[0], y0 = b.rect[1];
    if (overText) el("rect", { x: x0 + 1 / unit, y: y0 + 1 / unit, width: b.rect[2] - 2 / unit, height: Math.min(LABEL_PX + 6, hpx - 2) / unit, "class": "cover" }, lg);
    el("rect", { x: x0 + 2 / unit, y: y0 + 2 / unit, width: (name.length * LABEL_PX * metrics.char_width / metrics.font_size + 4) / unit, height: (LABEL_PX + 4) / unit }, lg);
    var t = el("text", { x: x0 + 4 / unit, y: y0 + (LABEL_PX + 2) / unit, "font-size": LABEL_PX / unit }, lg);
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
    t.__line = { member: member, box: box, path: path };
  }

  // An edge is cut to the drawn area (view, in world units, mapped into the
  // diagram at offset ox, oy and scale s) before it is drawn. Deep inside a
  // diagram an edge of an outer one can be millions of pixels long, and the
  // browser would draw every dash of it, freezing for seconds. Each piece
  // starts its dashes where the whole edge would have them, and only the
  // piece that keeps the edge's end gets the arrow.
  function drawPath(p, n, parent, labels, ox, oy, s, view) {
    var kind = p[2];
    var marker = { generalization: "m-triangle", realization: "m-triangle", dependency: "m-arrow", nesting: "m-nest" }[kind];
    var cls = "edge " + kind + (p[3] ? " heuristic" : "");
    var rect = [(view.x - ox) / s, (view.y - oy) / s, (view.x + view.w - ox) / s, (view.y + view.h - oy) / s];
    clipPolyline(p[4], rect).forEach(function (piece, m) {
      var pts = [];
      for (var i = 0; i < piece.points.length; i += 2) pts.push(piece.points[i] + "," + piece.points[i + 1]);
      el("polyline", {
        points: pts.join(" "),
        "class": cls,
        "stroke-dashoffset": piece.offset > 0 ? piece.offset * s * cam.k : null,
        "marker-end": piece.end ? "url(#" + marker + ")" : null
      }, parent, n + "." + m);
    });
    if (p[5] && labels) {
      var t = el("text", { x: p[5][0], y: p[5][1], "class": "line label" + (p[3] ? " heuristic" : "") }, parent, n);
      setText(t, p[5][3]);
      if (p[5][5] || p[3]) setText(el("title", {}, t), (p[5][5] || p[5][3]) + (p[3] ? " (heuristic)" : ""));
    }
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
    locate(path, function (found) {
      if (!found) { if (done) done(false); return; }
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
    });
    svg.setAttribute("tabindex", "0");
    panel.addEventListener("click", panelClick);
  }

  function click(e, zoom) {
    if (moving) { moving = false; svg.classList.remove("moving"); }
    var target = document.elementFromPoint(e.clientX, e.clientY);
    var line = null, boxG = null, port = null;
    for (var n = target; n && n !== svg; n = n.parentNode) {
      if (n.__level) { showLevel(n.__level.box, n.__level.n); return; }
      if (!line && n.__line && has(n.__line.member)) line = n.__line;
      if (!port && n.__port) port = n.__port;
      if (n.__outline) { boxG = outlineAt(n.__outline, e); if (boxG) break; }
      if (n.__box) { boxG = n.__box; break; }
    }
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

  function select(s) {
    selected = s;
    kept = { element: null, name: null, mermaid: null, crumbs: [] };
    seq = null;
    if (s) kept.crumbs = s.path.map(function (h) {
      var b = boxOf(h);
      if (b) return nameOf(b);
      var l = levelByFile(h);
      return l ? nameOf(l.box) + " (" + l.level.name + ")" : null;
    });
    keep();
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
    var html = "";
    var e = kept.element;
    if (e) {
      html += "<h2>" + escapeHtml(e.name) + '</h2><div class="type">' + escapeHtml(e.type) +
        (e.layers.length ? " · " + e.layers.map(escapeHtml).join(", ") : "") + "</div>";
      html += '<div class="key">' + escapeHtml(e.key) + "</div>";
    } else {
      html += "<h2>" + escapeHtml(kept.name || "") + "</h2>";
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
      html += elsewhere(e);
      html += sequenceSection(e, selected.element);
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
    var e = selected && has(selected.element) ? (kept.element || elementOf(selected.element)) : null;
    if (e) parts.push("element=" + encodeURIComponent(e.type) + ":" + encodeURIComponent(e.key));
    var all = Object.keys(levelDefault).sort().map(function (k) { return encodeURIComponent(k) + ":" + encodeURIComponent(levelDefault[k]); });
    if (all.length) parts.push("levels=" + all.join(","));
    var single = Object.keys(levelChoice).sort().map(function (h) { return h + ":" + levelChoice[h]; });
    if (single.length) parts.push("boxes=" + single.join(","));
    var hash = parts.length ? "#" + parts.join("&") : "";
    if (hash !== location.hash) history.replaceState(null, "", location.pathname + location.search + hash);
  }

  // Follows the address of a link: view, levels, then the element.
  function readHash() {
    var text = location.hash.slice(1);
    if (!text || text === "tiles") return;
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
      var finish = function () { restoring = false; writeHash(); draw(); };
      var target = pairs(q.element)[0];
      if (!target) { finish(); return; }
      whenSearch(function () {
        var entries = searchIndex.entries;
        for (var i = 0; i < entries.length; i++) {
          if (entries[i][1] === target[0] && entries[i][2] === target[1]) {
            var p = place(i);
            flyTo(p[0], p[1], finish);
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

  // ---- Sequence diagrams ----
  //
  // The calls of a method (in the order of the code, lambda bodies inlined)
  // come with its element details as [method, class] numbers. The diagram
  // starts with the method's own calls; each call opens to show the calls
  // it makes, and closes again. Calls of a method whose details are not
  // loaded yet are fetched by loading the diagram that lists it. Drawn as
  // SVG text built with escaped names.

  var SEQ_MAX = 500;
  var SEQ_ROW = 26, SEQ_HEAD = 34, SEQ_FONT = 12, SEQ_CW = 7.3, SEQ_GAP = 28, SEQ_LOOP = 22;
  var seq = null;
  var callsOf = {};
  var fetching = {};

  // Where a sequence starts for an element: the method itself, if it calls
  // anything, or the methods that serve an entry element.
  function sequenceStarts(e, n) {
    if (e.calls) {
      callsOf[n] = e.calls;
      return [{ entry: null, method: n, cls: e["class"] }];
    }
    return (e.entry || []).map(function (m) { return { entry: n, method: m[0], cls: m[1] }; });
  }

  function sequenceSection(e, n) {
    var starts = sequenceStarts(e, n);
    if (!starts.length) return "";
    var html = "<h3>Sequence</h3>";
    if (!seq) {
      return html + starts.map(function (st, i) {
        return '<button type="button" class="seq-start" data-seq-start="' + i + '">Show sequence' +
          (starts.length > 1 ? " " + (i + 1) : "") + "</button> ";
      }).join("");
    }
    if (!searchIndex) { loadSearch(); return html + '<p class="hint">Loading…</p>'; }
    var model = sequenceModel();
    html += '<button type="button" class="seq-close">Hide sequence</button> ' +
      '<button type="button" class="seq-collapse">Collapse all</button> ' +
      '<button type="button" class="seq-large">' + (seq.large ? "Smaller" : "Larger") + "</button> " +
      '<button type="button" class="seq-mermaid-toggle">Show Mermaid</button> ' +
      '<button type="button" class="seq-mermaid-copy">Copy</button>' +
      '<p class="hint">Calls in the order of the code; branches and loops are not shown. ' +
      "Click + to open a call.</p>" +
      '<div class="sequence' + (seq.large ? " large" : "") + '">' +
      (seq.large ? '<div class="seq-bar"><button type="button" class="seq-large">Smaller</button></div>' : "") +
      sequenceSvg(model) + "</div>" +
      '<pre class="seq-mermaid" hidden>' + escapeHtml(sequenceMermaid(model)) + "</pre>";
    return html;
  }

  // The rows of the diagram as it is opened now.
  function sequenceModel() {
    var rows = [], count = 0, cut = false;
    // Whether the calls of a method are known, asking for them if not.
    var known = function (n) {
      if (!callsOf.hasOwnProperty(n)) fetchCalls(n);
      return callsOf.hasOwnProperty(n);
    };
    var calls = known(seq.method) ? callsOf[seq.method] : [];
    function walk(list, fromCls, path, key, depth) {
      list.forEach(function (c, i) {
        if (count >= SEQ_MAX) { cut = true; return; }
        var callee = c[0], k = key + "." + i;
        var row = { from: fromCls, to: c[1], method: callee, key: k, depth: depth, state: "closed" };
        rows.push(row);
        count++;
        var isKnown = callsOf.hasOwnProperty(callee);
        if (path.indexOf(callee) >= 0) row.state = "recursion";
        else if (isKnown && !callsOf[callee].length) row.state = "leaf";
        else if (seq.open[k] && !known(callee)) row.state = "loading";
        else if (seq.open[k] && !callsOf[callee].length) row.state = "leaf";
        else if (seq.open[k]) { row.state = "open"; walk(callsOf[callee], c[1], path.concat([callee]), k, depth + 1); }
      });
    }
    walk(calls, seq.cls, [seq.method], "", 0);
    // Lifelines in the order they first appear.
    var lifelines = [seq.cls];
    rows.forEach(function (r) {
      if (lifelines.indexOf(r.from) < 0) lifelines.push(r.from);
      if (lifelines.indexOf(r.to) < 0) lifelines.push(r.to);
    });
    return { rows: rows, cut: cut, lifelines: lifelines };
  }

  function fetchCalls(n) {
    if (fetching[n] || callsOf.hasOwnProperty(n) || !searchIndex) return;
    var e = elementOf(n);
    if (e) { callsOf[n] = e.calls || []; return; }
    fetching[n] = true;
    locate(place(n)[0], function () {
      var found = elementOf(n);
      callsOf[n] = found && found.calls ? found.calls : [];
      delete fetching[n];
      if (seq) renderPanel();
    });
  }

  function nameOfNumber(n) { return searchIndex.entries[n] ? searchIndex.entries[n][0] : "?"; }

  function seqLabel(r) { return nameOfNumber(r.method) + (r.state === "recursion" ? " (recursion)" : ""); }

  function sequenceSvg(m) {
    var names = ["Caller"].concat(m.lifelines.map(nameOfNumber));
    if (seq.entry !== null) names[0] = nameOfNumber(seq.entry);
    // Column 0 is the caller; lifeline i is column i + 1.
    var col = function (cls) { return m.lifelines.indexOf(cls) + 1; };
    var widths = names.map(function (t) { return Math.max(60, t.length * SEQ_CW + 16); });
    var x = [widths[0] / 2 + 24];
    for (var i = 1; i < names.length; i++) x.push(x[i - 1] + (widths[i - 1] + widths[i]) / 2 + SEQ_GAP);
    var msgs = [{ a: 0, b: 1, label: nameOfNumber(seq.method), row: null }].concat(m.rows.map(function (r) {
      return { a: col(r.from), b: col(r.to), label: seqLabel(r), row: r };
    }));
    // Make room for each label between the lifelines it joins.
    msgs.forEach(function (g) {
      var lo = Math.min(g.a, g.b), hi = Math.max(g.a, g.b);
      if (lo === hi) return;
      var need = g.label.length * SEQ_CW + 24 - (x[hi] - x[lo]);
      if (need > 0) for (var j = hi; j < x.length; j++) x[j] += need;
    });
    var right = x[x.length - 1] + widths[widths.length - 1] / 2;
    msgs.forEach(function (g) {
      if (g.a === g.b) right = Math.max(right, x[g.a] + SEQ_LOOP + 6 + g.label.length * SEQ_CW);
    });
    var height = SEQ_HEAD + (msgs.length + 1) * SEQ_ROW + (m.cut ? SEQ_ROW : 0);
    var out = ['<svg class="seq" xmlns="http://www.w3.org/2000/svg" width="' + Math.ceil(right + 12) +
      '" height="' + height + '" font-size="' + SEQ_FONT + '">'];
    names.forEach(function (t, i) {
      var w = widths[i], cx = x[i];
      var jumpTo = i === 0 ? seq.entry : m.lifelines[i - 1];
      out.push('<line class="lifeline" x1="' + cx + '" y1="' + (SEQ_HEAD - 6) + '" x2="' + cx + '" y2="' + height + '"/>');
      out.push('<rect class="head" x="' + (cx - w / 2) + '" y="4" width="' + w + '" height="' + (SEQ_HEAD - 10) + '"/>');
      out.push('<text class="head-text' + (jumpTo !== null ? ' seq-jump" data-seq-jump="' + jumpTo : "") +
        '" x="' + cx + '" y="' + (SEQ_HEAD - 14) + '" text-anchor="middle">' + escapeHtml(t) + "</text>");
    });
    msgs.forEach(function (g, i) {
      var y = SEQ_HEAD + (i + 1) * SEQ_ROW;
      var r = g.row;
      var cls = "msg" + (r && r.state === "recursion" ? " recursion" : "");
      var xa = x[g.a], xb = x[g.b], tx;
      if (g.a === g.b) {
        out.push('<polyline class="' + cls + '" points="' + xa + "," + (y - 8) + " " + (xa + SEQ_LOOP) + "," + (y - 8) + " " +
          (xa + SEQ_LOOP) + "," + (y + 4) + " " + (xa + 2) + "," + (y + 4) + '" marker-end="url(#seq-arrow)"/>');
        tx = xa + SEQ_LOOP + 6;
        out.push('<text class="msg-text seq-jump" data-seq-jump="' + g.row.method + '" x="' + tx + '" y="' + (y - 2) + '">' + escapeHtml(g.label) + "</text>");
      } else {
        out.push('<line class="' + cls + '" x1="' + xa + '" y1="' + y + '" x2="' + (xb + (xb > xa ? -2 : 2)) + '" y2="' + y + '" marker-end="url(#seq-arrow)"/>');
        tx = (xa + xb) / 2;
        var method = r ? r.method : seq.method;
        out.push('<text class="msg-text seq-jump" data-seq-jump="' + method + '" x="' + tx + '" y="' + (y - 5) + '" text-anchor="middle">' + escapeHtml(g.label) + "</text>");
      }
      if (r && (r.state === "closed" || r.state === "open" || r.state === "loading")) {
        var sign = r.state === "open" ? "−" : r.state === "loading" ? "…" : "+";
        out.push('<g class="seq-toggle" data-seq-key="' + r.key + '"><rect x="' + (xa - 20) + '" y="' + (y - 7) + '" width="14" height="14" rx="2"/>' +
          '<text x="' + (xa - 13) + '" y="' + (y + 4) + '" text-anchor="middle">' + sign + "</text></g>");
      }
    });
    if (m.cut) {
      out.push('<text class="hint" x="12" y="' + (height - 8) + '">More calls not shown (at most ' + SEQ_MAX + ").</text>");
    }
    out.push('<defs><marker id="seq-arrow" viewBox="0 0 10 10" refX="10" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">' +
      '<path d="M0,0 L10,5 L0,10 z"/></marker></defs></svg>');
    return out.join("");
  }

  // The same text as the mermaid output (see SdmUml.Sequence), for the
  // calls opened now.
  function sequenceMermaid(m) {
    var id = function (cls) { return "p" + (m.lifelines.indexOf(cls) + 1); };
    var lines = ["sequenceDiagram", "  %% Calls in the order of the code: branches and loops are not shown.",
      "  participant p0 as " + mmLabel(seq.entry !== null ? nameOfNumber(seq.entry) : "Caller")];
    m.lifelines.forEach(function (c) { lines.push("  participant " + id(c) + " as " + mmLabel(nameOfNumber(c))); });
    lines.push("  p0->>" + id(seq.cls) + ": " + mmLabel(nameOfNumber(seq.method)));
    m.rows.forEach(function (r) {
      lines.push("  " + id(r.from) + "->>" + id(r.to) + ": " + mmLabel(nameOfNumber(r.method)));
      if (r.state === "recursion") lines.push("  Note right of " + id(r.to) + ": recursion");
    });
    if (m.cut) lines.push("  Note over " + id(seq.cls) + ": more calls not shown");
    return lines.join("\n") + "\n";
  }

  // Mermaid entity codes for everything but harmless characters, as
  // SdmUml.Mermaid.escape/1 writes them.
  function mmLabel(text) {
    if (text === "") return " ";
    var out = "";
    for (var ch of text) {
      var c = ch.codePointAt(0);
      if (/[A-Za-z0-9 _.,:=\/@'\-«»]/.test(ch)) out += ch;
      else if (c < 32 || c === 127) out += " ";
      else out += "#" + c + ";";
    }
    return out;
  }

  function sequenceClick(e) {
    var t = e.target;
    var start = t.closest("[data-seq-start]");
    if (start) {
      var el = kept.element;
      var st = el && sequenceStarts(el, selected.element)[Number(start.dataset.seqStart)];
      if (st) { seq = { entry: st.entry, method: st.method, cls: st.cls, open: {} }; renderPanel(); }
      return true;
    }
    if (!seq) return false;
    var toggle = t.closest("[data-seq-key]");
    if (toggle) {
      var k = toggle.getAttribute("data-seq-key");
      if (seq.open[k]) delete seq.open[k]; else seq.open[k] = true;
      renderPanel();
      return true;
    }
    var jumpTo = t.closest("[data-seq-jump]");
    if (jumpTo) { flyTo.apply(null, place(Number(jumpTo.getAttribute("data-seq-jump")))); return true; }
    if (t.closest(".seq-close")) { seq = null; renderPanel(); return true; }
    if (t.closest(".seq-collapse")) { seq.open = {}; renderPanel(); return true; }
    if (t.closest(".seq-large")) { seq.large = !seq.large; renderPanel(); return true; }
    var pre = panel.querySelector(".seq-mermaid");
    if (t.closest(".seq-mermaid-toggle") && pre) {
      pre.hidden = !pre.hidden;
      t.textContent = pre.hidden ? "Show Mermaid" : "Hide Mermaid";
      return true;
    }
    if (t.closest(".seq-mermaid-copy") && pre) { copy(pre.textContent, t); return true; }
    return false;
  }

  // [box path, member element or null] of an element number.
  function place(n) {
    var e = searchIndex.entries[n];
    return [searchIndex.paths[e[3]], e[4] ? n : null];
  }

  function panelClick(e) {
    if (sequenceClick(e)) return;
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
    selected = null; kept = { element: null, name: null, mermaid: null, crumbs: [] }; seq = null;
    document.getElementById("uml-view-select").value = name;
    var script = document.createElement("script");
    script.src = base + "map.js";
    script.onload = function () { script.remove(); };
    document.head.appendChild(script);
  }

  function switched() {
    metrics = data.metrics;
    levelControl();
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
