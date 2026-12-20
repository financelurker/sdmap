// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
//
// The pieces the UML view is drawn of, one renderer for each kind:
// lines, text, ports, the shapes of contracts, arrow heads, and the tests
// of whether something lies in the drawn area. They draw what they are
// given and decide nothing about the zoom (see uml-lod.js).
//
// uml.js makes them with its own element maker (`el`, which reuses the
// elements of the last redraw) and text setter: SDM_UML_DRAW(env).
(function () {
  "use strict";

  window.SDM_UML_DRAW = function (env) {
    var el = env.el, setText = env.setText;

    // ---- Geometry ----

    // The points [x0, y0, x1, y1, ...] as a polyline's points, and as a
    // path (closed with z if `closed`).
    function points(pts) {
      var out = [];
      for (var i = 0; i + 1 < pts.length; i += 2) out.push(pts[i] + "," + pts[i + 1]);
      return out.join(" ");
    }

    function pathOf(pts, closed) {
      var d = "M" + pts[0] + "," + pts[1];
      for (var i = 2; i + 1 < pts.length; i += 2) d += "L" + pts[i] + "," + pts[i + 1];
      return closed ? d + "z" : d;
    }

    // Points given as pairs [[x, y], ...] made flat.
    function flat(pairs) {
      var out = [];
      pairs.forEach(function (q) { out.push(q[0], q[1]); });
      return out;
    }

    // A rect as a piece of a path, to put many in one path.
    function rectPath(x, y, w, h) { return "M" + x + "," + y + "h" + w + "v" + h + "h" + (-w) + "z"; }

    // The unit vector from (x0, y0) to (x1, y1).
    function unit(x0, y0, x1, y1) {
      var dx = x1 - x0, dy = y1 - y0, l = Math.sqrt(dx * dx + dy * dy) || 1;
      return [dx / l, dy / l];
    }

    // ---- In the drawn area ----

    // Whether a rect (world units) meets the drawn area `view`, and
    // whether it covers all of it.
    function visible(x, y, w, h, view) {
      return !(x > view.x + view.w || y > view.y + view.h || x + w < view.x || y + h < view.y);
    }

    function covers(x, y, w, h, view) {
      return x <= view.x && y <= view.y && x + w >= view.x + view.w && y + h >= view.y + view.h;
    }

    function inView(x, y, view) {
      return x >= view.x && x <= view.x + view.w && y >= view.y && y <= view.y + view.h;
    }

    // ---- The drawing gate ----

    // Every large shape is drawn through here (see "Drawing rules" in the
    // README): one far larger than the drawn area is cut to it. Software
    // rendering paints, dashes and layers a shape by its full size, so a
    // frame millions of pixels wide cost the browser seconds per frame.
    //
    // `area` is the drawn area in the units of the shape's parent:
    // { x, y, w, h, px }, px being the screen pixels of one unit.

    // Whether a shape w x h is too large to be drawn whole.
    function tooLarge(w, h, area) {
      return w > env.limit * area.w || h > env.limit * area.h;
    }

    // The period of the dashes of a class, in the units of the shape (0
    // if it has none), read once from the style sheet with a hidden probe.
    var periods = {};
    function period(cls, area) {
      var known = periods[cls];
      if (known === undefined) {
        var root = env.root(), probe = document.createElementNS("http://www.w3.org/2000/svg", "rect");
        probe.setAttribute("class", cls);
        probe.setAttribute("visibility", "hidden");
        root.appendChild(probe);
        var style = getComputedStyle(probe);
        var dash = (style.strokeDasharray || "").split(/[ ,]+/).map(parseFloat).filter(function (v) { return v > 0; });
        if (dash.length % 2) dash = dash.concat(dash);
        known = periods[cls] = {
          length: dash.reduce(function (a, b) { return a + b; }, 0),
          fixed: style.vectorEffect === "non-scaling-stroke"
        };
        root.removeChild(probe);
      }
      return known.fixed ? known.length / area.px : known.length;
    }

    // The span [a, a + l] cut to [lo, hi] with a margin, its ends moved
    // out to whole dash periods `q` from a, so that the dashes stay where
    // they were while the view moves.
    function span(a, l, lo, hi, pad, q) {
      var s0 = Math.max(a, lo - pad), s1 = Math.min(a + l, hi + pad);
      if (q > 0) {
        s0 = Math.max(a, a + Math.floor((s0 - a) / q) * q);
        s1 = Math.min(a + l, a + Math.ceil((s1 - a) / q) * q);
      }
      // A shape beside the drawn area keeps an empty piece.
      return [s0, Math.max(s0, s1)];
    }

    // The part of the rect (x, y, w, h) the gate lets through, as
    // [x, y, w, h], and whether it was cut.
    function bounds(x, y, w, h, cls, area) {
      if (tooLarge(w, h, area)) {
        var q = period(cls, area), pad = area.w * 0.02;
        var sx = span(x, w, area.x, area.x + area.w, pad, q), sy = span(y, h, area.y, area.y + area.h, pad, q);
        if (sx[0] > x || sy[0] > y || sx[1] < x + w || sy[1] < y + h) {
          return { x: sx[0], y: sy[0], w: sx[1] - sx[0], h: sy[1] - sy[0], clipped: true };
        }
      }
      return { x: x, y: y, w: w, h: h, clipped: false };
    }

    // A rect through the gate: `attrs` without x, y, width and height. A
    // cut rect gets the class "clipped" and its whole size as data-rect.
    function rect(parent, x, y, w, h, attrs, area, key) {
      var a = {}, cls = attrs["class"] || "", b = bounds(x, y, w, h, cls, area);
      for (var n in attrs) a[n] = attrs[n];
      if (b.clipped) {
        a["class"] = cls + " clipped";
        a["data-rect"] = [x, y, w, h].join(",");
      }
      a.x = b.x; a.y = b.y; a.width = b.w; a.height = b.h;
      return el("rect", a, parent, key);
    }

    // An upright or level line through the gate, cut like a rect's side
    // (its dashes start at (x1, y1)).
    function rule(parent, x1, y1, x2, y2, attrs, area, key) {
      var a = {}, cls = attrs["class"] || "";
      for (var n in attrs) a[n] = attrs[n];
      var l = Math.abs(x2 - x1) + Math.abs(y2 - y1);
      if (tooLarge(Math.abs(x2 - x1), Math.abs(y2 - y1), area)) {
        // Along the line, from (x1, y1): where the drawn area begins and ends.
        var level = y1 === y2, dir = (level ? x2 - x1 : y2 - y1) < 0 ? -1 : 1;
        var lo = level ? area.x : area.y, hi = lo + (level ? area.w : area.h), from = level ? x1 : y1;
        var t = dir > 0 ? [lo - from, hi - from] : [from - hi, from - lo];
        var cut = span(0, l, t[0], t[1], area.w * 0.02, period(cls, area));
        var ux = level ? dir : 0, uy = level ? 0 : dir;
        a["class"] = cls + " clipped";
        x2 = x1 + ux * cut[1]; y2 = y1 + uy * cut[1];
        x1 = x1 + ux * cut[0]; y1 = y1 + uy * cut[0];
      }
      a.x1 = x1; a.y1 = y1; a.x2 = x2; a.y2 = y2;
      return el("line", a, parent, key);
    }

    // ---- Text ----

    // A text cut to `cols` characters, with "…" where it is cut.
    function cut(text, cols) {
      if (cols < 2) return "";
      return text.length > cols ? text.slice(0, cols - 1) + "…" : text;
    }

    // A text element cut to `cols`, with the full text as its title if cut.
    function text(attrs, parent, s, cols, key) {
      var t = el("text", attrs, parent, key);
      var shown = has(cols) ? cut(s, cols) : s;
      setText(t, shown);
      if (shown !== s) setText(el("title", {}, t), s);
      return t;
    }

    // Lines of text too small to read as grey bars, one path: each line is
    // [x, baseline y, width] at font size `f`; the bar spans `top` to
    // `top - height` of the font above the baseline.
    function bars(parent, lines, f, cls, key, shape) {
      var top = shape ? shape[0] : 0.7, height = shape ? shape[1] : 0.5;
      var d = lines.map(function (l) { return rectPath(l[0], l[1] - top * f, l[2], height * f); });
      if (d.length) return el("path", { d: d.join(""), "class": cls || "bars" }, parent, key);
      return null;
    }

    // ---- Lines ----

    // A polyline through `pts` with its class and arrow heads.
    function line(parent, pts, cls, ends, key) {
      return el("polyline", {
        points: points(pts),
        "class": cls,
        "marker-start": ends && ends.start ? "url(#" + ends.start + ")" : null,
        "marker-end": ends && ends.end ? "url(#" + ends.end + ")" : null
      }, parent, key);
    }

    // A path through `pts` with its class and arrow heads.
    function path(parent, pts, cls, ends, key) {
      return el("path", {
        d: pathOf(pts),
        "class": cls,
        "marker-start": ends && ends.start ? "url(#" + ends.start + ")" : null,
        "marker-end": ends && ends.end ? "url(#" + ends.end + ")" : null
      }, parent, key);
    }

    // A straight line from (x1, y1) to (x2, y2).
    function segment(parent, x1, y1, x2, y2, cls, end, key) {
      return el("line", { x1: x1, y1: y1, x2: x2, y2: y2, "class": cls, "marker-end": end ? "url(#" + end + ")" : null }, parent, key);
    }

    // An arrow head drawn as a shape, as large as `r` (for lines whose
    // ends are ports that grow with the diagram, where a marker of fixed
    // size would be tiny): at the end of the line q, open or closed.
    function head(parent, q, r, open, cls, key) {
      var m = q.length;
      var a = unit(q[m - 4], q[m - 3], q[m - 2], q[m - 1]), len = r * 1.4, half = r * 0.55;
      var tip = [q[m - 2], q[m - 1]], base = [tip[0] - a[0] * len, tip[1] - a[1] * len];
      var d = "M" + (base[0] - a[1] * half) + "," + (base[1] + a[0] * half) + " L" + tip[0] + "," + tip[1] + " L" + (base[0] + a[1] * half) + "," + (base[1] - a[0] * half);
      return el("path", { d: open ? d : d + " z", "class": cls }, parent, key);
    }

    // ---- Arrow heads as markers ----

    // The markers of the view, each a triangle (open, or closed and
    // filled by its class) or the circle with a cross of a nesting:
    // [id, size, units, orient, class of the shape, shape].
    var MARKERS = [
      ["m-triangle", 12, "userSpaceOnUse", "auto-start-reverse", "marker-hollow", "closed"],
      ["m-arrow", 12, "userSpaceOnUse", "auto-start-reverse", "marker-open", "open"],
      ["m-delegation", 12, "userSpaceOnUse", "auto", "marker-delegation", "closed"],
      ["m-feed", 24, "userSpaceOnUse", "auto-start-reverse", "marker-delegation", "closed"],
      ["m-event", 12, "userSpaceOnUse", "auto", "marker-event", "closed"],
      ["m-rel", 6, "strokeWidth", "auto", "marker-rel", "closed"],
      ["m-region-data", 10, "userSpaceOnUse", "auto", "marker-region cat-data", "closed"],
      ["m-region-control", 10, "userSpaceOnUse", "auto", "marker-region cat-control", "closed"],
      ["m-region-configuration", 10, "userSpaceOnUse", "auto", "marker-region cat-configuration", "closed"],
      ["m-flow", 12, "userSpaceOnUse", "auto", "marker-flow", "closed"],
      ["m-data", 10, "userSpaceOnUse", "auto", "marker-data", "closed"],
      ["m-ext", 10, "userSpaceOnUse", "auto", "marker-ext", "closed"],
      ["m-nest", 14, "userSpaceOnUse", "auto", "marker-hollow", "nest"]
    ];

    function markers(defs) {
      MARKERS.forEach(function (m) {
        var box = m[5] === "nest" ? 14 : 12;
        var mk = el("marker", { id: m[0], viewBox: "0 0 " + box + " " + box, refX: box, refY: box / 2, markerWidth: m[1], markerHeight: m[1], orient: m[3], markerUnits: m[2] }, defs);
        if (m[5] === "nest") {
          el("circle", { cx: 7, cy: 7, r: 6, "class": m[4] }, mk);
          el("path", { d: "M1,7 H13 M7,1 V13", "class": "marker-open" }, mk);
        } else {
          el("path", { d: m[5] === "open" ? "M0,0 L12,6 L0,12" : "M0,0 L12,6 L0,12 z", "class": m[4] }, mk);
        }
      });
    }

    // ---- Ports ----

    // A port in UML notation: a stub from where it meets the border
    // (x, y) out along u to a ball (provided) or a socket (required) whose
    // centre lies `dist` from the border, the socket open away from its
    // box; and a square on the border, half as wide as the ball.
    function port(pg, x, y, u, dist, r, kind) {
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

    // A small port on the side of a shape, where a line meets it (a
    // behaviour's port to its contracts, a call's port).
    function dot(parent, cx, cy, r, cls, key) {
      return el("circle", { cx: cx, cy: cy, r: r, "class": cls }, parent, key);
    }

    // ---- Shapes of contracts ----

    // The outline of a contract of `kind` in the rect (x, y, w, h), as a
    // path, the same wherever the contract is drawn (beside a bean, in an
    // activity): a table a cylinder, records a stack of sheets, a channel
    // a pipe, a file a page with a folded corner, a folder a folder, a
    // trigger an accept event action, a message an envelope, anything
    // else a rect. A table, a message or a rect whose body holds more
    // below its name (a data structure) has its lid or flap and its name
    // in the top `flap` of it. `name` is where the middle of its name's baseline
    // sits, before the text's own offset.
    function shape(kind, x, y, w, h, flap) {
      var top = has(flap) ? flap : h, d, tx = x + w / 2, ty = y + top / 2;
      switch (kind) {
        case "table":
          var ry = top * 0.14;
          d = "M" + x + "," + (y + ry) + "v" + (h - 2 * ry) + "a" + w / 2 + "," + ry + " 0 0 0 " + w + ",0v" + (-(h - 2 * ry)) +
            "a" + w / 2 + "," + ry + " 0 0 0 " + (-w) + ",0a" + w / 2 + "," + ry + " 0 0 0 " + w + ",0";
          ty = y + top * 0.6;
          break;
        case "channel":
          var rx = h * 0.22;
          d = "M" + (x + rx) + "," + y + "h" + (w - 2 * rx) + "a" + rx + "," + h / 2 + " 0 0 1 0," + h + "h" + (-(w - 2 * rx)) +
            "a" + rx + "," + h / 2 + " 0 0 1 0," + (-h) + "a" + rx + "," + h / 2 + " 0 0 1 0," + h;
          tx = x + w / 2 + h * 0.11;
          break;
        case "file":
          var c = h * 0.3;
          d = "M" + x + "," + y + "h" + (w - c) + "l" + c + "," + c + "v" + (h - c) + "h" + (-w) + "zM" + (x + w - c) + "," + y + "v" + c + "h" + c;
          break;
        case "folder":
          var t = h * 0.2;
          d = "M" + x + "," + (y + t) + "h" + w * 0.35 + "l" + t + "," + (-t) + "h" + (w * 0.65 - t) + "v" + h + "h" + (-w) + "z";
          ty = y + h * 0.6;
          break;
        case "trigger":
          var nt = h * 0.35;
          d = "M" + x + "," + y + "h" + w + "v" + h + "h" + (-w) + "l" + nt + "," + (-h / 2) + "z";
          tx = x + w / 2 + h * 0.11;
          break;
        case "records":
          var sh = h * 0.12;
          d = "M" + (x + 2 * sh) + "," + (y + sh) + "v" + (-sh) + "h" + (w - 2 * sh) + "v" + (h - 2 * sh) + "h" + (-sh) +
            "M" + (x + sh) + "," + (y + 2 * sh) + "v" + (-sh) + "h" + (w - 2 * sh) + "v" + (h - 2 * sh) + "h" + (-sh) +
            "M" + x + "," + (y + 2 * sh) + "h" + (w - 2 * sh) + "v" + (h - 2 * sh) + "h" + (-(w - 2 * sh)) + "z";
          tx = x + w / 2 - h * 0.12;
          break;
        case "message":
          d = "M" + x + "," + y + "h" + w + "v" + h + "h" + (-w) + "zM" + x + "," + y + "l" + w / 2 + "," + top * 0.35 + "l" + w / 2 + "," + (-top * 0.35);
          ty = y + top * 0.64;
          break;
        default:
          d = rectPath(x, y, w, h);
      }
      return { d: d, name: [tx, ty] };
    }

    function has(v) { return v !== null && v !== undefined; }

    return {
      points: points, pathOf: pathOf, flat: flat, rectPath: rectPath, unit: unit,
      visible: visible, covers: covers, inView: inView,
      bounds: bounds, rect: rect, rule: rule,
      cut: cut, text: text, bars: bars,
      line: line, path: path, segment: segment, head: head, markers: markers,
      port: port, dot: dot, shape: shape
    };
  };
})();
