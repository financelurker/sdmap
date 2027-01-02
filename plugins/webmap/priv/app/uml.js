// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only WITH AdditionRef-SDMap-output-exception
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
(function () {
  "use strict";

  var SVG = "http://www.w3.org/2000/svg";
  var MAX_DIAGRAMS = 200;
  var MAX_LOADING = 6;
  var MAX_BOXES = 4000;
  // What shows at which zoom is decided in uml-lod.js (SDMAP_LOD, its
  // thresholds in LOD.T); the pieces are drawn by uml-draw.js.
  var LOD = window.SDMAP_LOD, T = LOD.T;
  var D = null;
  var RENDER_MS = 60;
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
  // Inner diagrams start loading a little before they are drawn (see
  // LOD.inner), while at most this share of MAX_DIAGRAMS is in memory.
  var PREFETCH_SHARE = 0.75;
  // Prefetching only pays when the camera closes in on a few boxes. When
  // more boxes than this are near, as over many packages at once, none is
  // prefetched and diagrams load once they are drawn.
  var PREFETCH_MAX_NEAR = 12;

  var data = null;
  var metrics = null;
  var diagrams = {};
  var diagramCount = 0;
  var loading = {};
  var loadingCount = 0;
  var toLoad = [];
  var failed = {};
  var frame = 0;
  // What a selection shows, kept while it is selected even if the diagram
  // it came from is dropped.
  var kept = { element: null, name: null, mermaid: null, crumbs: [], paths: null };
  // The folder of the map's files.
  var base = "uml/";
  var started = false;
  var searchIndex = null;
  var selected = null;
  // The node of a behaviour (a node of an activity, a step, a message of a
  // sequence) that the selection was picked on, by its path, or null.
  var picked = null;
  var positions = {};
  var drawnBoxes = 0;
  var drawnEdges = 0;
  // The boxes (by file) that are interfaces shown as cards beside the
  // ports of their component, outside its frame.
  var cardBoxes = {};
  var wanted = [];
  var near = [];
  // The zoom of Fit, for the current size of the screen.
  var fitZoom = 1;
  // How the component level stands at the zoom of this redraw (see
  // LOD.component).
  var zoom = null;
  var drawn = null;
  var dirty = true;
  var idleTimer = null;

  var svg, viewport, overlay, panel, lists, status;
  // The fill of the box that stands for the selection (see drawHolder).
  var holder = null;
  // The layer of activities drawn inside nodes (see "Zooming into calls"):
  // its own SVG over the map, in screen units.
  var deepSvg, deep;
  // The element around both layers, and the stage that shows a part of it.
  var drawing, stageBox;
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

  // ---- Flows into other maps ----

  // `<folder>.across.js` beside the page's folder (see "Flows across maps"
  // in the README) names the folders of the other web maps of the user,
  // relative to this one, and for each contract that leaves this map, the
  // code of other maps that offers it: by "map:number" of the contract,
  // [map, number, file, key, label, possible] each. A file of another map
  // is "x:<map>:<file>" here; its scripts carry the map (data-map), so that
  // what they bring is kept apart from what this map's files bring.
  var across = null;
  var others = {};
  // The map whose activity is being laid out or drawn, null for this one.
  var inOther = null;
  function crossMap(h) { return typeof h === "string" && h.slice(0, 2) === "x:" ? h.slice(2, h.indexOf(":", 2)) : null; }
  function crossFile(h) { return crossMap(h) === null ? h : h.slice(h.indexOf(":", 2) + 1); }
  function inMap(m, f) { return m && m !== data.name ? "x:" + m + ":" + f : f; }
  function baseOf(m) { return m ? across.maps[m] : base; }
  function scriptMap() { var c = document.currentScript; return c && c.getAttribute("data-map") || null; }
  // What the files of another map bring: their structures and classes.
  function writtenOf(m) {
    if (!m) return written;
    return (others[m] = others[m] || { s: {}, k: {} });
  }
  // A structure's key, apart from those of this map.
  function structureKey(m, k) { return m ? m + "|" + k : k; }

  // What the sequence view reads of another map `m`: the elements of its
  // diagram files (their calls, effects and names, as this map's diagrams
  // hold them), at most MAX_DIAGRAMS files at a time, the beans of its
  // classes as its calls name them, and its search index, which says the
  // file of an element. While `inOther` names a map, elementOf, nameFor and
  // callsFor look there (see crossFlow).
  function foreignOf(m) {
    var o = writtenOf(m);
    if (!o.files) { o.files = {}; o.count = 0; o.loading = {}; o.failed = {}; o.names = {}; o.keys = {}; o.beans = {}; }
    return o;
  }

  function foreignElement(m, n) {
    var files = foreignOf(m).files;
    for (var h in files) {
      var e = files[h].elements[n];
      if (e) { files[h].used = frame; return e; }
    }
    return null;
  }

  // Loads the diagram file of map `m` that holds element `n`, once its
  // search index is there.
  // The files of other maps in flight, for stats().
  var foreignLoading = 0;

  function fetchForeign(m, n) {
    var o = foreignOf(m);
    if (!o.search) {
      if (o.searching) return;
      o.searching = true;
      var index = mapScript(m, "search");
      index.onload = index.onerror = function () { index.remove(); foreignLoading--; };
      foreignLoading++;
      document.head.appendChild(index);
      return;
    }
    var e = entryOf(o.search, n), path = e && o.search.paths[e[3]];
    if (!path || path.length < 2) return;
    var h = path[path.length - 2];
    if (o.files[h] || o.loading[h] || o.failed[h]) return;
    o.loading[h] = true;
    var script = mapScript(m, "d/" + h);
    script.onload = function () { script.remove(); delete o.loading[h]; foreignLoading--; };
    script.onerror = function () { script.remove(); delete o.loading[h]; o.failed[h] = true; foreignLoading--; };
    foreignLoading++;
    document.head.appendChild(script);
  }

  // A diagram file of map `m` arrived: its elements, with that map's
  // structure keys, and the beans its calls name.
  function receivedForeign(m, h, d) {
    var o = foreignOf(m);
    if (!o.loading[h]) return;
    if (!o.files[h]) o.count++;
    o.files[h] = { elements: d.elements, used: frame };
    if (d.names) for (var k in d.names) o.names[k] = d.names[k];
    if (d.keys) for (var n in d.keys) o.keys[n] = d.keys[n];
    Object.keys(d.elements).forEach(function (x) {
      var e = d.elements[x];
      (e.effects || []).forEach(function (t) {
        t[1].forEach(function (f) { if (Array.isArray(f) && typeof f[5] === "string") f[5] = structureKey(m, f[5]); });
      });
      noteBeans(o.beans, e.calls);
    });
    while (o.count > MAX_DIAGRAMS) {
      var old = Object.keys(o.files).sort(function (a, b) { return o.files[a].used - o.files[b].used || (a < b ? -1 : 1); })[0];
      delete o.files[old];
      o.count--;
    }
    crossChanged();
  }

  // The beans of classes as calls ([method, class, bean]) name them.
  function noteBeans(beans, calls) {
    (calls || []).forEach(function (c) { if (typeof c[0] === "number" && has(c[1]) && has(c[2])) beans[c[1]] = c[2]; });
  }

  // The bean of class `cls` of the map looked at, or the class.
  function beanOfClass(cls) {
    var b = (inOther ? foreignOf(inOther).beans : classBeans)[cls];
    return has(b) ? b : cls;
  }
  var classBeans = {};

  function crossChanged() {
    flowVersion++;
    flowCache = {};
    dirty = true;
    if (started) refresh();
  }

  // A script of the folder of map `m` (null: this map).
  function mapScript(m, name) {
    if (m) loadAcross(m);
    var script = document.createElement("script");
    script.src = baseOf(m) + name + ".js";
    if (m) script.setAttribute("data-map", m);
    return script;
  }

  // The folder of map m's web map, relative to this one's: where its
  // files (uml/) lie.
  function folderOf(m) { return across.maps[m].replace(/uml\/$/, ""); }

  // Reads the file beside the web map of map m, or of this map (null),
  // once: where the flows go on from there (SDMAP_ACROSS).
  var acrossRead = {};
  function loadAcross(m) {
    var key = m || "";
    if (acrossRead[key]) return;
    acrossRead[key] = true;
    var script = document.createElement("script");
    if (m) {
      script.src = folderOf(m).replace(/\/$/, "") + ".across.js";
      script.setAttribute("data-map", m);
    } else {
      script.src = "../" + location.pathname.split("/").slice(-2)[0] + ".across.js";
    }
    if (m) foreignLoading++;
    script.onerror = script.onload = function () { script.remove(); if (m) foreignLoading--; };
    document.head.appendChild(script);
  }

  // Where the contracts that node `nd` of an activity in map `m` leaves
  // through go on: [{ map, h, m, label, possible, n }], or null. A request
  // that no code of its map handles names them (the fourth field of its
  // extra); a call that opens nothing, its own effects.
  function crossTargets(m, nd) {
    if (!across || nd[0] !== "action" || has(nd[3]) || has(nd[6] && nd[6][0])) return null;
    return crossOf(m, nd[6] && nd[6][3] || effectContracts(nd[6] && nd[6][1]));
  }

  // How a request names the contracts that a call's own effects name:
  // technology and contract (see SdmapWebmap.Uml).
  function contractText(effects) {
    return effects.filter(function (e) { return Array.isArray(e) && !(e[4] & 1) && has(e[6]); })
      .map(function (e) { return e[1] + " " + e[0]; }).join(" | ");
  }

  // The numbers of the contracts that a call's own effects (`effects`) name.
  function effectContracts(effects) {
    return (effects || []).filter(function (e) { return Array.isArray(e) && !(e[4] & 1) && has(e[6]); }).map(function (e) { return e[6]; });
  }

  // Where contracts of map `m` (by number) go on in other maps, as
  // crossTargets has it, or null.
  function crossOf(m, numbers) {
    if (!across) return null;
    var found = [], seen = {};
    numbers.forEach(function (n) {
      (across.to[m + ":" + n] || []).forEach(function (t) {
        var key = t.join("\u0000");
        if (seen[key]) return;
        seen[key] = true;
        found.push({ map: t[0], n: t[1], h: has(t[2]) && (t[0] === data.name || across.maps[t[0]]) ? inMap(t[0], t[2]) : null, m: t[3], label: t[4], possible: t[5] });
      });
    });
    return found.length ? found : null;
  }

  function crossLabel(c) { return c.map + ": " + c.label + (c.possible ? " (possible)" : ""); }

  // What is said of the whole map `m`: only possible if some of it was not read.
  function aboutAll(text, m) {
    return (m === data.name ? data.unread : across && across.unread[m]) ? "possibly " + text : text;
  }

  // Marks the nodes of the activities `d` of file `h` that leave their map
  // where other maps offer what they request or send. One request that
  // several maps or several methods of one may handle becomes a decision
  // with a branch for each, as only one answers it; a message that several
  // receive goes on to each in parallel, after a fork, as all of them get
  // it. The structures of another map's activities get that map's keys.
  function markCross(h, d) {
    var m = crossMap(h);
    Object.keys(d).forEach(function (k) {
      var a = d[k];
      if (m && !a.__keyed) { keyStructures(m, a); a.__keyed = true; }
      var own = m || data.name, count = a.nodes.length;
      if (!across || a.__crossed) return;
      a.__crossed = true;
      for (var i = 0; i < count; i++) {
        var nd = a.nodes[i];
        if (nd[0] === "internal" || nd[0] === "prepare") {
          (nd[6] && nd[6][2] || []).forEach(function (st) {
            if (has(st[1]) || has(st[3])) return;
            var call = ["action", null, null, null, [], [], [null, st[2]]];
            var to = crossTargets(own, call);
            if (to) { st.cross = to; to.message = messageNode(call); }
          });
          continue;
        }
        var to = crossTargets(own, nd);
        if (!to) continue;
        var text = (nd[2] || "").replace(" → " + nd[6][4], "");
        if (to.length === 1) {
          nd.cross = to[0];
          nd[2] = text + " → " + crossLabel(to[0]);
        } else if (behindAll(a, i)) {
          eachBehind(a, i, text, to);
        } else if (messageNode(nd)) {
          fanOut(a, i, text, to);
        } else {
          oneOf(a, i, text, to);
        }
      }
    });
  }

  // Whether an action sends a message rather than calling an operation.
  function messageNode(nd) {
    return ((nd[6] && nd[6][1]) || []).some(function (e) { return Array.isArray(e) && !(e[4] & 1) && e[2] === "channel"; });
  }

  // Whether node i is what the framework sends behind the whole activity.
  function behindAll(a, i) { return !!a.aspects && (a.aspects.own || []).indexOf(i) >= 0; }

  // Such a node, sent to several, becomes a step for each.
  function eachBehind(a, i, text, to) {
    var nd = a.nodes[i], own = a.aspects.own;
    var steps = to.map(function (c, k) {
      var step = k ? nd.slice() : nd;
      step[2] = text + " → " + crossLabel(c);
      step.cross = c;
      return k ? a.nodes.push(step) - 1 : i;
    });
    a.aspects.own = own.slice(0, own.indexOf(i)).concat(steps, own.slice(own.indexOf(i) + 1));
  }

  // Node i, a request to several handlers, becomes a decision with a call
  // of each, joined by a merge before what came after it.
  function oneOf(a, i, text, to) {
    var nd = a.nodes[i], merge = a.nodes.length + to.length;
    a.nodes[i] = ["decision", nd[1], text, null, nd[4], nd[5], false];
    a.edges = a.edges.map(function (e) { return e[0] === i ? [merge, e[1], e[2]] : e; });
    to.forEach(function (c) {
      var call = ["action", nd[1], text + " → " + crossLabel(c), null, [], [], [null, nd[6][1]]];
      call.cross = c;
      a.nodes.push(call);
      a.edges.push([i, a.nodes.length - 1, branchGuard(c, to)]);
      a.edges.push([a.nodes.length - 1, merge, null]);
    });
    a.nodes.push(["merge", null, null, null, [], [], null]);
    a.edges.sort(function (x, y) { return x[0] - y[0] || x[1] - y[1]; });
  }

  // Node i, a message that several receive, sends it, then each receiver
  // takes it in a branch of its own while the flow goes on.
  function fanOut(a, i, text, to) {
    var nd = a.nodes[i], fork = a.nodes.length;
    nd[2] = text + " → " + to.length + " receivers";
    a.nodes.push(["fork", null, null, null, [], [], null]);
    a.edges = a.edges.map(function (e) { return e[0] === i ? [fork, e[1], e[2]] : e; });
    a.edges.push([i, fork, null]);
    to.forEach(function (c) {
      var take = ["action", nd[1], text + " → " + crossLabel(c), null, [], [], [null, nd[6][1]]];
      take.cross = c;
      a.nodes.push(take);
      a.nodes.push(["flow_final", null, null, null, [], [], null]);
      a.edges.push([fork, a.nodes.length - 2, null]);
      a.edges.push([a.nodes.length - 2, a.nodes.length - 1, null]);
    });
    a.edges.sort(function (x, y) { return x[0] - y[0] || x[1] - y[1]; });
  }

  // The guard of a branch: the map, and the method where one map has
  // several.
  function branchGuard(c, all) {
    var same = all.filter(function (o) { return o.map === c.map; }).length;
    return "map " + c.map + (same > 1 ? ": " + c.label : "");
  }

  // The keys of the structures that the effects of activity `a` of map
  // `m` name, apart from those of this map.
  function keyStructures(m, a) {
    var key = function (list) {
      // Several nodes may have the same list (withLists).
      if (!list || list.keyed) return;
      list.keyed = true;
      list.forEach(function (e) { if (Array.isArray(e) && typeof e[5] === "string") e[5] = structureKey(m, e[5]); });
    };
    key(a.effects);
    key(a.messages);
    a.nodes.forEach(function (nd) {
      var x = nd[6];
      if (!Array.isArray(x)) return;
      if (nd[0] === "internal" || nd[0] === "prepare") {
        key(x[3]);
        (x[2] || []).forEach(function (st) { key(st[2]); });
      } else if (nd[0] === "action" || nd[0] === "lambda") key(x[1]);
    });
  }

  // Each map's file holds where its own contracts go on, and the folders
  // of the maps they go on in, relative to its own; the file of another
  // map is read once the flow enters it (loadAcross).
  window.SDMAP_ACROSS = function (d) {
    var m = scriptMap(), from = m ? folderOf(m) : "";
    across = across || { maps: {}, to: {}, from: {}, unread: {} };
    if (d.unread) across.unread[m || data.name] = true;
    Object.keys(d.maps).forEach(function (x) { if (x !== data.name && !across.maps[x]) across.maps[x] = from + d.maps[x]; });
    Object.keys(d.to).forEach(function (k) { across.to[k] = d.to[k]; });
    Object.keys(d.from || {}).forEach(function (k) { across.from[k] = d.from[k]; });
    Object.keys(activities).forEach(function (h) { markCross(h, activities[h]); });
    activityLayouts = {};
    activityLayoutCount = 0;
    crossChanged();
  };

  // Data scripts call these.
  window.SDMAP_UML = {
    map: function (d) { data = d; flowFiles = null; elementFlows = {}; if (!started) start(); },
    diagram: function (h, d) {
      var m = scriptMap();
      if (m) receivedForeign(m, h, d);
      else if (loading[h]) received(h, d);
    },
    search: function (index) {
      var m = scriptMap();
      // The entry of each element by its number.
      index.of = new Map();
      index.entries.forEach(function (e, i) { index.of.set(index.numbers[i], e); });
      if (m) { foreignOf(m).search = index; crossChanged(); return; }
      searchIndex = index; groupByLabel(); searchLoaded();
    },
    flows: function (h, d, t, lists) {
      var m = scriptMap();
      if (lists) withLists(d, lists);
      h = inMap(m, h);
      var keys = Object.keys(t || {}).filter(function (k) { return !structures[structureKey(m, k)]; });
      layOut(h, keys.map(function (k) { return t[k]; }), function (laid) {
        keys.forEach(function (k, i) { if (laid[i]) structures[structureKey(m, k)] = laid[i]; });
        receivedActivities(h, d);
      }, false, m);
    },
    structures: function (n, items) { writtenOf(scriptMap()).s[n] = items; },
    classes: function (n, items) { writtenOf(scriptMap()).k[n] = items; },
    refs: function (list, max) { writtenOf(scriptMap()).refs = { list: list, max: max }; },
    used: function (list) { written.used = list; },
    effects: function (effects, keys, sets, behind) { writtenOf(scriptMap()).effects = { effects: effects, keys: keys, sets: sets, behind: behind }; },
    element: function (n, d) { receivedFlow(n, d); },
    // For tests: the class diagram of a data structure by its key.
    structureOf: function (k) { return structures[k] || null; },
    // For tests: the members of the chains picked last, as [box, member].
    chain: function () {
      if (!chainSel) return null;
      var all = {};
      chainSel.chains.forEach(function (n) { chainSel.s.chains[n].forEach(function (p) { all[p.join(":")] = p; }); });
      return Object.keys(all).map(function (k) { return all[k]; }).sort(function (a, b) { return a[0] - b[0] || a[1] - b[1]; });
    },
    // For tests: the selected element and the node it was picked on.
    selection: function () {
      if (selected && selected.edge) return { edge: { from: selected.edge.from, to: selected.edge.to, kind: selected.edge.kind } };
      return selected ? { h: selected.h, element: has(selected.element) ? selected.element : null, member: has(selected.member) ? selected.member : null, node: picked } : null;
    },
    stats: function () {
      // redraw: a redraw is still due, after the last move (idleTimer)
      // or for what has arrived (pending).
      return { diagrams: diagramCount, loading: loadingCount, activities: Object.keys(activityLoading).length + Object.keys(structureLoading).length + Object.keys(flowLoading).length, foreign: foreignLoading, queued: toLoad.length, flying: flying, redraw: idleTimer !== null || pending, boxes: drawnBoxes, edges: drawnEdges, frame: frame, camera: cam };
    },
    flyTo: function (path, member, done) { flyTo(path, member, done); },
    // The path of the room the camera is in (see enterRoom), or null.
    room: function () { return room ? room.path : null; },
    zoomTo: function (x, y, k) { cam.x = x; cam.y = y; cam.k = k; render(true); },
    loadSearch: function () { loadSearch(); },
    searchIndex: function () { return searchIndex; },
    place: function (n) { return place(n); },
    flowMode: function (mode) { if (mode) setFlowMode(mode); return flowMode; },
    // The loaded bean files and their activities, for tests, which may ask
    // for the file `h`.
    activityFiles: function (h) {
      var out = {};
      if (h) loadActivities(h);
      Object.keys(activities).forEach(function (h) { out[h] = Object.keys(activities[h]).sort(); });
      return out;
    },
    // The layout of an activity of a loaded bean file, rounded, and its
    // texts as boxes, the conditions and the guards, for tests.
    activityLayout: function (h, m) {
      var a = activities[h] && activities[h][m];
      if (!a) return null;
      var lay = activityLayout(a), texts = [];
      lay.nodes.forEach(function (o, i) { if (a.nodes[i][0] === "decision") texts.push(conditionBox(a.nodes[i], o, o.left)); });
      lay.texts = texts.concat(guards(lay.edges));
      return JSON.parse(JSON.stringify(lay, function (k, v) { return typeof v === "number" ? Math.round(v * 100) / 100 : v; }));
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
    node.__pick = node.__line = node.__box = node.__port = node.__outline = node.__flowSwitch = node.__edge = node.__member = node.__structure = null;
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
    if (node.__place) D.lettered(node, String(text).length);
    if (node.__text === text) return;
    node.__text = text;
    if (node.tagName !== "text" || !LAMBDA_CHIP.test(text)) { node.textContent = text; return; }
    lambdaChips(node, text);
  }

  // A lambda handed to a call stands in its label as a chip: "λ:59" in
  // "TransactionTemplate.execute(λ:59)" is drawn as a span of its own.
  var LAMBDA_CHIP = /λ:\d+/;
  function lambdaChips(node, text) {
    node.textContent = "";
    text.split(/(λ:\d+)/).forEach(function (part, i) {
      if (!part) return;
      if (i % 2) {
        var span = document.createElementNS(SVG, "tspan");
        span.setAttribute("class", "act-lam");
        span.textContent = part;
        node.appendChild(span);
      } else node.appendChild(document.createTextNode(part));
    });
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
    D = window.SDMAP_UML_DRAW({ el: el, setText: setText, limit: T.shape.limit, gen: function () { return gen; } });
    svg = document.getElementById("uml");
    drawing = svg.parentNode;
    stageBox = document.getElementById("uml-stage");
    panel = document.getElementById("uml-panel-body");
    lists = window.SDMAP_LIST.create(document.getElementById("uml-panel"), document.getElementById("uml-filter"), panel);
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
    drawing.appendChild(deepSvg);
    deep = el("g", { "class": "deep", "font-size": metrics.font_size }, deepSvg);
    deep.__live = true;


    document.getElementById("title").textContent = data.name;
    // The flows into other maps, where the user's web maps lie together.
    loadAcross(null);
    // A source with parts is one entry; the tooltip names them all.
    var describe = function (s) {
      var parts = data.sources.filter(function (p) { return p.id.indexOf(s.id + "/") === 0; }).length;
      return s.id + " (" + s.type + ", " + s.mode + ", snapshot " + s.snapshot.slice(0, 12) +
        (parts ? ", " + parts + (parts === 1 ? " part" : " parts") : "") + ")";
    };
    var sources = document.getElementById("sources");
    sources.textContent = "Sources: " + data.sources.filter(function (s) { return s.id.indexOf("/") < 0; }).map(describe).join("; ");
    if (data.sources.some(function (s) { return s.id.indexOf("/") >= 0; })) sources.title = data.sources.map(describe).join("\n");

    started = true;
    interaction();
    searchControl();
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
    if (inOther) return foreignElement(inOther, n);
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
    if (selected.map) return false;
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
    // The arrow heads (see uml-draw.js).
    D.markers(d);
    // Hatching of a call where the map ends (see "Where the map ends").
    var hatch = el("pattern", { id: "p-ends", width: 8, height: 8, patternUnits: "userSpaceOnUse", patternTransform: "rotate(45)" }, d);
    D.rect(hatch, 0, 0, 8, 8, { "class": "hatch-ground" });
    D.poly("line", hatch, [0, 0, 0, 8], { "class": "hatch-line" });
  }

  // ---- Camera ----

  // The size of the stage, measured again only after a resize: measuring
  // right after a redraw would make the browser lay out the new picture
  // at once, in the middle of a wheel or pointer event.
  var stage = null;

  function size() {
    if (!stage) {
      var r = stageBox.getBoundingClientRect();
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
  // already rasterized (a CSS transform on the element around the SVG,
  // which it composites without painting again); a redraw then sets the
  // camera in the SVG itself (see camera). The transform is not on the SVG:
  // Firefox counts one there into the zoom that non-scaling strokes undo,
  // and worked out every line of the drawing anew for each frame.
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
    drawing.style.transform = "translate(" + tx + "px," + ty + "px) scale(" + r + ")";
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
    drawing.style.transform = "";
    svg.classList.toggle("deep-only", room !== null);
  }

  function draw() {
    lastRender = performance.now();
    if (moving && lastRender - lastMove >= IDLE_MS) { moving = false; svg.classList.remove("moving"); }
    frame++;
    dirty = false;
    // Loads that nothing waits for are wanted again only if this frame
    // still needs them.
    toLoad = toLoad.filter(function (h) { return waiting[h]; });
    gen++;
    redrawing = true;
    made = [viewport, deep];
    leaveRooms();
    entering = null;
    nodeRects = {};
    positions = {};
    drawnBoxes = 0;
    drawnEdges = 0;
    flowNodes = 0;
    var s = size();
    var w = s.w / cam.k, h = s.h / cam.k;
    var view = { x: cam.x - w * OVERSCAN, y: cam.y - h * OVERSCAN, w: w * (1 + 2 * OVERSCAN), h: h * (1 + 2 * OVERSCAN) };
    drawn = { x: view.x, y: view.y, w: view.w, h: view.h, k: cam.k, cx: cam.x, cy: cam.y };
    camera(w, h);
    // What the drawing gate cuts to, in the units of each layer: the world
    // in the map, screen pixels from the camera in the deep layer.
    var font = metrics.font_size;
    viewport.__drawn = overlay.__drawn = { x: view.x, y: view.y, w: view.w, h: view.h, px: cam.k, font: font };
    deep.__drawn = { x: (view.x - cam.x) * cam.k, y: (view.y - cam.y) * cam.k, w: view.w * cam.k, h: view.h * cam.k, px: 1, font: font };
    near = [];
    fitZoom = fitRect(0, 0, Math.max(data.world[0], 1), Math.max(data.world[1], 1), 24).k;
    zoom = LOD.component(cam.k / fitZoom);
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

  // The scale of a level of the drawing at s world units per unit (see
  // LOD.scale).
  function scaleOf(s) { return LOD.scale(s, cam.k, metrics.font_size, fitZoom); }

  function drawBox(b, ox, oy, s, parent, view, path, inComponent) {
    var r = b.rect;
    var wx = ox + r[0] * s, wy = oy + r[1] * s, ww = r[2] * s, wh = r[3] * s;
    if (LOD.boxForm(ww * cam.k, wh * cam.k) === "none") return;
    // The ports of a component lie left and right of its box.
    var ext = portExtent(b);
    if (!D.visible(wx - ext[0] * s, wy, ww + (ext[0] + ext[1]) * s, wh, view)) return;
    if (drawnBoxes >= MAX_BOXES) return;
    drawnBoxes++;

    var here = path.concat([b.h]);
    var lines = b.lines;
    var inner = b.inner;
    var ih = b.h;
    var innerPath = here;
    var sc = scaleOf(s);
    var detail = LOD.box(sc, inner);
    // No transform on the box: each transformed element is a node of its
    // own for the browser's compositing, which made redraws with hundreds
    // of boxes slow. Its parts are placed at the box's offset instead.
    var g = el("g", { "class": "box kind-" + b.kind + (cardBoxes[b.h] ? " card" : ""), "data-h": b.h }, parent, b.h);
    var isSelected = selected && selected.h === b.h && !has(selected.member);
    // A box much larger than the drawn area is cut to it (see
    // "Drawing rules" in the README), and so are its state and separators.
    var fcls = isSelected ? "frame selected" : "frame", fb = D.bounds(g, r[0], r[1], r[2], r[3], fcls);
    D.rect(g, r[0], r[1], r[2], r[3], { "class": fcls });
    var fx = fb.x, fy = fb.y, fx2 = fb.x + fb.w, fy2 = fb.y + fb.h;
    if (b.state && r[1] + b.state[0] < fy2 && r[1] + b.state[0] + b.state[1] > fy) {
      D.rect(g, fx, Math.max(fy, r[1] + b.state[0]), fx2 - fx, Math.min(fy2, r[1] + b.state[0] + b.state[1]) - Math.max(fy, r[1] + b.state[0]), { "class": "state" });
    }
    b.separators.forEach(function (y) {
      if (r[1] + y >= fy && r[1] + y <= fy2) D.poly("line", g, [fx, r[1] + y, fx2, r[1] + y], { "class": "separator" });
    });
    g.__box = { box: b, path: here };
    positions[b.h] = { x: wx, y: wy, w: ww, h: wh };
    if (has(b.element) && !positions["e:" + b.element]) positions["e:" + b.element] = positions[b.h];

    if (inner) {
      var i = inner;
      var innerS = s / i[4];
      var isc = scaleOf(innerS);
      var d = diagrams[ih];
      var part = inComponent || !!(b.ports && b.ports.length && b.ports[0].inner && !b.ports[0].bean);
      // A component's ports lie on its border; a part's (inner) where
      // delegations end.
      var comp = !!(b.ports && !b.ports[0].inner);
      var id = LOD.inner(isc, i[2] * isc.px, d ? typicalWidth(d) * isc.px : 0, path.length, part, comp, zoom);
    }
    // Ghosts of what the box holds go under its text and label (see
    // LOD.ghost).
    if (inner && d && id.load && id.ghost) drawInnerGhost(d, r, i, wx + i[0] * s, wy + i[1] * s, innerS, view, g);
    else if (detail.ghost) drawBeanGhost(b, s, g);
    // A table zoomed in on shows its data model in place of its columns,
    // below its name, once the model reads (see drawStructureBody), if the
    // model holds more than the table itself.
    var model = b.model && detail.text === "text" ? methodStructures[b.model] : null;
    if (model && model.boxes.length < 2) model = null;
    if (b.model && detail.text === "text" && !model) loadStructure(b.model);
    if (model) model = shownStructure(model);
    var head = b.separators.length ? b.separators[0] : 0;
    var body = model && [r[0], r[1] + head, r[2], r[3] - head];
    var fit = model && structureFit(model, body, s * cam.k);
    var modelShown = fit && fit.shows === "full";
    if (modelShown) {
      var mg = el("g", { "class": "table-model" }, g);
      D.rect(mg, body[0] + 1, body[1], body[2] - 2, body[3] - 1, { "class": "struct-body" });
      drawStructure(mg, model, fit.x, fit.y, fit.k, s * cam.k);
    }
    if (detail.text === "text") {
      var t = el("g", { "class": "text" }, g);
      lines.forEach(function (l, n) { if (!modelShown || l[1] < head) drawLine(l, n, t, b, here, wx, wy, s, view); });
    } else if (detail.text === "bars") {
      drawBars(b, lines, g);
    }
    // The analysis has notes on it, which its panel tells.
    if (b.gaps && detail.text !== "none") {
      var gr = metrics.line_height / 2.2, gm = el("g", { "class": "gaps" }, g);
      D.circle(gm, r[0] + r[2], r[1], gr, { "class": "gaps" });
      if (detail.text === "text") setText(D.label(gm, { x: r[0] + r[2], y: r[1] + gr * 0.7, "class": "line gaps" }), "!");
      setText(el("title", {}, gm), "The analysis has notes on this, see the panel");
    }
    // A bean: its behaviours, the contracts beside it and its
    // lines from its ports to them, in its own units.
    if (detail.contents) {
      if (b.behaviours) drawBehaviours(b, g, wx, wy, s, view, here);
      if (b.regions) drawRegions(b, g, s, detail.readable, here);
      if (!b.inner && b.feeds) {
        drawFeeds(b, el("g", { transform: "translate(" + r[0] + "," + r[1] + ")", "class": "bean-feeds" }, g, "bean-feeds"), "full", false, squareHalf(b));
      }
    }
    // The small name label goes only once the text is large enough to
    // read, so there is no zoom level without a readable name. For a
    // while both show; the label's background covers the header below it.
    if (detail.label) tinyLabel(b, g, sc, detail.text === "text");
    if (b.ports) drawPorts(b, g, here, detail);
    if (opened && opened.h === b.h && b.cf) linePorts.push(function () { drawOpened(b, wx, wy, s, view); });

    if (!inner) return;
    if (!id.load) {
      if (id.prefetch) near.push(ih);
      return;
    }
    if (!d) {
      // Shows that something is on its way, in a box large enough to
      // see it.
      if (id.pending) {
        D.rect(g, r[0] + i[0], r[1] + i[1], i[2] / i[4], i[3] / i[4], { "class": "pending" });
      }
      wanted.push(ih);
      return;
    }
    d.used = frame;
    // A part of a component shows its content once the parts that use
    // its interfaces have their own ports; until then it shows only its
    // name.
    if (!id.shown) return;
    var ig = el("g", { transform: "translate(" + (r[0] + i[0]) + "," + (r[1] + i[1]) + ") scale(" + (1 / i[4]) + ")", "class": "inner" }, g);
    var ox2 = wx + i[0] * s, oy2 = wy + i[1] * s;
    // The cards of the events of lines (see drawEventCard) are boxes of
    // the diagram that only their lines draw.
    var eventCards = {}, shownCards = [];
    d.data.paths.forEach(function (p) { if (p[10]) eventCards[p[10][5]] = true; });
    if (id.edges !== "none") {
      var thin = id.edges === "hairline";
      var meets = comp && thin ? partBorders(d.data.boxes) : null;
      var geo = partPortGeo(d.data.boxes);
      d.data.paths.forEach(function (p, n) {
        var delegation = p[2] === "delegation";
        if (p[7]) {
          // The events between two parts are one line until the lines of
          // each event lie far enough apart to tell them apart, then a
          // line each (see LOD.eventLevel).
          var own = LOD.eventLevel(isc, metrics.line_height, zoom, p[9]);
          if (own < p[7][0] || own > p[7][1]) return;
          p.level = own;
          // Ports show exactly when the parts' other ports do (see drawPorts).
          p.portsShown = zoom.partPorts;
          p.portGeo = geo;
        }
        else if ((p[6] === 1 || delegation) && !zoom.secondary) return;
        p.thin = thin && (delegation || !comp);
        // While the parts have no ports, a delegation runs on to the
        // part's border.
        if (delegation && meets) p = toBorder(p, meets);
        // A delegation ends, and starts, at the edge of the square of the
        // component's port, as a part's lines do at their ports.
        if (delegation && comp) p = withPoints(p, toSquareEdges(p[4], portSquares(b, i)));
        if (drawnEdges < MAX_EDGES && pathShown(p, ox2, oy2, innerS, view)) {
          drawnEdges++;
          drawPath(p, n, ig, id.readable, ox2, oy2, innerS, view, here);
          // A line for one event shows the event's class (a line between
          // parts only once it stands for one event).
          if (p[10] && (!p[7] || p[8] === 1)) shownCards.push(p[10]);
        }
      });
    }
    // A part's lines from its ports to the contracts of its beans: thin
    // until the names of the beans can be read.
    if (b.feeds && zoom.secondary) drawFeeds(b, ig, id.readable ? "full" : "hairline", id.beans, squareHalf(b) * i[4]);
    // Boxes too small for any text are only outlines, one path for each
    // kind of box instead of an element group each: hundreds of small
    // groups made every redraw slow to lay out and paint.
    var outlines = {};
    // The boxes of a component's interfaces lie beside its ports, as
    // cards, until their text is readable.
    var cards = {};
    if (comp) b.ports.forEach(function (p) { if (p.card) { cards[p.h] = true; cardBoxes[p.h] = true; } });
    d.data.boxes.forEach(function (c, n) {
      if (eventCards[n]) return;
      if (cards[c.h] && !id.readable) return;
      if (c.rect[2] * isc.px < T.box.outline) outlineBox(c, ox2, oy2, innerS, view, innerPath, outlines);
      else drawBox(c, ox2, oy2, innerS, ig, view, innerPath, comp);
    });
    shownCards.forEach(function (c) { drawEventCard(c, d.data.boxes[c[5]], ig, ox2, oy2, innerS, view, innerPath, comp); });
    Object.keys(outlines).sort().forEach(function (kind) {
      var og = el("g", { "class": "outlines kind-" + kind }, ig, kind);
      var o = outlines[kind];
      var opath = D.rects(og, o.d, { "class": "frame" });
      opath.__outline = o;
      o.selected.forEach(function (q) { D.rect(og, q[0], q[1], q[2], q[3], { "class": "frame selected" }); });
    });
  }

  // The data structure of the event a line stands for (its card: [x, y,
  // w, h, scale, box]): the event's class beside the line, drawn `scale`
  // times smaller, like any box, so that it reads once one zooms in.
  function drawEventCard(c, card, parent, ox, oy, s, view, path, comp) {
    if (!card) return;
    var cs = s / c[4];
    var g = el("g", { transform: "translate(" + c[0] + "," + c[1] + ") scale(" + (1 / c[4]) + ")", "class": "event-card" }, parent, "card" + card.h);
    drawBox(card, ox + c[0] * s, oy + c[1] * s, cs, g, view, path, comp);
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
  // `lines` is "full" or "hairline"; a hairline has no arrow heads.
  function drawFeeds(b, g, lines, glyphs, inset) {
    var thin = lines === "hairline";
    var fg = el("g", { "class": "feeds" + (thin ? " hairline" : "") }, g, "feeds");
    b.feeds.forEach(function (f, n) {
      // A line from the end of an event line between parts
      // shows once the beans can be read; until then the line ends at the
      // part's port.
      if (thin && f[5] === 1) return;
      var pts = f[3].slice();
      if (glyphs && f[4]) { pts[pts.length - 2] = f[4][0]; pts[pts.length - 1] = f[4][1]; }
      if (inset) pts = toSquareEdges(pts, [[pts[0], pts[1], inset]]);
      var into = f[0] === "provided" && !f[1];
      // A click on it picks what it carries.
      var on = selected && has(f[2]) && selected.member === f[2] ? " selected" : "";
      D.path(fg, pts, "feed kind-" + f[0] + (f[1] ? " back" : "") + on, thin ? null : into ? { end: "m-feed" } : { start: "m-feed" }, "f" + n).__pick = pickOf(null, f[2], "jump");
    });
  }

  // The boxes of a box's inner diagram, `s` world units per unit of it at
  // (ox, oy), as ghosts: one shape, without text, lines or ports.
  function drawInnerGhost(d, r, i, ox, oy, s, view, g) {
    var shapes = [];
    d.data.boxes.forEach(function (c) {
      var q = c.rect;
      if (!LOD.ghost(q[2] * s * cam.k, q[3] * s * cam.k)) return;
      if (D.visible(ox + q[0] * s, oy + q[1] * s, q[2] * s, q[3] * s, view)) shapes.push(q);
    });
    if (!shapes.length) return;
    var gg = el("g", { transform: "translate(" + (r[0] + i[0]) + "," + (r[1] + i[1]) + ") scale(" + (1 / i[4]) + ")", "class": "ghost" }, g, "ghost");
    D.rects(gg, shapes, {});
  }

  // A bean's own level as ghosts: its behaviours and its contracts, in the
  // bean's units, at `s` world units per unit.
  function drawBeanGhost(b, s, g) {
    var r = b.rect, shapes = [];
    var add = function (x, y, w, h) {
      if (LOD.ghost(w * s * cam.k, h * s * cam.k)) shapes.push([r[0] + x, r[1] + y, w, h]);
    };
    var bs = b.behaviours;
    if (bs) bs.items.forEach(function (it) {
      var k = bs.inner[2];
      add(bs.inner[0] + it[0] / k, bs.inner[1] + it[1] / k, it[2] / k, it[3] / k);
    });
    if (b.regions) [b.regions.left, b.regions.right].forEach(function (reg) {
      if (reg) reg[5].forEach(function (c) { add(c[0], c[1], c[2], c[3]); });
    });
    if (shapes.length) D.rects(el("g", { "class": "ghost" }, g, "ghost"), shapes, {});
  }

  // The lines of a box's text as grey bars, one path for the box.
  function drawBars(b, lines, g) {
    var r = b.rect;
    var bars = lines.filter(function (l) { return l[2] > 0; }).map(function (l) { return [r[0] + l[0], r[1] + l[1], l[2]]; });
    D.bars(g, bars, metrics.font_size, "bars", "bars");
  }

  // Adds a box to the outlines of its kind, with the same checks as drawBox.
  function outlineBox(c, ox, oy, s, view, path, outlines) {
    var r = c.rect;
    var wx = ox + r[0] * s, wy = oy + r[1] * s, ww = r[2] * s, wh = r[3] * s;
    if (LOD.boxForm(ww * cam.k, wh * cam.k) === "none" || !D.visible(wx, wy, ww, wh, view)) return;
    if (drawnBoxes >= MAX_BOXES) return;
    drawnBoxes++;
    positions[c.h] = { x: wx, y: wy, w: ww, h: wh };
    if (has(c.element) && !positions["e:" + c.element]) positions["e:" + c.element] = positions[c.h];
    var o = outlines[c.kind] = outlines[c.kind] || { d: [], boxes: [], selected: [], path: path };
    o.d.push(r);
    o.boxes.push(c);
    if (selected && selected.h === c.h && !has(selected.member)) o.selected.push(r);
  }

  // ---- Behaviours ----

  // A bean shows a box for each of its behaviours (the methods that offer
  // its entries and its public operations, see SdmapUml.Layout.Box), one
  // below the other, with the contracts they use in regions beside the
  // bean (see drawRegions), and in each box the behaviour's flow as
  // a sequence diagram, made here from the calls of the map. Its lifelines
  // are beans: the caller, the bean itself, then the beans it calls. A
  // call of another bean's method, or of one of the bean's own behaviours,
  // is a "ref" frame with that method's flow drawn small inside; calls of
  // the bean's other methods (its private helpers) are followed into, and
  // calls of classes that are not beans are not shown; a call of either
  // that something intercepts is a "ref" frame of its own. A
  // plain getter or setter is a mark of the state it reads (◇) or writes
  // (◆). A dispatched call of an extension point (an interface or
  // overridden method) is an alt fragment that names the called method,
  // with a row per method it may reach (a ref, guarded by its class),
  // also of only one; where something intercepts one of them, with a part
  // for each. What intercepts a call or the whole flow and has steps of its
  // own is a "ref" frame in its colour where it runs, code that goes round
  // steps a bracket left of them, and the rest a text at the call. Right of
  // the lifelines stand the effects of each call, as beside the steps of an
  // activity.
  // A long flow goes on in sections side by side.
  //
  // A flow is drawn once its area is wide enough on screen and a step of
  // it high enough (see LOD.area and LOD.rows): a long flow in a small box
  // would be hundreds of lines of a pixel. Its text, as all text, once it
  // is readable. And a redraw makes at most FLOW_MAX_NODES elements of
  // flows: zoomed into a long flow, each ref frame on screen draws the
  // flow of its method.
  var FLOW_MAX_NODES = 6000;
  var flowNodes = 0;
  var FLOW_SECTION = 22;
  var FLOW_MAX = 200;
  // Columns of a lifeline's name at most, and of a lifeline at least.
  var FLOW_NAME_COLS = 24;
  var FLOW_MIN_COLS = 12;
  // A lane in which the method itself does something has room for the name of a class.
  var FLOW_STEP_COLS = 18;
  // Columns at least of the lanes from the flow's own to the last, together,
  // where something intercepts a call.
  var FLOW_REF_COLS = 48;
  // Names of elements from the files loaded, for the flows (by number).
  var knownNames = {}, knownKeys = {};
  var flowCache = {};
  // The calls of methods whose diagram is not loaded, and the methods
  // whose calls are being fetched.
  var callsOf = {};
  var fetching = {};
  var flowVersion = 0;

  function nameFor(n) {
    var e = elementOf(n);
    if (e) return e.name;
    if (inOther) {
      var o = foreignOf(inOther);
      if (has(o.names[n])) return o.names[n];
      return o.search && entryOf(o.search, n) ? entryOf(o.search, n)[0] : null;
    }
    if (has(knownNames[n])) return knownNames[n];
    if (searchIndex && entryOf(searchIndex, n)) return entryOf(searchIndex, n)[0];
    return null;
  }

  // What each of the lanes `lanes` is called: classes and beans of the same
  // name are told apart.
  function laneNames(lanes) {
    var short = window.SDMAP_LIST.short, names = {}, called = window.SDMAP_LIST.naming(lanes, function (n) {
      // Where the flow goes on in another map (see crossFlow).
      if (typeof n === "string") return ["map " + n.slice(4)];
      var e = elementOf(n), name = nameFor(n) || "…", key = e ? e.key : (inOther ? foreignOf(inOther).keys : knownKeys)[n];
      return key ? [name].concat(short(key).endsWith(name) ? [short(key)] : [], key) : [name];
    });
    lanes.forEach(function (n) { names[n] = called(n); });
    return names;
  }

  // How a flow names a method: as the code reads it (with parameter
  // names and result, see SdmapUml.Signature), where its element is loaded.
  // The name of element `n` of map `m`, as far as it is known.
  function nameIn(m, n) {
    var was = inOther;
    inOther = m;
    try { return nameFor(n); } finally { inOther = was; }
  }

  function labelFor(n) {
    var e = elementOf(n);
    return e && e.label ? e.label : nameFor(n);
  }

  // The calls of a method, if they are known yet; for an object of class
  // `cls` (a number), those it makes for that class where they differ.
  function callsFor(n, cls) {
    var e = elementOf(n);
    if (e) return has(cls) && e.calls_on && e.calls_on[cls] ? e.calls_on[cls] : e.calls || [];
    if (inOther) return null;
    if (callsOf.hasOwnProperty(n)) return callsOf[n];
    return null;
  }

  // A text broken into lines of at most `cols` characters, at most `limit`
  // of them (12 by default), the last one cut with "…" if the text is
  // longer. A line ends at the last good break that keeps at least half
  // of it, as in the layout of the boxes (SdmapUml.Layout.Text.wrap/3):
  // after ".", "$", "#", "/", "," or a space, or before "(" (but not "()") or a space;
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
    if (text !== "" || !lines.length) lines.push(D.cut(text, cols));
    return lines;
  }

  var WRAP_LINES = 12;

  // The lines of a text that has some of its own, each broken into lines that
  // fit; what goes on below stands under the text of its line.
  function wrapLines(text, cols) {
    var lines = [];
    text.split("\n").forEach(function (l) {
      var indent = l.slice(0, 2) === "\u00B7 " ? "  " : "";
      wrap(l, cols - indent.length).forEach(function (part, i) { lines.push(i ? indent + part : part); });
    });
    return lines;
  }

  // The same text where there is room for one line only.
  function oneLine(text) {
    return text.replace(/:\n\u00B7 /g, ": ").replace(/\n\u00B7 /g, ", ").replace(/\n/g, " \u00B7 ");
  }

  function breakAt(text, cols) {
    var strong = function (a, b, c) { return ".$#/, ".indexOf(a) >= 0 || (b === "(" && c !== ")") || b === " "; };
    var weak = function (a, b) { return a === "_" || a === "-" || (/[a-z0-9]/.test(a) && /[A-Z]/.test(b)); };
    var tries = [[strong, true], [weak, true], [strong, false], [weak, false]];
    for (var k = 0; k < tries.length; k++) {
      for (var i = cols; i >= 1; i--) {
        if (tries[k][1] && 2 * i < cols) break;
        if (tries[k][0](text.charAt(i - 1), text.charAt(i), text.charAt(i + 1))) return i;
      }
    }
    return cols;
  }

  // The flow of a method of `own` (a bean number), started by the calls in
  // `starts` ([method, class, bean]): its lanes (lifeline numbers, after
  // the caller) and steps. `behaviours` holds the bean's own behaviours;
  // `bare` leaves out what intercepts the methods in `starts`. `spans` are
  // what stands round steps, each after those it is in: the first and the
  // last step, and `round` for code that goes round them, or `part` for a
  // part of a fragment (`name`: such as `opt` or `par`, or `alt` with the called
  // method), with how many parts it is in and has inside.
  // Listeners that wait for the end of a transaction stand behind the steps of the method
  // (or lambda) that it begins with, also of an event that another method sends. `within`
  // is the transaction that the flow comes in: the method that it begins with, false for
  // none, or undefined if the caller does not know.
  function flowModel(starts, own, behaviours, bare, within) {
    var lanes = [own], steps = [], more = false, complete = true, spans = [], left = {}, here = inOther || data.name;
    // Each helper is followed into once in a row of steps, and the walk stops
    // once the flow is full: helpers that call each other must not make it
    // exponential.
    var known = {};
    var lane = function (b) { if (lanes.indexOf(b) < 0) lanes.push(b); return b; };
    var full = function () { return steps.length >= FLOW_MAX; };
    var push = function (s) { if (full()) more = true; else steps.push(s); };
    var calls = function (n, cls) {
      var k = n + "@" + cls;
      if (!known.hasOwnProperty(k)) known[k] = callsFor(n, cls);
      return known[k];
    };
    // `run` holds whose method it is (`own`, a bean), the helpers followed into
    // since the last frame began or ended, and those that the walk is in
    // (`path`). One without a step (`silent`) has none until the walk is out of
    // the next helper with steps; `led` counts calls of what stands above.
    var silent = {}, quiet = [], led = 0;
    function again(run) {
      run.followed = {};
      run.path.forEach(function (n) { run.followed[n] = true; });
    }
    function follow(method, cls, run) {
      var list = calls(method, cls);
      if (list === null) complete = false;
      else walk(list, method, run);
    }
    function walk(list, method, run) {
      for (var i = 0, since, next; i < list.length && !more; i++) {
        var c = list[i];
        since = next;
        next = steps.length;
        // A dispatched call: an alt fragment, a row that names the called
        // method (and says so if the map has no method it may reach),
        // then a ref per method it may reach, on the lane of its bean (or
        // class), also of only one; a lambda (null) is a row of its own,
        // named by its label (c[3], as the activity names the branch).
        if (c[0] === "alt") {
          var alts = c[2], guards = c[3] || [];
          if (c[4]) { alternatives(c, method, run.within); continue; }
          if (!alts.length && crossed(c[1], effectsAt(method, c[5]))) continue;
          push({ kind: "alt", to: own, alt: { text: c[1], head: true, none: !alts.length && aboutAll("no implementation in the map", here), last: !alts.length }, effects: effectsAt(method, c[5]) });
          for (var j = 0; j < alts.length && !more; j++) {
            var a = alts[j], alt = { guard: a ? a[1] : null, label: guards[j], first: j === 0, last: j === alts.length - 1 };
            if (!a) push({ kind: "alt", to: own, alt: alt });
            else push({ kind: "ref", to: lane(has(a[2]) ? a[2] : a[1]), method: a[0], cls: a[1], alt: alt, effects: effectsAt(method, a[0]), within: run.within });
          }
          continue;
        }
        // Where code goes on to what it intercepts: a ref to the method that
        // runs there, or an alt fragment with a ref for each of the first.
        if (c[0] === "proceed") {
          if (run.gone) continue;
          run.gone = true;
          var ms = c[1], rest = c[2] - ms.length;
          if (!ms.length) push({ kind: "note", to: own, text: "proceed" });
          else if (c[2] > 1) push({ kind: "alt", to: own, alt: { text: "proceed → " + c[2] + " methods", head: true, last: false } });
          ms.forEach(function (m, q) {
            var row = c[2] > 1 ? { guard: m[1], first: q === 0, last: q === ms.length - 1 } : undefined;
            push({ kind: "ref", to: lane(has(m[2]) ? m[2] : m[1]), method: m[0], cls: m[1], alt: row });
          });
          if (ms.length && rest > 0) push({ kind: "note", to: own, text: "… " + rest + " more methods" });
          continue;
        }
        // A step that something intercepts (see SdmapWebmap.Uml): what does,
        // and in its place the step's calls, or what it does.
        if (c[0] === "step") {
          // An interceptor that a framework provides: at its call.
          if (c[1][1] && !holdsPlace(c[1][0])) also(Math.max(0, steps.length - 1), c[1][1]);
          around(c[1][0], false, function () {
            var at = steps.length, inner = Object.create(run);
            inner.step = { mark: c[4] };
            walk(c[3], method, inner);
            if (steps.length === at && c[2] !== null) push({ kind: "note", to: own, text: c[2] || "…" });
            if (c[1][1]) also(at, c[1][1]);
          });
          continue;
        }
        // What runs under conditions, again, until an exception or in parallel,
        // a part each with when it does. A part, and what comes after them,
        // has the helpers again that were followed into before.
        if (c[0] === "frame") {
          fragment(c[1], c[2].map(function (part) {
            return ["[" + part[0] + "]", function () {
              var inner = Object.create(run);
              // Another thread has none of the transaction.
              if (c[1] === "par" && part[0] !== "meanwhile") inner.within = false;
              again(run);
              walk(part[1], method, inner);
            }];
          }));
          again(run);
          continue;
        }
        // How the steps before it end: by an exception (`thrown`), it says
        // nothing without them.
        if (c[0] === "ends") { push({ kind: "note", to: own, text: c[1], thrown: c[2] }); continue; }
        // What runs at the end of a transaction stands there (see `ended`).
        if (c[0] === "ended" || c[0] === "outside") continue;
        // What the code does in a transaction that it begins with a lambda.
        if (c[0] === "transaction") {
          var inside = Object.create(run), begins = opens(c[1], run.within);
          inside.within = begins ? { n: method, here: true } : c[1] === "none" ? false : run.within;
          walk(c[2], method, inside);
          if (begins) ended(c[2], inside.within);
          continue;
        }
        // What the method waits for (see `SdmapUml.Sequence`).
        if (c[0] === "note") { push({ kind: "note", to: own, text: c[1] }); continue; }
        // Calls that only prepare a message: one step on the caller's lane.
        if (c[0] === "prepare") { push({ kind: "prepare", to: own, text: c[1] }); continue; }
        // What the method itself reads or writes: a step on its lane, or beside the
        // call before it that does it, if that has a step.
        if (c[0] === "access") {
          var does = c[3] && steps.slice(since).reverse().find(function (st) { return st.kind === "ref"; });
          if (does) does.effects = bothEffects(c[2], does.effects);
          else push({ kind: "prepare", to: own, text: c[1], effects: c[2] });
          continue;
        }
        // A request (see SdmapWebmap.Uml): a message to the lane of its
        // handler, a ref to the handler's flow and the reply back, if any
        // comes; with several handlers, an alt fragment with a ref for each,
        // a par of a message that several may take, or one after another what
        // all the listeners of an event do; with none in the
        // map, a note that says so.
        if (c[0] === "request") {
          var hs = c[3], waits = c[9] || [], may = function (h) {
            var k = c[3].indexOf(h), at = waits[k];
            return run.within === false && typeof at === "string" ? at : c[4] && c[4][k] || "";
          };
          if (!hs.length) {
            var to = crossOf(here, c[5] || []);
            if (to) crossSteps(c[1], c[2], to, c[6], null, c[7]);
            else push({ kind: "note", to: own, text: c[1] + " → " + c[8] });
            continue;
          }
          var sent = function (h, to, beside) {
            // A listener that runs as the event is sent has the transaction of the sender, a
            // request comes with none.
            var at = waits[c[3].indexOf(h)], now = !at && at !== "" || run.within === false && at !== true;
            delivered(c[1], c[2], h, to, { open: (c[7] || beside) && !(now && typeof at === "string"), mark: may(h), effects: effectsAt(method, h[0]),
              within: !c[6] ? false : now && (typeof at === "string" || !c[7] && !beside) ? run.within : undefined });
          };
          if (run.within !== undefined && c[9]) {
            var out = [];
            hs = hs.filter(function (h, k) {
              var stays = waits[k] === 0 || run.within === false && waits[k] !== false;
              if (!stays) out.push((nameFor(h[1]) || "…") + "." + (labelFor(h[0]) || "…"));
              return stays;
            });
            if (out.length && !hs.length) push({ kind: "prepare", to: own, text: c[1] });
            // Where the transaction begins is in sight, or named.
            if (out.length && !run.within) push({ kind: "note", to: own, text: "no transaction, so it does not run: " + out.join(", ") });
            else if (out.length && !run.within.here) push({ kind: "note", to: own, text: "at the end of the transaction of " + (labelFor(run.within.n) || "…") + ": " + out.join(", ") });
            if (!hs.length) continue;
          }
          if (hs.length > 1 && Array.isArray(c[8])) {
            c[8].forEach(function (group) {
              var all = hs.filter(function (h) { return group[1].indexOf(c[3].indexOf(h)) >= 0; });
              if (group[0] && all.length > 1) push({ kind: "note", to: own, text: group[0] });
              all.forEach(function (h) { sent(h, laneOf(h), group[2]); });
            });
            continue;
          }
          if (hs.length > 1 && c[6]) {
            fragment(c[8] ? "par one or each of" : "par one or each of, order not fixed", hs.map(function (h) {
              return ["[" + (nameFor(h[1]) || "…") + "]", function () { sent(h, laneOf(h)); }];
            }));
            continue;
          }
          if (hs.length > 1) {
            push({ kind: "alt", to: own, alt: { text: c[1], head: true, last: false } });
            for (var q = 0; q < hs.length && !more; q++) {
              push({ kind: "ref", to: laneOf(hs[q]), method: hs[q][0], mark: may(hs[q]), effects: effectsAt(method, hs[q][0]), within: c[6] ? undefined : false,
                alt: { guard: hs[q][1], first: q === 0, last: q === hs.length - 1 } });
            }
            continue;
          }
          sent(hs[0], laneOf(hs[0]));
          continue;
        }
        if (typeof c[0] === "string") {
          if (has(c[3])) push({ kind: c[0], to: lane(c[3]), text: c[1] });
          else push({ kind: c[0], to: own, text: (nameFor(c[2]) || "?") + "." + c[1] });
          continue;
        }
        // A call that something intercepts is a ref between what does, also
        // one of a class that is no bean, or of the bean's own helper.
        var call = callAspects(method, c[0]);
        // A call of a class that is no bean and leads to nothing that a flow
        // shows is left out and counted (`left`).
        if (!has(c[2]) && !((call || run.step) && has(c[1]))) {
          if (!crossed(labelFor(c[0]) || "…", effectsAt(method, c[0]))) left[c[0]] = true;
          continue;
        }
        if (!call && !run.step && c[2] === run.own && !(run.own === own && behaviours[c[0]])) {
          if (silent[c[0]]) continue;
          if (run.followed[c[0]]) { if (run.path.indexOf(c[0]) < 0) led++; continue; }
          var before = steps.length, above = led, inner = quiet.length;
          run.followed[c[0]] = true;
          run.path.push(c[0]);
          follow(c[0], undefined, run);
          run.path.pop();
          if (steps.slice(before).every(function (t) { return t.thrown; })) steps.length = before;
          if (steps.length === before && led === above) { silent[c[0]] = true; quiet.push(c[0]); }
          else quiet.splice(inner).forEach(function (n) { delete silent[n]; });
          continue;
        }
        // The lanes stand in the order of the steps.
        var ref = { kind: "ref", to: has(c[2]) ? c[2] : c[1], method: c[0], cls: c[1], effects: effectsAt(method, c[0]) };
        ref.mark = call && call[3] || run.step && run.step.mark;
        ref.also = call && call[2];
        ref.within = run.within;
        ref.direct = !call && c[2] === run.own;
        around(call ? call[1] : [null], false, function (st) { lane(st.to); push(st); }.bind(null, ref));
      }
    }
    // A request or a message `text` that the handler `h` on the lane `to` gets, and the reply.
    function delivered(text, reply, h, to, at) {
      push({ kind: "msg", to: to, text: text, method: h[0], open: at.open });
      push({ kind: "ref", to: to, method: h[0], mark: at.mark, effects: at.effects, within: at.within });
      if (!at.open) push({ kind: "reply", to: to, text: reply });
    }
    function laneOf(h) { return lane(has(h[2]) ? h[2] : h[1]); }
    // What runs at the end of the transaction that begins with these calls (see `calls/8` of
    // SdmapWebmap.Uml): before the commit still in it, else without one.
    function ended(list, it) {
      var said = "";
      (list || []).forEach(function (c) {
        if (c[0] !== "ended") return;
        c[1].forEach(function (row) {
          if (row === true) { more = true; return; }
          var often = row[0], w = row[1], name = w[1];
          if (w[6] && said !== w[0] + name) push({ kind: "note", to: own, text: w[6] });
          said = w[0] + name;
          var add = function () {
            delivered(name, "", w[2], laneOf(w[2]), { open: w[4], mark: w[3], effects: w[5], within: w[0] === "before" ? { n: it.n } : false });
          };
          if (often === "once") add();
          else fragment(often === "each" ? "loop" : "opt", [[often === "each" ? "[for each " + name + " sent]" : "[if " + name + " was sent]", add]]);
        });
      });
    }
    // A dispatched call with what intercepts its alternatives (c[4], each
    // [items, text, mark], or null): a fragment with a part for each.
    function alternatives(c, method, within) {
      var rows = c[2].length ? c[2] : [undefined];
      fragment("alt " + c[1], rows.map(function (a, j) {
        var placed = c[4][j] || [[null]], mark = placed[2] || "";
        var step = a ? { kind: "ref", to: has(a[2]) ? a[2] : a[1], method: a[0], cls: a[1], mark: mark, effects: effectsAt(method, a[0]), within: within } :
          { kind: "note", to: own, text: (a === null ? "λ" : aboutAll("no implementation in the map", here)) + mark, effects: effectsAt(method, c[5]) };
        step.also = placed[1];
        var guard = a === undefined ? "" : "[" + ((c[3] || [])[j] || nameFor(a && a[1]) || "…") + "]";
        return [guard, function () {
          around(placed[0], false, function () {
            if (a === undefined && crossed(c[1], step.effects)) return;
            lane(step.to); push(step);
          });
        }];
      }));
    }
    // A call that leaves the map, by its own effects, where other maps
    // offer what it requests or sends: the steps into them (see
    // crossSteps), or false.
    function crossed(text, effects) {
      var to = crossOf(here, effectContracts(effects));
      if (!to) return false;
      var message = (effects || []).some(function (e) { return Array.isArray(e) && !(e[4] & 1) && e[2] === "channel"; });
      crossSteps(text, "", to, message, effects);
      return true;
    }
    // A request or message `text` that other maps (`to`, see crossOf)
    // take, each a lane of its own: to one, a message to its lane and a
    // ref with that map's flow inside, then the reply unless it sends a
    // message or does not wait (`unanswered`); a request that one of
    // several may answer, an alt with a ref for each; a message that each
    // of several gets, a par with a part for each, whose order is not fixed.
    function crossSteps(text, reply, to, message, effects, unanswered) {
      var open = message || unanswered;
      var at = function (c) { return lane("map:" + c.map); };
      var ref = function (c, alt) { return { kind: "ref", to: at(c), cross: c, method: c.n, alt: alt }; };
      if (to.length === 1) {
        push({ kind: "msg", to: at(to[0]), text: text, effects: effects, open: open });
        push(ref(to[0]));
        if (!open) push({ kind: "reply", to: at(to[0]), text: reply || "" });
        return;
      }
      if (message) {
        fragment("par each of, order not fixed", to.map(function (c) {
          return ["[" + branchGuard(c, to) + "]", function () { push({ kind: "msg", to: at(c), text: text, open: true }); push(ref(c)); }];
        }));
        return;
      }
      push({ kind: "alt", to: own, alt: { text: text + " → one of", head: true, last: false }, effects: effects });
      to.forEach(function (c, q) { push(ref(c, { label: branchGuard(c, to), first: q === 0, last: q === to.length - 1 })); });
    }
    // A fragment `name` of parts ([text, function that adds its steps]),
    // each a span with its text (`part`); those without steps are left out, and
    // `critical` itself if it only throws on what it catches.
    function fragment(name, parts) {
      var shown = [], up = 1, first = spans.length, thrown = 0;
      parts.forEach(function (part) {
        var span = { a: steps.length, name: name, part: part[0], level: 0, up: 1 }, at = spans.length;
        spans.push(span);
        part[1]();
        if (steps.slice(span.a).every(function (t) { return t.thrown; })) {
          if (steps.length > span.a) thrown++;
          steps.length = span.a;
          spans.length = at;
          return;
        }
        span.b = steps.length - 1;
        nest(span, at + 1);
        up = Math.max(up, span.up);
        shown.push(span);
      });
      if (name === "critical" && thrown && thrown === parts.length - shown.length && spans[first] === shown[0] && shown.length === 1) {
        spans.splice(first, 1);
        for (var i = first; i < spans.length; i++) spans[i].level--;
        return;
      }
      shown.forEach(function (span, i) { span.up = up; span.first = !i; span.last = i === shown.length - 1; });
    }
    // Puts the spans from `from` on into `span`.
    function nest(span, from) {
      for (var i = from; i < spans.length; i++) { spans[i].level++; span.up = Math.max(span.up, spans[i].up + 1); }
    }
    // What runs at a place (see `place_json/3` of SdmapWebmap.Uml), from
    // `items`: `inner` for null, a step, or [step, items] for code round
    // these. `outer`: the place is the whole flow, so the caller waits for it.
    function around(items, outer, inner) {
      items.forEach(function (it) {
        if (it === null) { inner(); return; }
        if (!Array.isArray(it[0])) { push(aspectStep(it, outer)); return; }
        var span = { a: steps.length, round: aspectStep(it[0], outer), level: 0, up: 0 };
        spans.push(span);
        around(it[1], outer, inner);
        span.b = steps.length - 1;
      });
    }
    function holdsPlace(items) {
      return items.some(function (it) { return it === null || Array.isArray(it[0]) && holdsPlace(it[1]); });
    }
    function aspectStep(it, outer) {
      return { kind: "ref", aspect: it[4], outer: outer, to: [it[2], it[1], it[0]].find(has), method: it[0], cls: it[1],
        label: it[3] + (it[5] ? " · " + it[5] : ""), effects: it[6] };
    }
    // The text of what else runs at a place, at its first step from `at` on,
    // or alone if it has none.
    function also(at, text) {
      var st = steps.slice(at).find(function (t) { return !t.also && t.kind !== "alt"; });
      if (st) st.also = text; else push({ kind: "note", to: own, text: "", also: text });
    }
    starts.forEach(function (st) {
      if (more) return;
      var run = { own: own, followed: {}, path: [st[0]] }, placed = !bare && ownAspects(st[0]) || [[null]];
      run.followed[st[0]] = true;
      var e = elementOf(st[0]);
      // A call without what intercepts the method passes no code that begins a transaction.
      var scope = st[4] ? null : e && e.aspects && e.aspects.transaction, list = calls(st[0], st[1]) || [];
      var begins = opens(scope, within), last = list[list.length - 1];
      run.within = begins ? { n: st[0], here: true } : scope === "none" ? false : within && { n: within.n };
      if (run.within === undefined && last && last[0] === "outside") run.within = false;
      around(placed[0], true, function () {
        push({ kind: "call", to: own, method: st[0], also: placed[1] });
        var at = steps.length, known = calls(st[0], st[1]) !== null;
        follow(st[0], st[1], run);
        // A method without calls of its own that requests or sends itself
        // (by the effects of its call, st[3]) goes on where other maps
        // take that.
        if (known && steps.length === at && st[3]) crossed(contractText(st[3]), st[3]);
      });
      if (begins) ended(list, run.within);
    });
    // A full flow has no steps for what comes after it.
    spans = spans.filter(function (sp) { return sp.b >= sp.a; });
    return { lanes: lanes, names: laneNames(lanes), steps: steps, more: more, complete: complete, spans: spans, left: Object.keys(left).length };
  }

  // Whether a call begins a transaction, by what it does with that of its caller (see
  // `SdmapReach.Transaction`).
  function opens(scope, within) { return scope === "own" || scope === "joins" && !within; }

  // What runs round the whole flow of a method ([items, text]), and what at
  // its call of `callee` ([callee, items, text, mark]; see `place_json/3` of
  // SdmapWebmap.Uml), as far as the method's element is loaded.
  function ownAspects(n) {
    var e = elementOf(n);
    return e && e.aspects ? e.aspects.own : null;
  }

  function callAspects(n, callee) {
    var e = elementOf(n), list = e && e.aspects ? e.aspects.calls : [];
    for (var i = 0; i < list.length; i++) if (list[i][0] === callee) return list[i];
    return null;
  }

  // The effects of the call of `callee` by the method `n` (see effectSides).
  function effectsAt(n, callee) {
    var e = elementOf(n), found = e && e.effects ? e.effects.find(function (t) { return t[0] === callee; }) : null;
    return found ? found[1] : null;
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

  // How many characters of a step of the method itself fit in its lane.
  function stepCols(lw) { return Math.floor((lw - 2 * metrics.padding) / metrics.char_width) - 2; }

  function stepWidth(lines) {
    return (lines.reduce(function (n, l) { return Math.max(n, l.length); }, 0) + 2) * metrics.char_width + 2 * metrics.padding;
  }

  // Sizes of a flow, in units of the layout's text: lane width, rows,
  // sections and the whole. Made once for a flow.
  function flowSize(m) {
    if (!m.size) m.size = measureFlow(m);
    return m.size;
  }

  function measureFlow(m) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding;
    var cols = FLOW_MIN_COLS;
    m.lanes.forEach(function (l) { cols = Math.max(cols, Math.min(FLOW_NAME_COLS, m.names[l].length + 2)); });
    // Room for the names of what intercepts the calls.
    if (m.steps.some(function (st) { return st.aspect || st.also; })) cols = Math.max(cols, Math.ceil(FLOW_REF_COLS / m.lanes.length));
    if (m.steps.some(function (st) { return st.kind === "prepare"; })) cols = Math.max(cols, FLOW_STEP_COLS);
    var lw = cols * cw + 2 * p;
    var sections = Math.max(1, Math.ceil(m.steps.length / FLOW_SECTION));
    var title = sections > 1 ? lh : 0;
    // Heads are as high as the longest name needs (see wrap).
    var headLines = 1;
    m.lanes.forEach(function (l) { headLines = Math.max(headLines, wrap(m.names[l], headCols(lw)).length); });
    var head = headLines * lh + 2 * p;
    var laneW = (m.lanes.length + 1) * lw;
    var gap = lw / 2;
    // Rows are as high as the longest name of a ref frame needs, and those
    // with a text or effects higher.
    var refLines = 1, effectW = 0;
    m.steps.forEach(function (st) {
      if (st.kind === "ref") refLines = Math.max(refLines, wrap(refLabel(st, m.lanes[0], m.names), refCols(laneW, st.outer ? 0 : lw)).length);
      if (st.kind === "prepare") refLines = Math.max(refLines, wrap(st.text, stepCols(lw)).length);
    });
    var row = (refLines + 1) * lh;
    var marks = m.steps.map(function (st) {
      var ins = [], outs = [], high = 0;
      effectSides(st.effects, ins, outs);
      var list = ins.concat(outs).map(function (t, q) {
        var o = sideSize(t), at = high;
        high += o[1] + p;
        effectW = Math.max(effectW, o[0]);
        return { text: t, y: at, w: o[0], h: o[1], input: q < ins.length };
      });
      var lines = st.also ? wrapLines(st.also, st.kind === "ref" ? refCols(laneW, st.outer ? 0 : lw) : Math.max(FLOW_NAME_COLS, Math.floor((laneW - lw) / cw))) : [];
      return { also: lines, effects: list, high: high - p, h: row + lines.length * lh };
    });
    // The parts of fragments take room beside each section, and above and
    // below the steps in them, with the parts they have inside (`top`,
    // `bottom`).
    var pre = {}, post = {}, edge = 0;
    for (var q = m.spans.length - 1; q >= 0; q--) {
      var sp = m.spans[q];
      if (sp.round) continue;
      edge = Math.max(edge, sp.up * p);
      sp.top = pre[sp.a] = (pre[sp.a] || 0) + lh + p / 2;
      sp.bottom = post[sp.b] = (post[sp.b] || 0) + p / 2;
    }
    // The middle of each step's row and the bounds of its band, by section;
    // the line after the last step; and the brackets of code round steps.
    var ys = [], bands = [], after = [], brackets = [], h = 0, left = edge;
    for (var s = 0; s < sections; s++) {
      var cur = title + head + lh - row / 2, list = [], bl = [];
      var s0 = s * FLOW_SECTION, last = Math.min(m.steps.length, s0 + FLOW_SECTION);
      // What stands above or beside the first step starts below the heads.
      if (s0 < last && (pre[s0] || m.steps[s0].kind === "ref" || marks[s0].high > row)) cur = title + head + p / 2;
      for (var i = s0; i < last; i++) {
        var band = Math.max(marks[i].h, marks[i].high + p);
        cur += pre[i] || 0;
        list.push(cur + band / 2);
        bl.push([cur, cur + band]);
        cur += band + (post[i] || 0);
      }
      var rows = bl.map(function (t) { return { y: t[0] + p / 2, h: t[1] - t[0] - p, up: 0, down: 0, left: edge }; });
      var rounds = m.spans.filter(function (sp) { return sp.round && sp.b >= s0 && sp.a < last; }).reverse().map(function (sp) {
        return { v: sp, a: Math.max(sp.a, s0) - s0, b: Math.min(sp.b, last - 1) - s0 };
      });
      var br = bracketsBeside(rows, rounds, function (sp) { return sp.round.label; }, 0);
      left = Math.max(left, br.left);
      ys.push(list); bands.push(bl); after.push(cur + row / 2); brackets.push(br.brackets);
      h = Math.max(h, br.bottom, cur + row / 2 + (m.more && s === sections - 1 ? row : 0));
    }
    if (!m.steps.length) h = title + head + lh + row;
    var away = 4 * cw, w = left + laneW + edge + (effectW ? away + effectW : 0);
    return {
      names: m.names, lw: lw, title: title, head: head, row: row, sections: sections, laneW: laneW,
      left: left, effectX: laneW + edge + away, stride: w + gap, ys: ys, bands: bands, after: after, marks: marks, brackets: brackets,
      w: sections * (w + gap) - gap,
      h: h
    };
  }

  // Draws a flow into the area [x, y, w, h] of `parent` (in its units),
  // whose units are `unit` world units, as large as fits but no larger than
  // its own units. `at` maps the parent's units to world units for culling.
  function drawFlow(m, parent, area, unit, at, view, key, owner) {
    var z = flowSize(m);
    var fs = Math.min(area[2] / z.w, area[3] / z.h, 1);
    if (!(fs > 0)) return false;
    var x0 = area[0] + (area[2] - z.w * fs) / 2, y0 = area[1];
    var k = unit * fs;
    var sc = scaleOf(k);
    if (!LOD.rows(z.row, sc.px) || flowNodes >= FLOW_MAX_NODES) return false;
    var g = el("g", { transform: "translate(" + x0 + "," + y0 + ") scale(" + fs + ")", "class": "flow" }, parent);
    // What has no element of its own stands for the flow's method, and in a
    // ref frame for that frame, which is then marked.
    g.__pick = pickOf(key, owner, null);
    var showText = LOD.text(sc.font) === "text";
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var wx = at.x + x0 * unit, wy = at.y + y0 * unit;
    var visible = function (ux, uy, uw, uh) { return D.visible(wx + ux * k, wy + uy * k, uw * k, uh * k, view); };
    var names = [null].concat(m.lanes);
    var cx = function (i, ox) { return ox + (i + 0.5) * z.lw; };
    for (var s = 0; s < z.sections; s++) {
      var ox = s * z.stride + z.left;
      if (!visible(ox - z.left, 0, z.stride, z.h)) continue;
      var top = z.title;
      flowSpans(m, z, s, ox, g, showText, key);
      if (z.sections > 1 && showText) {
        setText(D.label(g, { x: ox, y: f, "class": "line flow-section" }), "Section " + (s + 1) + "/" + z.sections);
      }
      flowNodes += 3 * names.length;
      names.forEach(function (l, i) {
        var c = cx(i, ox);
        // A head stands for its bean; the caller's for the flow's method.
        var head = typeof l === "string" ? null : pickOf(key + "/h" + s + "." + i, has(l) ? l : owner, has(l) ? "jump" : null);
        D.rect(g, c - z.lw / 2 + p, top, z.lw - 2 * p, z.head - p, { "class": "flow-head" + mark(head) }).__pick = head;
        D.poly("line", g, [c, top + z.head - p, c, z.h], { "class": "lifeline" + mark(head) }).__pick = head;
        if (showText) {
          var names = wrap(l === null ? "Caller" : m.names[l], headCols(z.lw));
          names.forEach(function (name, q) {
            D.text({ x: c, y: top + (z.head - p + f * 0.7) / 2 + (q - (names.length - 1) / 2) * lh, "class": "line flow-head-text", "text-anchor": "middle" }, g,
              name, headCols(z.lw)).__pick = head;
          });
        }
      });
      var part = m.steps.slice(s * FLOW_SECTION, (s + 1) * FLOW_SECTION);
      part.forEach(function (st, i) {
        var y = z.ys[s][i], band = z.bands[s][i], marks = z.marks[s * FLOW_SECTION + i];
        if (!visible(ox, band[0], z.stride, band[1] - band[0]) || flowNodes >= FLOW_MAX_NODES) return;
        flowNodes += 3 + 3 * marks.effects.length;
        var from = st.kind === "call" ? 0 : 1;
        var to = names.indexOf(st.to);
        var xa = cx(from, ox), xb = cx(to, ox);
        var here = key + "/" + (s * FLOW_SECTION + i);
        rowEffects(st, marks, g, ox, y, z, showText, k, here);
        // The step stands above the text of what else runs there.
        y -= marks.also.length * lh / 2;
        if (showText && st.kind !== "ref") marks.also.forEach(function (l, q) {
          D.text({ x: (st.kind === "call" ? xa : xb - z.lw / 2) + 2 * p, y: y + f + p / 2 + (st.kind === "call" ? q : q + 0.5) * lh, "class": "line act-also" }, g, l, l.length);
        });
        if (st.kind === "call") {
          var call = pickOf(here, st.method, "jump");
          // A wide transparent line under the message, so that it is easy
          // to hit.
          D.poly("line", g, [xa, y, xb, y], { "class": "flow-hit" }).__pick = call;
          D.poly("line", g, [xa, y, xb - 2, y], { "class": "flow-msg" + mark(call), "marker-end": "url(#m-flow)" }).__pick = call;
          if (showText) D.text({ x: (xa + xb) / 2, y: y - p / 2, "class": "line flow-text", "text-anchor": "middle" }, g,
            labelFor(st.method) || "…", Math.floor((xb - xa - 2 * p) / cw)).__pick = call;
          // The data structure the method takes and gives, under the arrow.
          drawStructureFrame(st.method, [xa + p, y + p / 4 + marks.also.length * lh, xb - xa - 2 * p, z.row / 2 - p / 2], { x: wx, y: wy, k: k }, here + "/s");
        } else if (st.kind === "msg" || st.kind === "reply") {
          // A request goes to its handler's lane; its reply comes back
          // dashed. An open arrow says that nothing comes back.
          var reply = st.kind === "reply", req = pickOf(here, st.method || owner, st.method ? "jump" : null);
          var x1 = reply ? xb : xa, x2 = reply ? xa : xb, over = Math.floor((Math.abs(xb - xa) - 2 * p) / cw), mid = (xa + xb) / 2;
          var pts = [x1, y, x2 + (reply ? 2 : -2), y];
          if (xa === xb) {
            // To the lane it comes from: out and back, with the text across the lanes.
            pts = [x1, y, x1 + z.lw / 4, y, x1 + z.lw / 4, y + lh * 0.7, x1 + 2, y + lh * 0.7];
            over = Math.floor((z.laneW - 2 * p) / cw);
            var tw = Math.min(over, (st.text || "").length) * cw / 2 + p;
            mid = Math.min(xb, ox + z.laneW - tw);
          }
          var kind = xa === xb ? "path" : "line";
          if (xa === xb) pts = [pts];
          D.poly(kind, g, pts, { "class": "flow-hit" }).__pick = req;
          D.poly(kind, g, pts, { "class": (reply ? "flow-reply" : "flow-request") + mark(req), "marker-end": st.open ? "url(#m-flow-open)" : "url(#m-flow)" }).__pick = req;
          if (showText && st.text) D.text({ x: mid, y: y - p / 2, "class": "line " + (reply ? "flow-text" : "flow-request-text"), "text-anchor": "middle" }, g,
            st.text, over).__pick = req;
        } else if (st.kind === "note") {
          var ncols = Math.min(st.text.length + 2, Math.floor((z.laneW - z.lw - 2 * p) / cw));
          var nw = ncols * cw + 2 * p;
          if (st.text) D.rect(g, xb - z.lw / 2 + p, y - lh / 2, nw, lh, { rx: p, "class": "flow-note" });
          if (showText && st.text) D.text({ x: xb - z.lw / 2 + 2 * p, y: y + f / 2 - 3, "class": "line flow-note-text" }, g, st.text, ncols);
        } else if (st.kind === "prepare") {
          var plines = wrap(st.text, stepCols(z.lw)), ph = plines.length * lh, pw = stepWidth(plines);
          D.rect(g, xb - pw / 2, y - ph / 2, pw, ph, { rx: p, "class": "flow-prepare" });
          if (showText) plines.forEach(function (l, q) {
            D.text({ x: xb, y: y - ph / 2 + (q + 0.5) * lh + f / 2 - 3, "class": "line flow-prepare-text", "text-anchor": "middle" }, g, l, l.length);
          });
        } else if (st.kind === "get" || st.kind === "set") {
          var cols = Math.min(st.text.length + 2, Math.floor((z.lw - 2 * p) / cw));
          var w = cols * cw + 2 * p;
          if (to !== from) D.poly("line", g, [xa, y, xb - w / 2, y], { "class": "flow-state-access" });
          D.rect(g, xb - w / 2, y - lh / 2, w, lh, { rx: lh / 2, "class": "flow-state " + st.kind });
          if (showText) D.text({ x: xb, y: y + f / 2 - 3, "class": "line flow-state-text", "text-anchor": "middle" }, g,
            (st.kind === "get" ? "◇ " : "◆ ") + st.text, cols);
        } else {
          if (st.alt) altRow(st, g, ox, band, z, showText, here);
          if (st.kind === "ref") refFrame(st, marks, g, ox, z.ys[s][i], z, names, unit * fs, { x: wx, y: wy }, view, showText, here);
        }
      });
      if (m.more && s === z.sections - 1 && showText) {
        setText(D.label(g, { x: ox + p, y: z.after[s], "class": "line flow-more" }),
          "… more calls not shown");
      }
    }
    return true;
  }

  // The effects of a step right of the lanes, with a line between them and the
  // step: to it for what it takes in, else from it, as beside a step of an
  // activity.
  function rowEffects(st, marks, g, ox, y, z, showText, unit, key) {
    var lh = metrics.line_height, f = metrics.font_size, p = metrics.padding;
    var x = ox + z.effectX, edge = ox + z.laneW - p / 2, half = marks.h / 2 - p;
    if (st.kind === "prepare") {
      var lines = wrap(st.text, stepCols(z.lw));
      edge = ox + 1.5 * z.lw + stepWidth(lines) / 2;
      half = lines.length * lh / 2;
    }
    marks.effects.forEach(function (t) {
      var o = { x: x, y: y - marks.high / 2 + t.y, w: t.w, h: t.h, text: t.text, input: false }, e = t.text.effect;
      if (!e) {
        if (showText) D.text({ x: x + t.w / 2, y: o.y + t.h / 2 + f / 2 - 2, "class": "line act-effect-tech", "text-anchor": "middle" }, g,
          "+ " + t.text.more + " more", OBJECT_COLS).__pick = pickOf(key, st.method, "jump");
        return;
      }
      var cy = o.y + 0.95 * lh, sy = Math.max(y - half, Math.min(y + half, cy));
      D.poly("line", g, t.input ? [x, cy, edge, sy] : [edge, sy, x, cy], { "class": "act-ext" + (e[4] & 1 ? " deep" : ""), "marker-end": "url(#m-ext)" });
      drawEffect(o, g, showText, unit * cam.k);
    });
  }

  // A part of a `par` or `alt` fragment in `box`: the fragment's frame, open where
  // it goes on in another section, a dashed line before each part but the
  // first, and what the part is.
  function fragmentPart(sp, box, starts, ends, g, showText) {
    var p = metrics.padding, x = box[0], y = box[1], r = x + box[2], b = y + box[3];
    var sides = [[x, y, x, b], [r, y, r, b]];
    if (starts && sp.first) sides.push([x, y, r, y]);
    if (ends && sp.last) sides.push([x, b, r, b]);
    D.poly("path", g, sides, { "class": "flow-par" });
    if (!starts) return;
    if (!sp.first) D.poly("line", g, [x, y, r, y], { "class": "flow-alt-sep" });
    if (showText) D.text({ x: x + p / 2, y: y + metrics.font_size, "class": "line " + (sp.first ? "flow-alt-text" : "flow-alt-guard") }, g,
      [sp.first && sp.name, sp.part].filter(Boolean).join(" "), Math.floor((box[2] - p) / metrics.char_width));
  }

  // What stands round steps (see flowModel) in section `s`: the parts of
  // fragments beside the lanes, and left of them a bracket with its name for
  // code that goes round steps. What goes on in another section is open there.
  function flowSpans(m, z, s, ox, g, showText, key) {
    var p = metrics.padding;
    var s0 = s * FLOW_SECTION, s1 = Math.min(m.steps.length, s0 + FLOW_SECTION) - 1;
    m.spans.forEach(function (sp) {
      if (sp.round || sp.b < s0 || sp.a > s1) return;
      var side = sp.up * p;
      var top = sp.a >= s0 ? z.bands[s][sp.a - s0][0] - sp.top : z.title + z.head + (sp.level + 1) * p / 2;
      var bottom = sp.b <= s1 ? z.bands[s][sp.b - s0][1] + sp.bottom : z.h - sp.level * p / 2;
      fragmentPart(sp, [ox - side, top, z.laneW + 2 * side, bottom - top], sp.a >= s0, sp.b <= s1, g, showText);
    });
    z.brackets[s].forEach(function (b, q) {
      var r = b.v.round, nn = b.box;
      drawBracket({ x: ox + b.x, y: b.y, h: b.h, open: b.v.a < s0, goes: b.v.b > s1 }, r.aspect, g);
      drawUpright({ x: ox + nn.x, y: nn.y, w: nn.w, h: nn.h, upright: nn.upright }, r.aspect, g, showText, pickOf(key + "/r" + s + "." + q, r.method, "jump"));
    });
  }

  // A row of an alt fragment (a dispatched call, see flowModel): the
  // fragment's frame round all its rows, solid, with a dashed line between
  // two alternatives. Its first row names the called method across the
  // whole width, or says that the map has no method it may reach; each
  // other row has its label (else the class of its method) as the guard,
  // in the caller's column.
  function altRow(st, g, ox, band, z, showText, key) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var a = st.alt;
    var x = ox + p / 4, w = z.laneW - p / 2, top = band[0], bottom = band[1] - (a.last ? p / 4 : 0);
    if (a.head) top += p / 4;
    var pick = st.kind === "ref" ? pickOf(key + "a", st.method, "jump") : null;
    var right = [x + w, bottom, x + w, top].concat(a.head ? [x, top] : []);
    var frame = D.poly("path", g, a.last ? [[x, top, x, bottom].concat(right)] : [[x, top, x, bottom], right], { "class": "flow-alt" });
    if (pick) frame.__pick = pick;
    if (!a.head && !a.first) D.poly("line", g, [x, top, x + w, top], { "class": "flow-alt-sep" });
    if (!showText) return;
    if (a.head) {
      D.text({ x: x + p / 2, y: top + f, "class": "line flow-alt-text" }, g, "alt " + a.text, Math.floor((w - p) / cw));
      if (a.none) D.text({ x: x + p / 2, y: top + f + lh, "class": "line flow-alt-guard" }, g, a.none, Math.floor((w - p) / cw));
      return;
    }
    D.text({ x: x + p / 2, y: (band[0] + band[1]) / 2 + f / 2 - 3, "class": "line flow-alt-guard" }, g,
      "[" + (a.label || nameFor(a.guard) || "…") + "]", Math.floor((z.lw - 2 * p) / cw)).__pick = pick;
  }

  // The name of a ref frame: the method, after its bean unless that is the
  // flow's own (`own`); `names` are those of the lanes (see laneNames). What
  // intercepts something has its name already.
  function refLabel(st, own, names) {
    if (st.aspect) return st.label;
    if (st.cross) return crossLabel(st.cross);
    return (st.to === own || st.to === st.method ? "" : names[st.to] + ".") + (labelFor(st.method) || "…") + (st.mark || "");
  }

  // How many characters of its name fit in a line of a ref frame that starts
  // `from` right of the caller's lane: two thirds of the frame beside its tag.
  function refCols(laneW, from) {
    var cw = metrics.char_width, p = metrics.padding, w = laneW - from - p;
    return Math.max(0, Math.floor((w - 4 * cw - 2 * p) * 2 / 3 / cw));
  }

  // A call of a method with a flow of its own: a frame across the lanes
  // from the bean to the right end, named "ref" and the method, with that
  // method's flow drawn small in it. What intercepts the whole flow starts at
  // the caller; what else runs at the call (`marks.also`) stands under the name.
  function refFrame(st, marks, g, ox, y, z, names, unit, at, view, showText, key) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var from = st.outer ? 0 : z.lw;
    var x = ox + from + p / 2, w = z.laneW - from - p, h = marks.h - p, top = y - h / 2;
    var call = st.cross ? crossPick(key, st.cross) : pickOf(key, st.method, "jump"), kind = st.aspect ? aspectClass(st.aspect) : "";
    D.rect(g, x, top, w, h, { "class": "flow-ref" + kind + mark(call) }).__pick = call;
    var tag = 4 * cw;
    D.curve(g, "M" + x + "," + top + "h" + tag + "v" + (lh * 0.6) + "l-" + (p / 2) + "," + (p / 2) + "h-" + (tag - p / 2) + "z", [x, top, tag, lh * 0.6 + p / 2], { "class": "flow-ref-tag" }).__pick = call;
    // The name takes up to two thirds of the frame, in as many lines as it
    // needs (see wrap and flowSize); the nested flow the rest.
    var lines = wrap(refLabel(st, names[1], z.names), refCols(z.laneW, from));
    var cols = lines.concat(marks.also).reduce(function (n, l) { return Math.max(n, l.length); }, 0);
    if (showText) {
      var rt = D.label(g, { x: x + p / 2, y: top + f, "class": "line flow-ref-tag-text" });
      setText(rt, "ref");
      rt.__pick = call;
      lines.forEach(function (l, q) {
        D.text({ x: x + tag + p, y: top + f + q * lh, "class": "line " + (kind ? "act-aspect-text" + kind : "flow-ref-text") }, g, l, cols).__pick = call;
      });
      marks.also.forEach(function (l, q) {
        D.text({ x: x + tag + p, y: top + f + (lines.length + q) * lh, "class": "line act-also" }, g, l, cols).__pick = call;
      });
    }
    // The data structure the method takes and gives, under its name.
    var below = top + (lines.length + marks.also.length) * lh + p / 2;
    if (!st.cross) drawStructureFrame(st.method, [x + tag + p, below, cols * cw, top + h - p / 2 - below], { x: at.x, y: at.y, k: unit }, key + "/s");
    // The nested flow, right of the name.
    var nx = x + tag + p + cols * cw + p, area = [nx, top + 2, x + w - p - nx, h - 4];
    if (!has(st.method)) return;
    // Once the flow inside fills the screen, the camera enters it as a
    // room (see enterRoom), as it enters a node of an activity: so on as
    // deep as one zooms, with no zoom too deep for the precision of numbers.
    var X = at.x + area[0] * unit, Y = at.y + area[1] * unit, W = area[2] * unit, H = area[3] * unit;
    nodeRects[key] = [X, Y, W, H];
    if (!LOD.area(area[2], unit * cam.k)) return;
    var t = flowTarget(st);
    if (t.type === "recursive") {
      if (showText) D.text({ x: nx, y: top + f, "class": "line flow-more" }, g, "↻ already above", Math.floor(area[2] / cw)).__pick = call;
      return;
    }
    var fills = !(room && room.path === key) && fillsScreen(X, Y, W, H);
    if (fills) entering = { ox: X, oy: Y, unit: unit, w: area[2], h: area[3], path: key, target: t, via: filling.slice() };
    var inner = targetModel(t);
    if (!inner) return;
    if (fills) filling.push(t);
    inFlowOf(t, function () { innerFlow(inner, g, area, unit, at, view, key, t.method, showText, top, call); });
    if (fills) filling.pop();
  }

  // The flow `inner` of a ref frame in `area`, or, while it is too small to
  // draw, how many steps it holds.
  function innerFlow(inner, g, area, unit, at, view, key, owner, showText, top, call) {
    var cw = metrics.char_width, lh = metrics.line_height, f = metrics.font_size;
    if (!inner.steps.length) return;
    if (drawFlow(inner, g, area, unit, at, view, key, owner) || !showText) return;
    // Too small to draw yet: the frame says that it holds a flow.
    var count = inner.steps.filter(function (t) { return t.kind !== "call"; }).length;
    if (!count) return;
    var fit = Math.floor(area[2] / cw);
    wrap("… " + (inner.more ? "over " : "") + count + (count === 1 ? " step" : " steps"), fit).forEach(function (l, q) {
      D.text({ x: area[0], y: top + f + q * lh, "class": "line flow-more" }, g, l, fit).__pick = call;
    });
  }

  // The ref frames into other maps that a flow is drawn in, by
  // "map:number", to say where a flow comes back to one it is in already.
  var crossChain = [];

  // What a ref frame (`st`) holds: the flow of its method in the map looked
  // at, or of a method of another map (`st.cross`, see crossOf), made from
  // that map's elements as its own web map makes it; or, where the frame
  // is in that flow of another map already, "recursive".
  function flowTarget(st) {
    var c = st.cross;
    if (!c) {
      return { type: "flow", map: inOther, chain: crossChain, method: st.method, cls: st.cls, to: st.to, effects: st.effects,
        within: st.within, direct: st.direct, title: labelFor(st.method) || "…", cache: (inOther ? "x:" + inOther + ":" : "") + "ref:" + st.to + ":" + st.method + ":" + st.cls +
          ":" + (st.within ? st.within.n : st.within) + (st.direct ? ":direct" : "") };
    }
    var place = c.map + ":" + c.n;
    if (crossChain.indexOf(place) >= 0) return { type: "recursive" };
    return { type: "flow", map: c.map === data.name ? null : c.map, chain: crossChain.concat([place]), method: c.n, cross: c,
      title: crossLabel(c), cache: "x:" + place };
  }

  // Runs `f` in the map of flow target `t`, inside its ref frames.
  function inFlowOf(t, f) {
    var was = inOther, wasChain = crossChain;
    inOther = t.map;
    crossChain = t.chain;
    try { f(); } finally { inOther = was; crossChain = wasChain; }
  }

  // The flow of target `t` (see flowTarget), cached until more data
  // arrives, or null while what it needs loads. What intercepts a method
  // of this map stands round its ref already (or not, for a call from its
  // own class through a proxy), not in its flow inside; a method of another
  // map has it inside.
  function targetModel(t) {
    var c = flowCache[t.cache];
    if (c && c.version === flowVersion) return c.model;
    var model = null;
    inFlowOf(t, function () {
      if (t.cross) {
        var e = elementOf(t.method);
        if (!e) { fetchFlowCalls(t.method); return; }
        var own = beanOfClass(e["class"]);
        model = flowModel([[t.method, e["class"], own]], own, {}, false);
      } else {
        if (callsFor(t.method, t.cls) === null) { fetchFlowCalls(t.method); return; }
        model = flowModel([[t.method, t.cls, t.to, t.effects, t.direct]], t.to, {}, true, t.within);
      }
    });
    if (model) flowCache[t.cache] = { version: flowVersion, model: model };
    return model;
  }

  // What a ref frame into another map picks: the method there, named as
  // the frame names it.
  function crossPick(key, c) {
    var was = inOther;
    inOther = c.map === data.name ? null : c.map;
    try {
      var p = pickOf(key, c.n, "jump");
      if (p && inOther) p.name = c.label;
      return p;
    } finally { inOther = was; }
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
    if (inOther) { fetchForeign(inOther, n); return; }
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
  // shape, coloured by its category (data, control, configuration). On the
  // left with the number of behaviours that use it if more than one, and a
  // straight line to a port of each; on the right in a frame for each set
  // of behaviours that use the same ones, with one line to the frame. Solid:
  // it starts the behaviour; dashed: data or effect; dotted: only deeper in
  // its flow.
  // With a behaviour or a contract of the bean selected, the rest is
  // faint. The contracts, the behaviours and the lines between them show
  // together.
  // A click on a line picks its contract, on a port or a bus the behaviour;
  // on the line into a frame its contract if it is the only one, else the
  // behaviour if it is the only one.
  function drawRegions(b, g, s, textShown, path) {
    var r = b.rect, bs = b.behaviours, sc = bs.inner[2];
    var p = metrics.padding, lh = metrics.line_height;
    var sel = selected && selected.h === b.h && has(selected.member) ? selected.member : null;
    var users = {};
    // A selected contract, wherever it was picked, and the behaviours
    // that use it.
    var member = selected && has(selected.member) ? selected.member : null;
    var chosen = member === null ? null : [b.regions.left, b.regions.right].reduce(function (found, reg) {
      return found || (reg && reg[5].find(function (c) { return c[4] === member; })) || null;
    }, null);
    if (chosen) chosen[11].forEach(function (n) { users[n] = true; });
    else if (sel !== null) bs.items.forEach(function (it, n) { if (it[4][6] === sel) users[n] = true; });
    // Whether the line of a behaviour to the contract `c` is selected.
    var lit = function (n, c) { return users[n] && (!chosen || c === chosen); };
    var anySel = Object.keys(users).length > 0;
    var rg = el("g", { "class": "regions" }, g);
    var left = b.regions.left, right = b.regions.right;
    [left].concat(right ? right[6] : []).forEach(function (f, n) {
      if (!f) return;
      D.rect(rg, r[0] + f[0], r[1] + f[1], f[2], f[3], { rx: p, "class": "region" });
      if (!textShown) return;
      var t = D.label(rg, { x: r[0] + f[0] + (n ? p : f[2] / 2), y: r[1] + f[1] + lh, "class": "line region-title" + (n ? " group" : "") });
      setText(t, D.cut(f[4], Math.floor((f[2] - 2 * p) / (0.8 * metrics.char_width))));
    });
    [left, right].forEach(function (reg) {
      if (reg) reg[5].forEach(function (c) {
        var used = !anySel || c[11].some(function (n) { return users[n]; });
        drawContract(c, r, rg, textShown, used, c === chosen, s * cam.k, reg === left);
      });
    });
    var owners = bs.items.map(function (it) { return has(it[4][6]) ? { node: null, element: it[4][6], go: null, box: b, path: path } : null; });
    if (right) drawGroups();
    // The buses so far, so that those of the behaviours one above the other
    // lie side by side.
    var buses = 0;
    if (left) bs.items.forEach(function (it, n) {
      var faint = anySel && !users[n];
      var bussed = [];
      (it[7] || []).forEach(function (port) {
        var c = left[5][port[0]];
        if (port[2]) { bussed.push([port, c]); return; }
        var py = r[1] + bs.inner[1] + port[1] / sc;
        var px = r[0] + bs.inner[0] + it[0] / sc;
        // A message's line meets it at its name, above its fields.
        var cx = r[0] + c[0] + c[2];
        var cy = r[1] + c[1] + (c[13] ? 0.75 * metrics.line_height : c[3] / 2);
        // Into the behaviour from what starts it; out of it to the response
        // that goes back to the caller.
        var from = c[12] ? [px, py] : [cx, cy], to = c[12] ? [cx, cy] : [px, py];
        var cls = "region-link cat-" + c[8] + (c[9] ? " start" : "") + (c[10] & 1 ? " deep" : "") + (faint ? " faint" : "") + (lit(n, c) ? " selected" : "");
        D.poly("line", rg, [from[0], from[1], to[0], to[1]], { "class": cls, "marker-end": "url(#m-region-" + c[8] + ")" }).__pick = pickOf(null, c[4], "jump");
        D.dot(rg, px, py, p / 2, "region-port cat-" + c[8] + (faint ? " faint" : "")).__pick = owners[n];
      });
      if (bussed.length) drawBus(it, n, bussed, buses++, faint, owners[n]);
    });

    // The lines to the frames on the right: one from each behaviour, past
    // the lanes of the frames, with a dot where it joins the lane of one
    // that holds what the behaviour uses, and from each lane one into its
    // frame. Its colour is that of the contracts, grey if they differ.
    function drawGroups() {
      var at = 0, joins = bs.items.map(function () { return []; });
      var portY = bs.items.map(function (it) { return r[1] + bs.inner[1] + (it[1] + it[3] / 2) / sc; });
      var one = function (list) { return list.every(function (c) { return c === list[0]; }) ? list[0] : "mixed"; };
      right[6].forEach(function (f) {
        var held = right[5].slice(at, at += f[6]);
        if (!f[7]) return;
        var cat = one(held.map(function (c) { return c[8]; }));
        var isLit = chosen ? held.indexOf(chosen) >= 0 : f[5].some(function (n) { return users[n]; });
        var cls = "region-link group cat-" + cat + (held.every(function (c) { return c[10] & 1; }) ? " deep" : "") + (anySel && !isLit ? " faint" : "") + (isLit ? " selected" : "");
        var pick = held.length === 1 ? pickOf(null, held[0][4], "jump") : f[5].length === 1 ? owners[f[5][0]] : null;
        var pts = f[7].map(function (q) { return [r[0] + q[0], r[1] + q[1]]; }), lane = pts[0][0];
        var ys = f[5].map(function (n) { return portY[n]; }).concat(pts[0][1]);
        D.poly("line", rg, [lane, Math.min.apply(null, ys), lane, Math.max.apply(null, ys)], { "class": cls }).__pick = pick;
        pts.slice(1).forEach(function (q, i) {
          var end = i === pts.length - 2;
          D.poly("line", rg, [pts[i][0], pts[i][1], q[0], q[1]], { "class": cls, "marker-end": end ? "url(#m-region-" + cat + ")" : null }).__pick = pick;
        });
        f[5].forEach(function (n) { joins[n].push([lane, cat, isLit]); });
      });
      joins.forEach(function (list, n) {
        if (!list.length) return;
        var it = bs.items[n], px = r[0] + bs.inner[0] + (it[0] + it[2]) / sc, py = portY[n];
        var cat = one(list.map(function (j) { return j[1]; }));
        var end = function (js) { return Math.max.apply(null, js.map(function (j) { return j[0]; })); };
        var own = "region-link bus stub cat-" + cat;
        var litJoins = users[n] ? list.filter(function (j) { return j[2]; }) : [];
        D.poly("line", rg, [px, py, end(list), py], { "class": own + (anySel && (chosen || !users[n]) ? " faint" : "") }).__pick = owners[n];
        if (litJoins.length) D.poly("line", rg, [px, py, end(litJoins), py], { "class": own + " selected" }).__pick = owners[n];
        list.forEach(function (j) {
          D.dot(rg, j[0], py, p / 3, "region-join cat-" + j[1] + (anySel && !(users[n] && j[2]) ? " faint" : "")).__pick = owners[n];
        });
        D.dot(rg, px, py, p / 2, "region-port bus cat-" + cat + (anySel && !users[n] ? " faint" : "")).__pick = owners[n];
      });
    }

    // The contracts that share the left port of a behaviour: a line from
    // each to a bus beside the behaviour, the bus, and one line from it into
    // the port, with their number. The `k`-th bus lies further out, apart
    // from the others.
    function drawBus(it, n, list, k, faint, own) {
      var py = r[1] + bs.inner[1] + list[0][0][1] / sc;
      var px = r[0] + bs.inner[0] + it[0] / sc;
      var bx = px - (1.5 + k) * p;
      var cats = list.map(function (e) { return e[1][8]; });
      var cat = cats.every(function (c) { return c === cats[0]; }) ? cats[0] : "mixed";
      var start = list.every(function (e) { return e[1][9]; });
      var faintness = faint ? " faint" : "";
      var state = faintness + (list.some(function (e) { return lit(n, e[1]); }) ? " selected" : "");
      var ys = [py];
      list.forEach(function (e) {
        var c = e[1];
        var cx = r[0] + c[0] + c[2];
        var cy = r[1] + c[1] + (c[13] ? 0.75 * metrics.line_height : c[3] / 2);
        ys.push(cy);
        // An arrow at the contract for a response that goes back to the
        // caller.
        var cls = "region-link cat-" + c[8] + (c[9] ? " start" : "") + (c[10] & 1 ? " deep" : "") + faintness + (lit(n, c) ? " selected" : "");
        D.poly("line", rg, c[12] ? [bx, cy, cx, cy] : [cx, cy, bx, cy], { "class": cls, "marker-end": c[12] ? "url(#m-region-" + c[8] + ")" : null }).__pick = pickOf(null, c[4], "jump");
      });
      var bcls = "region-link bus cat-" + cat + (start ? " start" : "") + state;
      D.poly("line", rg, [bx, Math.min.apply(null, ys), bx, Math.max.apply(null, ys)], { "class": bcls }).__pick = own;
      D.poly("line", rg, [bx, py, px, py], { "class": bcls, "marker-end": "url(#m-region-" + (cat === "mixed" ? cats[0] : cat) + ")" }).__pick = own;
      D.dot(rg, px, py, p / 2, "region-port bus cat-" + cat + (faint ? " faint" : "")).__pick = own;
      if (textShown) setText(D.label(rg, { x: bx + 0.4 * p, y: py - 0.4 * p, "class": "line bus-count" }), String(list.length));
    }
  }

  // A contract in a region: its shape, its name and its technology, how
  // many behaviours use it, and the structure it carries in a body below
  // its name (see drawStructureBody), which c[13] numbers, loaded once the
  // contract's text shows. px is pixels per unit of g.
  function drawContract(c, r, g, textShown, used, chosen, px, counted) {
    var x = r[0] + c[0], y = r[1] + c[1], w = c[2], h = c[3], lh = metrics.line_height, p = metrics.padding;
    var cg = el("g", { "class": "contract shape-" + c[7] + " cat-" + c[8] + (c[10] & 1 ? " deep" : "") + (used ? "" : " faint") + (chosen ? " selected" : "") }, g);
    // A click selects the contract, a double click goes to it.
    cg.__pick = pickOf(null, c[4], "jump");
    // The same shape as the contract has in an activity (see D.shape).
    var bh = h - lh, top = y, structure = c[13], head = 1.5 * lh;
    // A message or a table holds its structure in its own shape; any
    // other contract with one (an event and its class) has its shape
    // around its name and the structure in a box below it.
    var whole = !structure || c[7] === "message" || c[7] === "table";
    var sh = D.shape(c[7], x, top, w, whole ? bh : head, structure ? head : null);
    D.curve(cg, sh.d, [x, top, w, whole ? bh : head], { "class": "contract-shape" });
    if (!whole) D.rect(cg, x, top + head, w, bh - head, { "class": "contract-shape" });
    var nx = sh.name[0], ny = sh.name[1] + lh / 4;
    if (structure) {
      var st = methodStructures[structure], body = [x + p, top + head, w - 2 * p, bh - head - p];
      if (!st && textShown) loadStructure(structure);
      D.rect(cg, body[0], body[1], body[2], body[3], { "class": "struct-body" });
      if (st) drawStructureBody(cg, st, body, px);
    }
    // A call has a port on its side, as in an activity.
    if (c[7] === "call") D.dot(cg, x, top + bh / 2, p / 1.5, "contract-shape");
    if (counted && c[11].length > 1) {
      D.circle(cg, x + w, top, lh / 2.4, { "class": "contract-count" });
      if (textShown) setText(D.label(cg, { x: x + w, y: top + lh / 6, "class": "line contract-count" }), String(c[11].length));
    }
    var cols = Math.floor((w - 2 * p) / metrics.char_width);
    if (!textShown) return;
    setText(D.label(cg, { x: nx, y: ny, "class": "line contract-name" }), D.cut(c[5], cols));
    // Its letters are smaller than those of the name and may take the whole
    // width. Where the line is still too long, the technology is cut, not
    // how sure the effect is or that it is deeper.
    var said = function (technology) { return [certainty(c[10]), technology, c[10] & 1 ? "deeper" : null].filter(has).join(" · "); };
    var room = Math.floor(w / metrics.char_width / 0.85), tech = said(c[6]);
    if (tech.length > room && has(c[6])) tech = said(D.cut(c[6], Math.max(2, c[6].length + room - tech.length)));
    if (tech) setText(D.label(cg, { x: x + w / 2, y: top + bh + lh * 0.8, "class": "line contract-tech" }), D.cut(tech, room));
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
    if (f) {
      var fy = wy + f[1] * s;
      if (fy > view.y + view.h || fy + f[3] * s < view.y) return;
      D.rect(bg, r[0] + f[0], r[1] + f[1], f[2], f[3], { rx: metrics.padding, "class": "behaviours-frame" });
      if (LOD.text(scaleOf(s).font) === "text") setText(D.label(bg, { x: r[0] + f[0] + f[4][0], y: r[1] + f[1] + f[4][1], "class": "line behaviours" }), f[4][3]);
    }
    var sc = bs.inner[2], is = s / sc;
    var ox = wx + bs.inner[0] * s, oy = wy + bs.inner[1] * s;
    var isc = scaleOf(is);
    var ig = sc === 1 ? bg : null;
    var lx = sc === 1 ? r[0] + bs.inner[0] : 0, ly = sc === 1 ? r[1] + bs.inner[1] : 0;
    var outline = [];
    var textShown = LOD.text(isc.font) === "text";
    var p = metrics.padding, lh = metrics.line_height;
    bs.items.forEach(function (it, n) {
      var X = ox + it[0] * is, Y = oy + it[1] * is, W = it[2] * is, H = it[3] * is;
      var form = LOD.boxForm(W * cam.k, H * cam.k);
      if (form === "none") return;
      var line = it[4], member = line[6];
      if (has(member) && !positions["e:" + member]) positions["e:" + member] = { x: X, y: Y, w: W, h: H };
      if (!D.visible(X, Y, W, H, view)) return;
      if (!ig) ig = el("g", { transform: "translate(" + (r[0] + bs.inner[0]) + "," + (r[1] + bs.inner[1]) + ") scale(" + (1 / sc) + ")" }, bg);
      var isSel = has(member) && selected && selected.member === member;
      if (form === "outline" && !isSel) { outline.push([lx + it[0], ly + it[1], it[2], it[3]]); return; }
      var bx = lx + it[0], by = ly + it[1];
      var ng = el("g", { "class": "behaviour kind-" + it[5] }, ig, "b" + n);
      // A click anywhere in the box picks its method.
      ng.__pick = has(member) ? { node: null, element: member, go: null, box: b, path: path } : null;
      D.rect(ng, bx, by, it[2], it[3], { rx: p, "class": "behaviour-frame" + (isSel ? " selected" : "") });
      if (textShown) {
        var t = D.label(ng, { x: bx + line[0], y: by + line[1], "class": "line behaviour" + (isSel ? " selected" : ""), "data-element": has(member) ? member : null });
        setText(t, line[3]);
        if (line[5]) setText(el("title", {}, t), line[5]);
        t.__line = { member: member, box: b, path: path };
        // A long name goes on in more lines (it[6]).
        it[6].forEach(function (more) {
          var mt = D.label(ng, { x: bx + more[0], y: by + more[1], "class": "line behaviour" + (isSel ? " selected" : ""), "data-element": has(member) ? member : null });
          setText(mt, more[3]);
          if (more[5]) setText(el("title", {}, mt), more[5]);
          mt.__line = { member: member, box: b, path: path };
        });
      }
      // The flow goes below the name, which all boxes of a bean have room
      // for as many lines of as the longest needs.
      var top = p + nameLines(bs) * lh + p / 2;
      var area = [bx + p, by + top, it[2] - 2 * p, it[3] - top - p];
      if (!LOD.area(area[2], isc.px) || !has(member)) return;
      var at = { x: ox - lx * is, y: oy - ly * is };
      // The dot that switches this box between activity and sequence.
      if (b.flows && textShown) {
        var dot = D.circle(ng, bx + it[2] - p - lh / 3, by + p + lh / 2, lh / 3, { "class": "flow-switch" + (showsActivity(b, member) ? " activity" : "") });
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
      drawFlow(model, ng, area, is, at, view, b.h + ":" + member + "/q", member);
    });
    if (outline.length) D.rects(ig, outline, { "class": "behaviour-frame" });
  }

  // ---- The activity of a method of a class ----

  // A class that no bean represents names the file of the activities of
  // its methods (cf, see SdmapWebmap.Uml). The panel of a method with one
  // opens it (see activitySection): it is drawn right of the class's box,
  // in the box's units, over what lies there, and like any activity it
  // opens deeper as one zooms in. One is open at a time: { h: the box,
  // member: the method's number }, or null.
  var opened = null;
  // Where the open activity was drawn last, in world units, and whether
  // the camera is still to show it once it is drawn.
  var openedRect = null;
  var openedFit = false;

  function drawOpened(b, wx, wy, s, view) {
    var found = activityIn(b.cf, String(opened.member));
    if (!found) return;
    var lay = found.layout;
    var X = wx + (b.rect[2] + 2 * metrics.padding) * s, Y = wy;
    openedRect = { x: X, y: Y, w: lay.w * s, h: lay.h * s };
    if (openedFit) { openedFit = false; setTimeout(function () { fitOpened(b); }, 0); }
    if (!D.visible(X, Y, lay.w * s, lay.h * s, view)) return;
    var g = el("g", { transform: "translate(" + X + "," + Y + ") scale(" + s + ")", "class": "opened-activity" }, viewport, "opened");
    drawActivity(found, g, [0, 0, lay.w, lay.h], s, { x: X, y: Y }, view, nameFor(opened.member), [], b.h + ":" + opened.member);
  }

  // The panel's part for a method of a class whose activity the page has:
  // a button that opens or closes it.
  function activitySection() {
    var b = selected && has(selected.member) ? boxOf(selected.h) : null;
    if (!b || !b.cf) return "";
    if (!activities[b.cf]) { loadActivities(b.cf); return ""; }
    if (!activities[b.cf][String(selected.member)]) return "";
    var shown = opened && opened.h === b.h && opened.member === selected.member;
    return '<h3>Activity</h3><button type="button" class="activity-toggle">' + (shown ? "Hide activity" : "Show activity") + "</button>";
  }

  // What the sequence of the selected method leaves out: that in its box, or
  // that inside a ref to a method of a class that is no bean.
  function sequenceNote(e) {
    var n = selected.member, b = has(n) ? boxOf(selected.h) : null, own = e["class"];
    if (!b || !e.calls) return "";
    var drawn = b.behaviours && b.behaviours.items.some(function (it) { return it[4][6] === n; });
    if (drawn ? showsActivity(b, n) : flowMode === "activity") return "";
    var left = (drawn ? behaviourFlow(b, n) : flowModel([[n, own, own]], own, {}, true)).left;
    if (!left) return "";
    return '<p class="hint">The sequence leaves out ' + left.toLocaleString("en") +
      (left === 1 ? " call of a class that is no bean and leads" : " calls of classes that are no beans and lead") +
      " to no bean, data, request or message.</p>";
  }

  // Opens the activity of the selected method, as an address asks.
  function openSelected() {
    var b = selected && has(selected.member) ? boxOf(selected.h) : null;
    if (b && b.cf) { opened = { h: b.h, member: selected.member }; openedFit = true; renderPanel(); }
  }

  // The box and the open activity beside it, both in view.
  function fitOpened(b) {
    var at = positions[b.h];
    if (!at || !openedRect) return;
    var x2 = openedRect.x + openedRect.w, y2 = Math.max(at.y + at.h, openedRect.y + openedRect.h);
    animate(fitRect(at.x, at.y, x2 - at.x, y2 - at.y, 24));
  }

  function toggleActivity() {
    var b = selected && boxOf(selected.h);
    if (!b) return;
    if (opened && opened.h === b.h && opened.member === selected.member) {
      opened = null;
      openedRect = null;
      openedFit = false;
      draw();
      renderPanel();
      return;
    }
    opened = { h: b.h, member: selected.member };
    openedRect = null;
    openedFit = true;
    draw();
    renderPanel();
  }

  // ---- Activities ----

  // A behaviour box shows the activity of its method, from the bean's file f/<box>.js (see
  // SdmapWebmap.Activity), or its sequence diagram (see above). Activities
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
    // A class that is no bean has a file of its own ("c-…", in c/).
    var own = crossFile(h);
    var script = mapScript(crossMap(h), own.slice(0, 2) === "c-" ? "c/" + own.slice(2) : "f/" + own);
    var finish = function () {
      script.remove();
      delete activityLoading[h];
      dirty = true;
      refresh();
      // The panel of a method of that class offers its activity now.
      var b = selected && has(selected.member) ? boxOf(selected.h) : null;
      if (b && b.cf === h) renderPanel();
    };
    script.onload = function () { whenLaidOut(h, finish); };
    script.onerror = function () { activityFailed[h] = true; finish(); };
    document.head.appendChild(script);
  }

  // Puts the lists of a file where its activities name them, `{"s": n}`, the
  // same one in every place: nothing may change it for one node alone.
  function withLists(d, lists) {
    function fill(of) {
      Object.keys(of).forEach(function (k) {
        var x = of[k];
        if (!x || typeof x !== "object") return;
        if (x.s !== undefined) of[k] = lists[x.s]; else fill(x);
      });
    }
    fill(lists);
    fill(d);
  }

  function receivedActivities(h, d) {
    if (!activityLoading[h]) return;
    markCross(h, d);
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
  // while the file loads (or if it has none); `bare` without what intercepts the
  // whole method, which stands at the call that opens it.
  function activityIn(h, m, bare) {
    var all = activities[h];
    if (!all) { loadActivities(h); return null; }
    activityUsed[h] = frame;
    var a = all[m];
    if (!a) return null;
    var key = h + ":" + m, place = key;
    bare = bare && a.aspects && (a.aspects.also || itemNodes(a.aspects.own).length) ? true : undefined;
    if (bare) place += "/bare";
    if (!activityLayouts[place]) {
      if (activityLayoutCount >= ACTIVITY_LAYOUTS) { activityLayouts = {}; activityLayoutCount = 0; }
      var was = inOther;
      inOther = crossMap(h);
      activityLayouts[place] = activityLayout(bare ? withoutOwn(a) : a);
      inOther = was;
      activityLayoutCount++;
    }
    return { activity: a, layout: activityLayouts[place], h: h, m: m, key: key, bare: bare };
  }

  // An activity without what intercepts the whole method: its steps have no
  // place in the layout.
  function withoutOwn(a) {
    var b = {};
    Object.keys(a).forEach(function (k) { b[k] = a[k]; });
    b.aspects = { own: [null], nodes: a.aspects.nodes, left: itemNodes(a.aspects.own) };
    return b;
  }

  // A text cut to `cols` columns, with an ellipsis.
  // ---- Where the map ends ----

  // A call of code of the application that opens nothing and is no
  // boundary says why the map ends there: as the fourth field of a step or
  // the third of a lambda's extra. It is drawn hatched, with
  // "⊣" and the reason in a line of its own; libraries and the JDK, where
  // the map ends as expected, say nothing.
  var END_TEXT = {
    "unresolved": "⊣ not in the map",
    "no code": "⊣ no code in the map",
    "not opened": "⊣ not followed",
    "reflection": "⊣ target unknown"
  };
  var END_DETAIL = {
    "unresolved": "The map does not hold the called method, for example because a library type declares it, so it cannot follow the call.",
    "no code": "The called method has no code in the map (it is abstract or native), so there is nothing to follow.",
    "not opened": "The map holds the code of the called method, but has no activity for it here.",
    "reflection": "The call runs a method that the program chooses at run time (reflection), so the map cannot tell which one."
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
    // What intercepts a call without a step of its own, or what a step of
    // cross-cutting behaviour says of when it runs.
    if (nd[7]) wrapLines(nd[7], ACTIVITY_COLS).forEach(function (text) { rows.push({ text: text, cls: " act-also", list: nd[7].indexOf("\n") >= 0 }); });
    return rows;
  }

  // What a return node says beside its end: the value it returns, if the
  // map knows it, else nothing.
  function returnLabel(nd) { return has(nd[2]) ? "return " + nd[2] : ""; }

  function nodeLines(nd) { return nodeRows(nd).map(function (r) { return r.text; }); }

  // At most this many names of what a node calls and reaches stand in it,
  // then "+ n more"; the panel has all of them (see namesNote).
  var MAX_NAMES = 8;
  function someNames(names) {
    var more = names.length - MAX_NAMES;
    return names.slice(0, MAX_NAMES).join(", ") + (more > 0 ? ", + " + more + " more" : "");
  }

  function nodeText(nd) {
    switch (nd[0]) {
      case "create": case "object": case "step": return [nd[2] || ""];
      case "action": return [nd[2] || ""];
      case "lambda": return [nd[2] ? "λ: " + nd[2] : "λ"];
      case "pipeline": case "loop": case "creation": return [nd[2] || ""];
      case "throw": return [nd[2] || "throw"];
      case "receive": case "send": return [nd[0]];
      case "update": return ["update " + (nd[2] || "")];
      case "internal":
        var lines = ["internal: " + (nd[6][0].length ? someNames(nd[6][0]) : "…")];
        if (nd[6][1].length) lines.push("reaches " + someNames(nd[6][1]));
        return lines;
      case "prepare":
        var plines = [nd[2] || ""];
        if (nd[6][0].length) plines.push("also " + someNames(nd[6][0]));
        if (nd[6][1].length) plines.push("reaches " + someNames(nd[6][1]));
        return plines;
      default: return [];
    }
  }

  // ---- Effects outside the application ----

  // What a call reads from outside the application (a table it reads)
  // stands left of its node as an input, what it gives to the outside (a
  // table it writes, a message, a request) right of it as a result, each
  // drawn in the shape of its kind: `[name, technology, shape, direction,
  // deep]`. A direct effect is the call's own; a deep one (deep & 1) that of
  // something it calls, further in, drawn lighter; one that is only possible
  // (deep & 2) says so. At most
  // EFFECTS_PER_SIDE on each side, then "+ n more".
  var EFFECTS_PER_SIDE = 4;

  // Two lists of effects (see effectSides) as one, each effect once.
  function bothEffects(a, b) {
    var all = a.concat(b || []).filter(Array.isArray), seen = {}, size = 0;
    [a, b || []].forEach(function (l) { l.forEach(function (e) { if (!Array.isArray(e)) size = Math.max(size, e); }); });
    all = all.filter(function (e) { var k = [e[0], e[1], e[2], e[3], e[6]].join("\n"); return !seen[k] && (seen[k] = true); });
    return size > all.length ? all.concat([size]) : all;
  }

  // The effects of a node (as JSON, see effectSides).
  function effectsOf(nd) {
    var x = nd[6];
    if (nd[0] === "action" || nd[0] === "lambda") return x && x[1];
    if (nd[0] === "pipeline") return x && x[2];
    if (nd[0] === "internal" || nd[0] === "prepare") return x && x[3];
    return null;
  }

  // All effects of a step from the file of lists `f`, by the key of its list:
  // each list is the difference to another one, [its place, what it has
  // besides, what it does not have] (see SdmapWebmap.Activity.EffectSets).
  function effectsIn(f, key) {
    return effectsOfSet(f, f.keys.indexOf(key));
  }

  function effectsOfSet(f, at) {
    var out = {}, found = [];
    while (has(at) && at >= 0) {
      f.sets[at][1].forEach(function (i) { if (!out[i]) { out[i] = true; found.push(i); } });
      f.sets[at][2].forEach(function (i) { out[i] = true; });
      at = f.sets[at][0];
    }
    return found.sort(function (a, b) { return a - b; }).map(function (i) { return f.effects[i]; });
  }

  // Effects as JSON (each; or the first ones, the number of all and the key
  // of the list of all, see effectsIn) to their sides: what is taken in (ins)
  // and given out (outs), at most EFFECTS_PER_SIDE each, then "+ n more" on
  // the right; the panel has all of them (see namesNote).
  function effectSides(list, ins, outs) {
    if (!list || !list.length) return;
    var nIn = 0, nOut = 0, total = 0, items = 0;
    list.forEach(function (e) {
      if (typeof e === "number") { total = e; return; }
      if (typeof e === "string") return;
      items++;
      var t = { effect: e };
      if (e[3] === "in") { if (nIn < EFFECTS_PER_SIDE) { ins.push(t); nIn++; } }
      else if (nOut < EFFECTS_PER_SIDE) { outs.push(t); nOut++; }
    });
    var shown = nIn + nOut;
    if (Math.max(total, items) > shown) outs.push({ more: Math.max(total, items) - shown, effects: list });
  }

  // What stands left (ins) and right (outs) of a node: its object nodes,
  // then its effects.
  function sides(nd) {
    var ins = nd[4].slice(), outs = nd[5].slice();
    effectSides(effectsOf(nd), ins, outs);
    return { ins: ins, outs: outs };
  }

  // Whether an effect is only possible, or happens on some ways through the code
  // only: null for one that always happens (n: e[4], c[10]).
  function certainty(n) { return n & 2 ? "possible" : n & 4 ? "conditional" : null; }

  // Whether an effect happens in another thread, for which the code does not wait.
  function inThread(n) { return n & 16 ? "asynchronous" : null; }

  // Whether an effect always happens and when, its technology, how many tables it
  // joins, whether it is deeper in the flow and whether a method of the map
  // receives it: "possible · sql · +16 joins · deeper", "kafka · goes on".
  function effectTech(e) {
    var joins = e[7] ? "+" + e[7] + (e[7] === 1 ? " join" : " joins") : null;
    return [certainty(e[4]), inThread(e[4]), e[1], joins, e[4] & 1 ? "deeper" : null, e[4] & 8 ? "goes on" : null].filter(function (t) { return t; }).join(" · ");
  }

  // The size of what stands beside a node. A message, table or call whose
  // structure the map knows has a body for it below its name (see
  // bodyHeight).
  function sideSize(t) {
    if (typeof t === "string") return objectSize(t);
    if (t.more) return objectSize("+ " + t.more + " more");
    var cw = metrics.char_width, lh = metrics.line_height;
    var cols = Math.max(Math.min(OBJECT_COLS, t.effect[0].length), Math.ceil(effectTech(t.effect).length * 0.8));
    var w = (cols + 4) * cw;
    return [w, 2.9 * lh + effectBody(t.effect, w)];
  }

  // ---- Data structures ----

  // The data structure that a message carries, or that a method takes and
  // gives (SdmapUml.Structure), is one flat class diagram, laid out when
  // its files have arrived (uml-structure.js):
  // every class of the map it reaches once, all at one size, with
  // associations (role and multiplicity at the target; one line without
  // arrow heads for one that runs both ways), generalizations and dashed
  // back edges for other cycles, each routed around the boxes. It is
  // drawn at its place, small, and becomes readable by zooming in, like
  // the inner diagram of a box: a badge with how many classes it has until
  // it is wide enough on screen, then its classes by name (as large as
  // their boxes allow), then with their members, the labels of its lines
  // and the maps lines of a data model. Text too small to read is a grey
  // bar, and smaller still nothing.
  //
  // Wherever a structure stands, it is drawn the same way, in the body of
  // its shape (see drawStructureBody): a message's in its envelope and a
  // table's data model in its cylinder, below their names, in an
  // activity, whose file names them (by the key of the data type, or the
  // table); a table's data model also in place of its columns in its box;
  // a method's under each message to that method in a sequence, in a frame
  // "Data structure of …", which the method's element names by its number
  // ("structure"), loaded once the frame could be seen. A shape keeps its
  // width for its structure, and its body grows with the structure's
  // proportions to at most STRUCT_ROWS lines high.
  var STRUCT_ROWS = 9;
  var STRUCT_FILL = 0.9;
  var STRUCT_MAX = 0.5;
  var STRUCT_BADGE = 0.75;
  var STRUCT_PAD = 20;
  var STRUCT_TITLE = 40;
  var STRUCT_LABEL = 0.62;
  var STRUCT_NEAREST = 60;
  var STRUCT_SWITCH = 14;
  var structures = {};
  var methodStructures = {};
  var structureLoading = {};
  var structureFailed = {};

  // The files whose structures are being laid out (uml-structure.js), each
  // with what to do once it has arrived, if its script is through.
  var layingOut = {};

  // The structures with these numbers, laid out, with their nearest classes or
  // with `all`; null for one that could not be loaded.
  function layOut(h, numbers, done, all, m) {
    if (!numbers.length) { done([]); return; }
    layingOut[h] = function () {};
    wholeStructures(numbers, all ? 0 : STRUCT_NEAREST, function (list) {
      window.SDMAP_STRUCTURES.lay(list.filter(Boolean), function (laid) {
        var arrived = layingOut[h];
        delete layingOut[h];
        done(list.map(function (d, i) {
          var s = d && laid.shift();
          if (s) { s.number = numbers[i]; s.map = m || null; s.sides = d.sides; }
          if (s && (s.hidden || all)) s.size[1] += switchRoom(s);
          return s;
        }));
        arrived();
      });
    }, m);
  }

  // The files of structures (s/<n>.js) and of the classes in them (k/<n>.js),
  // with room for STRUCT_FILE numbers each (see SdmapWebmap.Numbers): what they
  // brought, or null for one that failed, and who waits for one. `refs` and
  // `used` have a file each.
  var STRUCT_FILE = 4096;
  var written = { s: {}, k: {} };
  var writtenWaiting = {};

  // What the files of one kind have for these numbers, null where it failed.
  function loadWritten(kind, numbers, done, m) {
    var got = writtenOf(m)[kind], files = {};
    numbers.forEach(function (n) { files[Math.floor(n / STRUCT_FILE)] = true; });
    files = Object.keys(files).filter(function (f) { return got[f] === undefined; });
    var left = files.length;
    var finish = function () {
      done(numbers.map(function (n) {
        var items = got[Math.floor(n / STRUCT_FILE)];
        return items ? items[n] : null;
      }));
    };
    if (!left) { finish(); return; }
    files.forEach(function (f) {
      loadFile(got, f, kind + "/" + f, function () { if (!--left) finish(); }, m);
    });
  }

  // What the file `name` has brought as `got[key]`, or null if it failed.
  function loadFile(got, key, name, done, m) {
    if (got[key] !== undefined) { done(got[key]); return; }
    var waitKey = (m ? m + "|" : "") + name;
    if (writtenWaiting[waitKey]) { writtenWaiting[waitKey].push(done); return; }
    writtenWaiting[waitKey] = [done];
    var script = mapScript(m, name);
    script.onload = script.onerror = function () {
      script.remove();
      if (!got[key]) got[key] = null;
      var waiting = writtenWaiting[waitKey];
      delete writtenWaiting[waitKey];
      waiting.forEach(function (w) { w(got[key]); });
    };
    document.head.appendChild(script);
  }

  // The diagrams with these numbers with the numbers of their classes; only a
  // data model names them itself.
  function loadStructures(numbers, done, m) {
    loadWritten("s", numbers, function (items) {
      if (items.every(function (item) { return !item || item[3]; })) { done(items); return; }
      loadFile(writtenOf(m), "refs", "refs", function (refs) {
        done(items.map(function (item) {
          if (!item || item[3]) return item;
          return refs && window.SDMAP_STRUCTURES.found(item, refs.list, refs.max);
        }));
      }, m);
    }, m);
  }

  function wholeStructures(numbers, most, done, m) {
    loadStructures(numbers, function (items) {
      var used = {};
      items.forEach(function (item) {
        if (item) item[2].forEach(function (b) { if (typeof b === "number") used[b] = true; });
      });
      used = Object.keys(used).map(Number);
      loadWritten("k", used, function (boxes) {
        var classes = {};
        used.forEach(function (n, i) { classes[n] = boxes[i]; });
        done(items.map(function (item) {
          var there = item && item[2].every(function (b) { return typeof b !== "number" || classes[b]; });
          return there ? window.SDMAP_STRUCTURES.whole(item, classes, most) : null;
        }));
      }, m);
    }, m);
  }

  // `arrived` now, or once the structures of the file are laid out.
  function whenLaidOut(h, arrived) {
    if (layingOut[h]) layingOut[h] = arrived; else arrived();
  }

  function loadStructure(n) {
    if (methodStructures[n] || structureLoading[n] || structureFailed[n]) return;
    structureLoading[n] = true;
    layOut("s" + n, [n], function (laid) {
      if (laid[0]) methodStructures[n] = laid[0]; else structureFailed[n] = true;
      delete structureLoading[n];
      dirty = true;
      refresh();
      if (paramNote && selected) renderPanel();
    });
  }

  // A structure opens with its STRUCT_NEAREST nearest classes, and a data
  // model with its nearest tables (SDMAP_STRUCTURES.TABLES), which are laid
  // out fast. A click on the line below them lays out all of them, once, and
  // switches between the two. The shapes round it keep their size.
  function shownStructure(s) { return s.open ? s.all : s; }

  function switchStructure(s) {
    var key = (s.map ? s.map + "|" : "") + "all" + s.number;
    if (s.all) { s.open = !s.open; dirty = true; refresh(); return; }
    if (structureLoading[key]) return;
    structureLoading[key] = true;
    layOut(key, [s.number], function (laid) {
      delete structureLoading[key];
      if (!laid[0]) return;
      s.all = laid[0];
      s.all.nearest = s;
      switchStructure(s);
    }, true, s.map);
  }

  // The height below a structure for the line that switches it.
  function switchRoom(s) { return s.size[0] / 20; }

  // How many tables (or kinds of nodes and relationships of a graph) and
  // classes `s` has, or has more of (`more`), each only if there are any.
  function structureCounts(s, tables, classes, more) {
    var graph = s.sides && s.sides[1] ? "graph type" : "table";
    return [[tables, graph, graph + "s"], [classes, "class", "classes"]]
      .filter(function (c) { return c[0]; })
      .map(function (c) { return c[0] + more + (c[0] === 1 ? c[1] : c[2]); });
  }

  // That line below the structure `s` as it is shown, STRUCT_SWITCH pixels
  // large where there is room, and how many are in neither diagram:
  // only the largest leave any out.
  function drawStructureSwitch(g, s, px) {
    var room = switchRoom(s), fs = Math.min(room / 2, Math.max(metrics.font_size, STRUCT_SWITCH / px));
    if (LOD.text(fs * px) !== "text") return;
    var y = s.size[1] - room / 2 + 0.35 * fs;
    var tables = (s.nearest || s).tables, classes = (s.nearest || s).hidden - (tables || 0);
    var what = s.nearest ? structureCounts(s, tables && window.SDMAP_STRUCTURES.TABLES, classes && STRUCT_NEAREST, " ") : structureCounts(s, tables, classes, " more ");
    var text = (s.nearest ? "Show only the nearest " : "Show ") + what.join(" and ");
    var w = (text.length + 2) * metrics.char_width * fs / metrics.font_size;
    var sg = el("g", { "class": "struct-switch" }, g);
    sg.__structure = s.nearest || s;
    D.rect(sg, 0, y - 1.15 * fs, w, 1.6 * fs, {});
    structLine(sg, w / 2, y, [[text, ""]], fs, "struct-switch", px, "middle");
    if (s.more) structLine(g, w + fs, y, [["at least " + s.more + " more are left out", ""]], fs, "struct-more", px);
  }

  // The structure an effect names, or null.
  function structureOf(e) {
    if (!e || !(e[2] === "message" || e[2] === "table" || e[2] === "call")) return null;
    return (typeof e[5] === "number" ? methodStructures : structures)[e[5]] || null;
  }

  // The height of the body of an effect `w` units wide, for its structure. One
  // beside a step of a flow has a number for it, loaded once it is drawn, and
  // the same height before and after.
  function effectBody(e, w) {
    return typeof e[5] === "number" ? 2 * metrics.line_height + metrics.padding : bodyHeight(structureOf(e), w);
  }

  // The height of the body below the name of a shape `w` units wide that
  // holds the structure `s`: the structure's own proportions, but at
  // least one and at most STRUCT_ROWS lines, with a padding below; 0
  // without a structure.
  function bodyHeight(s, w) {
    if (!s) return 0;
    var lh = metrics.line_height, p = metrics.padding;
    return Math.max(lh, Math.min((w - 2 * p) * s.size[1] / s.size[0], STRUCT_ROWS * lh)) + p;
  }

  // How the structure `s` fits into the body r ([x, y, w, h]) of its
  // shape at px pixels per unit: into STRUCT_FILL of its width, centred,
  // its text at most STRUCT_MAX of the text around it, so that it reads
  // only once one zooms in past its shape's own text (k units per unit of
  // the structure, its top left at x, y), and how it shows there (see
  // LOD.structure).
  function structureFit(s, r, px) {
    var k = Math.min(STRUCT_FILL * r[2] / s.size[0], r[3] / s.size[1], STRUCT_MAX);
    return {
      k: k, x: r[0] + (r[2] - s.size[0] * k) / 2, y: r[1] + (r[3] - s.size[1] * k) / 2,
      shows: LOD.structure(s.size[0] * k * px)
    };
  }

  // The structure `s` in the body r of its shape, px pixels per unit of g
  // (see structureFit): a badge with how many tables and classes it has, or
  // itself.
  function drawStructureBody(g, s, r, px) {
    s = shownStructure(s);
    var f = metrics.font_size, fit = structureFit(s, r, px), k = fit.k, x = fit.x, y = fit.y, shows = fit.shows;
    if (shows === "badge") {
      var n = s.boxes.length + s.hidden + s.more, tables = s.sides ? s.sides[0] + s.tables : 0;
      var text = "◇ " + (s.more ? "over " : "") + structureCounts(s, tables, n - tables, " ").join(", ");
      var fs = Math.min(STRUCT_BADGE * f, r[2] * f / ((text.length + 1) * metrics.char_width));
      structLine(g, r[0] + r[2] / 2, r[1] + (r[3] + 0.7 * fs) / 2, [[text, ""]], fs, "struct-badge", px, "middle");
    } else {
      drawStructure(g, s, x, y, k, px);
    }
  }

  // A line of a structure at font size fs (in its units), made of parts
  // ([text, class] each), or a grey bar where it is too small to read at
  // px pixels per unit, or nothing.
  function structLine(g, x, y, parts, fs, cls, px, anchor) {
    var text = parts.map(function (q) { return q[0]; }).join("");
    if (!text) return null;
    var w = text.length * metrics.char_width * fs / metrics.font_size;
    var left = anchor === "middle" ? x - w / 2 : x;
    var shows = LOD.text(fs * px);
    if (shows === "text") {
      var attrs = { x: x, y: y, "font-size": fs, "class": cls };
      if (anchor) attrs["text-anchor"] = anchor;
      var t = D.label(g, attrs);
      if (parts.length === 1) setText(t, text);
      else {
        // A text the last redraw made may be reused: its own text goes
        // before its parts are made.
        setText(t, "");
        parts.forEach(function (q) { if (q[0]) setText(el("tspan", { "class": q[1] }, t), q[0]); });
      }
      return t;
    } else if (shows === "bars") {
      D.bars(g, [[left, y, w]], fs, "struct-bar");
    }
    return null;
  }

  // ---- Chains of a data model ----
  //
  // In a table's data model, a column, the field that maps to it and the
  // properties derived from that field stand for the same data (the
  // structure's `chains`, see SdmapUml.DataModel). A click on one of them
  // highlights all of them, until the next click elsewhere. A property
  // computed from several fields is in the chain of each, and a click on
  // it highlights them all.

  // The chains picked last: { s: the structure, chains: their indices }.
  var chainSel = null;

  // The indices of the chains that member i of box b of structure s is in.
  function chainsOf(s, b, i) {
    if (!s.chains) return [];
    if (!s.__chains) {
      s.__chains = {};
      s.chains.forEach(function (c, n) {
        c.forEach(function (p) { (s.__chains[p[0] + ":" + p[1]] = s.__chains[p[0] + ":" + p[1]] || []).push(n); });
      });
    }
    return s.__chains[b + ":" + i] || [];
  }

  // Whether member i of box b of structure s is in a chain picked last.
  function chained(s, b, i) {
    return !!chainSel && chainSel.s === s && chainsOf(s, b, i).some(function (n) { return chainSel.chains.indexOf(n) >= 0; });
  }

  // The rect round an edge of a structure, its arrow head and its label.
  function edgeRoom(e, f) {
    if (!e.room) {
      var xs = e[1].filter(function (v, i) { return i % 2 === 0; }), ys = e[1].filter(function (v, i) { return i % 2 === 1; });
      if (e[2]) { xs.push(e[2][1], e[2][1] + e[2][0].length * STRUCT_LABEL * f); ys.push(e[2][2] - f, e[2][2]); }
      var x = Math.min.apply(null, xs) - f, y = Math.min.apply(null, ys) - f;
      e.room = [x, y, Math.max.apply(null, xs) + f - x, Math.max.apply(null, ys) + f - y];
    }
    return e.room;
  }

  // A laid out structure, its top left at (x, y) of g, k units of g per
  // unit of the structure, px pixels per unit of g.
  function drawStructure(g, s, x, y, k, px) {
    var q = k * px, f = metrics.font_size, lh = metrics.line_height;
    if (s.size[0] * q < T.structure.min || flowNodes >= FLOW_MAX_NODES) return;
    var sg = el("g", { transform: "translate(" + x + "," + y + ") scale(" + k + ")", "class": "struct" }, g);
    var membersRead = LOD.text(f * q) === "text";
    // Only what meets the drawn area, as every redraw draws its own.
    var area = D.area(sg);
    var meets = function (x, y, w, h) { return !area || D.visible(x, y, w, h, area); };
    s.edges.forEach(function (e) {
      // The maps lines between entities and tables only once members
      // read: before, they join boxes that show only their names.
      if (e[0] === "maps" && !membersRead) return;
      var room = edgeRoom(e, f);
      if (!meets(room[0], room[1], room[2], room[3])) return;
      flowNodes++;
      D.line(sg, e[1], "struct-edge " + e[0], { end: e[0] === "generalization" ? "m-triangle" : e[0] === "both" ? null : "m-arrow" });
      if (e[2] && membersRead) structLine(sg, e[2][1], e[2][2], [[e[2][0], ""]], STRUCT_LABEL * f, "struct-label " + e[0], q);
    });
    s.boxes.forEach(function (b, bi) {
      var bx = b[0], by = b[1], bw = b[2], bh = b[3], head = 2.4 * f;
      if (flowNodes >= FLOW_MAX_NODES || !meets(bx, by, bw, bh)) return;
      flowNodes += 3;
      // A class of the map is picked as itself (see "Data flow").
      var pick = has(b[9]) ? pickOf("data:" + b[9], b[9], "jump") : null;
      var bg = el("g", { "class": "struct-class" }, sg);
      bg.__pick = pick;
      D.rect(bg, bx, by, bw, bh, { rx: 0.2 * f, "class": "struct-box kind-" + (b[4] || "class") + (b[7] ? " root" : "") + mark(pick) });
      // Members too small to read: the name alone, as large as fits.
      if (!membersRead) {
        var nf = Math.min(0.3 * bh, 1.5 * bw / Math.max(b[5].length, 1), 4 * f);
        structLine(bg, bx + bw / 2, by + bh / 2 + 0.35 * nf, [[b[5], ""]], nf, "struct-name", q, "middle");
        return;
      }
      D.rect(bg, bx, by, bw, head, { "class": "struct-head kind-" + (b[4] || "class") });
      D.poly("line", bg, [bx, by + head, bx + bw, by + head], { "class": "struct-sep" });
      if (b[4]) structLine(bg, bx + bw / 2, by + 0.95 * f, [["«" + b[4] + "»", ""]], 0.7 * f, "struct-stereotype", q, "middle");
      structLine(bg, bx + bw / 2, by + 2.0 * f, [[b[5], ""]], 0.95 * f, "struct-name", q, "middle");
      b[6].forEach(function (m, i) {
        var at = m.indexOf(": "), ref = b[8].indexOf(i) >= 0;
        var parts = at < 0 ? [[m, "struct-member-name"]] : [[m.slice(0, at + 2), "struct-member-name"], [m.slice(at + 2), ref ? "struct-type ref" : "struct-type"]];
        var on = chained(s, bi, i), top = by + head + lh * i;
        if (!meets(bx, top, bw, lh)) return;
        if (on) D.rect(bg, bx + 1, top + 2, bw - 2, lh, { "class": "struct-chain" });
        var t = structLine(bg, bx + 0.5 * f, top + lh - 7, parts, f, "struct-member" + (on ? " chained" : ""), q);
        if (t && chainsOf(s, bi, i).length) t.__member = { s: s, box: bi, member: i };
      });
    });
    if (s.hidden || s.nearest) drawStructureSwitch(sg, s, q);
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
    if (!e || !e.structure || area[2] * px < T.structure.frame || area[3] * px < T.structure.min) return;
    var s = methodStructures[e.structure];
    if (!s) { loadStructure(e.structure); return; }
    s = shownStructure(s);
    var fw = s.size[0] + 2 * STRUCT_PAD, fh = s.size[1] + STRUCT_TITLE + STRUCT_PAD;
    var k = Math.min(area[2] / fw, area[3] / fh);
    var X = place.x + area[0] * place.k, Y = place.y + area[1] * place.k;
    var g = el("g", { transform: "translate(" + (X - cam.x) * cam.k + "," + (Y - cam.y) * cam.k + ") scale(" + px + ")", "class": "struct-place" }, deep, key);
    g.__pick = pickOf(null, n, null);
    flowNodes += 2;
    D.rect(g, 0, 0, fw * k, fh * k, { rx: 6 * k, "class": "struct-frame" });
    structLine(g, STRUCT_PAD * k, 26 * k, [["Data structure of " + s.title, ""]], 18 * k, "struct-title", px);
    drawStructureBody(g, s, [0, STRUCT_TITLE * k, fw * k, s.size[1] * k], px);
  }

  // ---- Data flow ----
  //
  // A data element (a dataset, channel, operation or message) is picked
  // as a whole where an activity draws it, and a class where a structure
  // shows it. The panel then shows who produces it and who consumes it,
  // each from the entries they are reached from, and the structures a
  // class is used in, from a file of the element's own (uml/e/<n>.js,
  // see SdmapWebmap.Lineage), loaded when it is selected. The file also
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
    var html = lifecycleLists(f) + flowList(t[0], f, f.produced, "produced") + flowList(t[1], f, f.consumed, "consumed");
    html += usedIn(n, f);
    if (f.limit) html += '<p class="hint">Some entries are left out: only ' + f.limit.toLocaleString("en") + " are listed.</p>";
    return html;
  }

  // What the entries do to a dataset, or what an entry runs after (see
  // SdmapLifecycle.Report): each line is [text, entry, notes, lines below,
  // whether these are the many entries that it holds for].
  function lifecycleLists(f) {
    return f.lifecycle.map(function (s) {
      return lists.list({
        title: s[0], head: "lifecycle", items: s[1],
        groups: [function (it) { return it[0]; }], text: lifecycleText, html: lifecycleLine,
        names: function (it) { return it[1] ? namesOf(it[1]) : [""]; },
        below: function (it) { return it[3]; }, fold: function (it) { return it[4]; }, each: true
      }) + (s[2] ? '<p class="hint">' + escapeHtml(s[2]) + "</p>" : "");
    }).join("");
  }

  function lifecycleText(it) { return [it[0], it[1] ? it[1][1] : ""].concat(it[2], it[3].map(lifecycleText)).join(" "); }

  function lifecycleLine(it, name) {
    return escapeHtml(it[0]) + (it[0] && it[1] ? ": " : "") + (it[1] ? refLink(it[1], name) : "") +
      (it[2].length ? ' <span class="type">(' + escapeHtml(it[2].join("; ")) + ")</span>" : "") +
      (it[4] ? ' <span class="type">' + it[3].length + "</span>" : "");
  }

  // Producers or consumers: each entry, how it is linked (a read also how
  // it reaches the table: directly, via joins, or both), and the chain of
  // calls from the entry's method down to the element.
  function flowList(title, f, items, cls) {
    if (!items.length) return "";
    return lists.list({
      title: title, head: "flow-dir " + cls, cls: "flow-items " + cls, items: items,
      groups: [function (it) { return classOf(f.names[f.steps[it[2]][0]][0]); }],
      text: function (it) {
        return [it[0], it[1] === null ? "" : f.names[it[1]][1], it[3] ? it[3][1].join(" ") : ""].concat(chainOf(f, it).map(function (s) { return s.ref[1] + " " + classOf(s.ref[0]); })).join(" ");
      },
      names: function (it) { return it[1] === null ? [""] : namesOf(f.names[it[1]]); },
      html: function (it, name) {
        return (it[1] === null ? '<span class="type">' + aboutAll("no entry in the map", data.name) + '</span>' : refLink(f.names[it[1]], name)) +
          ' <span class="type">' + escapeHtml(it[0]) + "</span>" + accessText(it[3]);
      },
      more: function (it) {
        var chain = chainOf(f, it), name = window.SDMAP_LIST.naming(chain, function (s) { return namesOf(s.ref); });
        return '<div class="chain">' + chain.map(function (s) { return (s.possible ? '<span class="type">possibly</span> ' : "") + refLink(s.ref, name(s)); }).join(" › ") + "</div>";
      }
    });
  }

  // The methods and contracts from an entry down to the element.
  function chainOf(f, item) {
    var chain = [];
    for (var s = f.steps[item[2]]; s; s = s[1] === null ? null : f.steps[s[1]]) chain.push({ ref: f.names[s[0]], possible: s[2] === 1 });
    return chain;
  }

  // The structures that the class n is used in, by the class of the method;
  // found once for each class, when the panel first shows it.
  var usersOf = null;
  function showUsers() { if (selected) { keep(); renderPanel(); } }
  function usedIn(n, f) {
    if (f.used_in === null) return "";
    if (!f.users && written.refs && written.used) {
      usersOf = usersOf || window.SDMAP_STRUCTURES.users(written.refs.list, written.used);
      f.users = usersOf(f.used_in).filter(function (u) { return u[0] !== n; });
    }
    if (!f.users) {
      if (written.refs === null || written.used === null) return '<h3 class="flow-used">Used in</h3><p class="hint">Could not be loaded.</p>';
      loadFile(written, "refs", "refs", function () { loadFile(written, "used", "used", showUsers); });
      return '<h3 class="flow-used">Used in</h3><p class="hint">Loading…</p>';
    }
    if (!f.users.length) return "";
    return lists.list({
      title: "Used in", head: "flow-used", items: f.users,
      groups: [function (r) { return classOf(r[0]); }],
      text: function (r) { return r[1] + " " + classOf(r[0]); },
      names: namesOf, html: refLink
    });
  }

  // How a read reaches its table ([direct?, via]), as text; "" for others.
  function accessText(a) {
    if (!a) return "";
    var parts = (a[0] ? ["direct"] : []).concat(a[1].length ? ["via " + a[1].join(", ")] : []);
    return ' <span class="flow-access">' + escapeHtml(parts.join(" and ")) + "</span>";
  }

  // The class or module that a member of a box or any other method is in: its
  // key up to the "#"; of another element its type.
  function classOf(n) {
    var e = has(n) ? entryOf(searchIndex, n) : null, at = e && (e[4] || e[1] === "function") ? e[2].indexOf("#") : -1;
    return !e ? "" : at > 0 ? e[2].slice(0, at) : e[1];
  }

  // The names of an element ([number, label]) from its label to its whole
  // name: a member's with its class, short and whole, another's its key; the
  // last says as well which root has it.
  function namesOf(r) {
    var e = has(r[0]) ? entryOf(searchIndex, r[0]) : null, of = classOf(r[0]), short = window.SDMAP_LIST.short;
    if (!e) return [r[1]];
    var path = searchIndex.paths[e[3]], root = searchIndex.roots[path[0]];
    if (path.length === 1 && !e[4]) return [r[1], root];
    var dot = /[^\w$.]/.test(of) ? "#" : ".";
    // A nested class without a name of its own is only a number.
    var named = short(e[2]).endsWith(r[1]) ? short(e[2]) : e[2];
    var names = of === e[1] ? [r[1], named, e[2]] : [r[1], short(of) + dot + r[1], of + dot + r[1]];
    return names.concat(root + ": " + names[2]);
  }

  // An element named in a data flow ([number, label]): a link to it with
  // the name it has there, or only the name if the output does not show it.
  function refLink(r, name) {
    return has(r[0]) && entryOf(searchIndex, r[0]) ? jump(name, place(r[0])) : escapeHtml(name);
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
    var link = function (num, text) { return searchIndex && entryOf(searchIndex, num) ? jump(text || entryOf(searchIndex, num)[0], place(num)) : escapeHtml(text || "…"); };
    var html = '<h2 class="pin">' + escapeHtml(name) + '</h2><div class="type">' + (result ? "result" : "parameter") + " · " + escapeHtml(q.type) + "</div>";
    html += "<h3>Belongs to</h3><p>" + link(n, label) + "</p>";
    // The entries the method serves: where the value comes from or goes.
    var ops = m ? m.links.filter(function (l) { return l[0] === "out" && l[2] === "exposes"; }).map(function (l) { return l[1]; }) : [];
    if (ops.length) {
      ops.forEach(function (op) { if (!elementOf(op) && hasFlowFile(op)) loadFlow(op); });
      var how = function (op) {
        var oe = elementOf(op) || (elementFlows[op] ? elementFlows[op].element : null);
        var a = (oe && oe.attributes) || {}, path = a.contract && (a[a.contract.technology] || {}).path;
        return result ? "response body" : path && name && path.indexOf("{" + name + "}") >= 0 ? "path variable {" + name + '} <span class="heuristic">by name</span>' : "request";
      };
      html += lists.list({
        title: result ? "Goes to" : "Comes from", head: "pin-flow", items: ops,
        text: function (op) { return searchIndex ? entryOf(searchIndex, op)[0] : ""; },
        html: function (op) { return link(op) + ' <span class="type">' + how(op) + "</span>"; }
      });
    }
    var cls = pinClass(m, q.i);
    if (has(cls)) {
      html += '<h3>Type</h3><p>' + link(cls) + "</p>";
      if (hasFlowFile(cls)) {
        var cf = elementFlows[cls];
        if (!cf) loadFlow(cls);
        else if (searchIndex) html += usedIn(cls, cf);
      }
    } else {
      html += '<p class="hint pin-type">' + escapeHtml(q.type) + (BUILT_IN.test(q.type) ? " is a built-in type: its uses across the project are not listed." : " is not in the map.") + "</p>";
    }
    return html;
  }

  // An effect beside its node, in the shape of its kind.
  function drawEffect(o, g, showText, px) {
    var e = o.text.effect, lh = metrics.line_height, f = metrics.font_size;
    var x = o.x, y = o.y, w = o.w, h = 1.9 * lh, cls = "act-effect shape-" + e[2] + (e[4] & 1 ? " deep" : "");
    // With a structure, the shape has a body below its name (see
    // bodyHeight); its lid or flap and name stay where they are.
    var st = structureOf(e), top = h, p = metrics.padding;
    if (typeof e[5] === "number" && showText) loadStructure(e[5]);
    h += effectBody(e, w);
    var sh = D.shape(e[2], x, y, w, h, top), d = sh.d;
    // The element it stands for is picked as a whole (see "Data flow");
    // a class in its structure as itself.
    var pick = has(e[6]) ? pickOf("data:" + e[6], e[6], "jump") : null;
    D.curve(g, d, [x, y, w, h], { "class": cls + mark(pick) }).__pick = pick;
    // A call has a port on the side of the node that makes it.
    if (e[2] === "call") D.dot(g, o.input ? x + w : x, y + h / 2, lh * 0.22, cls + " port").__pick = pick;
    if (st && px) {
      var body = [x + p, y + top, w - 2 * p, h - top - p];
      D.rect(g, body[0], body[1], body[2], body[3], { "class": "struct-body" }).__pick = pick;
      drawStructureBody(g, st, body, px);
    }
    if (!showText) return;
    var tx = sh.name[0], ty = sh.name[1] + f / 2 - 2;
    D.text({ x: tx, y: ty, "class": "line act-effect-text" + (e[4] & 1 ? " deep" : "") + (e[2] === "gap" ? " gap" : ""), "text-anchor": "middle" }, g, e[0], OBJECT_COLS).__pick = pick;
    // Whole: the box is as wide as this line needs (see sideSize).
    var tech = effectTech(e);
    if (tech) D.text({ x: x + w / 2, y: y + h + 0.85 * lh, "class": "line act-effect-tech" + (e[2] === "gap" ? " gap" : ""), "text-anchor": "middle" }, g, tech).__pick = pick;
  }

  // The size of a node alone ([w, h]) in units of the layout's text.
  function nodeSize(nd) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding;
    switch (nd[0]) {
      case "initial": case "final": case "merge": case "flow_final": return [lh, lh];
      // Bars; activityLayoutCore makes them as wide as their branches.
      case "fork": case "join": return [2 * lh, 0.3 * lh];
      // A return is an end with what it returns beside it: room on both
      // sides keeps the end in the middle of its column.
      case "return": return [lh + 2 * (returnLabel(nd).length * cw + p), lh];
      case "decision": return [1.6 * lh, 1.6 * lh];
      case "port": return [0.7 * lh, 0.7 * lh];
      case "pipeline": return pipelineGeometry(nd).size;
      case "creation": return creationGeometry(nd).size;
      case "group": return nd.__size;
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
      var t = D.text({ x: o.x + o.w / 2, y: o.y + o.h / 2 + f / 2 - 2 + (q - (lines.length - 1) / 2) * lh, "class": "line act-text", "text-anchor": "middle" }, g, l, OBJECT_COLS);
      if (pick) t.__pick = pick;
    });
  }

  // ---- Cross-cutting behaviour ----

  // The kind of a step of cross-cutting behaviour (see
  // SdmapWebmap.Activity) as classes: purple for code of the application, orange
  // for what a framework provides, green for callbacks.
  function aspectClass(kind) { return " aspect" + (kind === "framework" || kind === "callbacks" ? " " + kind : ""); }

  // The label of code round steps stands beside its bracket, upright: lines at
  // least this long, at most this many.
  var ROUND_COLS = 14, ROUND_LINES = 3;

  // What runs at a place, one below the other, from `items` (the number of a
  // node, null for the place, [number, items] for code round these) and the
  // block of the place: { rows, marks }, a mark for each code round rows `a`
  // to `b`, those inside another before it. A block has a size, the room it needs
  // above and below it (`up`, `down`), how far it reaches left and right of the
  // middle with what stands beside it, and `put`, which puts it at a height.
  function aspectStack(items, place, step) {
    var rows = [], marks = [];
    (function walk(list) {
      list.forEach(function (it) {
        if (it === null) { rows.push(place); return; }
        if (!Array.isArray(it)) { rows.push(step(it)); return; }
        var m = { v: it[0], a: rows.length };
        walk(it[1]);
        m.b = rows.length - 1;
        if (m.b >= m.a) marks.push(m);
      });
    })(items);
    return { rows: rows, marks: marks };
  }

  // Places a stack from height 0 down: the heights of its rows, the edges from
  // one to the next, the brackets of its marks left of what they are round with
  // the text of `label(v)`, and its bounds.
  function stackGeometry(stack, label) {
    var lh = metrics.line_height, p = metrics.padding;
    var rows = stack.rows, y = 0, geo = { edges: [], brackets: [], left: 0, right: 0, top: 0, bottom: 0 };
    rows.forEach(function (b, i) {
      if (i) {
        var gap = Math.max(1.6 * lh, rows[i - 1].down + p + b.up);
        geo.edges.push({ pts: [[0, y], [0, y + gap]], guard: null, to: b.v });
        y += gap;
      }
      b.y = y;
      y += b.h;
      geo.left = Math.max(geo.left, b.left);
      geo.right = Math.max(geo.right, b.right);
    });
    geo.h = y;
    geo.top = -rows[0].up;
    geo.bottom = y + rows[rows.length - 1].down;
    var beside = bracketsBeside(rows, stack.marks, label, -Infinity);
    geo.brackets = beside.brackets;
    geo.left = Math.max(geo.left, beside.left);
    geo.top = Math.min(geo.top, beside.top);
    geo.bottom = Math.max(geo.bottom, beside.bottom);
    return geo;
  }

  // The brackets of code round rows (`marks`, see aspectStack) with their
  // upright labels, left of what stands there, and no label above `min`.
  function bracketsBeside(rows, marks, label, min) {
    var lh = metrics.line_height, cw = metrics.char_width, p = metrics.padding;
    var geo = { brackets: [], left: 0, top: 0, bottom: 0 };
    // What stands left of the middle: [from, to, how far].
    var there = rows.map(function (b) { return [b.y - b.up, b.y + b.h + b.down, b.left]; });
    marks.forEach(function (m) {
      var from = rows[m.a].y, to = rows[m.b].y + rows[m.b].h;
      var lines = wrap(label(m.v), Math.max(ROUND_COLS, Math.floor((to - from - 3 * lh) / cw)), ROUND_LINES);
      var w = (lines.length + 0.6) * lh, h = lines.reduce(function (n, l) { return Math.max(n, l.length); }, 0) * cw + 3 * lh;
      var mid = Math.max((from + to) / 2, min + h / 2), t = Math.min(from, mid - h / 2), b = Math.max(to, mid + h / 2);
      var far = there.reduce(function (x, o) { return o[1] > t && o[0] < b ? Math.max(x, o[2]) : x; }, 0) + 2 * cw + p;
      geo.brackets.push({ v: m.v, x: -far, y: from, h: to - from, box: { x: -far - p - w / 2, y: mid, w: w, h: h, upright: lines } });
      there.push([t, b, far + p + w]);
      geo.left = Math.max(geo.left, far + p + w);
      geo.top = Math.min(geo.top, t);
      geo.bottom = Math.max(geo.bottom, b);
    });
    return geo;
  }

  // The number of nodes in `items`, those round others included.
  function itemNodes(items) {
    var list = [];
    (items || []).forEach(function (it) {
      if (Array.isArray(it)) list = list.concat([it[0]], itemNodes(it[1]));
      else if (it !== null) list.push(it);
    });
    return list;
  }

  // The bracket of code round steps: a line open to the right.
  function drawBracket(b, kind, g) {
    var arm = metrics.padding, end = b.y + b.h;
    D.poly("path", g, [(b.open ? [] : [b.x + arm, b.y]).concat([b.x, b.y, b.x, end], b.goes ? [] : [b.x + arm, end])], { "class": "act-bracket" + aspectClass(kind) });
  }

  // The label of that code beside its bracket, with a rake: it opens like a step.
  function drawUpright(nn, kind, g, showText, pick) {
    var lh = metrics.line_height, f = metrics.font_size, p = metrics.padding, cls = aspectClass(kind);
    D.rect(g, nn.x - nn.w / 2, nn.y - nn.h / 2, nn.w, nn.h, { rx: p, "class": "act-node" + cls + mark(pick) }).__pick = pick;
    var t = el("g", { transform: "translate(" + nn.x + "," + nn.y + ") rotate(-90)" }, g);
    if (showText) nn.upright.forEach(function (l, q) {
      D.text({ x: -lh / 2, y: (q - (nn.upright.length - 1) / 2) * lh + f / 2 - 2, "class": "line act-text act-aspect-text" + cls, "text-anchor": "middle" }, t, l, ACTIVITY_COLS).__pick = pick;
    });
    var rx = nn.h / 2 - p, ry = nn.w / 2 - p / 2;
    D.curve(t, "M" + (rx - 6) + "," + ry + "v-4h8v4M" + (rx - 2) + "," + (ry - 4) + "v-4", [rx - 6, ry - 8, 8, 8], { "class": "act-rake" + cls }).__pick = pick;
  }

  // The text of an activity's whole cross-cutting behaviour without steps, under
  // its title.
  function alsoLines(a) {
    var text = a.aspects && (a.aspects.also || a.aspects.within);
    return text ? wrapLines(text, 2 * ACTIVITY_COLS) : [];
  }

  // The layout of an activity, with each loop and each branch that only
  // adds steps drawn as a whole (see activityGroups). A loop: its head,
  // below it and to the right its body in a column of its own, the edges
  // back to the head in a lane right of the body into the head's right
  // side, and [done] from the head down on the left, below the body to
  // the middle. A branch: its condition, the body below it, and the way
  // past the body on its left, both joining below the body in the
  // middle. Groups inside a body are laid out with it. Any other loop
  // goes round the right of the whole (see activityLayoutCore). A call
  // with steps of what intercepts it is drawn with them as a whole too (see
  // placedCall), and the steps round the whole activity stand outside its
  // frame.
  function activityLayout(a) {
    a = joinWays(a);
    var own = a.aspects ? a.aspects.own : null, around = itemNodes(own), left = a.aspects && a.aspects.left || [];
    var groups = activityGroups(a).concat((a.aspects ? a.aspects.nodes : []).map(function (t) {
      return { head: t[0], body: itemNodes(t[1]), items: t[1] };
    }));
    if (!groups.length && !around.length && !left.length) return activityLayoutCore(a);
    var n = a.nodes.length, owner = new Int32Array(n).fill(-1), reduced = [], index = [];
    groups.forEach(function (g, q) { owner[g.head] = q; g.body.concat(has(g.join) ? [g.join] : []).forEach(function (v) { owner[v] = q; }); });
    around.concat(left).forEach(function (v) { owner[v] = -2; });
    for (var v = 0; v < n; v++) {
      if (owner[v] === -2 || owner[v] >= 0 && groups[owner[v]].head !== v) continue;
      index[v] = reduced.length;
      reduced.push(owner[v] >= 0 ? groupNode(a, groups[owner[v]]) : a.nodes[v]);
    }
    var at = function (v) { return owner[v] >= 0 ? index[groups[owner[v]].head] : index[v]; };
    var orig = [];
    for (v = 0; v < n; v++) if (has(index[v])) orig[index[v]] = v;
    // The edges that leave a group leave it once, at its bottom; their
    // guards stand inside it.
    var edges = [], seen = {};
    a.edges.forEach(function (e) {
      var o = owner[e[0]];
      if (o >= 0 && owner[e[1]] === o) return;
      var t = [at(e[0]), at(e[1]), o >= 0 && !groups[o].items ? null : e[2]], key = t.join(",");
      if (o >= 0 && seen[key]) return;
      seen[key] = true;
      edges.push(t);
    });
    var regions = a.regions.map(function (r) {
      var seen = {}, list = [];
      r[0].forEach(function (u) { var w = at(u); if (!seen[w]) { seen[w] = true; list.push(w); } });
      return [list, at(r[1])].concat(r.slice(2));
    });
    var b = {};
    Object.keys(a).forEach(function (k) { b[k] = a[k]; });
    b.nodes = reduced; b.edges = edges; b.regions = regions;
    if (around.length) b.around = { items: own, nodes: a.nodes };
    var lay = activityLayoutCore(b), nodes = [], more = [], objects = [], brackets = [];
    lay.nodes.forEach(function (nn, r) {
      var nd = reduced[r];
      if (nd[0] !== "group") { nodes[orig[r]] = nn; return; }
      var ox = nn.x, oy = nn.y - nn.h / 2, geo = nd.__group, move = function (q) { return [ox + q[0], oy + q[1]]; };
      Object.keys(geo.nodes).forEach(function (v2) {
        var m = geo.nodes[v2], c = {};
        Object.keys(m).forEach(function (k) { c[k] = m[k]; });
        c.x = ox + m.x; c.y = oy + m.y;
        nodes[v2] = c;
      });
      geo.edges.forEach(function (e) {
        var c = {};
        Object.keys(e).forEach(function (k) { c[k] = e[k]; });
        c.pts = e.pts.map(move);
        if (e.label) c.label = move(e.label);
        more.push(c);
      });
      geo.objects.forEach(function (o) {
        var c = {};
        Object.keys(o).forEach(function (k) { c[k] = o[k]; });
        c.x = ox + o.x; c.y = oy + o.y;
        objects.push(c);
      });
      (geo.brackets || []).forEach(function (t) {
        var c = {};
        Object.keys(t).forEach(function (k) { c[k] = t[k]; });
        c.x = ox + t.x; c.y = oy + t.y;
        brackets.push(c);
      });
    });
    lay.nodes = nodes;
    lay.edges = lay.edges.map(function (e) { e.to = orig[e.to]; return e; }).concat(more);
    lay.objects = lay.objects.map(function (o) { o.node = orig[o.node]; return o; }).concat(objects);
    if (lay.around) {
      Object.keys(lay.around.nodes).forEach(function (v2) { nodes[v2] = lay.around.nodes[v2]; });
      lay.edges = lay.edges.concat(lay.around.edges);
      lay.objects = lay.objects.concat(lay.around.objects);
      brackets = brackets.concat(lay.around.brackets);
    }
    if (brackets.length) lay.brackets = brackets;
    return lay;
  }

  // An activity in which the ways of a decision that lead to one place are
  // one edge with the guards of all of them.
  function joinWays(a) {
    var seen = {}, b = {};
    var edges = a.edges.filter(function (e) {
      if (!e[2]) return true;
      var key = e[0] + ">" + e[1], first = seen[key];
      if (first) first.push(e[2]); else seen[key] = [e[2]];
      return !first;
    });
    if (edges.length === a.edges.length) return a;
    Object.keys(a).forEach(function (k) { b[k] = a[k]; });
    b.edges = edges.map(function (e) { return e[2] ? [e[0], e[1], seen[e[0] + ">" + e[1]].join(", ")] : e; });
    return b;
  }

  // The well-formed loops and branches of an activity that no other one
  // holds: [{kind, head, entry, body, set}]. A loop's head ("loop") leaves
  // to its body and [done] alone (`exit`); a branch's decision leaves to
  // its body and straight on to where the body ends (`exit`). The body is
  // entered only from the head and leaves only to the end (the head of a
  // loop, the end of a branch), and no region or step of what intercepts cuts through
  // either.
  function activityGroups(a) {
    var n = a.nodes.length, out = [], into = [], found = [], framed = {};
    for (var v = 0; v < n; v++) { out.push([]); into.push([]); }
    a.edges.forEach(function (e) { out[e[0]].push(e); into[e[1]].push(e); });
    if (a.aspects) a.aspects.nodes.forEach(function (t) { framed[t[0]] = true; });
    var body = function (h, entry, end) {
      var set = {}, list = [entry[1]];
      set[entry[1]] = true;
      for (var q = 0; q < list.length; q++) {
        out[list[q]].forEach(function (e) {
          if (e[1] === end || set[e[1]]) return;
          set[e[1]] = true;
          list.push(e[1]);
        });
      }
      var ok = !set[h] && list.every(function (u) {
        return !framed[u] && ["initial", "final", "port"].indexOf(a.nodes[u][0]) < 0 &&
          into[u].every(function (e) { return set[e[0]] || e[0] === h && u === entry[1] && e === entry; });
      });
      ok = ok && a.regions.every(function (r) {
        var k = list.filter(function (u) { return r[0].indexOf(u) >= 0 || r[1] === u; }).length;
        var hd = r[0].indexOf(h) >= 0;
        return r[1] !== h && !set[r[1]] && (!k && !hd || hd && k === list.length);
      });
      if (!ok) return null;
      set[h] = true;
      return { list: list.slice().sort(function (x, y) { return x - y; }), set: set };
    };
    for (var h = 0; h < n; h++) {
      if (framed[h] || out[h].length !== 2 || out[h].some(function (e) { return e[1] === h; })) continue;
      var kind = a.nodes[h][0], b = null, entry = null, exit = null;
      if (kind === "loop") {
        exit = out[h].filter(function (e) { return e[2] === "done"; })[0];
        entry = out[h].filter(function (e) { return e[2] !== "done"; })[0];
        b = exit && entry ? body(h, entry, h) : null;
        if (b && b.set[exit[1]]) b = null;
      } else if (kind === "decision") {
        // Of the two ways, the body is one that reaches the other's end,
        // else the shorter one: it stands aside, the longer goes on.
        var best = null;
        for (var q = 0; q < 2; q++) {
          var en = out[h][q], ex = out[h][1 - q];
          var c = a.nodes[ex[1]][0] !== "port" && en[1] !== ex[1] ? body(h, en, ex[1]) : null;
          if (!c) continue;
          c.reaches = c.list.some(function (u) { return out[u].some(function (e) { return e[1] === ex[1]; }); });
          if (!best || c.reaches && !best.b.reaches || c.reaches === best.b.reaches && c.list.length < best.b.list.length) best = { b: c, entry: en, exit: ex };
        }
        if (best) { b = best.b; entry = best.entry; exit = best.exit; }
      }
      // A branch that ends in a merge of its own holds it, unless that
      // handles exceptions: their edge leads there from the branch.
      var join = b && kind === "decision" && b.reaches && a.nodes[exit[1]][0] === "merge" && !framed[exit[1]] &&
        into[exit[1]].every(function (e) { return e[0] === h || b.set[e[0]]; }) &&
        a.regions.every(function (r) { return r[1] !== exit[1]; }) ? exit[1] : null;
      if (has(join)) b.set[join] = true;
      // A body that never reaches the end (`aside`) stands beside the way
      // on, which goes straight down instead of round it.
      var aside = b && kind === "decision" && !b.reaches;
      if (b) found.push({ kind: kind, head: h, entry: entry, exit: exit, body: b.list, set: b.set, join: join, aside: aside });
    }
    var kept = found.filter(function (g) { return !found.some(function (o) { return o !== g && o.set[g.head] && !g.set[o.head]; }); });
    // Two that share nodes and hold neither: both as any other nodes.
    return kept.filter(function (g) {
      return !kept.some(function (o) { return o !== g && g.body.concat([g.head]).some(function (u) { return o.set[u]; }); });
    });
  }

  // The block (see aspectStack) of node `v`, with what stands beside it, as wide
  // as `wide` at least; `geo` takes the node and its objects.
  function nodeBlock(a, v, geo, wide) {
    var cw = metrics.char_width, p = metrics.padding, away = 3 * cw;
    var s = nodeSize(a.nodes[v]), w = Math.max(s[0], wide || 0), sd = sides(a.nodes[v]), tall = 0, far = [w / 2, w / 2];
    [sd.ins, sd.outs].forEach(function (list, right) {
      list.high = 0;
      list.forEach(function (t, q) {
        var o = sideSize(t);
        list.high += o[1] + (q ? p : 0);
        far[right] = Math.max(far[right], w / 2 + away + o[0]);
      });
      tall = Math.max(tall, list.high);
    });
    var over = Math.max(0, (tall - s[1]) / 2);
    return { v: v, h: s[1], up: over, down: over, left: far[0], right: far[1], put: function () {
      var y = this.y + s[1] / 2;
      geo.nodes[v] = { x: 0, y: y, w: w, h: s[1] };
      [sd.ins, sd.outs].forEach(function (list, right) {
        var oy = y - list.high / 2;
        list.forEach(function (t) {
          var o = sideSize(t);
          geo.objects.push({ x: right ? w / 2 + away : -w / 2 - away - o[0], y: oy, w: o[0], h: o[1], text: t, node: v, input: !right });
          oy += o[1] + p;
        });
      });
    } };
  }

  // The width of the widest of the nodes `list`.
  function widest(a, list) { return list.reduce(function (w, v) { return Math.max(w, nodeSize(a.nodes[v])[0]); }, 0); }

  // The text of code round steps, with what it says of when it runs.
  function roundLabel(nd) { return nd[2] + (nd[7] ? " · " + oneLine(nd[7]) : ""); }

  // A call with the steps of what intercepts it, as one node of the layout, with
  // its geometry as groupNode gives it.
  function placedCall(a, g) {
    var geo = { nodes: {}, objects: [] };
    var round = {};
    (function find(items) { items.forEach(function (it) { if (Array.isArray(it)) { round[it[0]] = true; find(it[1]); } }); })(g.items);
    var bare = ["initial", "final", "merge", "decision", "flow_final", "fork", "join", "loop"].indexOf(a.nodes[g.head][0]) >= 0;
    var wide = widest(a, g.body.filter(function (v) { return !round[v]; }).concat(bare ? [] : [g.head]));
    var stack = aspectStack(g.items, nodeBlock(a, g.head, geo, bare ? 0 : wide), function (v) { return nodeBlock(a, v, geo, wide); });
    var sg = stackGeometry(stack, function (v) { return roundLabel(a.nodes[v]); });
    stack.rows.forEach(function (b) { b.put(); });
    sg.brackets.forEach(function (b) { geo.nodes[b.v] = b.box; delete b.box; });
    geo.edges = sg.edges; geo.brackets = sg.brackets;
    var nd = ["group", a.nodes[g.head][1], null, null, [], [], null];
    nd.__group = geo;
    nd.__size = [wide, sg.h];
    nd.__room = { L: sg.left, R: sg.right, H: sg.h + 2 * Math.max(-sg.top, sg.bottom - sg.h) };
    return nd;
  }

  // The steps round a whole activity, which is a block of the size [w, h] with
  // its middle `axis` from its left: its place and the geometry of all, from the
  // top left corner of the whole.
  function aroundActivity(around, axis, w, h) {
    var lh = metrics.line_height, a = { nodes: around.nodes }, geo = { nodes: {}, objects: [], ends: [] };
    var place = { v: -1, h: h, up: 0, down: 0, left: axis, right: w - axis, put: function () { geo.place = this.y; } };
    var end = function (kind) {
      return { v: -1, h: lh, up: 0, down: 0, left: lh / 2, right: lh / 2, put: function () { geo.ends.push([kind, { x: 0, y: this.y + lh / 2, w: lh, h: lh }]); } };
    };
    var wide = 0;
    (function find(items) { items.forEach(function (it) { if (Array.isArray(it)) find(it[1]); else if (it !== null) wide = Math.max(wide, widest(a, [it])); }); })(around.items);
    var stack = aspectStack(around.items, place, function (v) { return nodeBlock(a, v, geo, wide); });
    if (stack.rows.length > 1) {
      stack.rows = [end("initial")].concat(stack.rows, [end("final")]);
      stack.marks.forEach(function (m) { m.a++; m.b++; });
    }
    var sg = stackGeometry(stack, function (v) { return roundLabel(a.nodes[v]); });
    stack.rows.forEach(function (b) { b.put(); });
    var dx = sg.left, dy = -sg.top, at = function (b) { b.x += dx; b.y += dy; return b; };
    sg.brackets.forEach(function (b) { geo.nodes[b.v] = b.box; delete b.box; at(b); });
    Object.keys(geo.nodes).forEach(function (v) { at(geo.nodes[v]); });
    geo.objects.forEach(at);
    geo.ends.forEach(function (e) { at(e[1]); });
    sg.edges.forEach(function (e) { e.pts = e.pts.map(function (q) { return [q[0] + dx, q[1] + dy]; }); });
    geo.edges = sg.edges; geo.brackets = sg.brackets;
    geo.x = dx - axis; geo.y = geo.place + dy;
    geo.w = sg.left + sg.right; geo.h = sg.bottom - sg.top;
    return geo;
  }

  // A group as one node of the layout ("group"), with the geometry of its
  // head and body: nodes, edges and objects relative to the middle of the
  // node's top, where the head is.
  function groupNode(a, g) {
    if (g.items) return placedCall(a, g);
    var lh = metrics.line_height, cw = metrics.char_width, clear = 2 * lh;
    var hs = nodeSize(a.nodes[g.head]), hw = hs[0], hh = hs[1];
    var loop = g.kind === "loop", b = groupBody(a, g, loop ? hw / 4 : 0, hh + (loop ? 1.6 : 2.4) * lh, [-hw / 2, hw / 2 + (loop ? 0 : conditionWidth(a.nodes[g.head]))]), geo = b.geo;
    var far, bottom, passes;
    // What no edge may run through, and how far left (but for the head) and
    // right it reaches.
    var blocks = function () { return standing(a.nodes, geo).concat(guards(geo.edges), guards(b.ends)); };
    var leftmost = function () { return blocks().reduce(function (x, m) { return m === geo.nodes[g.head] ? x : Math.min(x, m.x - m.w / 2); }, b.minX); };
    var rightmost = function () { return blocks().reduce(function (x, m) { return Math.max(x, m.x + m.w / 2); }, b.maxX); };
    geo.nodes[g.head] = { x: 0, y: hh / 2, w: hw, h: hh };
    if (g.aside) {
      // Left of the way on, entered from the head's left corner.
      b = groupBody(a, g, -hw / 2 - clear - rightmost(), hh + 2.4 * lh);
      b.geo.nodes[g.head] = geo.nodes[g.head];
      geo = b.geo;
      var entry = b.geo.nodes[g.entry[1]], bx = entry.x;
      geo.edges[geo.edges.length - 1].pts = [[-hw / 2, hh / 2], [bx, hh / 2], [bx, entry.y - entry.h / 2]];
      geo.edges[geo.edges.length - 1].label = [-hw / 2 - cw, hh / 2 - cw];
      geo.edges[geo.edges.length - 1].anchor = "end";
      bottom = b.maxY + 1.5 * lh;
      geo.edges.push({ pts: [[0, hh], [0, bottom]], guard: g.exit[2], plain: true, to: -1, label: [cw, hh + lh] });
      far = { L: Math.max(-b.minX, hw / 2 + ((g.entry[2] || "").length + 3) * cw), R: hw / 2 + conditionWidth(a.nodes[g.head]) };
    } else if (loop) {
      // Back to the head: from the right corner of a condition where
      // nothing stands right of it, and where its condition has room left
      // of it, else from below the node.
      var low = b.maxY, free = besideSteps(a, geo), lane = rightmost() + clear;
      passes = clearOf(blocks());
      // The condition of a decision it leaves on the right moves to its left.
      b.ends.forEach(function (e) {
        var from = e.from;
        if (!from || a.nodes[e.v][0] !== "decision" || !passes([[from.x + from.w / 2, from.y], [lane, from.y]]) || !free(conditionBox(a.nodes[e.v], from, true))) return;
        from.left = true;
        b.minX = Math.min(b.minX, from.x - from.w / 2 - conditionWidth(a.nodes[e.v]));
      });
      passes = clearOf(blocks());
      lane = rightmost() + clear;
      var ways = b.ends.map(function (e) {
        var from = e.from;
        if (from && from.left) {
          return { pts: [[from.x + from.w / 2, from.y], [lane, from.y]], guard: e.guard, label: [from.x + from.w / 2 + cw, from.y - cw] };
        }
        var src = e.pts[0], y = src[1] + 1.2 * lh, way = [src, [src[0], y], [lane, y]];
        if (!passes(way)) {
          // Round the other steps, as the layout of the body leads it.
          var last = e.pts[e.pts.length - 1];
          y = b.maxY + 1.2 * lh;
          e.pts.slice(0, -1).forEach(function (q) { y = Math.max(y, q[1] + lh); });
          way = e.pts.slice(0, -1).concat([[last[0], y], [lane, y]]);
        }
        low = Math.max(low, y);
        return { pts: way, guard: e.guard, label: e.guard ? [src[0] + cw, src[1] + lh] : null };
      });
      ways.forEach(function (w) {
        geo.edges.push({ pts: w.pts.concat([[lane, hh / 2], [hw / 2, hh / 2]]), guard: w.guard, to: g.head, label: w.label });
      });
      // [done]: down on the left, from below the head or past its left
      // side, and below the body to the middle.
      var doneX = Math.min(-hw / 4, leftmost() - clear), below = doneX > -hw / 2 + cw;
      if (!below) doneX = Math.min(doneX, -hw / 2 - cw);
      bottom = Math.max(b.maxY, low) + clear;
      var start = below ? [[doneX, hh]] : [[-hw / 2, hh / 2], [doneX, hh / 2]];
      geo.edges.push({ pts: start.concat([[doneX, bottom], [0, bottom]]), guard: g.exit[2], plain: true, to: -1,
        label: [Math.max(doneX, -hw / 2) + cw, hh + lh] });
      far = { L: Math.max(-doneX, hw / 2), R: Math.max(lane, hw / 2) };
    } else {
      // The ends of the body run down to below it, past it the way on its
      // left; both meet in the middle.
      bottom = b.maxY + 1.5 * lh;
      b.ends.forEach(function (e) { e.pts.slice(0, -1).forEach(function (q) { bottom = Math.max(bottom, q[1] + lh); }); });
      // Where the branch has a merge of its own, both end in it: the body
      // from above, the way past it into its left corner.
      var join = has(g.join), js = join ? nodeSize(a.nodes[g.join]) : [0, 0], my = bottom + js[1] / 2;
      if (join) geo.nodes[g.join] = { x: 0, y: my, w: js[0], h: js[1] };
      passes = clearOf(blocks());
      b.ends.forEach(function (e) {
        var pts = e.pts.slice(0, -1), last = e.pts[e.pts.length - 1];
        // An end that runs round the side of the body goes from its
        // outermost piece straight down into the merge's corner on that
        // side, without turning back towards the middle first.
        var far = -1;
        pts.forEach(function (q, i) { if (far < 0 || Math.abs(q[0]) >= Math.abs(pts[far][0]) - 1e-6) far = i; });
        if (join && far > 0 && Math.abs(pts[far][0]) > js[0] / 2) {
          var sx = pts[far][0] > 0 ? 1 : -1;
          var way = pts.slice(0, far + 1).concat([[pts[far][0], my], [sx * js[0] / 2, my]]);
          if (passes(way)) {
            geo.edges.push({ pts: way, guard: e.guard, to: g.join, label: e.label, anchor: e.anchor });
            return;
          }
        }
        pts.push([last[0], bottom]);
        if (Math.abs(last[0]) > 1e-6) pts.push([0, bottom]);
        geo.edges.push(join ? { pts: pts, guard: e.guard, to: g.join, label: e.label, anchor: e.anchor }
          : { pts: pts, guard: e.guard, plain: true, to: -1, label: e.label, anchor: e.anchor });
      });
      var leftX = Math.min(-hw / 2, leftmost()) - clear;
      var past = join ? [[leftX, my], [-js[0] / 2, my]] : [[leftX, bottom], [0, bottom]];
      geo.edges.push({ pts: [[-hw / 2, hh / 2], [leftX, hh / 2]].concat(past), guard: g.exit[2], plain: !join, to: join ? g.join : -1,
        label: [-hw / 2 - cw, hh / 2 - cw], anchor: "end" });
      bottom += js[1];
      far = { L: Math.max(-leftX, hw / 2 + ((g.exit[2] || "").length + 3) * cw), R: Math.max(b.maxX, hw / 2 + conditionWidth(a.nodes[g.head])) };
    }
    // Wide enough for every edge it draws, each without steps.
    passes = clearOf(blocks());
    geo.edges.forEach(function (e) {
      e.pts = straight(e.pts, passes);
      e.pts.forEach(function (q) { far.L = Math.max(far.L, -q[0]); far.R = Math.max(far.R, q[0]); });
    });
    groupSides(a, g.head, geo, hh, far);
    // And for every condition in it.
    Object.keys(geo.nodes).forEach(function (v) {
      if (a.nodes[v][0] !== "decision") return;
      var c = conditionBox(a.nodes[v], geo.nodes[v], geo.nodes[v].left);
      far.L = Math.max(far.L, c.w / 2 - c.x);
      far.R = Math.max(far.R, c.x + c.w / 2);
    });
    placeGuards(geo, a.nodes);
    geo.edges.forEach(function (e) {
      if (!e.guard || !e.label) return;
      if (e.anchor) far.L = Math.max(far.L, guardWidth(e.guard) - e.label[0]);
      else far.R = Math.max(far.R, e.label[0] + guardWidth(e.guard));
    });
    // The node's own lists stay empty: the head and body show their
    // objects themselves.
    var nd = ["group", a.nodes[g.head][1], null, null, [], [], null];
    nd.__group = geo;
    nd.__head = a.nodes[g.head];
    nd.__size = [2 * (Math.max(far.L, far.R) + cw), bottom];
    // What stands beside the head may be higher than it.
    var over = geo.objects.reduce(function (m, o) { return Math.max(m, -o.y, o.y + o.h - bottom); }, 0);
    nd.__room = { L: nd.__size[0] / 2, R: nd.__size[0] / 2, H: bottom + 2 * over };
    return nd;
  }

  // A route without repeated points, and without steps that go out in
  // one direction twice: across, down, across again becomes across to
  // the outer lane, then down. The outer lane lies outside all that the
  // inner one went round.
  function straight(pts, passes) {
    var q = [];
    pts.forEach(function (p) {
      var l = q[q.length - 1], m = q[q.length - 2];
      if (l && Math.abs(l[0] - p[0]) < 1e-6 && Math.abs(l[1] - p[1]) < 1e-6) return;
      if (m && (Math.abs(m[0] - l[0]) < 1e-6 && Math.abs(l[0] - p[0]) < 1e-6 || Math.abs(m[1] - l[1]) < 1e-6 && Math.abs(l[1] - p[1]) < 1e-6)) q.pop();
      q.push(p);
    });
    for (var i = 0; i + 3 < q.length; i++) {
      var a = q[i], b = q[i + 1], c = q[i + 2], d = q[i + 3];
      var across = Math.abs(a[1] - b[1]) < 1e-6 && Math.abs(b[0] - c[0]) < 1e-6 && Math.abs(c[1] - d[1]) < 1e-6;
      if (across && (b[0] - a[0]) * (d[0] - c[0]) > 0 && passes([a, [d[0], a[1]], d])) {
        q.splice(i + 1, 2, [d[0], a[1]]);
        // Down the outer lane on, the corner where the step ended goes.
        if (i + 3 < q.length && Math.abs(q[i + 3][0] - d[0]) < 1e-6) q.splice(i + 2, 1);
        i = Math.max(-1, i - 2);
      }
    }
    return q;
  }

  // A function that tells whether a route runs through none of the nodes.
  // It looks only at those on the height of a piece of the route, and at
  // none for a piece beside all of them.
  function clearOf(nodes) {
    var list = null, tall = 0, left = Infinity, right = -Infinity;
    var index = function () {
      list = Object.keys(nodes).map(function (v) {
        var m = nodes[v];
        tall = Math.max(tall, m.h);
        left = Math.min(left, m.x - m.w / 2);
        right = Math.max(right, m.x + m.w / 2);
        return [m.y - m.h / 2, m];
      }).sort(function (x, y) { return x[0] - y[0]; });
    };
    return function (pts) {
      if (!list) index();
      return pts.every(function (q, i) {
        if (!i) return true;
        var o = pts[i - 1], x0 = Math.min(o[0], q[0]) + 1, x1 = Math.max(o[0], q[0]) - 1;
        var y0 = Math.min(o[1], q[1]) + 1, y1 = Math.max(o[1], q[1]) - 1;
        if (x1 <= left || x0 >= right) return true;
        var lo = 0, hi = list.length;
        while (lo < hi) { var mid = (lo + hi) >> 1; if (list[mid][0] < y0 - tall) lo = mid + 1; else hi = mid; }
        for (; lo < list.length && list[lo][0] < y1; lo++) {
          var m = list[lo][1];
          if (m.y + m.h / 2 > y0 && m.x - m.w / 2 < x1 && m.x + m.w / 2 > x0) return false;
        }
        return true;
      });
    };
  }

  // The condition of a decision as it stands above the way on: whole, on one
  // line or two of about the same length.
  function conditionLines(nd) {
    var text = nd[6] || !nd[2] ? "computed" : nd[2], cols = Math.max(ACTIVITY_COLS, Math.ceil(text.length / 2)), lines;
    // The parentheses of a call stay with its name.
    do lines = wrap(text, cols++); while (lines.length > 2 || (lines[1] || "").charAt(0) === "(");
    return lines;
  }

  // The room it takes beside the decision.
  function conditionWidth(nd) {
    var lines = conditionLines(nd);
    return (Math.max(lines[0].length, (lines[1] || "").length) + 2) * metrics.char_width + metrics.padding;
  }

  // What its second line adds to the way in, so that the guard of the
  // decision above keeps its place; a group starts with that of its head.
  function conditionRoom(nd) {
    nd = nd.__head || nd;
    return nd[0] === "decision" ? (conditionLines(nd).length - 1) * metrics.line_height : 0;
  }

  // Where it stands: right or left of the decision, whose node `m` it is or
  // at the top of whose group.
  function conditionBox(nd, m, left) {
    var p = metrics.padding, s = nodeSize(nd), w = conditionWidth(nd) - p, h = (conditionLines(nd).length - 0.2) * metrics.line_height;
    return { x: m.x + (left ? -1 : 1) * (s[0] / 2 + p + w / 2), y: m.y - m.h / 2 + s[1] / 2 - p - h / 2, w: w, h: h };
  }

  // The boxes no edge may run through and no text may cover: the nodes,
  // their conditions and what stands beside them.
  function standing(nodes, geo) {
    var all = [];
    Object.keys(geo.nodes).forEach(function (v) {
      var m = geo.nodes[v], nd = nodes[v].__head || nodes[v];
      all.push(m);
      // That of a group stands beside its head, in the middle of its top.
      if (nd[0] === "decision") all.push(conditionBox(nd, m, m.left));
      // The guards at the head of a group may stand higher than it.
      if (nodes[v].__group) guards(nodes[v].__group.edges).forEach(function (b) { b.x += m.x; b.y += m.y - m.h / 2; all.push(b); });
    });
    geo.objects.forEach(function (o) { all.push({ x: o.x + o.w / 2, y: o.y + o.h / 2, w: o.w, h: o.h }); });
    return all;
  }

  // The guards that have a place, as boxes.
  function guards(edges) {
    return edges.filter(function (e) { return e.guard && e.label; }).map(function (e) {
      var w = guardWidth(e.guard), h = metrics.line_height;
      return { x: e.label[0] + (e.anchor ? -w : w) / 2, y: e.label[1] - 0.3 * h, w: w, h: h };
    });
  }

  // A function that tells whether no edge runs through a box, given by two of
  // its corners. The pieces that run down are found by their x, the others by
  // their y, so that it looks only at those in the width or height of the box.
  function betweenEdges(edges) {
    var runs = [[], []];
    edges.forEach(function (e) {
      e.pts.forEach(function (q, i) {
        var o = e.pts[i - 1];
        if (!o) return;
        var k = Math.abs(o[0] - q[0]) < 1e-6 ? 0 : 1;
        runs[k].push([q[k], Math.min(o[1 - k], q[1 - k]), Math.max(o[1 - k], q[1 - k])]);
      });
    });
    runs.forEach(function (list) { list.sort(function (a, b) { return a[0] - b[0]; }); });
    return function (box) {
      return runs.every(function (list, k) {
        var from = box[0][k] + 1, to = box[1][k] - 1, lo = 0, hi = list.length;
        while (lo < hi) { var mid = (lo + hi) >> 1; if (list[mid][0] <= from) lo = mid + 1; else hi = mid; }
        for (; lo < list.length && list[lo][0] < to; lo++) if (list[lo][1] < box[1][1 - k] - 1 && list[lo][2] > box[0][1 - k] + 1) return false;
        return true;
      });
    };
  }

  // A function that tells whether a box covers nothing that stands there,
  // no edge and no guard.
  function besideSteps(a, geo) {
    var passes = clearOf(standing(a.nodes, geo).concat(guards(geo.edges))), between = betweenEdges(geo.edges);
    return function (b) {
      var box = [[b.x - b.w / 2, b.y - b.h / 2], [b.x + b.w / 2, b.y + b.h / 2]];
      return passes(box) && between(box);
    };
  }

  // The body of a group laid out as an activity of its own, between two
  // ports, its entry at (bx, top), and the edge into it from the head;
  // the edges to its end come apart (`ends`: their points, the node they
  // leave and its box) for the group to route.
  function groupBody(a, g, bx, top, under) {
    var idx = {}, sub = [["port", null, "inner", null, [], [], null]], end = g.kind === "loop" ? g.head : g.exit[1];
    g.body.forEach(function (v) { idx[v] = sub.length; sub.push(a.nodes[v]); });
    var exit = sub.length;
    sub.push(["port", null, "inner", null, [], [], null]);
    var edges = [[0, idx[g.entry[1]], null]];
    a.edges.forEach(function (e) {
      if (has(idx[e[0]])) edges.push([idx[e[0]], e[1] === end ? exit : idx[e[1]], e[2]]);
    });
    var all = [];
    for (var v = 0; v < exit; v++) all.push(v);
    var sl = activityLayout({ nodes: sub, edges: edges, regions: [[all, exit]], params: [], result: null });
    var gap = (g.kind === "loop" ? 1.6 : 2.4) * metrics.line_height;
    var entry = sl.nodes[1], dx = bx - entry.x, dy = top - (entry.y - entry.h / 2), s0 = sl.nodes[0], first = top;
    // What stands beside the first step may be higher than it. It starts no
    // higher than the body: beside the head run the edges that pass it.
    sl.objects.forEach(function (o) { first = Math.max(first, top + top - o.y - dy); });
    // Nor may an edge back to the first step run through the head.
    if (under) sl.edges.forEach(function (e) {
      if (e.to === 1) e.pts.forEach(function (q, i) {
        var o = e.pts[i - 1];
        if (o && o[1] === q[1] && Math.min(o[0], q[0]) + dx < under[1] && Math.max(o[0], q[0]) + dx > under[0]) first = Math.max(first, top + top - gap / 2 - q[1] - dy);
      });
    });
    first += conditionRoom(a.nodes[g.entry[1]]);
    dy += first - top;
    var b = { geo: { nodes: {}, edges: [], objects: [] }, ends: [], minX: bx, maxX: bx, maxY: top };
    var grow = function (x1, y2, x2) { b.minX = Math.min(b.minX, x1); b.maxX = Math.max(b.maxX, x2); b.maxY = Math.max(b.maxY, y2); };
    var copy = function (m) { var c = {}; Object.keys(m).forEach(function (k) { c[k] = m[k]; }); c.x = m.x + dx; c.y = m.y + dy; return c; };
    var shift = function (q) { return q ? [q[0] + dx, q[1] + dy] : null; };
    g.body.forEach(function (v2) {
      var c = copy(sl.nodes[idx[v2]]);
      b.geo.nodes[v2] = c;
      grow(c.x - c.w / 2, c.y + c.h / 2, c.x + c.w / 2);
    });
    sl.objects.forEach(function (o) {
      var c = copy(o);
      c.node = g.body[o.node - 1];
      b.geo.objects.push(c);
      grow(c.x, c.y + c.h, c.x + c.w);
    });
    sl.edges.forEach(function (e) {
      if (!has(e.to) || e.to === 0 || e.to === 1 && Math.abs(e.pts[0][1] - (s0.y + s0.h / 2)) < 1e-6) return;
      var pts = e.pts.map(function (q) { return [q[0] + dx, q[1] + dy]; });
      if (e.to === exit) {
        var v3 = g.body.filter(function (u) { var m = b.geo.nodes[u]; return Math.abs(m.x - pts[0][0]) < 1e-6 && Math.abs(m.y + m.h / 2 - pts[0][1]) < 1e-6; })[0];
        b.ends.push({ pts: pts, guard: e.guard, v: v3, from: has(v3) ? b.geo.nodes[v3] : null, label: shift(e.label), anchor: e.anchor });
        return;
      }
      pts.forEach(function (q) { grow(q[0], q[1], q[0]); });
      b.geo.edges.push({ pts: pts, guard: e.guard, to: g.body[e.to - 1], label: shift(e.label), anchor: e.anchor, plain: e.plain });
    });
    // Into the body, straight down from the head.
    b.geo.edges.push({ pts: [[bx, top - gap], [bx, first]], guard: g.entry[2], to: g.entry[1] });
    return b;
  }

  // What the head of a group takes in, left of it and of what passes it
  // on the left (far.L), and what it gives out, right of what passes it
  // on the right (far.R), which grow by them.
  function groupSides(a, head, geo, hh, far) {
    var cw = metrics.char_width, p = metrics.padding;
    var sd = sides(a.nodes[head]);
    [[sd.ins, true], [sd.outs, false]].forEach(function (t) {
      var hh2 = 0, wide = 0;
      t[0].forEach(function (x, q) { hh2 += sideSize(x)[1] + (q ? p : 0); });
      var oy = hh / 2 - hh2 / 2, edge = t[1] ? far.L : far.R;
      t[0].forEach(function (x) {
        var o = sideSize(x), ox = t[1] ? -edge - 3 * cw - o[0] : edge + 3 * cw;
        geo.objects.push({ x: ox, y: oy, w: o[0], h: o[1], text: x, node: head, input: t[1] });
        oy += o[1] + p;
        wide = Math.max(wide, 3 * cw + o[0]);
      });
      if (t[1]) far.L += wide; else far.R += wide;
    });
  }

  // The layout of an activity, in units of the layout's text: layers by
  // the longest path (back edges reversed by a depth-first search from the
  // initial node, each exception handler below the nodes it protects),
  // helper points for edges over several layers, the order
  // in each layer by barycenters, then each node as near the mean of its
  // predecessors as its neighbours let it. Depends on the activity alone.
  function activityLayoutCore(a) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding;
    var GAP_X = 5 * cw, GAP_Y = 2.5 * lh, OBJ_GAP = 3 * cw, M = 3 * cw, LANE = 2 * cw;
    var nodes = a.nodes, n = nodes.length, i, j, k;
    var info = nodes.map(function (nd) {
      var s = nodeSize(nd);
      var stack = function (list) {
        var w = 0, h = 0;
        list.forEach(function (t, q) { var o = sideSize(t); w = Math.max(w, o[0]); h += o[1] + (q ? p : 0); });
        return [w, h];
      };
      var sd = sides(nd), ins = stack(sd.ins), outs = stack(sd.outs);
      var cond = nd[0] === "decision" ? conditionWidth(nd) : 0;
      var own = nd.__room;
      return {
        w: s[0], h: s[1],
        L: own ? own.L : s[0] / 2 + (sd.ins.length ? ins[0] + OBJ_GAP : 0),
        R: own ? own.R : s[0] / 2 + Math.max(cond, sd.outs.length ? outs[0] + OBJ_GAP : 0),
        H: own ? own.H : Math.max(s[1], ins[1], outs[1]),
        sides: sd
      };
    });
    var edges = a.edges;
    // A bar has the room of its branches side by side, and beside it that
    // of its text.
    var branches = {};
    edges.forEach(function (e) {
      if (nodes[e[0]][0] === "fork") (branches[e[0]] || (branches[e[0]] = [])).push(e[1]);
      if (nodes[e[1]][0] === "join") (branches[e[1]] || (branches[e[1]] = [])).push(e[0]);
    });
    Object.keys(branches).forEach(function (b) {
      var wide = branches[b].reduce(function (sum, v) { return sum + info[v].L + info[v].R + GAP_X; }, -GAP_X);
      var text = nodes[b][2] ? Math.min(ACTIVITY_COLS, nodes[b][2].length + 7) * cw + p : 0;
      info[b].text = text;
      info[b].L = Math.max(info[b].L, wide / 2);
      info[b].R = Math.max(info[b].R, wide / 2 + text);
    });
    // A place that one of many ways of a decision leads to has room for its
    // guard.
    var many = {};
    edges.forEach(function (e) { if (e[2]) many[e[0]] = (many[e[0]] || 0) + 1; });
    edges.forEach(function (e) { if (e[2] && many[e[0]] > 2) info[e[1]].R = Math.max(info[e[1]].R, p + guardWidth(e[2])); });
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
    // Now a bar reaches from its first branch to its last, as far as its
    // neighbours leave room; its edges then run straight down.
    var beside = [];
    for (i = 0; i <= maxLayer; i++) rows[i].forEach(function (v, q) { beside[v] = [rows[i][q - 1], rows[i][q + 1]]; });
    var spans = {};
    var span = function (v, x) {
      if (!branches[v]) return;
      var t = spans[v] || (spans[v] = [Infinity, -Infinity]);
      t[0] = Math.min(t[0], x);
      t[1] = Math.max(t[1], x);
    };
    edges.forEach(function (e, q) {
      var chain = chains[q];
      if (!chain || back[q]) return;
      if (nodes[e[0]][0] === "fork") span(e[0], xs[chain[1]]);
      if (nodes[e[1]][0] === "join") span(e[1], xs[chain[chain.length - 2]]);
    });
    Object.keys(branches).forEach(function (b) {
      var v = +b, f = info[v], t = spans[v], l = beside[v][0], r = beside[v][1], text = f.text;
      if (!t) return;
      var from = Math.min(xs[v] - lh, t[0] - lh), to = Math.max(xs[v] + lh, t[1] + lh);
      if (l !== undefined) from = Math.max(from, Math.min(xs[l] + info[l].R + p, xs[v] - lh));
      if (r !== undefined) to = Math.min(to, Math.max(xs[r] - info[r].L - p - text, xs[v] + lh));
      xs[v] = (from + to) / 2;
      f.w = to - from;
      f.L = f.w / 2;
      f.R = f.w / 2 + text;
    });
    var alongBar = function (v, x) {
      return branches[v] ? Math.min(Math.max(x, xs[v] - info[v].w / 2 + p), xs[v] + info[v].w / 2 - p) : xs[v];
    };
    var nodePad = {};
    a.regions.forEach(function (r, ri) { r[0].forEach(function (v) { nodePad[v] = Math.max(nodePad[v] || 0, regionPad[ri]); }); });
    // A gap between layers grows by the outlines round the nodes above
    // and below it, by the second line of a condition below it, and by the
    // edges that turn in it, so that each has a track of its own (see
    // "Tracks" below).
    var turning = [];
    for (i = 0; i <= maxLayer; i++) turning.push(0);
    segs.forEach(function (sg) { if (Math.abs(alongBar(sg[0], xs[sg[1]]) - alongBar(sg[1], xs[sg[0]])) > 1e-6) turning[layer[sg[0]]]++; });
    var padIn = function (row) {
      var m2 = 0;
      row.forEach(function (v) { if (v < n) m2 = Math.max(m2, nodePad[v] || 0); });
      return m2;
    };
    var roomAbove = function (row) {
      return row.reduce(function (m2, v) { return v < n ? Math.max(m2, conditionRoom(nodes[v])) : m2; }, 0);
    };
    var y0 = 0, rowTop = [], rowBottom = [];
    for (i = 0; i <= maxLayer; i++) {
      var rowH = 0;
      rows[i].forEach(function (v) { rowH = Math.max(rowH, info[v].H); });
      rows[i].forEach(function (v) { ys[v] = y0 + rowH / 2; });
      rowTop.push(y0);
      rowBottom.push(y0 + rowH);
      var more = padIn(rows[i]) + (i < maxLayer ? padIn(rows[i + 1]) + roomAbove(rows[i + 1]) : 0) + Math.max(0, turning[i] - 2) * lh / 2;
      y0 += rowH + GAP_Y + more;
    }
    var minX = Infinity, maxX = -Infinity;
    for (i = 0; i < total; i++) { minX = Math.min(minX, xs[i] - info[i].L); maxX = Math.max(maxX, xs[i] + info[i].R); }
    // The frame holds the guards at both ends of each way (see placeGuards).
    edges.forEach(function (e) {
      if (!e[2]) return;
      maxX = Math.max(maxX, xs[e[1]] + p + guardWidth(e[2]) - M);
      minX = Math.min(minX, xs[e[0]] - p - guardWidth(e[2]) + M);
    });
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
    // Under the title what intercepts the whole method without a step of its own.
    var also = alsoLines(a), head2 = 2 * lh + also.length * lh, fx = pw / 2, fy = 0;
    // Back edges and the edges of exceptions to a handler above go round
    // the whole, each in a lane of its own: on the side of their source.
    // Edges from further out take the inner lanes, which turn nearer
    // their source and their target, so that no two of them cross.
    var middle = (minX + maxX) / 2, laneOf = {}, rightAsks = [], leftAsks = [];
    // Back into a merge they come from a side where no node stands
    // between, if there is one.
    var outermost = function (v, right) {
      var row = rows[layer[v]].filter(function (w) { return w < n; });
      return row[right ? row.length - 1 : 0] === v;
    };
    var ask = function (key, u, v) {
      var left = xs[u] < middle;
      if (has(v) && nodes[v][0] === "merge" && !outermost(v, !left) && outermost(v, left)) left = !left;
      (left ? leftAsks : rightAsks).push([key, xs[u], layer[u]]);
    };
    edges.forEach(function (e, q) { if (chains[q] && back[q]) ask("e" + q, e[0], e[1]); });
    raised.forEach(function (rs, ri) { if (!rs.chain && rs.low >= 0) ask("r" + ri, rs.low); });
    rightAsks.sort(function (a1, b1) { return b1[1] - a1[1] || b1[2] - a1[2] || (a1[0] < b1[0] ? -1 : 1); });
    leftAsks.sort(function (a1, b1) { return a1[1] - b1[1] || b1[2] - a1[2] || (a1[0] < b1[0] ? -1 : 1); });
    rightAsks.forEach(function (t, q) { laneOf[t[0]] = q + 1; });
    leftAsks.forEach(function (t, q) { laneOf[t[0]] = -(q + 1); });
    var backs = rightAsks.length + leftAsks.length;
    var lanes = rightAsks.length ? (rightAsks.length + 1) * LANE : 0;
    var leftLanes = leftAsks.length ? (leftAsks.length + 1) * LANE : 0;
    var cx0 = fx + M + pw / 2 + leftLanes - minX, cy0 = fy + head2 + M;
    var contentH = Math.max(0, y0 - GAP_Y);
    var stackH = function (list) { var t = 0; list.forEach(function (q, r) { t += q.s[1] + (r ? p : 0); }); return t; };
    contentH = Math.max(contentH, stackH(params), stackH(results));
    if (backs) contentH += GAP_Y;
    var fw = M + pw / 2 + leftLanes + (maxX - minX) + lanes + M + (result ? result.s[0] / 2 : 0);
    also.forEach(function (l) { fw = Math.max(fw, l.length * cw + 2 * p); });
    var fh = head2 + M + contentH + M;
    var lw = pw / 2 + fw + (result ? result.s[0] / 2 : 0), lht = fh;
    // The steps round the whole activity stand above and below its frame, in
    // the middle of where it starts.
    var around = null;
    if (a.around) {
      around = aroundActivity(a.around, cx0 + xs[Math.max(0, nodes.findIndex(function (nd) { return nd[0] === "initial"; }))], lw, fh);
      fx += around.x; fy += around.y; cx0 += around.x; cy0 += around.y;
      lw = around.w; lht = around.h;
    }
    var lay = {
      w: lw, h: lht,
      frame: [fx, fy, fw, fh],
      nodes: [], edges: [], objects: [], regions: [], borders: []
    };
    if (around) lay.around = around;
    for (i = 0; i < n; i++) {
      var f = info[i], X = cx0 + xs[i], Y = cy0 + ys[i];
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
      // Back into the head of a loop (a merge), into its corner on the
      // lane's side, apart from the flow that comes in from above.
      // Where a node stands between, it comes in from above, too.
      if (v < n && nodes[v][0] === "merge" && outermost(v, k > 0)) {
        var cy = cy0 + ys[v], corner = tx + (k > 0 ? 1 : -1) * info[v].w / 2;
        var side = [[sx, bottom(u)], [sx, gs], [X, gs], [X, cy], [corner, cy]];
        flat(side, 1, layer[u], true, false, 0);
        return side;
      }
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
        var u = chain[c - 1], v = chain[c], ux = c === 1 ? sx : cx0 + xs[u], vx = cx0 + alongBar(v, ux - cx0);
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
      var pts = back[q] ? laneRoute(e[0], e[1], cx0 + xs[e[0]], "e" + q) : chainRoute(chain, cx0 + alongBar(chain[0], xs[chain[1]]), bottom(chain[0]), 0.5);
      lay.edges.push({ pts: pts, guard: e[2], to: e[1], from: e[0] });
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
      var lowest = b1 - 0.25 * GAP_Y - (+gk < maxLayer ? roomAbove(rows[+gk + 1]) : 0), base = b0, end = lowest;
      lay.regions.forEach(function (rg) {
        rg.boxes.forEach(function (b) {
          var low = b[1] + b[3];
          if (low > b0 && low < b1) base = Math.max(base, low + p / 2);
          if (b[1] > b0 && b[1] < b1) end = Math.min(end, b[1] - p / 2);
        });
      });
      if (end - base < lh / 2) { base = b0; end = lowest; }
      // Below the guards that stand where the edges leave (see GUARD_BELOW).
      base = Math.max(base, Math.min(end, b0 + 0.6 * lh));
      best.forEach(function (gi, t) {
        // The lowest quarter of the gap stays free for the guards above
        // the nodes below, as does the room of a second line there.
        var y = base + (end - base) * (t + 1) / (m + 1);
        groups[gi].segs.forEach(function (sg) {
          var ys2 = Math.min(Math.max(y, sg.first || -Infinity), b1 - lh / 2);
          sg.pts[sg.i][1] = ys2;
          sg.pts[sg.i + 1][1] = ys2;
        });
      });
    });
    guardsAtStart(lay.edges);
    placeGuards(lay, nodes, function (v) { return [cy0 + rowTop[layer[v]], cy0 + rowBottom[layer[v]]]; }, function (v) { return nodes[v][0] === "port"; });
    lay.edges.forEach(function (e) { delete e.from; delete e.side; });
    return lay;
  }

  // Draws an activity into the area [x, y, w, h] of `parent`, as drawFlow
  // draws a sequence: as large as fits but no larger than its own units.
  // `chain` holds the activities it is drawn in and `path` the place of
  // its node in them (see "Zooming into calls").
  // Draws the activity `found` into `parent`, in the map of its file.
  function drawActivity(found, parent, area, unit, at, view, title, chain, path) {
    // An activity of a box (no chain yet) holds every room entered in it.
    var top = !chain || chain.length === 0, was = inOther;
    inOther = crossMap(found.h);
    if (top) filling.push({ type: "activity", h: found.h, title: title });
    try { drawActivityHere(found, parent, area, unit, at, view, title, chain, path); } finally { inOther = was; if (top) filling.pop(); }
  }

  function drawActivityHere(found, parent, area, unit, at, view, title, chain, path) {
    chain = (chain || []).concat([found.key]);
    path = path || "";
    var a = found.activity, lay = found.layout;
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var fs = Math.min(area[2] / lay.w, area[3] / lay.h, 1);
    if (!(fs > 0)) return;
    var x0 = area[0] + (area[2] - lay.w * fs) / 2, y0 = area[1];
    var k = unit * fs, sc = scaleOf(k), px = sc.px;
    if (!LOD.rows(2 * lh, px) || flowNodes >= FLOW_MAX_NODES) return;
    var g = el("g", { transform: "translate(" + x0 + "," + y0 + ") scale(" + fs + ")", "class": "activity" }, parent);
    // A click on the activity outside its nodes picks its method.
    var owner = keyElement(found.m);
    g.__pick = pickOf(null, owner, null);
    var showText = LOD.text(sc.font) === "text";
    var wx = at.x + x0 * unit, wy = at.y + y0 * unit;
    var visible = function (ux, uy, uw, uh) { return D.visible(wx + ux * k, wy + uy * k, uw * k, uh * k, view); };
    // Shapes around the whole screen are left out: deep inside, the outer
    // ones are millions of pixels large, and their dashes and strokes cost
    // the browser seconds.
    var around = function (ux, uy, uw, uh) { return D.covers(wx + ux * k, wy + uy * k, uw * k, uh * k, view); };
    var fr = lay.frame;
    if (!around(fr[0], fr[1], fr[2], fr[3])) D.rect(g, fr[0], fr[1], fr[2], fr[3], { rx: p, "class": "act-frame" });
    if (showText && visible(fr[0], fr[1], fr[2], 2 * lh)) {
      D.text({ x: fr[0] + p, y: fr[1] + lh, "class": "line act-title" }, g, "act " + title + (a.truncated ? " (incomplete)" : ""), Math.floor((fr[2] - 2 * p) / cw));
      if (!found.bare) alsoLines(a).forEach(function (l, q) {
        D.text({ x: fr[0] + p, y: fr[1] + (q + 2) * lh, "class": "line act-text act-also" }, g, l, Math.floor((fr[2] - 2 * p) / cw));
      });
    }
    flowNodes += 2;
    lay.regions.forEach(function (r) {
      r.boxes.forEach(function (b) {
        if (visible(b[0], b[1], b[2], b[3]) && !around(b[0], b[1], b[2], b[3])) D.rect(g, b[0], b[1], b[2], b[3], { rx: p, "class": "act-region" });
      });
      // The exception's edge, with a zigzag where it leaves the region.
      var q0 = r.pts[0], q1 = r.pts[1], dz = Math.min(q1[1] - q0[1], 2 * lh), my = q0[1] + dz / 2, z = dz / 4;
      var pts = [q0, [q0[0], my - z], [q0[0] + z, my], [q0[0] - z, my], [q0[0], my + z]].concat(r.pts.slice(1));
      D.line(g, D.flat(pts), "act-exception", { end: "m-flow" });
      // The exceptions beside the last piece, just above the handler.
      var last = r.pts[r.pts.length - 1];
      if (showText) {
        var at = r.left ? { x: last[0] - p - lh / 2, y: last[1] - p, "text-anchor": "end" } : { x: last[0] + p + lh / 2, y: last[1] - p };
        at["class"] = "line act-guard";
        D.text(at, g, r.text, r.cols);
      }
      flowNodes += 3 + r.boxes.length;
    });
    (lay.brackets || []).forEach(function (b) {
      if (flowNodes >= FLOW_MAX_NODES || !visible(b.x, b.y, metrics.padding, b.h)) return;
      flowNodes++;
      drawBracket(b, a.nodes[b.v][8], g);
    });
    (lay.around ? lay.around.ends : []).forEach(function (e) {
      flowNodes++;
      drawActivityNode([e[0], null, null, null, [], [], null], e[1], g, showText, null);
    });
    lay.edges.forEach(function (e) {
      if (flowNodes >= FLOW_MAX_NODES) return;
      var x1 = Infinity, y1 = Infinity, x2 = -Infinity, y2 = -Infinity;
      e.pts.forEach(function (q) { x1 = Math.min(x1, q[0]); y1 = Math.min(y1, q[1]); x2 = Math.max(x2, q[0]); y2 = Math.max(y2, q[1]); });
      if (!visible(x1, y1, x2 - x1, y2 - y1)) return;
      flowNodes += e.guard && showText ? 2 : 1;
      drawFlowEdge(e, a.nodes[e.to], g, showText, 0, 0);
    });
    lay.nodes.forEach(function (nn, i) {
      if (flowNodes >= FLOW_MAX_NODES || !visible(nn.x - nn.w / 2, nn.y - nn.h / 2, nn.w, nn.h)) return;
      flowNodes += 2;
      var inner = { h: found.h, chain: chain, path: path + "/" + i, unit: k, at: { x: wx, y: wy }, view: view };
      // A call that makes a request leaves what intercepts its handler to the
      // handler's activity; at any other call that stands beside it.
      inner.offered = a.aspects && a.aspects.requests && a.aspects.requests.indexOf(i) >= 0;
      inner.pick = nodePick(a.nodes[i], inner.path, owner);
      var oa = openArea(nn);
      nodeRects[inner.path] = [wx + oa[0] * k, wy + oa[1] * k, oa[2] * k, oa[3] * k];
      var open = showText ? opening(a.nodes[i], nn, inner) : null;
      if (!open || !around(nn.x - nn.w / 2, nn.y - nn.h / 2, nn.w, nn.h)) {
        drawActivityNode(a.nodes[i], nn, g, showText && !open, inner.pick);
        if (open) drawTag(a.nodes[i], nn, g).__pick = inner.pick;
      }
      if (open) open();
      if (a.nodes[i][0] === "pipeline" && showText) pipelineOpenings(a.nodes[i], nn, inner);
      if (a.nodes[i][0] === "creation") creationCalls(a.nodes[i], nn, inner, g, showText, around);
    });
    lay.objects.forEach(function (o) {
      if (flowNodes >= FLOW_MAX_NODES || !visible(o.x, o.y, o.w, o.h)) return;
      flowNodes += 3;
      var nn = lay.nodes[o.node], ef = o.text.effect;
      var cy = o.y + (ef ? 0.95 * metrics.line_height : o.h / 2);
      var half = nn.w / 2;
      // Where more stands beside a node than it is high, the lines end at it.
      var ny = Math.max(nn.y - nn.h / 2 + p / 2, Math.min(nn.y + nn.h / 2 - p / 2, cy));
      var line = o.input ? [o.x + o.w, cy, nn.x - half, ny] : [nn.x + half, ny, o.x, cy];
      if (ef) {
        D.poly("line", g, [line[0], line[1], line[2], line[3]], { "class": "act-ext" + (ef[4] & 1 ? " deep" : ""), "marker-end": "url(#m-ext)" });
        drawEffect(o, g, showText, px);
      } else if (o.text.more) {
        if (showText) D.text({ x: o.x + o.w / 2, y: cy + f / 2 - 2, "class": "line act-effect-tech", "text-anchor": "middle" }, g, "+ " + o.text.more + " more", OBJECT_COLS).__pick = nodePick(a.nodes[o.node], path + "/" + o.node, owner);
      } else {
        D.poly("line", g, [line[0], line[1], line[2], line[3]], { "class": "act-data", "marker-end": "url(#m-data)" });
        D.rect(g, o.x, o.y, o.w, o.h, { "class": "act-object" });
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
        var all = pickOf(path + ":" + found.h + ":" + found.m + "/effects", owner, null);
        if (all) all.effects = o.text.effects;
        if (showText) D.text({ x: o.x + o.w / 2, y: o.y + o.h / 2 + f / 2 - 2, "class": "line act-effect-tech", "text-anchor": "middle" }, g, "+ " + o.text.more + " more", OBJECT_COLS).__pick = all;
        return;
      }
      var pick = has(owner) ? { node: path + ":" + found.h + ":" + found.m + "/pin" + index, element: owner, go: null, param: { i: index, type: o.text } } : null;
      D.rect(g, o.x, o.y, o.w, o.h, { "class": "act-param" + mark(pick) }).__pick = pick;
      if (showText) objectText(o, g, pick);
    });
  }

  function drawActivityNode(nd, nn, g, showText, pick) {
    var lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var x = nn.x, y = nn.y, w = nn.w, h = nn.h, kind = nd[0];
    if (nn.upright) { drawUpright(nn, nd[8], g, showText, pick); return; }
    if (kind === "pipeline") { drawPipeline(nd, nn, g, showText, pick); drawBlockPorts(nn, g, pick); return; }
    if (kind === "creation") { drawCreation(nd, nn, g, showText, pick); if (nd[3] !== "step") drawBlockPorts(nn, g, pick); return; }
    if (kind === "port") { if (nd[2] !== "inner") D.rect(g, x - w / 2, y - h / 2, w, h, { "class": "act-port" }).__pick = pick; return; }
    if (kind === "initial") { D.circle(g, x, y, h / 2, { "class": "act-initial" }).__pick = pick; return; }
    if (kind === "final" || kind === "return") {
      D.circle(g, x, y, h / 2, { "class": "act-final" + mark(pick) }).__pick = pick;
      D.circle(g, x, y, h / 4, { "class": "act-initial" }).__pick = pick;
      if (kind === "return" && showText && returnLabel(nd)) {
        D.text({ x: x + h / 2 + p, y: y + f / 2 - 2, "class": "line act-return" }, g, returnLabel(nd), ACTIVITY_COLS).__pick = pick;
      }
      return;
    }
    if (kind === "flow_final") {
      var c = h / 2 * Math.SQRT1_2;
      D.circle(g, x, y, h / 2, { "class": "act-final" + mark(pick) }).__pick = pick;
      D.poly("path", g, [[x - c, y - c, x + c, y + c], [x - c, y + c, x + c, y - c]], { "class": "act-cross" }).__pick = pick;
      return;
    }
    if (kind === "fork" || kind === "join") {
      D.rect(g, x - w / 2, y - h / 2, w, h, { "class": "act-bar" + mark(pick) }).__pick = pick;
      if (showText && nd[2]) D.text({ x: x + w / 2 + p, y: y + f / 2 - 2, "class": "line act-guard" }, g, "waits: " + nd[2], ACTIVITY_COLS).__pick = pick;
      return;
    }
    if (kind === "merge" || kind === "decision") {
      D.poly("path", g, [x, y - h / 2, x + w / 2, y, x, y + h / 2, x - w / 2, y, x, y - h / 2], { "class": "act-decision" + mark(pick) }).__pick = pick;
      if (kind === "decision" && showText) {
        var lines = nd[6] ? ["computed" + (has(nd[1]) ? " (line " + nd[1] + ")" : "")] : conditionLines(nd);
        // Left of it where its right corner leads back to a loop's head.
        var at = nn.left ? { x: x - w / 2 - p, "text-anchor": "end" } : { x: x + w / 2 + p };
        at["class"] = "line act-guard" + (nd[6] ? " computed" : "");
        lines.forEach(function (l, q) {
          at.y = y - p - (lines.length - 1 - q) * lh;
          D.text(at, g, l).__pick = pick;
        });
      }
      return;
    }
    var cls = kind === "object" ? "act-object" : "act-node kind-" + kind + (nd[8] ? aspectClass(nd[8]) : endsAll(nd) ? " ends" : "");
    // UML's accept event action (a notch on the left) and send signal
    // action (a point on the right).
    if (kind === "receive" || kind === "send") {
      var n = h / 2, l = x - w / 2, r = x + w / 2, t = y - h / 2, b = y + h / 2;
      var pts = kind === "receive" ? [l, t, r, t, r, b, l, b, l + n, y, l, t] : [l, t, r - n, t, r, y, r - n, b, l, b, l, t];
      D.poly("path", g, pts, { "class": cls + mark(pick) }).__pick = pick;
    } else {
      D.rect(g, x - w / 2, y - h / 2, w, h, { rx: kind === "object" ? 0 : p, "class": cls + mark(pick) }).__pick = pick;
    }
    var rows = nodeRows(nd);
    if (showText) {
      rows.forEach(function (r, q) {
        D.text({ x: r.list ? x - w / 2 + 2 * p : x, y: y - (rows.length * lh) / 2 + lh * (q + 1) + f * 0.15 - lh / 2, "class": "line act-text" + (nd[8] && !r.cls ? " act-aspect-text" + aspectClass(nd[8]) : r.cls), "text-anchor": r.list ? "start" : "middle" }, g, r.text, ACTIVITY_COLS).__pick = pick;
      });
    }
    // A call behaviour action has the rake, if there is something to call.
    if (kind === "action" && (has(nd[3]) || has(nd[6] && nd[6][0]) || nd.cross)) {
      var rx = x + w / 2 - p, ry = y + h / 2 - p;
      D.curve(g, "M" + (rx - 6) + "," + ry + "v-4h8v4M" + (rx - 2) + "," + (ry - 4) + "v-4", [rx - 6, ry - 8, 8, 8], { "class": "act-rake" + (nd[8] ? aspectClass(nd[8]) : "") }).__pick = pick;
    }
  }

  // ---- Pipelines ----

  // A pipeline (elements that go through a chain of operators) is a tube with its
  // steps one below the other, each a filter, and the data between them
  // as object nodes on an object flow: [header, ins, outs, [in type,
  // steps, effects]], each step [label, chips, note, out type,
  // style, ref, receive, effects, end]. Its geometry depends on the node alone and
  // is the same at every zoom level: zooming in only fills in what is
  // too small to read before (grey bars), and a lambda's body opens in
  // the room its filter keeps for it.
  var PIPE_BODY_LINES = 7, PIPE_RECEIVE = 2;

  function pipelineGeometry(nd) {
    if (nd.__pipe) return nd.__pipe;
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding;
    var x = nd[6], steps = x[1];
    var cols = Math.max(24, (nd[2] || "").length + 4);
    steps.forEach(function (st) {
      var line = st[0].length + 2;
      st[1].forEach(function (c) { line += c[1].length + 3; });
      cols = Math.max(cols, line, (st[2] || "").length + 2);
    });
    cols = Math.min(cols, 2 * ACTIVITY_COLS);
    var fw = cols * cw + 2 * p, tw = fw + 6 * cw;
    var objH = 1.5 * lh, gap = 1.1 * lh, head = 2 * lh, foot = 1.2 * lh;
    var types = [x[0]].concat(steps.map(function (st) { return st[3] || "…"; }));
    var ow = 0;
    types.forEach(function (t) { ow = Math.max(ow, (t.length + 3) * cw); });
    var y = head, parts = { objects: [], filters: [] };
    parts.objects.push([y, types[0]]);
    y += objH;
    steps.forEach(function (st, j) {
      y += gap;
      var fh = 2.9 * lh + (has(st[5]) ? PIPE_BODY_LINES * lh : 0) + (st[6] ? PIPE_RECEIVE * lh : 0);
      parts.filters.push([y, fh, st]);
      y += fh + gap;
      parts.objects.push([y, types[j + 1]]);
      y += objH;
    });
    var g = { size: [tw, y + foot], fw: fw, ow: ow, objH: objH, gap: gap, parts: parts };
    nd.__pipe = g;
    return g;
  }

  // The area of step `j`'s lambda body, in the activity's units.
  function pipelineBody(nd, nn, f) {
    var lh = metrics.line_height, p = metrics.padding, geo = pipelineGeometry(nd);
    var x0 = nn.x - geo.fw / 2, y0 = nn.y - nn.h / 2 + f[0];
    var rh = f[2][6] ? PIPE_RECEIVE * lh : 0;
    return [x0 + p, y0 + 2.7 * lh, geo.fw - 2 * p, f[1] - 2.7 * lh - p - rh];
  }

  // The guards of the edges out of each decision stand where the edges
  // leave it, not where they arrive: beside the piece that turns left or
  // right, and the one that goes straight on on the side no other takes.
  function guardsAtStart(edges) {
    var p = metrics.padding, lh = metrics.line_height, by = {};
    edges.forEach(function (e) {
      if (e.guard && !e.label && has(e.from)) (by[e.from] = by[e.from] || []).push(e);
    });
    Object.keys(by).forEach(function (u) {
      var out = by[u], used = {};
      var side = function (e) {
        var x0 = e.pts[0][0];
        for (var i = 1; i < e.pts.length; i++) if (Math.abs(e.pts[i][0] - x0) > 1e-6) return e.pts[i][0] < x0 ? -1 : 1;
        return 0;
      };
      out.forEach(function (e) { e.side = side(e); used[e.side] = true; });
      out.forEach(function (e) { e.side = e.side || (used[1] ? -1 : 1); });
      // Two guards on one side would cover each other: those stand where
      // their edges end, as guards without a place of their own do.
      var count = {};
      out.forEach(function (e) { count[e.side] = (count[e.side] || 0) + 1; });
      out.forEach(function (e) {
        if (count[e.side] > 1) return;
        var s = e.side, q = e.pts[0];
        e.label = [q[0] + s * p, q[1] + GUARD_BELOW * lh];
        if (s < 0) e.anchor = "end";
      });
    });
  }

  // How far below the node its edge leaves the foot of a guard stands, in
  // lines: a turn of the edge runs below the text, not through it.
  var GUARD_BELOW = 0.8;
  // How many lines down each piece of an edge a guard looks for a place.
  var GUARD_LINES = 40;

  // Each guard stands where neither a node nor what stands beside one nor
  // an edge nor another guard covers it, if there is such a place: at the
  // start of its edge (see guardsAtStart), at its end or where it turns down
  // for the first time, right or left of it, else further down it. Others of a row of nodes may be higher
  // than the one at the edge, so it may also stand beside the row (`row`:
  // its top and bottom). In a group there are no rows.
  function placeGuards(lay, nodes, row, leaves) {
    if (!lay.edges.some(function (e) { return e.guard; })) return;
    var p = metrics.padding, lh = metrics.line_height, boxes = {}, clear = {}, placed = {}, lower = [];
    // Columns as wide as the widest guard: what is near a guard is in the
    // one or two that it stands in. Few nodes need no more than one.
    var wide = Object.keys(lay.nodes).length + lay.objects.length < 50 ? Infinity : guardWidth({ length: ACTIVITY_GUARD_COLS });
    var columns = function (x, w) {
      var out = [];
      for (var k = Math.floor(x / wide); k <= Math.floor((x + w) / wide); k++) out.push(k);
      return out;
    };
    var box = function (m) { columns(m.x - m.w / 2, m.w).forEach(function (k) { (boxes[k] || (boxes[k] = [])).push(m); }); };
    standing(nodes, lay).forEach(box);
    var between = betweenEdges(lay.edges);
    (lay.borders || []).forEach(function (o) { box({ x: o.x + o.w / 2, y: o.y + o.h / 2, w: o.w, h: o.h }); });
    // The first free place further down a piece of the edge, line by line.
    var further = function (e, free) {
      for (var i = 1; i < e.pts.length; i++) {
        var a = e.pts[i - 1], b = e.pts[i], lines = Math.min(GUARD_LINES, (b[1] - a[1]) / lh);
        for (var l = 1; l < lines; l++) for (var s = 0; s < 2; s++) {
          var c = [a[0] + (s ? -p : p), a[1] + (l + GUARD_BELOW) * lh, s ? "end" : undefined, true];
          if (free(c)) return c;
        }
      }
      return null;
    };
    lay.edges.forEach(function (e) {
      if (!e.guard) return;
      var w = guardWidth(e.guard), end = e.pts[e.pts.length - 1], at = [];
      if (e.label) at.push([e.label[0], e.label[1], e.anchor, true]);
      if (e.label && row) at.push([e.label[0], row(e.from)[1] + GUARD_BELOW * lh, e.anchor, true]);
      [p, -p].forEach(function (dx) {
        var side = dx < 0 ? "end" : undefined;
        if (!row || !leaves(e.to)) {
          at.push([end[0] + dx, end[1] - p, side]);
          if (row) at.push([end[0] + dx, row(e.to)[0] - p, side]);
        }
        for (var i = e.pts.length > 3 ? 2 : 0; i >= 0; i -= 2) at.push([e.pts[i][0] + dx, e.pts[i][1] + GUARD_BELOW * lh, side, true]);
      });
      var from = function (c) { return c[2] ? c[0] - w : c[0]; };
      var free = function (c) {
        var x = from(c), y = Math.round(c[1] / lh), text = [[x, c[1] - 0.8 * lh], [x + w, c[1] + 0.2 * lh]];
        return (!row || leaves(0) || x >= lay.frame[0] && x + w <= lay.frame[0] + lay.frame[2]) && between(text) && columns(x, w).every(function (k) {
          return (clear[k] || (clear[k] = clearOf(boxes[k] || [])))(text) && [y - 1, y, y + 1].every(function (l) {
            return (placed[k + ":" + l] || []).every(function (o) { return o === mine || o[0] >= x + w || o[0] + o[1] <= x || Math.abs(o[2] - c[1]) >= 0.8 * lh; });
          });
        });
      };
      var c = at.find(free) || further(e, free) || at[0];
      if (!c) return;
      var mine = [from(c), w, c[1]];
      var put = function () {
        columns(mine[0], w).forEach(function (k) {
          var key = k + ":" + Math.round(mine[2] / lh);
          (placed[key] || (placed[key] = [])).push(mine);
        });
      };
      put();
      e.label = c.slice(0, 2);
      e.anchor = c[2];
      // Below what it starts at, it gets some space if there is some: text is
      // higher in some browsers.
      if (c[3]) lower.push(function () {
        var l = [c[0], c[1] + 0.2 * lh, c[2]];
        if (!free(l)) return;
        mine[2] = e.label[1] = l[1];
        put();
      });
    });
    lower.forEach(function (down) { down(); });
  }

  // The width of a guard as it is drawn.
  function guardWidth(text) { return (Math.min(ACTIVITY_GUARD_COLS, text.length) + 2) * metrics.char_width; }

  // An edge of a flow, moved by (ox, oy): its arrow ends on the port of a
  // block it leads to, not under it; its guard stands at `label` where it
  // has one, else beside its last piece, just above the node it leads to.
  // A plain edge (a loop's [done], which goes on outside it) has no
  // arrow, nor has one into the frame of a step, or out of it, where the
  // flow goes on inside or outside.
  function drawFlowEdge(e, target, g, showText, ox, oy) {
    var p = metrics.padding, pts = e.pts.map(function (q) { return [ox + q[0], oy + q[1]]; });
    var end = pts[pts.length - 1];
    // The flow runs on through the frame of a step without a break.
    var plain = e.plain || target && target[0] === "creation" && target[3] === "step";
    if (!plain && target && blockPorts(target) && pts.length > 1 && pts[pts.length - 2][1] < end[1]) {
      end = [end[0], end[1] - 0.35 * metrics.line_height];
      pts[pts.length - 1] = end;
    }
    D.line(g, D.flat(pts), "act-edge", plain ? {} : { end: "m-flow" });
    if (!e.guard || !showText) return;
    var at = e.label ? { x: ox + e.label[0], y: oy + e.label[1] } : { x: end[0] + p, y: end[1] - p };
    if (e.anchor) at["text-anchor"] = e.anchor;
    at["class"] = "line act-guard";
    D.text(at, g, "[" + e.guard + "]", ACTIVITY_GUARD_COLS);
  }

  // Whether a node is a block with ports: a pipeline or a block that
  // creates an object (not its steps).
  function blockPorts(nd) {
    return nd[0] === "pipeline" || nd[0] === "creation" && nd[3] !== "step";
  }

  // The ports where the flow enters a block (a pipeline, a block that
  // creates an object) and leaves it: in the middle of its top and bottom.
  function drawBlockPorts(nn, g, pick) {
    var q = 0.7 * metrics.line_height;
    D.rect(g, nn.x - q / 2, nn.y - nn.h / 2 - q / 2, q, q, { "class": "act-port" }).__pick = pick;
    D.rect(g, nn.x - q / 2, nn.y + nn.h / 2 - q / 2, q, q, { "class": "act-port" }).__pick = pick;
  }

  function drawPipeline(nd, nn, g, showText, pick) {
    var cw = metrics.char_width, lh = metrics.line_height, p = metrics.padding, f = metrics.font_size;
    var geo = pipelineGeometry(nd), top = nn.y - nn.h / 2, left = nn.x - nn.w / 2;
    var bars = [], bar = function (bx, by, n) { bars.push([bx, by, Math.max(2, n) * cw * 0.9]); };
    D.rect(g, left, top, nn.w, nn.h, { rx: 2 * p, "class": "act-node kind-pipeline" + mark(pick) }).__pick = pick;
    if (showText) D.text({ x: left + p, y: top + 1.25 * lh, "class": "line act-text pipe-head" }, g, nd[2] || "", Math.floor((nn.w - 2 * p) / cw)).__pick = pick;
    else bar(left + p, top + 1.25 * lh, (nd[2] || "").length);
    var objs = geo.parts.objects, fx = nn.x - geo.fw / 2;
    objs.forEach(function (o, j) {
      var oy = top + o[0];
      if (j > 0) {
        var prev = geo.parts.filters[j - 1];
        D.poly("line", g, [nn.x, top + prev[0] + prev[1], nn.x, oy], { "class": "act-data", "marker-end": "url(#m-data)" });
      }
      if (j < geo.parts.filters.length) {
        D.poly("line", g, [nn.x, oy + geo.objH, nn.x, top + geo.parts.filters[j][0]], { "class": "act-data", "marker-end": "url(#m-data)" });
      }
      D.rect(g, nn.x - geo.ow / 2, oy, geo.ow, geo.objH, { "class": "act-object" }).__pick = pick;
      if (showText) D.text({ x: nn.x, y: oy + geo.objH / 2 + f / 2 - 2, "class": "line act-text", "text-anchor": "middle" }, g, o[1], OBJECT_COLS).__pick = pick;
      else bar(nn.x - o[1].length * cw * 0.45, oy + geo.objH / 2 + f / 2 - 2, o[1].length);
    });
    geo.parts.filters.forEach(function (fl) {
      var st = fl[2], fy = top + fl[0], style = st[4] ? " " + st[4] : "";
      D.rect(g, fx, fy, geo.fw, fl[1], { rx: p, "class": "pipe-filter" + style }).__pick = pick;
      var ty = fy + 1.15 * lh, tx = fx + p;
      if (showText) {
        D.text({ x: tx, y: ty, "class": "line act-text pipe-label" + style }, g, st[0], 2 * ACTIVITY_COLS).__pick = pick;
        tx += (st[0].length + 1.5) * cw;
        st[1].forEach(function (c) {
          var w = (c[1].length + 2) * cw;
          D.rect(g, tx, ty - 0.95 * lh, w, 1.3 * lh, { rx: 0.65 * lh, "class": "pipe-chip " + c[0] }).__pick = pick;
          D.text({ x: tx + w / 2, y: ty, "class": "line act-text pipe-chip-text", "text-anchor": "middle" }, g, c[1], 2 * ACTIVITY_COLS).__pick = pick;
          tx += w + cw;
        });
        if (st[2]) D.text({ x: fx + p, y: fy + 2.3 * lh, "class": "line act-reaches" }, g, st[2], Math.floor((geo.fw - 2 * p) / cw)).__pick = pick;
      } else {
        bar(tx, ty, st[0].length);
        if (st[2]) bar(tx, fy + 2.3 * lh, st[2].length);
      }
      if (has(st[5])) {
        var b = pipelineBody(nd, nn, fl);
        D.rect(g, b[0], b[1], b[2], b[3], { rx: p / 2, "class": "pipe-body" }).__pick = pick;
        if (!showText) for (var q = 0; q < 3; q++) bar(b[0] + p, b[1] + (q + 1.4) * lh, (geo.fw / cw) * (0.8 - q * 0.2));
      }
      if (st[6]) drawReceive(st[6], nn.x, fy + fl[1] - p - PIPE_RECEIVE * lh / 2, g, showText, bar, pick);
    });
    if (bars.length) D.bars(g, bars, f, "bars pipe-bars");
  }

  // What a step that calls and waits receives, as a UML accept event
  // action (a box with a notch on its left), centred at (cx, cy).
  function drawReceive(text, cx, cy, g, showText, bar, pick) {
    var cw = metrics.char_width, lh = metrics.line_height, f = metrics.font_size;
    var w = (text.length + 4) * cw, h = 1.4 * lh, x = cx - w / 2, y = cy - h / 2, n = h / 2;
    var d = "M" + x + "," + y + "H" + (x + w) + "V" + (y + h) + "H" + x + "L" + (x + n) + "," + cy + "Z";
    D.curve(g, d, [x, y, w, h], { "class": "act-node kind-accept" }).__pick = pick;
    if (showText) D.text({ x: cx + n / 2, y: cy + f / 2 - 2, "class": "line act-text", "text-anchor": "middle" }, g, text, 2 * ACTIVITY_COLS).__pick = pick;
    else bar(cx - text.length * cw * 0.45, cy + f / 2 - 2, text.length);
  }

  // Opens the body of each lambda of a pipeline in the room its filter
  // keeps for it, once that room is large enough (see activityOpening).
  function pipelineOpenings(nd, nn, inner) {
    pipelineGeometry(nd).parts.filters.forEach(function (fl, j) {
      var st = fl[2];
      if (!has(st[5])) return;
      var area = pipelineBody(nd, nn, fl);
      if (!bigEnough(area, inner.unit)) return;
      var sub = { h: inner.h, chain: inner.chain, path: inner.path + "/s" + j, unit: inner.unit, at: inner.at, view: inner.view };
      var body = keyElement(refKey(st[5]));
      sub.pick = pickOf(sub.path, has(body) ? body : inner.pick && inner.pick.element, "zoom");
      nodeRects[sub.path] = [inner.at.x + area[0] * inner.unit, inner.at.y + area[1] * inner.unit, area[2] * inner.unit, area[3] * inner.unit];
      var open = activityOpening(refFile(inner.h, st[5]), refKey(st[5]), "λ", area, sub);
      if (open) open();
    });
  }

  // ---- Creating objects ----

  // A block that creates an object (a builder, setters on a new object)
  // is a frame "✎ Create <type>" that the flow enters and leaves by a
  // port, with a step per attribute, "attribute ← value" ("+=" where it adds
  // elements), in the order of the code: [title, ins, outs, parts], each
  // part ["step", attribute, value, calls, tail, uses, op], ["call",
  // call], ["guard", condition, [[guard, parts], …]] or ["loop",
  // attribute, op, head, items] for a loop that adds to the attribute,
  // its body ["call", call] and ["test", condition, on, back]. Inside, the
  // parts are a flow of their own, laid out and drawn as any activity: a
  // step whose value calls something is a frame "attribute ←" holding
  // those calls, drawn and opened as anywhere else; a call that feeds
  // several steps stands before them, its result flowing into each. Its
  // geometry, in the node's own units from its top left, is the same at
  // every zoom level.

  // A call in a block: an internal step of one call stands for that call,
  // with the rake where it opens an activity.
  function creationCall(nd) {
    var x = nd[6];
    if (nd[0] === "internal" && x[2].length === 1 && !x[1].length) {
      return { label: x[2][0][0], ref: x[2][0][1], nd: [has(x[2][0][1]) ? "action" : "step", nd[1], x[2][0][0], null, [], [], x[2][0][1]] };
    }
    return { nd: nd };
  }

  // The flow of a block's parts: its nodes (a port first and last, the
  // calls as `creationCall` gives them, steps, conditions, loops and the
  // frames of steps that hold calls) and edges, as an activity has them,
  // and where the result of each call that feeds several steps goes:
  // [call, node, the call in the node's frame that uses it or -1].
  function creationFlow(parts) {
    var nodes = [["port", null, "inner", null, [], [], null]], edges = [], calls = {}, shared = [], data = [];
    var add = function (nd) { nodes.push(nd); return nodes.length - 1; };
    var link = function (ends, to) { ends.forEach(function (e) { edges.push([e[0], to, has(e[1]) ? e[1] : null]); }); };
    var call = function (nd, ends) {
      var c = creationCall(nd), i = add(c.label ? ["step", c.nd[1], c.label, null, [], [], null] : c.nd);
      calls[i] = c;
      link(ends, i);
      return i;
    };
    var seq = function (list, ends) {
      list.forEach(function (part) { ends = one(part, ends); });
      return ends;
    };
    var one = function (part, ends) {
      var i;
      if (part[0] === "call") {
        i = call(part[1], ends);
        shared.push(i);
        return [[i]];
      }
      if (part[0] === "guard") {
        var d = add(["decision", null, part[1] || "…", null, [], [], false]), out = [];
        link(ends, d);
        part[2].forEach(function (b) {
          var guard = b[0] === "false" ? "else" : b[0] === "true" ? part[1] || "…" : b[0];
          out = out.concat(seq(b[1], [[d, guard]]));
        });
        var m = add(["merge", null, null, null, [], [], null]);
        link(out, m);
        return [[m]];
      }
      if (part[0] === "loop") {
        i = add(["creation", null, part[1] + " " + part[2], "step", [], [], [["body", part[3], part[4]]]]);
      } else if (part[0] === "body") {
        var head = add(["loop", null, part[1], null, [], [], null]), last = [[head]];
        link(ends, head);
        part[2].forEach(function (it) {
          if (it[0] === "call") { last = [[call(it[1], last)]]; return; }
          var t = add(["decision", null, it[1] || "…", null, [], [], false]);
          link(last, t);
          edges.push([t, head, it[3] || null]);
          last = [[t, it[2]]];
        });
        link(last, head);
        return [[head, "done"]];
      } else if (!part[3].length) {
        var value = part[2], k = Array.isArray(value) ? value[0] : null;
        var text = k !== null ? creationSharedLabel(nodes, shared, calls, k) : has(value) ? value : "";
        i = add(["step", null, part[1] + " " + (part[6] || "←") + " " + text, null, [], [], null]);
        if (k !== null) data.push([k, i]);
      } else {
        var rest = part[4] || (part[2] && part[2] !== "computed" ? null : part[2]);
        var inside = part[3].map(function (nd) { return ["call", nd]; });
        i = add(["creation", null, part[1] + " " + (part[6] || "←") + (rest ? " " + rest : ""), "step", [], [], inside]);
      }
      part[5] && part[5].forEach(function (u) { if (u[0] === -1 || part[0] === "step") data.push([u[1], i, u[0]]); });
      link(ends, i);
      return [[i]];
    };
    var ends = seq(parts, [[0]]), exit = add(["port", null, "inner", null, [], [], null]);
    link(ends, exit);
    // The port out lies below all, as a handler below what it protects.
    var all = [];
    for (var v = 0; v < exit; v++) all.push(v);
    return { a: { nodes: nodes, edges: edges, regions: [[all, exit]], params: [], result: null }, calls: calls, shared: shared, data: data };
  }

  function creationSharedLabel(nodes, shared, calls, k) {
    var i = shared[k];
    return has(i) ? calls[i].label || nodeText(nodes[i])[0] || "…" : "…";
  }

  // The layout of a block: its flow laid out as an activity, cut to the
  // ports, which lie on its top and bottom edges, in its middle.
  function creationGeometry(nd) {
    if (nd.__creation) return nd.__creation;
    var lh = metrics.line_height, cw = metrics.char_width, p = metrics.padding;
    var flow = creationFlow(nd[6]), lay = activityLayout(flow.a);
    var nodes = lay.nodes, top = nodes[0], bottom = nodes[nodes.length - 1], exit = nodes.length - 1;
    var cx = top.x, left = cx, right = cx;
    // The port out in the middle too: the edges into it turn below their
    // last node.
    if (bottom.x !== cx) {
      lay.edges.forEach(function (e) {
        if (e.to !== exit) return;
        var pts = e.pts.slice(0, -1), last = pts[pts.length - 1], mid = bottom.y - 1.5 * lh;
        if (Math.abs(last[0] - cx) > 1e-6) pts.push([last[0], mid], [cx, mid]);
        pts.push([cx, bottom.y]);
        e.pts = pts;
      });
      bottom.x = cx;
    }
    // The edges meet the block's edge where its ports are, so that the
    // flow runs on through the frame of a step without a gap.
    lay.edges.forEach(function (e) {
      var first = e.pts[0], last = e.pts[e.pts.length - 1];
      if (Math.abs(first[0] - top.x) < 1e-6 && Math.abs(first[1] - (top.y + top.h / 2)) < 1e-6) first[1] = top.y;
      if (e.to === exit) last[1] = bottom.y;
    });
    nodes.forEach(function (n) { left = Math.min(left, n.x - n.w / 2); right = Math.max(right, n.x + n.w / 2); });
    lay.edges.forEach(function (e) { e.pts.forEach(function (q) { left = Math.min(left, q[0]); right = Math.max(right, q[0]); }); });
    var lanes = flow.data.length ? lh + (flow.shared.length + 1) * 1.2 * lh : 0, clear = 2 * lh;
    var title = ((nd[2] || "").length + 3) * cw + p;
    var half = Math.max(cx - left + clear, right - cx + clear + lanes, title + lh);
    var g = { lay: lay, flow: flow, dx: half - cx, dy: -top.y, size: [2 * half, bottom.y - top.y], right: right - cx };
    nd.__creation = g;
    return g;
  }

  function drawCreation(nd, nn, g, showText, pick) {
    var lh = metrics.line_height, p = metrics.padding, cw = metrics.char_width;
    var geo = creationGeometry(nd), left = nn.x - nn.w / 2, top = nn.y - nn.h / 2, ox = left + geo.dx, oy = top + geo.dy;
    var step = nd[3] === "step";
    D.rect(g, left, top, nn.w, nn.h, { rx: step ? p / 2 : p, "class": step ? "creation-attr" : "act-node kind-creation" + mark(pick) }).__pick = pick;
    if (showText) D.text({ x: left + p, y: top + 1.25 * lh, "class": "line act-text " + (step ? "creation-head" : "pipe-head") }, g, (step ? "" : "✎ ") + (nd[2] || ""), Math.floor((nn.w - 2 * p) / cw)).__pick = pick;
    var lay = geo.lay, a = geo.flow.a;
    var exit = a.nodes.length - 1;
    lay.edges.forEach(function (e) {
      // Into the port out of the block, which the block draws.
      drawFlowEdge(e, e.to === exit ? nd : a.nodes[e.to], g, showText, ox, oy);
    });
    lay.nodes.forEach(function (n, i) {
      if (geo.flow.calls[i]) return;
      var cn = { x: ox + n.x, y: oy + n.y, w: n.w, h: n.h, left: n.left };
      drawActivityNode(a.nodes[i], cn, g, showText, pick);
    });
    // The result of a call that feeds several steps flows into each.
    geo.flow.data.forEach(function (d) {
      var s = lay.nodes[geo.flow.shared[d[0]]], t = lay.nodes[d[1]];
      if (!s || !t) return;
      var lane = ox + lay.nodes[0].x + geo.right + lh + (d[0] + 1) * 1.2 * lh;
      var sx = ox + s.x + s.w / 2, sy = oy + s.y, tx = ox + t.x + t.w / 2, ty = oy + t.y - t.h / 2 + lh;
      // Into the call of a step's frame that uses it.
      var fr = a.nodes[d[1]], inner = d[2] >= 0 && fr[0] === "creation" ? creationGeometry(fr) : null, c = inner && inner.lay.nodes[d[2] + 1];
      if (c) {
        tx = ox + t.x - t.w / 2 + inner.dx + c.x + c.w / 2;
        ty = oy + t.y - t.h / 2 + inner.dy + c.y;
      }
      D.line(g, [sx, sy, lane, sy, lane, ty, tx, ty], "act-data creation-flow", { end: "m-data" });
    });
  }

  // Draws the calls of a block, each as anywhere else: it opens its
  // activity once large enough.
  function creationCalls(nd, nn, inner, g, showText, around) {
    var geo = creationGeometry(nd), ox = nn.x - nn.w / 2 + geo.dx, oy = nn.y - nn.h / 2 + geo.dy;
    geo.lay.nodes.forEach(function (n, i) {
      var cn = { x: ox + n.x, y: oy + n.y, w: n.w, h: n.h }, c = geo.flow.calls[i], nd2 = geo.flow.a.nodes[i];
      var sub = { h: inner.h, chain: inner.chain, path: inner.path + "/f" + i, unit: inner.unit, at: inner.at, view: inner.view, pick: inner.pick };
      if (nd2[0] === "creation") { creationCalls(nd2, cn, sub, g, showText, around); return; }
      if (!c) return;
      var call = c.nd;
      sub.pick = c.label ? pickOf(sub.path, has(c.ref) ? keyElement(refKey(c.ref)) : inner.pick && inner.pick.element, has(c.ref) ? "zoom" : null) : nodePick(c.nd, sub.path, inner.pick && inner.pick.element);
      var oa = openArea(cn);
      nodeRects[sub.path] = [inner.at.x + oa[0] * inner.unit, inner.at.y + oa[1] * inner.unit, oa[2] * inner.unit, oa[3] * inner.unit];
      var open = showText ? (c.label ? callOpening(call, cn, sub) : opening(c.nd, cn, sub)) : null;
      if (!open || !around(cn.x - cn.w / 2, cn.y - cn.h / 2, cn.w, cn.h)) {
        drawActivityNode(call, cn, g, showText && !open, sub.pick);
        if (open) drawTag(call, cn, g).__pick = sub.pick;
      }
      if (open) open();
    });
  }

  // A call of a block that opens the activity it calls, if it has one.
  function callOpening(call, cn, sub) {
    var area = openArea(cn);
    if (!has(call[6]) || !bigEnough(area, sub.unit)) return null;
    return activityOpening(refFile(sub.h, call[6]), refKey(call[6]), call[2], area, sub);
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
  // The targets that fill the screen around the one being drawn, outermost
  // first: a room entered deeper lists them (via), for the title.
  var filling = [];
  // The world rects of the drawn nodes of activities, by path.
  var nodeRects = {};
  // The tag's text, as a share of the text's size.
  var TAG_SCALE = T.flow.tag;

  // The area of a node below its tag, in its activity's units.
  function openArea(nn) {
    var lh = metrics.line_height, p = metrics.padding;
    var top = TAG_SCALE * lh + p / 4;
    return [nn.x - nn.w / 2 + p / 2, nn.y - nn.h / 2 + top, nn.w - p, nn.h - top - p / 2];
  }

  // Whether a node opens: once its area is wide enough on screen and the
  // tag that its text becomes is readable (see LOD.area).
  function bigEnough(area, unit) {
    var sc = scaleOf(unit);
    return LOD.area(area[2], sc.px) && area[3] > 0 && LOD.text(TAG_SCALE * sc.font) === "text";
  }

  // Whether something of `size` ([w, h]) fitted into `area` has rows high
  // enough on screen (see LOD.rows).
  function rowsShown(size, area, unit) {
    var fs = Math.min(area[2] / size[0], area[3] / size[1], 1);
    return LOD.rows(2 * metrics.line_height, unit * fs * cam.k);
  }

  // What node `nd` (at `nn`) draws inside: a function that draws it, or
  // null if it stays closed.
  function opening(nd, nn, inner) {
    var kind = nd[0], area = openArea(nn);
    // The activity in another map loads once the node is drawn, so that it
    // is there when the node is large enough to show it.
    if (nd.cross && nd.cross.h) activityIn(nd.cross.h, nd.cross.m);
    if (!bigEnough(area, inner.unit)) return null;
    if (kind === "action" && nd.cross) return nd.cross.h ? activityOpening(nd.cross.h, nd.cross.m, crossLabel(nd.cross), area, inner, true) : null;
    // An action on an object of a class below the method's own opens the
    // method's activity for that class, if it has one (its key third).
    if (kind === "action" && has(nd[6][0]) && has(nd[3])) return activityOpening(inMap(crossMap(inner.h), nd[6][0]), has(nd[6][2]) ? nd[6][2] : String(nd[3]), (nd[9] ? nd[9] + " " : "") + (nd[2] || ""), area, inner, inner.offered);
    if (kind === "lambda" && has(nd[6][0])) return activityOpening(refFile(inner.h, nd[6][0]), refKey(nd[6][0]), "λ", area, inner);
    if ((kind === "internal" || kind === "prepare") && nd[6][2] && nd[6][2].length && !endsAll(nd)) {
      var steps = nd[6][2];
      if (!rowsShown(stepsSize(steps).size, area, inner.unit)) return null;
      var t = { type: "steps", h: inner.h, steps: steps, chain: inner.chain };
      return function () { drawTarget(t, area, inner); };
    }
    return null;
  }

  // What a call that leaves for other maps (`list`, see crossTargets)
  // draws inside: the activity of each that offers it, side by side, each
  // with its map in its title, or null while none of them can show.
  function crossOpening(list, area, inner) {
    var gap = metrics.padding, w = (area[2] - gap * (list.length - 1)) / list.length;
    var opens = list.map(function (c, i) {
      return c.h ? activityOpening(c.h, c.m, crossLabel(c), [area[0] + i * (w + gap), area[1], w, area[3]], inner, true) : null;
    }).filter(Boolean);
    return opens.length ? function () { opens.forEach(function (o) { o(); }); } : null;
  }

  // The activity with key `m` in file `h`, drawn into `area`; `whole` with what
  // intercepts the whole method, which else stands at the call.
  function activityOpening(h, m, title, area, inner, whole) {
    var t = { type: "activity", h: h, m: m, title: title, chain: inner.chain, bare: !whole };
    if (inner.chain.indexOf(h + ":" + m) >= 0) t.type = "recursive";
    else {
      var found = activityIn(h, m, t.bare);
      if (!found || !rowsShown([found.layout.w, found.layout.h], area, inner.unit)) return null;
    }
    return function () { drawTarget(t, area, inner); };
  }

  // Draws what an opened node holds (`t`) into `area`, in a group of the
  // layer with its origin at the area's corner.
  function drawTarget(t, area, inner) {
    var X = inner.at.x + area[0] * inner.unit, Y = inner.at.y + area[1] * inner.unit;
    var W = area[2] * inner.unit, H = area[3] * inner.unit;
    var fills = t.type !== "recursive" && !(room && inner.path === room.path) && fillsScreen(X, Y, W, H);
    if (fills) entering = { ox: X, oy: Y, unit: inner.unit, w: area[2], h: area[3], path: inner.path, target: t, via: filling.slice() };
    var g = el("g", { transform: "translate(" + (X - cam.x) * cam.k + "," + (Y - cam.y) * cam.k + ") scale(" + inner.unit * cam.k + ")", "class": "act-inner" }, deep, inner.path);
    g.__pick = inner.pick || null;
    var local = { h: inner.h, chain: inner.chain, path: inner.path, unit: inner.unit, at: { x: X, y: Y }, view: inner.view };
    if (t.type === "recursive") {
      var f = metrics.font_size;
      D.text({ x: area[2] / 2, y: Math.min(area[3], f) * 0.9, "class": "line act-recursive", "text-anchor": "middle" }, g, "↻", 2);
    } else if (t.type === "steps") {
      drawSteps(t.steps, g, [0, 0, area[2], area[3]], local);
    } else if (t.type === "flow") {
      // The flow of a ref frame of a sequence (see refFrame).
      var model = targetModel(t);
      if (fills) filling.push(t);
      if (model) inFlowOf(t, function () { drawFlow(model, g, [0, 0, area[2], area[3]], inner.unit, local.at, inner.view, inner.path, t.method); });
      if (fills) filling.pop();
    } else {
      var found = activityIn(t.h, t.m, t.bare);
      if (fills) filling.push(t);
      if (found) drawActivity(found, g, [0, 0, area[2], area[3]], inner.unit, local.at, inner.view, t.title, t.chain, inner.path);
      if (fills) filling.pop();
    }
  }

  // Whether a rect (in the camera's units) covers the whole screen.
  function fillsScreen(x, y, w, h) {
    var s = size();
    return D.covers(x, y, w, h, { x: cam.x, y: cam.y, w: s.w / cam.k, h: s.h / cam.k });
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
      // The next room on the way that is drawn; a part of a path that is
      // no room (such as "q", the sequence of a behaviour) is passed.
      var parts = path.split("/"), next = null;
      for (var i = 2; i <= parts.length; i++) {
        var p = parts.slice(0, i).join("/");
        if ((here === null || p.length > here.length) && (nodeRects[p] || i === parts.length)) { next = p; break; }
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
    return D.text({ x: 0, y: f, "class": "line act-text act-tag" }, tg, (nodeText(nd)[0] || "") + (nd[7] && nd[8] ? " · " + oneLine(nd[7]) : ""), cols);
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
  function stepSecond(st) {
    if (st.cross) return (st.cross.length === 1 ? "→ " : st.cross.message ? "→ each of: " : "→ one of: ") + st.cross.map(crossLabel).join(" | ");
    return has(st[3]) ? endText(st[3]) : stepLeaves(st);
  }

  // The contracts by which a call of an internal step leaves, as a line.
  // "→" for its own effects, "⇣" for those further in, and how many more.
  function stepLeaves(st) {
    var list = st[2];
    if (!list || !list.length) return "";
    var items = list.filter(function (e) { return typeof e !== "number"; });
    var total = list.length > items.length ? list[list.length - 1] : items.length;
    var first = items[0], how = [certainty(first[4]), inThread(first[4]), first[1]].filter(has).join(" · ");
    var text = (first[4] & 1 ? "⇣ " : "→ ") + first[0] + (how ? " (" + how + ")" : "");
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
    var showText = LOD.text(scaleOf(k).font) === "text";
    steps.forEach(function (st, q) {
      var bx = z.boxes[q], y = bx.y, sh = bx.h, Y = wy + y * k;
      var shown = D.visible(wx, Y, sw * k, sh * k, view);
      if (q > 0 && shown) D.poly("line", sg, [sw / 2, y - gap + 2, sw / 2, y - 2], { "class": "act-edge", "marker-end": "url(#m-flow)" });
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
        // A call that leaves for other maps opens what offers it there:
        // side by side where several may (see crossOpening).
        var crossing = !has(st[1]) && st.cross ? st.cross : null;
        if (crossing) crossing.forEach(function (c) { if (c.h) activityIn(c.h, c.m); });
        var open = showText && has(st[1]) && bigEnough(sa, k) ? activityOpening(refFile(inner.h, st[1]), refKey(st[1]), st[0], sa, sub) : null;
        if (!open && crossing && showText && bigEnough(sa, k)) open = crossOpening(crossing, sa, sub);
        var big = D.covers(wx, Y, sw * k, sh * k, view);
        if (has(st[3]) && sub.pick) sub.pick.ends = [{ label: st[0], reason: st[3] }];
        if (!big) D.rect(sg, 0, y, sw, sh, { rx: p, "class": "act-node kind-step" + (has(st[1]) ? " helper" : "") + (has(st[3]) ? " ends" : "") + mark(sub.pick) }).__pick = sub.pick;
        if (open) {
          if (!big) drawTag(["step", null, crossing ? st[0] + " " + stepSecond(st) : st[0]], nn, sg).__pick = sub.pick;
          open();
        } else if (showText) {
          bx.rows.forEach(function (r, i) {
            D.text({ x: sw / 2, y: y + sh / 2 - (bx.rows.length * lh) / 2 + lh * (i + 1) + f * 0.15 - lh / 2, "class": "line act-text" + r.cls, "text-anchor": "middle" }, sg, r.text, ACTIVITY_COLS).__pick = sub.pick;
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
  function refFile(h, r) { return Array.isArray(r) ? inMap(crossMap(h), r[0]) : h; }
  function refKey(r) { return Array.isArray(r) ? r[1] : r; }

  // The method of the innermost activity of a chain ("file:key", …).
  function ownerOf(chain) {
    var last = chain && chain.length ? chain[chain.length - 1] : "";
    return keyElement(last.slice(last.indexOf(":") + 1));
  }

  function pickOf(node, element, go) {
    if (!has(element)) return null;
    // In another map's activity, the element is that map's: a double
    // click zooms there, but does not jump.
    return inOther ? { node: node, element: element, go: go === "jump" ? null : go, map: inOther } : { node: node, element: element, go: go };
  }

  // What a node of an activity picks: an action the method it calls, a
  // lambda its body, any other node the activity's method.
  function nodePick(nd, node, owner) {
    var p = nodePickOf(nd, node, owner), ends = endsOf(nd);
    if (p && ends.length) p.ends = ends;
    // Another map's element is named as its node shows it.
    if (p && p.map && typeof nd[2] === "string") p.name = nd[2];
    if (p && (nd[0] === "internal" || nd[0] === "prepare") && Math.max(nd[6][0].length, nd[6][1].length) > MAX_NAMES) p.names = nd[6];
    if (p) sides(nd).outs.forEach(function (t) { if (t.effects) p.effects = t.effects; });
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
    if (kind === "creation") return pickOf(node, owner, "zoom");
    return pickOf(node, owner, null);
  }

  // " selected" for the node that the selection was picked on.
  function mark(p) { return p && has(p.node) && p.node === picked ? " selected" : ""; }

  // What a click picks in a room where it hits nothing drawn: the method
  // of the activity or the flow of a ref frame that fills the screen.
  function roomPick() {
    var t = room && room.target;
    if (!t) return null;
    var was = inOther;
    inOther = t.type === "flow" ? t.map : crossMap(t.h);
    try {
      if (t.type === "flow") return pickOf(null, t.method, null);
      return pickOf(null, t.type === "activity" ? keyElement(t.m) : ownerOf(t.chain), null);
    } finally { inOther = was; }
  }

  // Why the map ends at the node last picked, if it does: { node, label,
  // reason }, shown in the panel while that node is selected.
  var endNote = null;
  // What the node last picked calls and reaches and its effects (as JSON,
  // see effectSides), if they are too much to stand in or beside it: { node,
  // calls, reaches, effects }, shown in the panel as endNote is.
  var namesNote = null;
  // The parameter or result last picked: { node, param: { i, type } }, i
  // -1 for the result, shown in the panel while that node is selected.
  var paramNote = null;

  // Selects a picked element; on a double click, also goes where it says.
  function choose(p, zoom) {
    endNote = p.ends && has(p.node) ? { node: p.node, ends: p.ends } : null;
    var names = p.names || [[], []];
    namesNote = (p.names || p.effects) && has(p.node) ? { node: p.node, calls: names[0], reaches: names[1], effects: p.effects, map: p.map } : null;
    paramNote = p.param && has(p.node) && !p.map ? { node: p.node, param: p.param } : null;
    if (p.map && !has(p.name)) p.name = nameIn(p.map, p.element);
    if (p.map) select({ h: null, element: p.element, member: null, path: [], map: p.map, name: p.name }, p.node);
    else if (p.box) select({ h: p.box.h, element: p.element, member: p.element, path: p.path }, p.node);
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
      if (!entryOf(searchIndex, n)) { select(null); return; }
      var p = place(n), path = p[0];
      select({ h: path[path.length - 1], element: n, member: p[1], path: path }, node);
      if (kept.element) return;
      kept.name = entryOf(searchIndex, n)[0];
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
    renderPanel();
    draw();
  }

  function switchFlow(b, member) {
    var key = flowKey(b, member);
    if (flowSwitched[key]) delete flowSwitched[key]; else flowSwitched[key] = true;
    renderPanel();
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
      if (!entryOf(searchIndex, n)) return;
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
  // The ports at the ends of the lines between parts, drawn after the parts.
  var linePorts = [];

  function drawPorts(b, g, path, detail) {
    // Ports are placed relative to the box, which has no transform itself.
    var host = el("g", { transform: "translate(" + b.rect[0] + "," + b.rect[1] + ")", "class": "ports" }, g);
    b.ports.forEach(function (p, n) {
      // A bean's port shows with the bean's contents, at its own size;
      // the others wait for their level (see LOD.port).
      var shows = LOD.port(p, zoom, detail.contents);
      if (shows === "none") return;
      var c = p.circle, cx = c[0], cy = c[1], r = c[2];
      var down = cx === p.at[0];
      var isSelected = selected && selected.h === p.h && !has(selected.member);
      var pg = el("g", { "class": "port " + p.kind + (isSelected ? " selected" : "") + (p.secondary ? " secondary" : "") + (p.inner ? " inner" : "") + (p.bean ? " bean" : "") + (shows === "hairline" ? " hairline" : ""), "data-h": p.h, "font-size": p.scale ? metrics.font_size * p.scale : null }, host, p.h + "." + n);
      pg.__port = { h: p.h, path: path.concat([p.h]) };
      var dist = Math.sqrt(Math.pow(cx - p.at[0], 2) + Math.pow(cy - p.at[1], 2));
      D.port(pg, p.at[0], p.at[1], D.unit(p.at[0], p.at[1], cx, cy), dist, r, p.kind);
      // A transparent target, so that the thin shapes are easy to hit.
      if (down) D.rect(pg, cx - r, p.at[1], 2 * r, cy + r - p.at[1], { "class": "hit" });
      else D.rect(pg, Math.min(p.at[0], cx - r), cy - r, Math.abs(cx - p.at[0]) + r, 2 * r, { "class": "hit" });
      if (detail.readable && p.label) {
        var l = p.label;
        var t = D.text({ x: l[0], y: l[1], "class": "line label port-label" }, pg, l[3]);
        if (l[5]) setText(el("title", {}, t), l[5]);
        // "+2 more" while the other ports of the interface are hidden.
        if (p.note && !zoom.secondary) D.text({ x: p.note[0], y: p.note[1], "class": "line label port-note" }, pg, p.note[3]);
        // Its row's share of the entries ("15 of 23") once all show.
        if (p.share && zoom.secondary) D.text({ x: p.share[0], y: p.share[1], "class": "line label port-note" }, pg, p.share[3]);
      }
      // A dotted line, with no arrow, from the port's name to its card,
      // once the card shows, so that it is plain which interface a card
      // describes when several ports lie close together.
      if (detail.cards && p.card && p.label) drawCardLink(p, pg);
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
    D.path(g, pts, "card-link");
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
    if (diagramCount + loadingCount + toLoad.length + wanted.length < MAX_DIAGRAMS * PREFETCH_SHARE) wanted.push(h);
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
    if (!D.visible(x0, y0, x1 - x0, y1 - y0, view)) return false;
    if ((x1 - x0 + y1 - y0) * cam.k < T.edge.minLength) return false;
    // An edge that only passes through, with neither of its boxes in the
    // drawn area, is a line without context; deep inside a large diagram
    // there were over a thousand of them, and they made redraws slow.
    var pts2 = p[4], n = pts2.length;
    return D.inView(ox + pts2[0] * s, oy + pts2[1] * s, view) || D.inView(ox + pts2[n - 2] * s, oy + pts2[n - 1] * s, view);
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
  function tinyLabel(b, g, sc, overText) {
    var L = T.label, unit = sc.px;
    // Until a bean's regions show, its label may use the bean's whole width.
    var fr = sc.font < T.bean.contents ? b.rect : frameOf(b);
    var wpx = fr[2] * unit, hpx = fr[3] * unit;
    if (wpx < L.minWidth || hpx < L.px + 6) return;
    var maxChars = Math.floor((wpx - 8) / (L.px * metrics.char_width / metrics.font_size));
    if (maxChars < L.minChars) return;
    var name = D.cut(nameOf(b), maxChars);
    var lg = el("g", { "class": "tiny-label" }, g);
    var x0 = fr[0], y0 = fr[1];
    if (overText) D.rect(lg, x0 + 1 / unit, y0 + 1 / unit, fr[2] - 2 / unit, Math.min(L.px + 6, hpx - 2) / unit, { "class": "cover" });
    // Centred, as the name in the box's header is.
    var lw = name.length * L.px * metrics.char_width / metrics.font_size + 4;
    var lx = x0 + (fr[2] - lw / unit) / 2;
    D.rect(lg, lx, y0 + 2 / unit, lw / unit, (L.px + 4) / unit, {});
    setText(D.label(lg, { x: lx + 2 / unit, y: y0 + (L.px + 2) / unit, "font-size": L.px / unit }), name);
  }

  // A line outside the drawn area is left out (a class can have hundreds),
  // but its member keeps its place for the lines of a selection.
  function drawLine(l, n, parent, box, path, wx, wy, s, view) {
    var cls = "line " + l[4];
    var member = l[6];
    var y = wy + (l[1] - metrics.font_size) * s, h = metrics.line_height * s;
    if (has(member) && !positions["e:" + member]) positions["e:" + member] = { x: wx + l[0] * s, y: y, w: l[2] * s, h: h, lineOf: box.h };
    if (y > view.y + view.h || y + h < view.y) return;
    if (has(member) && selected && selected.member === member) cls += " selected";
    var t = D.label(parent, { x: box.rect[0] + l[0], y: box.rect[1] + l[1], "class": cls, "data-element": has(member) ? member : null }, n);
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
  function selectedEdge(e) {
    var s = selected && selected.edge;
    return !!s && s.from === e.from && s.to === e.to && s.kind === e.kind && s.path.join() === e.path.join();
  }

  // A click on any piece of a line (or its label, ports or head) selects
  // the line (`__edge`): its ends and what it stands for.
  function drawPath(p, n, parent, labels, ox, oy, s, view, here) {
    var kind = p[2];
    var edge = { from: p[0], to: p[1], kind: kind, label: p[5] ? p[5][5] || p[5][3] : null, path: here };
    var on = selectedEdge(edge);
    var marker = { generalization: "m-triangle", realization: "m-triangle", dependency: "m-arrow", nesting: "m-nest", delegation: "m-delegation", event: "m-event" }[kind];
    var cls = "edge " + kind + (p[3] ? " heuristic" : "") + (p.thin ? " hairline" : "") + (on ? " selected" : "");
    var rect = [(view.x - ox) / s, (view.y - oy) / s, (view.x + view.w - ox) / s, (view.y + view.h - oy) / s];
    // Every line between parts has its ports from the first split level
    // on, also one that still stands for several.
    var withPorts = !!p[7] && p.portsShown && p.portGeo;
    clipPolyline(withPorts ? betweenPorts(p[4], p.portGeo) : p[4], rect).forEach(function (piece, m) {
      // A wide transparent line under it, so that a thin line is easy to hit.
      D.poly("polyline", parent, piece.points, { "class": "edge-hit" }, n + "." + m + ".hit").__edge = edge;
      D.poly("polyline", parent, piece.points, {
        "class": cls,
        "stroke-dashoffset": piece.offset > 0 ? piece.offset * s * cam.k : null,
        // A hairline has no arrow head, as no hairline has (see LOD.line).
        // A line of a kind without an arrow head (a bundle of events) has none.
        "marker-end": piece.end && marker && !withPorts && !p.thin ? "url(#" + marker + ")" : null
      }, n + "." + m).__edge = edge;
    });
    // A line per event ends in ports, as the parts' other
    // contracts do: a socket where it is emitted, a ball where it is
    // consumed (an assembly connector, so no arrow).
    // Drawn after the parts, on their borders as the parts' own ports are.
    if (withPorts) linePorts.push(function () { drawLinePorts(p[4], parent, n, p.portGeo, kind, edge, on); });
    if (p[5] && labels) {
      var t = D.label(parent, { x: p[5][0], y: p[5][1], "class": "line label" + (p[3] ? " heuristic" : "") + (on ? " selected" : "") }, n);
      t.__edge = edge;
      setText(t, p[5][3]);
      if (p[5][5] || p[3]) setText(el("title", {}, t), (p[5][5] || p[5][3]) + (p[3] ? " (possible)" : ""));
    }
  }

  // Each end of a line between two parts is a port of its part, drawn
  // like the part's other ports (D.port) and as large as they are
  // (partPortGeo): a socket where the line starts, a ball where it ends.
  // The line runs between them.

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
    var u = D.unit(q[0], q[1], q[2], q[3]);
    q[0] += u[0] * geo.dist; q[1] += u[1] * geo.dist;
    var v = D.unit(q[n2 - 2], q[n2 - 1], q[n2 - 4], q[n2 - 3]);
    q[n2 - 2] += v[0] * (geo.dist + geo.r); q[n2 - 1] += v[1] * (geo.dist + geo.r);
    return q;
  }

  function drawLinePorts(pts, parent, n, geo, kind, edge, on) {
    var n2 = pts.length;
    // The arrow at the ball, as large as the ports: a marker of fixed
    // size would be tiny beside ports that grow with the component.
    D.head(parent, betweenPorts(pts, geo), geo.r, kind === "dependency",
      "line-head " + (kind === "event" ? "marker-event" : kind === "dependency" ? "marker-open" : "marker-delegation"), n + ".head").__edge = edge;
    var u = D.unit(pts[0], pts[1], pts[2], pts[3]);
    var v = D.unit(pts[n2 - 2], pts[n2 - 1], pts[n2 - 4], pts[n2 - 3]);
    var end = function (side) { return { "class": "port " + side + " inner" + (on ? " selected" : "") }; };
    var from = el("g", end("required"), parent, n + ".from"), to = el("g", end("provided"), parent, n + ".to");
    from.__edge = to.__edge = edge;
    D.port(from, pts[0], pts[1], u, geo.dist, geo.r, "required");
    D.port(to, pts[n2 - 2], pts[n2 - 1], v, geo.dist, geo.r, "provided");
  }

  // ---- Loading diagrams ----

  function load(h) {
    if (diagrams[h] || loading[h] || failed[h]) return;
    if (loadingCount >= MAX_LOADING) { if (toLoad.indexOf(h) < 0) toLoad.push(h); return; }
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
    while (toLoad.length && loadingCount < MAX_LOADING) load(toLoad.shift());
    refresh();
    var waiters = waiting[h] || [];
    delete waiting[h];
    waiters.forEach(function (f) { f(); });
  }

  function received(h, d) {
    if (!diagrams[h]) diagramCount++;
    diagrams[h] = { data: d, used: frame };
    if (d.names) for (var k in d.names) knownNames[k] = d.names[k];
    if (d.keys) for (var n in d.keys) knownKeys[n] = d.keys[n];
    Object.keys(d.elements).forEach(function (x) { noteBeans(classBeans, d.elements[x].calls); });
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
      if (i === path.length - 1) { cb({ box: b, x: x, y: y, w: r[2] * s, h: r[3] * s, s: s }); return; }
      var inner = b.inner;
      whenLoaded(b.h, function () {
        var d = diagrams[b.h];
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
      var beh = has(member) && found.box.behaviours ? behaviourRect(found, member) : null;
      if (beh) found = { box: found.box, x: beh.x, y: beh.y, w: beh.w, h: beh.h, s: beh.s };
      var target = fitRect(found.x, found.y, found.w, found.h, 40);
      // Zoom in far enough to read the box's text.
      var readable = T.text.full / (metrics.font_size * found.s);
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
      drag = { x: e.clientX, y: e.clientY, lx: e.clientX, ly: e.clientY, moved: false };
      svg.setPointerCapture(e.pointerId);
    });
    svg.addEventListener("pointermove", function (e) {
      if (!drag) return;
      var dx = e.clientX - drag.x, dy = e.clientY - drag.y;
      if (Math.abs(dx) + Math.abs(dy) > 3) drag.moved = true;
      // By the step since the last move, in the camera's units of now: a
      // redraw may have entered or left a room, or the wheel zoomed, since.
      cam.x -= (e.clientX - drag.lx) / cam.k;
      cam.y -= (e.clientY - drag.ly) / cam.k;
      drag.lx = e.clientX;
      drag.ly = e.clientY;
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
    var line = null, boxG = null, port = null, picks = null, edge = null, member = null;
    for (var n = target; n && n !== svg; n = n.parentNode) {
      if (n.__structure) { switchStructure(n.__structure); return; }
      if (n.__flowSwitch) { switchFlow(n.__flowSwitch.box, n.__flowSwitch.member); return; }
      if (!member && n.__member) member = n.__member;
      if (n.__edge && !line && !picks && !port) { edge = n.__edge; break; }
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
    // A member of a chain highlights the chain; the click then selects
    // what holds it, as any click there would.
    chainSel = member ? { s: member.s, chains: chainsOf(member.s, member.box, member.member) } : null;
    if (edge) { select({ h: null, element: null, member: null, path: edge.path, edge: edge }); return; }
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

  // The member whose row of a box's text a click is in, or null.
  function rowAt(boxG, g, e) {
    var b = boxG.box, p = positions[b.h];
    if (!p || !g.querySelector(":scope > g.text")) return null;
    var r = stageBox.getBoundingClientRect(), s = p.w / b.rect[2];
    var x = (cam.x + (e.clientX - r.left) / cam.k - p.x) / s, y = (cam.y + (e.clientY - r.top) / cam.k - p.y) / s;
    if (x < 0 || x > b.rect[2]) return null;
    for (var i = 0; i < b.lines.length; i++) {
      var l = b.lines[i], top = l[1] - metrics.font_size;
      if (has(l[6]) && y >= top && y < top + metrics.line_height) return { member: l[6], box: b, path: boxG.path };
    }
    return null;
  }

  // The box of a click on outlines, found by its place.
  function outlineAt(o, e) {
    var r = stageBox.getBoundingClientRect();
    var x = cam.x + (e.clientX - r.left) / cam.k, y = cam.y + (e.clientY - r.top) / cam.k;
    // Also on the outer half of the outline's stroke.
    var t = 2 / cam.k;
    for (var i = 0; i < o.boxes.length; i++) {
      var p = positions[o.boxes[i].h];
      if (p && x >= p.x - t && x <= p.x + p.w + t && y >= p.y - t && y <= p.y + p.h + t) return { box: o.boxes[i], path: o.path.concat([o.boxes[i].h]) };
    }
    return null;
  }

  // ---- Selection and panel ----

  function select(s, node) {
    picking++;
    selected = s;
    picked = s && has(node) ? node : null;
    kept = { element: null, name: null, mermaid: null, crumbs: [], paths: null };
    if (s) kept.crumbs = s.path.map(function (h) {
      var b = boxOf(h);
      return b ? nameOf(b) : null;
    });
    keep();
    if (s && !s.map && has(s.element) && hasFlowFile(s.element)) loadFlow(s.element);
    draw();
    renderPanel();
  }

  function center(p) { return { x: p.x + p.w / 2, y: p.y + p.h / 2 }; }

  // [other box, out?, label, heuristic] of a selected box: its relations
  // and, with `lines`, the lines of its diagram that it is an end of (one
  // per kind of link, not the bundles or the lines of single events).
  function relationsOf(s, lines) {
    if (!s || has(s.member) || s.path.length < 2) return [];
    var parent = diagrams[s.path[s.path.length - 2]];
    var all = parent ? parent.data.relations.slice() : [];
    if (lines && parent) parent.data.paths.forEach(function (p) {
      if (p[2] === "bundle" || p[2] === "delegation" || (p[6] === 0 && p[7][0] > 1)) return;
      all.push([p[0], p[1], p[5] ? p[5][5] || p[5][3] : p[2], p[3]]);
    });
    var found = [];
    all.forEach(function (r) {
      if (r[0] === s.h) found.push([r[1], true, r[2], r[3]]);
      else if (r[1] === s.h) found.push([r[0], false, r[2], r[3]]);
    });
    return found;
  }

  // The relations of the selected box, with an arrow at the target.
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
      var ends = between(r[1] ? from : other, r[1] ? other : from);
      overlayLine(ends[0], ends[1], "xref relation " + (r[1] ? "out" : "in") + (r[3] ? " heuristic" : ""), "url(#m-rel)");
    });
  }

  // The ends of a line from the border of one box to that of the other, each
  // towards the other's centre; from a box inside the other one outwards.
  function between(a, b) {
    var from = center(a), to = center(b);
    if (inside(a, b)) from = { x: 2 * from.x - to.x, y: 2 * from.y - to.y };
    else if (inside(b, a)) to = { x: 2 * to.x - from.x, y: 2 * to.y - from.y };
    return [border(a, inside(a, b) ? from : to), border(b, inside(b, a) ? to : from)];
  }

  // From a line of a box to another one of it, left of the texts between them
  // and up to just before those of the two: a text may reach out a little.
  function beside(a, b) {
    var x = a.x - a.h / 4, gap = a.h / 8, ay = center(a).y, by = center(b).y;
    return [{ x: a.x - gap, y: ay }, { x: x, y: ay }, { x: x, y: by }, { x: b.x - gap, y: by }];
  }

  function inside(a, b) {
    return a.x >= b.x && a.y >= b.y && a.x + a.w <= b.x + b.w && a.y + a.h <= b.y + b.h;
  }

  function border(rect, toward) {
    var c = center(rect);
    var dx = toward.x - c.x, dy = toward.y - c.y;
    if (dx === 0 && dy === 0) return c;
    var t = Math.min(dx ? rect.w / 2 / Math.abs(dx) : Infinity, dy ? rect.h / 2 / Math.abs(dy) : Infinity);
    return { x: c.x + dx * t, y: c.y + dy * t };
  }

  // Where the element `n` at the end of `path` is drawn: itself, else the
  // smallest drawn box around it, at any zoom level.
  function standsAt(path, n) {
    if (has(n) && positions["e:" + n]) return positions["e:" + n];
    for (var i = path.length - 1; i >= 0; i--) if (positions[path[i]]) return positions[path[i]];
    return null;
  }

  // A dashed frame round the box that stands for the selection where the
  // selection itself is too small to be drawn.
  function drawHolder() {
    if (viewport.querySelector(".selected") || deep.querySelector(".selected")) return;
    var p = standsAt(selected.path, null);
    if (!p) return;
    // A little outside of the box's own frame.
    var o = 4 / cam.k, x = p.x - o, y = p.y - o, x2 = p.x + p.w + o, y2 = p.y + p.h + o;
    // Its fill is the last part of the map's own layer: where it was cut to
    // the drawn area in the overlay, the compositor of Chromium at times
    // never came to an end, and the page showed no further frame.
    holder = D.rect(viewport, x, y, x2 - x, y2 - y, { "class": "holds-selection" });
    var at = [{ x: x, y: y }, { x: x2, y: y }, { x: x2, y: y2 }, { x: x, y: y2 }];
    at.forEach(function (c, i) { overlayLine(c, at[(i + 1) % 4], "holds-selection", null, 4); });
  }

  // Links of the selected element as lines to where the others stand; several
  // to one place are one line.
  function drawSelection() {
    while (overlay.firstChild) overlay.removeChild(overlay.firstChild);
    if (holder) holder.remove();
    holder = null;
    drawRelations();
    if (!selected || selected.map) return;
    drawHolder();
    var e = kept.element;
    var from = has(selected.element) && standsAt(selected.path, selected.element);
    if (!e || !from) return;
    if (!kept.paths && searchIndex) kept.paths = e.links.map(function (l) { return entryOf(searchIndex, l[1]) ? place(l[1])[0] : []; });
    var seen = new Map();
    e.links.forEach(function (l, k) {
      var to = standsAt(kept.paths ? kept.paths[k] : [], l[1]);
      if (!to || to === from) return;
      // Within the box that stands for the other end, no line shows more.
      var exact = positions["e:" + selected.element] === from && positions["e:" + l[1]] === to;
      if (!exact && (inside(from, to) || inside(to, from))) return;
      var cls = "xref " + l[0] + (l[3] ? " heuristic" : "");
      if (!seen.has(to)) seen.set(to, {});
      if (seen.get(to)[cls]) return;
      seen.get(to)[cls] = true;
      var ends = from.lineOf && from.lineOf === to.lineOf ? beside(from, to) : between(from, to);
      for (var i = 1; i < ends.length; i++) overlayLine(ends[i - 1], ends[i], cls, null);
    });
  }

  // A line of the selection, cut to the drawn area like the edges (see
  // drawPath); its stroke and dashes keep their size on screen.
  function overlayLine(a, b, cls, marker, width) {
    var rect = [drawn.x, drawn.y, drawn.x + drawn.w, drawn.y + drawn.h];
    var dx = b.x - a.x, dy = b.y - a.y;
    var t = clipSegment(a.x, a.y, dx, dy, rect);
    if (!t) return;
    var dash = /heuristic|holds/.test(cls) ? 6 / cam.k + " " + 6 / cam.k : null;
    D.poly("line", overlay, [a.x + t[0] * dx, a.y + t[0] * dy, a.x + t[1] * dx, a.y + t[1] * dy], { "class": cls, "stroke-width": (width || 2) / cam.k, "stroke-dasharray": dash, "stroke-dashoffset": dash && t[0] > 0 ? t[0] * Math.sqrt(dx * dx + dy * dy) : null, "marker-end": marker && t[1] === 1 ? marker : null });
  }

  // Without the files that hold the types (`Owner` for `src/owner.ts::Owner`),
  // as `SdmapSdk.ClassName.short/1`.
  function unqualified(type) { return type.replace(/[^\s<>,;|&(){}[\]\x22\x27\x60]*[/.][^\s<>,;|&(){}[\]\x22\x27\x60]*::/g, ""); }

  function value(v) {
    if (v === null) return "";
    if (Array.isArray(v)) return v.map(value).join(", ");
    if (typeof v === "object") {
      if (v.type && v.values) {
        var args = Object.keys(v.values).map(function (k) { return (/^\d+$/.test(k) ? "" : k + "=") + value(v.values[k]); });
        return "@" + unqualified(v.type).split(".").pop() + (args.length ? "(" + args.join(", ") + ")" : "");
      }
      if (v.enum) return v.enum.split(".").pop() + "." + v.constant;
      if (v["class"]) return v["class"] + ".class";
      // What is no constant, as in the source.
      if (typeof v.code === "string" && Object.keys(v).length === 1) return v.code;
      // A qualified name by its last part (`OrderStatus` for
      // `shop.v1.OrderStatus`); a constant such as `"1.0"` stays whole.
      if (v.name && v.type) return v.name + ": " + unqualified(v.type).replace(/[A-Za-z_$][\w$]*\./g, "");
      // A field without a type, such as one of an Elixir struct: its name.
      if (typeof v.name === "string" && Array.isArray(v.access) && v.type === undefined) return v.name;
      return Object.keys(v).sort().map(function (k) { return k + ": " + value(v[k]); }).join("; ");
    }
    return String(v);
  }

  var locations = [];

  // The edges of a box in a grid diagram, as links to the boxes at the
  // other end.
  function relationList(title, out) {
    var rels = relationsOf(selected, true).filter(function (r) { return r[1] === out; });
    if (!rels.length) return "";
    var parentPath = selected.path.slice(0, -1);
    return lists.list({
      title: title, items: rels,
      groups: [function (r) { return r[2]; }],
      text: function (r) { return nameOrDots(r[0]) + " " + r[2]; },
      html: function (r) {
        return jump(nameOrDots(r[0]), [parentPath.concat([r[0]]), null]) +
          ' <span class="type">' + escapeHtml(r[2]) + (r[3] ? " (possible)" : "") + "</span>";
      }
    });
  }

  function jump(name, location) {
    locations.push(location);
    return '<a class="jump" data-location="' + (locations.length - 1) + '">' + escapeHtml(name) + "</a>";
  }

  function renderPanel() {
    locations = [];
    if (!panel.dataset.hint) panel.dataset.hint = panel.innerHTML;
    var param = selected && paramNote && paramNote.node === picked ? paramNote.param : null;
    var about = selected && JSON.stringify([selected.path, selected.element, selected.edge, param, selected.map]);
    lists.show(about, function () {
      return !selected ? panel.dataset.hint : param ? paramPanel(param) : selected.edge ? edgePanel(selected.edge) : elementPanel();
    });
    writeHash();
  }

  // Where a contract of this map meets contracts of other maps: where the
  // flow goes on, and where it comes from, each with a link into that
  // map's web map.
  function acrossSection(n) {
    if (!across || !has(n)) return "";
    var key = data.name + ":" + n;
    // Each as [map, number there, name, possible].
    var section = function (title, items) {
      if (!items.length) return "";
      return lists.list({
        title: title, items: items,
        text: function (i) { return "map " + i[0] + ": " + i[2] + (i[3] ? " (possible)" : ""); },
        html: function (i) {
          var text = escapeHtml("map " + i[0] + ": " + i[2]);
          var link = has(i[1]) && across.maps[i[0]]
            ? '<a class="other-map" href="' + escapeHtml(across.maps[i[0]] + "../index.html#number=" + i[1]) + '">' + text + "</a>"
            : text;
          return link + (i[3] ? ' <span class="type">possible</span>' : "");
        }
      });
    };
    var to = (across.to[key] || []).map(function (t) { return [t[0], t[1], t[4], t[5]]; });
    return section("Goes on in other maps", to) + section("Comes from other maps", across.from[key] || []);
  }

  // An element of another map: the name its node shows, the map, and a
  // link to it in that map's web map, which tells the rest.
  function otherPanel() {
    var m = selected.map;
    var html = "<h2>" + escapeHtml(selected.name || "…") + '</h2><div class="type">map ' + escapeHtml(m) + "</div>";
    // The element's number is its place in that map's search index.
    var page = across.maps[m] + "../index.html#number=" + selected.element;
    html += '<p><a class="other-map" href="' + escapeHtml(page) + '">Open in the web map of ' + escapeHtml(m) + "</a></p>";
    if (endNote && endNote.node === picked) {
      html += '<h3 class="ends">⊣ End of the map</h3>' + endNote.ends.map(function (en) {
        return '<p class="ends-detail"><code>' + escapeHtml(en.label) + "</code>: " +
          escapeHtml(END_DETAIL[en.reason] || en.reason) + "</p>";
      }).join("");
    }
    return html;
  }

  function elementPanel() {
    if (selected.map) return otherPanel();
    var html = "";
    var e = kept.element;
    if (e) {
      // A unit or function by its kind in its language, such as "method".
      var shown = (e.type === "unit" || e.type === "function") && typeof e.attributes.kind === "string" ? e.attributes.kind : e.type;
      html += "<h2>" + escapeHtml(e.name) + '</h2><div class="type">' + escapeHtml(shown) +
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

    if (namesNote && namesNote.node === picked) {
      [["This step calls", namesNote.calls], ["This step reaches", namesNote.reaches]].forEach(function (part) {
        if (part[1].length) html += lists.list({ title: part[0], items: part[1], text: String, html: escapeHtml });
      });
      if (namesNote.effects) html += effectList(namesNote.effects, namesNote.map);
    }

    var crumbs = selected.path.slice(0, has(selected.member) ? selected.path.length : -1);
    if (crumbs.length) {
      html += "<h3>Inside</h3>" + crumbs.map(function (h, i) {
        return jump(kept.crumbs[i] || "…", [selected.path.slice(0, i + 1), null]);
      }).join(" › ");
    }

    if (e) {
      var keys = Object.keys(e.attributes).sort().filter(function (k) {
        var v = e.attributes[k];
        return v !== null && v !== "" && !(Array.isArray(v) && v.length === 0) && k !== "graph" && k !== "maven";
      });
      if (e.gaps) html += lists.list({
        // Many places in one line are [line, places] (see SdmapUml.Gaps).
        title: "Notes of the analysis", items: e.gaps, text: String, fold: Array.isArray,
        html: function (g) { return escapeHtml(Array.isArray(g) ? g[0] : g); },
        below: function (g) { return Array.isArray(g) ? g[1] : []; }
      });
      html += graphSection(e) + mavenSection(e);
      if (keys.length) {
        html += "<h3>Details</h3><dl>";
        keys.forEach(function (k) {
          html += "<dt>" + escapeHtml(k) + "</dt><dd>" + escapeHtml(value(e.attributes[k])) + "</dd>";
        });
        html += "</dl>";
      }
      html += flowSection(selected.element, e);
      html += activitySection() + sequenceNote(e);
      if (e.links.some(function (l) { return l[0] === "in" && (l[2] === "requests" || l[2] === "publishes"); }))
        html += behindList([[e.name, null, "call", "out", 0, null, selected.element]], undefined, e.name);
      html += sameData(e);
      html += linkList("Links out", e.links, "out");
      html += linkList("Links in", e.links, "in");
      html += acrossSection(selected.element);
    }

    html += relationList("Uses", true) + relationList("Used by", false);

    var mermaid = kept.mermaid;
    if (mermaid) {
      html += '<h3>Mermaid</h3><button type="button" class="mermaid-toggle">Show Mermaid</button> ' +
        '<button type="button" class="mermaid-copy">Copy</button>' +
        '<pre class="mermaid-text" hidden>' + escapeHtml(mermaid) + "</pre>";
    }
    return html;
  }

  // ---- The link ----

  // While a link is being followed, the address is left as it is.
  var restoring = false;

  // The address names the selected element (by type and key, so that it
  // holds for later builds of the map).
  // A line between two boxes: its ends, each a jump to its box.
  function edgePanel(edge) {
    var end = function (h) { return jump(nameOrDots(h), [edge.path.concat([h]), null]); };
    return "<h2>" + escapeHtml(nameOrDots(edge.from) + " → " + nameOrDots(edge.to)) + '</h2><div class="type">' +
      escapeHtml(edge.kind + (edge.label ? " · " + edge.label : "")) + "</div>" +
      "<h3>From</h3>" + end(edge.from) + "<h3>To</h3>" + end(edge.to);
  }

  function nameOrDots(h) { var b = boxOf(h); return b ? nameOf(b) : "…"; }

  // The title: the map, and once the camera is inside activities of other
  // maps, the way there, as "orders › C5.pay(…) › payments › C5.pay(…)":
  // each map where the flow enters it, then the activity it is in.
  function writeTitle() {
    if (!started) return;
    var parts = [data.name], map = data.name, rooms = [];
    for (var r = room; r; r = r.parent) rooms.unshift(r);
    var targets = [];
    rooms.forEach(function (r) { if (r.target) (r.via || []).concat([r.target]).forEach(function (t) { targets.push(t); }); });
    // The map of a target: of an activity its file's, of the flow of a ref
    // frame its own (see flowTarget).
    var mapOf = function (t) { return (t.type === "flow" ? t.map : crossMap(t.h)) || data.name; };
    var crossed = targets.some(function (t) { return mapOf(t) !== data.name; });
    if (crossed) targets.forEach(function (t) {
      if (t.type !== "activity" && t.type !== "flow") return;
      var m = mapOf(t), title = t.title || "";
      if (m !== map) { parts.push(m); map = m; title = title.indexOf(m + ": ") === 0 ? title.slice(m.length + 2) : title; }
      title = title.replace(/ \(possible\)$/, "");
      parts.push(title.length > 40 ? title.slice(0, 39) + "…" : title);
    });
    var text = parts.join(" › ");
    var node = document.getElementById("title");
    if (node.textContent !== text) node.textContent = text;
  }

  function writeHash() {
    writeTitle();
    if (!started || restoring) return;
    var parts = [];
    // The element's type and key, from its data or, until the file with
    // its data has loaded, from the search index: the address names the
    // selection at once, also for a jump (see jumpTo) right after it.
    // An element of another map is no address of this one.
    var own = selected && has(selected.element) && !selected.map;
    var e = own ? (kept.element || elementOf(selected.element)) : null;
    var entry = !e && own && searchIndex ? entryOf(searchIndex, selected.element) : null;
    if (e) parts.push("element=" + encodeURIComponent(e.type) + ":" + encodeURIComponent(e.key));
    else if (entry) parts.push("element=" + encodeURIComponent(entry[1]) + ":" + encodeURIComponent(entry[2]));
    if (flowMode !== "activity") parts.push("behaviours=" + flowMode);
    var switched = Object.keys(flowSwitched).sort();
    if (switched.length) parts.push("switched=" + switched.join(","));
    if (room) parts.push("in=" + encodeURIComponent(room.path));
    if (opened && selected && opened.h === selected.h && opened.member === selected.member) parts.push("activity=open");
    var hash = parts.length ? "#" + parts.join("&") : "";
    if (hash !== location.hash) history.replaceState(null, "", location.pathname + location.search + hash);
  }

  // Follows the address of a link: how behaviours show, then the element.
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
      // A link from another map names the element by its number.
      if (!target && /^[0-9]+$/.test(q.number || "")) target = [null, null, +q.number];
      if (!target && back) { select(null); animateTo(back); finish(); return; }
      // Rooms without a selection start from their behaviour box too.
      if (!target && deeper && has(home)) {
        whenSearch(function () {
          if (!entryOf(searchIndex, home)) { finish(); return; }
          var h = place(home);
          flyTo(h[0], h[1], function () { finish(); });
        });
        return;
      }
      if (!target) { finish(); return; }
      whenSearch(function () {
        var entries = searchIndex.entries;
        for (var at = 0; at < entries.length; at++) {
          var i = searchIndex.numbers[at];
          if (target[0] === null ? i === target[2] : entries[at][1] === target[0] && entries[at][2] === target[1]) {
            var p = place(i);
            if (back) {
              var member = p[1];
              locate(p[0], function (found) {
                if (found) select({ h: found.box.h, element: has(member) ? member : found.box.element, member: has(member) ? member : null, path: p[0] });
                animateTo(back, finish);
              });
            } else if (deeper && has(home) && home !== i && entryOf(searchIndex, home)) {
              var h = place(home), n = i;
              flyTo(h[0], h[1], function () { finish(function () { selectElement(n, null); }); });
            } else flyTo(p[0], p[1], function () { finish(q.activity === "open" ? openSelected : null); });
            return;
          }
        }
        finish();
      });
    };
    apply();
  }

  // The module of a Maven project that an artifact is, and the profiles it
  // can be built with.
  function mavenSection(e) {
    var maven = e.attributes.maven;
    if (!maven) return "";
    var html = "<h3>Maven module</h3><p>" + escapeHtml(maven.pom + " (" + maven.packaging + ")") +
      (maven.built ? "" : "<br><b>Not built</b>: its code is not in the map") +
      (maven.only_in_profiles ? "<br>Only with the profile " + escapeHtml(maven.only_in_profiles.join(" or ")) : "") + "</p>";
    if (!maven.profiles.length) return html;
    var text = function (p) {
      var when = Object.keys(p.activation).sort().map(function (k) {
        return k === "default" ? "active by default" : "if " + k + " " + p.activation[k];
      });
      if (!when.length) when = ["only with -P " + p.id];
      var notes = (p.applied ? ["applied"] : []).concat(when, p.changes.length ? ["changes " + p.changes.join(", ")] : [],
        ["in " + p.declared_in]);
      return notes.join("; ");
    };
    return html + lists.list({
      title: "Maven profiles", items: maven.profiles,
      text: function (p) { return p.id + " " + text(p); },
      html: function (p) { return "<b>" + escapeHtml(p.id) + "</b>: " + escapeHtml(text(p)); }
    });
  }

  // Of nodes and relationships of a graph database: their properties, and
  // the relationships of the nodes or what the relationship joins, each
  // written from the side of the element selected.
  function graphSection(e) {
    var graph = e.attributes.graph;
    if (!graph) return "";
    var ids = graph.identifier || [];
    var html = "";
    if ((graph.properties || []).length) {
      var property = function (p) { return (p.type ? value(p) : p.name) + (ids.indexOf(p.name) < 0 ? "" : " {ID}"); };
      html += lists.list({ title: "Properties", items: graph.properties, text: property, html: function (p) { return escapeHtml(property(p)); } });
    }
    if (!e.joins) return html;
    var node = graph.kind === "node";
    var title = node ? "Relationships" : "Joins";
    if (!searchIndex) { loadSearch(); return html + "<h3>" + title + '</h3><p class="hint">Loading…</p>'; }
    // The label or type of an element, without the pattern around it.
    var name = function (n) {
      return typeof n !== "number" ? n || "any node" : entryOf(searchIndex, n)[0].replace(/^\(:(.*)\)$|^\[:(.*)\]$/, "$1$2");
    };
    var join = function (j, show) {
      if (!node) return show(j[0]) + " → " + show(j[2]);
      return show(j[1]) + (j[0] === selected.element ? " → " + show(j[2]) : " ← " + show(j[0]));
    };
    return html + lists.list({
      title: title, items: e.joins,
      groups: [function (j) { return name(node ? j[1] : j[0]); }],
      text: function (j) { return join(j, name); },
      html: function (j) { return join(j, function (n) { return typeof n !== "number" ? escapeHtml(name(n)) : jump(name(n), place(n)); }); }
    });
  }

  // Data structures: those that facts join to this one (maps, copies,
  // represents between classes, tables and messages), then those that an
  // inferencer estimates similar, with the value as "~ 0.83" (how well
  // the fields match, not a probability) and the field pairs.
  var STRUCTURES = { unit: true, dataset: true, data_type: true };
  var SAME_DATA = { maps: true, copies: true, represents: true };

  function sameData(e) {
    if (!STRUCTURES[e.type]) return "";
    var proven = (e.links || []).filter(function (l) { return SAME_DATA[l[2]]; });
    var similar = e.similar || [];
    if (!proven.length && !similar.length) return "";
    if (!searchIndex) { loadSearch(); return '<h3>Same data</h3><p class="hint">Loading…</p>'; }
    var seen = {};
    proven = proven.filter(function (l) {
      var other = entryOf(searchIndex, l[1]);
      if (!STRUCTURES[other[1]] || seen[l[1]]) return false;
      seen[l[1]] = true;
      return true;
    });
    var html = "";
    if (proven.length) {
      html += lists.list({
        title: "Same data, proven", items: proven,
        groups: [function (l) { return l[2]; }],
        text: function (l) { return entryText(l[1]) + " " + l[2]; },
        names: function (l) { return entryNames(l[1]); },
        html: function (l, name) {
          var other = entryOf(searchIndex, l[1]);
          return jump(name, place(l[1])) + ' <span class="type">' + escapeHtml(other[1]) + " · " + escapeHtml(l[2]) + "</span>";
        }
      });
    }
    if (similar.length) {
      html += lists.list({
        title: "Similar, estimated", cls: "similar", items: similar,
        groups: [function (s) { return classOf(s[0]); }],
        text: function (s) { return entryText(s[0]) + " " + s[2].map(function (p) { return p.join(" "); }).join(" "); },
        names: function (s) { return entryNames(s[0]); },
        html: function (s, name) {
          var other = entryOf(searchIndex, s[0]);
          var pairs = s[2].map(function (p) {
            return escapeHtml(p[0]) + (p[0] === p[1] ? "" : " = " + escapeHtml(p[1]));
          }).join(", ");
          return '<span class="estimate" title="Estimated: how well the fields match, not a probability">' +
            approx(s[1]) + "</span> " + jump(name, place(s[0])) + ' <span class="type">' +
            escapeHtml(other[1]) + "</span>" + (pairs ? '<div class="pairs">' + pairs + "</div>" : "");
        }
      });
    }
    return html;
  }

  // A value of 0..100 as it is shown: "~ 0.83".
  function approx(v) { return "~ " + (v >= 100 ? "1.00" : "0." + (v < 10 ? "0" : "") + v); }

  // Names and places of linked elements come from the search index, which
  // is loaded the first time a link list is shown.
  // The file of effects of a map (`map`), or what to show in its place under `title`.
  function effectsFile(title, map) {
    var files = writtenOf(map);
    if (files.effects === undefined) loadFile(files, "effects", "effects", renderPanel, map);
    return files.effects || "<h3>" + title + '</h3><p class="hint">' + (files.effects === null ? "Could not be loaded." : "Loading…") + "</p>";
  }

  // All effects of a step or a method, as it takes them in or gives them
  // out, and what lies behind the contracts among them; those of another map
  // (`map`) without a link.
  function effectList(list, map) {
    var all = list, key = list[list.length - 1];
    if (typeof key === "string") {
      var file = effectsFile("Effects (" + list[list.length - 2] + ")", map);
      if (typeof file === "string") return file;
      all = effectsIn(file, key);
    }
    if (!searchIndex) loadSearch();
    return lists.list({
      title: "Effects", items: all,
      text: function (e) { return e[0] + " " + effectWhat(e); },
      html: function (e) { return effectHtml(e, map); }
    }) + behindList(all, map);
  }

  function effectWhat(e) { return [e[2], effectTech(e), e[3]].filter(Boolean).join(" · "); }

  function effectHtml(e, map) {
    var name = has(e[6]) && !map && searchIndex ? jump(e[0], place(e[6])) : escapeHtml(e[0]);
    return name + ' <span class="type">' + escapeHtml(effectWhat(e)) + "</span>";
  }

  // What lies behind the contracts among `effects`: the effects of the methods
  // that receive them, and so on for the contracts that these request or publish
  // to, each once, those that run at once first. An effect is only as sure as the
  // way to it, and later if anything on the way is. `own` is the name of the contract that is selected.
  function behindList(effects, map, own) {
    var sent = effects.filter(function (e) { return (e[2] === "call" || e[2] === "channel") && has(e[6]); });
    if (!sent.length) return "";
    var file = effectsFile("Behind contracts", map);
    if (typeof file === "string") return file;
    var seen = {}, items = [], ends = [], none = aboutAll("nothing in the map receives", map || data.name);
    var ahead = [], late = [];
    var go = function (e, later) { (later ? late : ahead).push({ of: e, happens: e[4] & 6, later: later }); };
    // One word for each time, in the order of the way.
    var join = function (first, then) { return !then || first && first.indexOf(then) >= 0 ? first : first ? first + ", " + then : then; };
    sent.forEach(function (e) { go(e, inThread(e[4])); });
    for (var i = 0, k = 0; i < ahead.length || k < late.length;) {
      var c = i < ahead.length ? ahead[i++] : late[k++], n = c.of[6], methods = file.behind[n];
      if (seen[n] || !methods) continue;
      seen[n] = true;
      if (!methods.length) ends.push(c.of);
      methods.forEach(function (m) {
        var later = join(c.later, m[2]), happens = c.happens | m[1];
        if (has(m[3])) effectsOfSet(file, m[3]).forEach(function (e) {
          var there = e.slice(), when = join(later, inThread(e[4]));
          there[4] = e[4] & ~16 | happens;
          items.push({ e: there, of: c.of[0], by: m[0], later: when });
          if (e[2] === "call" || e[2] === "channel") go(there, when);
        });
      });
    }
    var by = function (t) { return typeof t.by === "string" ? t.by : searchIndex ? entryText(t.by) : ""; };
    var when = function (t) { return t.later || ""; };
    return (items.length ? lists.list({
      title: "Behind contracts", items: items,
      groups: [function (t) { return t.of; }, by],
      text: function (t) { return [t.e[0], effectWhat(t.e), t.of, by(t), when(t)].join(" "); },
      html: function (t) {
        var name = typeof t.by === "string" || map || !searchIndex ? escapeHtml(by(t)) : jump(entryOf(searchIndex, t.by)[0], place(t.by));
        return effectHtml(t.e, map) + '<div class="pairs">' + (t.later ? escapeHtml(when(t)) + ", " : "") + (t.of === own ? "" : "behind " + escapeHtml(t.of) + ", ") + "in " + name + "</div>";
      }
    }) : "") + (ends.length ? lists.list({
      title: none[0].toUpperCase() + none.slice(1), items: ends,
      text: function (e) { return e[0] + " " + effectWhat(e); },
      html: function (e) { return effectHtml(e, map); }
    }) : "");
  }

  function linkList(title, links, dir) {
    var list = links.filter(function (l) { return l[0] === dir; });
    if (!list.length) return "";
    if (!searchIndex) { loadSearch(); return "<h3>" + title + " (" + list.length + ')</h3><p class="hint">Loading…</p>'; }
    return lists.list({
      title: title, items: list,
      groups: [function (l) { return l[2]; }, function (l) { return classOf(l[1]); }],
      text: function (l) { return l[2] + (l[3] ? " (possible) " : " ") + entryText(l[1]); },
      // A member's whole class stands beside it in any case.
      names: function (l) { return classOf(l[1]) === entryOf(searchIndex, l[1])[1] ? entryNames(l[1]) : [entryOf(searchIndex, l[1])[0]]; },
      html: function (l, name) {
        var e = entryOf(searchIndex, l[1]), owner = classOf(l[1]);
        return escapeHtml(l[2]) + (l[3] ? " (possible)" : "") + " " + jump(name, place(l[1])) +
          (owner === e[1] ? "" : " " + escapeHtml(owner)) + ' <span class="type">' + escapeHtml(e[1]) + "</span>";
      }
    });
  }

  function entryNames(n) { return namesOf([n, entryOf(searchIndex, n)[0]]); }

  // What the filter of the panel finds an element by.
  function entryText(n) { return entryOf(searchIndex, n).slice(0, 3).join(" "); }

  // The entry of an element number in the search index `index`.
  function entryOf(index, n) { return has(n) ? index.of.get(Number(n)) : undefined; }

  // [box path, member element or null] of an element number.
  function place(n) {
    var e = entryOf(searchIndex, n);
    return [searchIndex.paths[e[3]], e[4] ? n : null];
  }

  function panelClick(e) {
    var a = e.target.closest("a.jump");
    if (a) {
      var loc = locations[Number(a.dataset.location)];
      if (loc) flyTo(loc[0], loc[1]);
      return;
    }
    if (e.target.closest(".activity-toggle")) { toggleActivity(); return; }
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
    var ok;
    try { ok = document.execCommand("copy"); } catch (err) { ok = false; }
    area.remove();
    return ok;
  }

  var searchWaiters = [];

  function whenSearch(f) {
    if (searchIndex) { f(); return; }
    searchWaiters.push(f);
    loadSearch();
  }

  // ---- Search ----

  var searchInput, searchResults, searchPortions, searchLoading = false;

  function searchControl() {
    searchInput = document.getElementById("uml-search");
    searchResults = document.getElementById("uml-results");
    searchPortions = window.SDMAP_LIST.scrolled(searchResults);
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
    var unlisted = searchIndex.unlistedSet;
    for (var i = 0; i < entries.length; i++) {
      var s = entries[i], n = searchIndex.numbers[i];
      if (unlisted.has(n)) continue;
      var name = s[0].toLowerCase();
      var at = name.indexOf(q);
      var rank = at === 0 ? (name.length === q.length ? 0 : 1) : at > 0 ? 2 : s[2].toLowerCase().indexOf(q) >= 0 ? 3 : -1;
      if (rank >= 0) ranks[rank].push(n);
    }
    var hits = ranks[0].concat(ranks[1], ranks[2], ranks[3]);
    searchPortions.clear();
    searchResults.innerHTML = '<p class="count">' + (hits.length || "No") + (hits.length === 1 ? " hit" : " hits") + "</p>";
    searchPortions.append(searchResults, hits, hitItem);
    searchResults.hidden = false;
    searchResults.scrollTop = 0;
  }

  // The elements that the search lists, by their type and label. Made once
  // for all searches, so that no key waits for it.
  function groupByLabel() {
    var unlisted = searchIndex.unlistedSet = new Set(searchIndex.unlisted), same = searchIndex.same = new Map();
    searchIndex.entries.forEach(function (e, at) {
      var i = searchIndex.numbers[at];
      if (unlisted.has(i)) return;
      var key = labelKey(e), group = same.get(key);
      if (group) group.push(i); else same.set(key, [i]);
    });
  }

  // What a hit is called among those of its type and label (see
  // SDMAP_LIST.naming).
  function hitName(n) {
    var same = searchIndex.same, key = labelKey(entryOf(searchIndex, n));
    if (Array.isArray(same.get(key))) same.set(key, window.SDMAP_LIST.naming(same.get(key), entryNames));
    return same.get(key)(n);
  }

  function labelKey(e) { return e[1] + " " + window.SDMAP_LIST.bare(e[0]); }

  function hitItem(n) {
    var li = document.createElement("li");
    li.tabIndex = 0;
    li.dataset.hit = n;
    li.innerHTML = escapeHtml(hitName(n)) + ' <span class="type">' + escapeHtml(entryOf(searchIndex, n)[1]) + "</span>";
    return li;
  }

  function pick(e) {
    var li = e.target.closest("li");
    if (!li) return;
    searchResults.hidden = true;
    var p = place(Number(li.dataset.hit));
    flyTo(p[0], p[1]);
  }
})();
