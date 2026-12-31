// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only WITH AdditionRef-SDMap-output-exception
//
// The pieces the UML view is drawn of, one renderer for each kind:
// lines, text, ports, the shapes of contracts, arrow heads, and the tests
// of whether something lies in the drawn area. They draw what they are
// given and decide nothing about the zoom (see uml-lod.js).
//
// uml.js makes them with its own element maker (`el`, which reuses the
// elements of the last redraw) and text setter: SDMAP_UML_DRAW(env).
(function () {
  "use strict";

  window.SDMAP_UML_DRAW = function (env) {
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

    // Every shape is drawn through here (see "Drawing rules" in the
    // README). Software rendering paints, dashes and layers a shape by its
    // full size, so a frame millions of pixels wide cost the browser
    // seconds per frame. The gate cuts rects and lines more than
    // env.limit times as wide or high as the drawn area to that area, and
    // leaves out a circle or curve that large, which cannot be cut.
    //
    // A shape beside the drawn area is not painted. The browser makes a
    // picture as large as all that is painted: of what lay far away it was
    // half a million pixels wide, and Chromium at times never came to an
    // end with its tiles, so that the page showed no further frame.
    //
    // The drawn area of a parent comes from its nearest ancestor that has
    // one (uml.js gives the layers theirs at each redraw), through the
    // translate and scale of the groups between: { x, y, w, h, px, font },
    // px being the screen pixels of one unit and font the inherited font
    // size (a length the transforms below scale, as they scale a shape).
    // Outside the layers (markers, patterns) nothing is cut.
    var TRANSFORM = /translate\(([^,]+),([^)]+)\)(?:\s*scale\(([^)]+)\))?/;
    function area(node) {
      var gen = env.gen(), chain = [], n = node, a = null;
      for (; n; n = n.parentNode) {
        if (n.__drawn) { a = n.__drawn; break; }
        if (n.__areaGen === gen) { a = n.__area; break; }
        chain.push(n);
      }
      if (!a) return null;
      for (var i = chain.length - 1; i >= 0; i--) {
        var m = TRANSFORM.exec(chain[i].getAttribute("transform") || "");
        var f = chain[i].getAttribute("font-size");
        if (m) {
          var tx = +m[1], ty = +m[2], k = m[3] ? +m[3] : 1;
          a = { x: (a.x - tx) / k, y: (a.y - ty) / k, w: a.w / k, h: a.h / k, px: a.px * k, font: a.font };
        }
        if (f) a = { x: a.x, y: a.y, w: a.w, h: a.h, px: a.px, font: +f };
        chain[i].__area = a;
        chain[i].__areaGen = gen;
      }
      return a;
    }

    // Whether a shape w x h is too large to be drawn whole.
    function tooLarge(w, h, a) {
      return !!a && (w > env.limit * a.w || h > env.limit * a.h);
    }

    // The attributes `a` of a shape in the rect (x, y, w, h), which is not
    // painted beside the drawn area `ar`; the margin is for its stroke and
    // arrow heads.
    function painted(a, x, y, w, h, ar) {
      if (!ar) return a;
      var m = Math.max(ar.w, ar.h) * 0.1;
      if (!visible(x - m, y - m, w + 2 * m, h + 2 * m, ar)) a.display = "none";
      return a;
    }

    // The period of the dashes of a class in `parent`, in the units of
    // the shape (0 if it has none), whether it is in screen pixels, and
    // whether the class has a stroke at all; read once per class and parent
    // class with a hidden probe.
    var periods = {};
    function period(parent, cls, a) {
      var key = cls + "|" + (parent.getAttribute("class") || ""), known = periods[key];
      if (known === undefined) {
        var probe = document.createElementNS("http://www.w3.org/2000/svg", "rect");
        probe.setAttribute("class", cls);
        probe.setAttribute("visibility", "hidden");
        parent.appendChild(probe);
        var style = getComputedStyle(probe);
        var dash = (style.strokeDasharray || "").split(/[ ,]+/).map(parseFloat).filter(function (v) { return v > 0; });
        if (dash.length % 2) dash = dash.concat(dash);
        known = periods[key] = {
          length: dash.reduce(function (x, y) { return x + y; }, 0),
          fixed: style.vectorEffect === "non-scaling-stroke",
          stroke: style.stroke === "none" ? null : style.stroke,
          width: parseFloat(style.strokeWidth) || 0
        };
        parent.removeChild(probe);
      }
      return { q: known.fixed ? known.length / a.px : known.length, px: known.fixed ? a.px : 1, stroke: known.stroke, width: known.fixed ? known.width / a.px : known.width };
    }

    function copy(attrs) {
      var a = {};
      for (var n in attrs) a[n] = attrs[n];
      return a;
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

    // The part of the rect (x, y, w, h) in `parent` the gate lets through,
    // as { x, y, w, h }, and whether it was cut.
    function bounds(parent, x, y, w, h, cls) {
      var a = area(parent);
      if (tooLarge(w, h, a)) {
        var q = period(parent, cls, a).q, pad = a.w * 0.02;
        var sx = span(x, w, a.x, a.x + a.w, pad, q), sy = span(y, h, a.y, a.y + a.h, pad, q);
        if (sx[0] > x || sy[0] > y || sx[1] < x + w || sy[1] < y + h) {
          return { x: sx[0], y: sy[0], w: sx[1] - sx[0], h: sy[1] - sy[0], clipped: true };
        }
      }
      return { x: x, y: y, w: w, h: h, clipped: false };
    }

    // A rect: `attrs` without x, y, width and height. A cut rect gets the
    // class "clipped" and its whole size as data-rect.
    function rect(parent, x, y, w, h, attrs, key) {
      var a = copy(attrs), cls = attrs["class"] || "", b = bounds(parent, x, y, w, h, cls);
      var ar = area(parent), own = !!ar && Math.max(w, h) * ar.px > OWN_BORDER && period(parent, cls, ar).stroke;
      if (own) a.style = "stroke:none";
      if (b.clipped) {
        a["class"] = cls + " clipped";
        a["data-rect"] = [x, y, w, h].join(",");
      }
      a.x = b.x; a.y = b.y; a.width = b.w; a.height = b.h;
      var node = el("rect", painted(a, x, y, w, h, ar), parent, key);
      if (own) border(parent, x, y, w, h, Math.min(attrs.rx || 0, w / 2, h / 2), { "class": cls });
      return node;
    }

    // From this many pixels on, the longer side of a rect on screen, its
    // border is drawn as lines of its own.
    var OWN_BORDER = 100;

    // The border of a rect with corners of radius `r`, as four lines and
    // the corners, those in the drawn area. Software rendering paints and
    // moves the border of a rect as a picture as large as the rect, and
    // works out all of its dashes; zooming through large or nested boxes
    // stuttered. Of a line it paints the line, with the dashes in view. The
    // dashes run round the rect as they would on it, from the end of its
    // top left corner.
    function border(parent, x, y, w, h, r, attrs) {
      var x1 = x + w, y1 = y + h, a = area(parent), arc = r * Math.PI / 2, at = 0;
      var side = copy(attrs), across = w - 2 * r, down = h - 2 * r;
      side["class"] += " side";
      side.style = "fill:none;pointer-events:none";
      var corner = copy(side);
      var solid = a && period(parent, side["class"], a);
      if (solid && solid.q) solid = null;
      [
        [x + r, y, x1 - r, y, across, x1, y + r, x1 - r, y],
        [x1, y + r, x1, y1 - r, down, x1 - r, y1, x1 - r, y1 - r],
        [x1 - r, y1, x + r, y1, across, x, y1 - r, x, y1 - r],
        [x, y1 - r, x, y + r, down, x + r, y, x, y]
      ].forEach(function (l) {
        if (!a || visible(Math.min(l[0], l[2]), Math.min(l[1], l[3]), Math.abs(l[2] - l[0]), Math.abs(l[3] - l[1]), a)) {
          if (solid) bar(parent, l, solid);
          else poly("line", parent, l.slice(0, 4), side, undefined, at);
        }
        at += l[4];
        if (r > 0 && (!a || visible(l[7], l[8], r, r, a))) {
          var c = copy(corner);
          c["stroke-dashoffset"] = dashOffset(parent, c, a, at);
          curve(parent, "M" + l[2] + "," + l[3] + "A" + r + "," + r + " 0 0 1 " + l[5] + "," + l[6], [l[7], l[8], r, r], c);
        }
        at += arc;
      });
    }

    // A level or upright line without dashes as a filled rect, which reaches
    // half its width into the corners, so that no gap shows there. Firefox
    // hands such a rect to the graphics card (or its software) as it is, and
    // a line as a picture.
    function bar(parent, l, line) {
      var h = line.width / 2;
      var x = Math.min(l[0], l[2]) - h, y = Math.min(l[1], l[3]) - h;
      var b = bounds(parent, x, y, Math.abs(l[2] - l[0]) + 2 * h, Math.abs(l[3] - l[1]) + 2 * h, "side");
      el("rect", { x: b.x, y: b.y, width: b.w, height: b.h, "class": "side", style: "stroke:none;pointer-events:none;fill:" + line.stroke }, parent);
    }

    // Where the dashes of a line start that goes on one of length `len`.
    function dashOffset(parent, attrs, a, len) {
      if (!a || !len) return null;
      var d = period(parent, attrs["class"] || "", a);
      return d.q > 0 ? (len % d.q) * d.px : null;
    }

    // Many rects [x, y, w, h] as one path, each cut like a rect, without
    // those beside the drawn area.
    function rects(parent, list, attrs, key) {
      var a = copy(attrs), ar = area(parent);
      a.d = list.filter(function (r) {
        return !ar || visible(r[0], r[1], r[2], r[3], ar);
      }).map(function (r) {
        var b = bounds(parent, r[0], r[1], r[2], r[3], attrs["class"] || "");
        return rectPath(b.x, b.y, b.w, b.h);
      }).join("");
      return el("path", a, parent, key);
    }

    // Where the segment from p to q, as t in [0, 1], lies in the box
    // [x0, y0, x1, y1] (Liang-Barsky), or null.
    function within(px, py, qx, qy, box) {
      var t0 = 0, t1 = 1, dx = qx - px, dy = qy - py;
      var ps = [-dx, dx, -dy, dy], qs = [px - box[0], box[2] - px, py - box[1], box[3] - py];
      for (var i = 0; i < 4; i++) {
        if (ps[i] === 0) { if (qs[i] < 0) return null; continue; }
        var r = qs[i] / ps[i];
        if (ps[i] < 0) { if (r > t1) return null; if (r > t0) t0 = r; }
        else { if (r < t0) return null; if (r < t1) t1 = r; }
      }
      return [t0, t1];
    }

    // A line through the points [x0, y0, x1, y1, ...] as a polyline, a
    // path or (two points) a line; a path can also have several such runs
    // [[x0, y0, ...], ...]. A cut one keeps the pieces in the drawn area,
    // as one path (one polyline or line if one piece), with arrow heads
    // only on ends it kept and its dashes where they were. `from` is the
    // length of the line that this one goes on, for its dashes.
    function poly(tag, parent, pts, attrs, key, from) {
      var a = copy(attrs), ins = Array.isArray(pts[0]) ? pts : [pts];
      var x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity, i, k;
      ins.forEach(function (q) {
        for (var j = 0; j + 1 < q.length; j += 2) {
          x0 = Math.min(x0, q[j]); x1 = Math.max(x1, q[j]); y0 = Math.min(y0, q[j + 1]); y1 = Math.max(y1, q[j + 1]);
        }
      });
      var ar = area(parent);
      if (!tooLarge(x1 - x0, y1 - y0, ar)) {
        if (from) a["stroke-dashoffset"] = dashOffset(parent, attrs, ar, from);
        return el(tag, painted(geometry(tag, a, ins), x0, y0, x1 - x0, y1 - y0, ar), parent, key);
      }
      var pad = ar.w * 0.02, box = [ar.x - pad, ar.y - pad, ar.x + ar.w + pad, ar.y + ar.h + pad];
      var runs = [], run, len = 0, first = null, start = false, end = false;
      for (k = 0; k < ins.length; k++) {
        var q = ins[k], last = q.length - 4;
        run = null;
        for (i = 0; i + 3 < q.length; i += 2) {
          var px = q[i], py = q[i + 1], qx = q[i + 2], qy = q[i + 3];
          var l = Math.sqrt((qx - px) * (qx - px) + (qy - py) * (qy - py)), t = within(px, py, qx, qy, box);
          if (t) {
            if (!run || t[0] > 0) {
              run = [px + (qx - px) * t[0], py + (qy - py) * t[0]];
              runs.push(run);
              if (first === null) first = len + l * t[0];
            }
            run.push(px + (qx - px) * t[1], py + (qy - py) * t[1]);
            if (t[0] === 0 && i === 0 && k === 0) start = true;
            if (t[1] === 1 && i === last && k === ins.length - 1) end = true;
            if (t[1] < 1) run = null;
          } else run = null;
          len += l;
        }
      }
      var cls = attrs["class"] || "";
      if (!start) a["marker-start"] = null;
      if (!end) a["marker-end"] = null;
      a["class"] = cls + " clipped";
      if (first !== null) a["stroke-dashoffset"] = dashOffset(parent, attrs, ar, (from || 0) + first);
      if (runs.length > 1) tag = "path";
      if (!runs.length) a.display = "none";
      return el(tag, geometry(tag, a, runs.length ? runs : [[]]), parent, key);
    }

    // The attributes `a` with the points of the runs for an element `tag`.
    function geometry(tag, a, runs) {
      var r = runs[0];
      if (tag === "line") {
        a.x1 = r.length ? r[0] : 0; a.y1 = r.length ? r[1] : 0; a.x2 = r.length ? r[2] : 0; a.y2 = r.length ? r[3] : 0;
      } else if (tag === "polyline") a.points = points(r);
      else a.d = runs.filter(function (q) { return q.length; }).map(function (q) { return pathOf(q); }).join("");
      return a;
    }

    // A circle; left out (with no radius) when too large.
    function circle(parent, cx, cy, r, attrs, key) {
      var a = copy(attrs), ar = area(parent);
      a.cx = cx; a.cy = cy; a.r = r;
      painted(a, cx - r, cy - r, 2 * r, 2 * r, ar);
      if (tooLarge(2 * r, 2 * r, ar)) { a.r = 0; a["class"] = (attrs["class"] || "") + " clipped"; }
      return el("circle", a, parent, key);
    }

    // A path `d` within the rect `box` [x, y, w, h] that cannot be cut (an
    // arc, a curve, a symbol); left out (empty) when too large.
    function curve(parent, d, box, attrs, key) {
      var a = copy(attrs), ar = area(parent);
      a.d = d;
      painted(a, box[0], box[1], box[2], box[3], ar);
      if (tooLarge(box[2], box[3], ar)) { a.d = ""; a["class"] = (attrs["class"] || "") + " clipped"; }
      return el("path", a, parent, key);
    }

    // ---- Text ----

    // A text element. One whose letters are taller than the screen (half
    // the drawn area) is hidden: no one reads a single letter that large,
    // and browsers painted such letters as smears or ran out of memory.
    // One beside the drawn area is not painted either (see lettered).
    function label(parent, attrs, key) {
      var a = copy(attrs), ar = area(parent);
      var f = has(attrs["font-size"]) ? +attrs["font-size"] : ar && ar.font;
      if (ar && f > ar.h / 2) a.display = "none";
      var node = el("text", a, parent, key);
      node.__place = { x: +attrs.x || 0, y: +attrs.y || 0, f: f, area: ar };
      return node;
    }

    // Once a text element has its `chars` letters: whether it lies beside
    // the drawn area, on whatever side of its place the letters stand.
    function lettered(node, chars) {
      var p = node.__place, wide = p && p.f * chars;
      if (!p || !painted({}, p.x - wide, p.y - 2 * p.f, 2 * wide, 4 * p.f, p.area).display) return;
      node.setAttribute("display", "none");
      if (node.__attrs) node.__attrs.display = "none";
    }

    // A text cut to `cols` characters, with "…" where it is cut.
    function cut(text, cols) {
      if (cols < 2) return "";
      return text.length > cols ? text.slice(0, cols - 1) + "…" : text;
    }

    // A text element cut to `cols`, with the full text as its title if cut.
    function text(attrs, parent, s, cols, key) {
      var t = label(parent, attrs, key);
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
      var list = lines.map(function (l) { return [l[0], l[1] - top * f, l[2], height * f]; });
      if (list.length) return rects(parent, list, { "class": cls || "bars" }, key);
      return null;
    }

    // ---- Lines ----

    // A polyline through `pts` with its class and arrow heads.
    function line(parent, pts, cls, ends, key) {
      return poly("polyline", parent, pts, {
        "class": cls,
        "marker-start": ends && ends.start ? "url(#" + ends.start + ")" : null,
        "marker-end": ends && ends.end ? "url(#" + ends.end + ")" : null
      }, key);
    }

    // A path through `pts` with its class and arrow heads.
    function path(parent, pts, cls, ends, key) {
      return poly("path", parent, pts, {
        "class": cls,
        "marker-start": ends && ends.start ? "url(#" + ends.start + ")" : null,
        "marker-end": ends && ends.end ? "url(#" + ends.end + ")" : null
      }, key);
    }

    // A straight line from (x1, y1) to (x2, y2).
    function segment(parent, x1, y1, x2, y2, cls, end, key) {
      return poly("line", parent, [x1, y1, x2, y2], { "class": cls, "marker-end": end ? "url(#" + end + ")" : null }, key);
    }

    // An arrow head drawn as a shape, as large as `r` (for lines whose
    // ends are ports that grow with the diagram, where a marker of fixed
    // size would be tiny): at the end of the line q, open or closed.
    function head(parent, q, r, open, cls, key) {
      var m = q.length;
      var a = unit(q[m - 4], q[m - 3], q[m - 2], q[m - 1]), len = r * 1.4, half = r * 0.55;
      var tip = [q[m - 2], q[m - 1]], base = [tip[0] - a[0] * len, tip[1] - a[1] * len];
      var d = "M" + (base[0] - a[1] * half) + "," + (base[1] + a[0] * half) + " L" + tip[0] + "," + tip[1] + " L" + (base[0] + a[1] * half) + "," + (base[1] - a[0] * half);
      return curve(parent, open ? d : d + " z", [tip[0] - len, tip[1] - len, 2 * len, 2 * len], { "class": cls }, key);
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
      ["m-region-mixed", 10, "userSpaceOnUse", "auto", "marker-region cat-mixed", "closed"],
      ["m-flow", 12, "userSpaceOnUse", "auto", "marker-flow", "closed"],
      ["m-flow-open", 12, "userSpaceOnUse", "auto", "marker-flow-open", "open"],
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
      poly("line", pg, [x, y, x + u[0] * (dist - r), y + u[1] * (dist - r)], { "class": "stub" });
      if (kind === "provided") circle(pg, cx, cy, r, { "class": "ball" });
      else {
        var a0 = Math.atan2(-u[1], -u[0]);
        var p0 = [cx + r * Math.cos(a0 - Math.PI / 2), cy + r * Math.sin(a0 - Math.PI / 2)];
        var p1 = [cx + r * Math.cos(a0 + Math.PI / 2), cy + r * Math.sin(a0 + Math.PI / 2)];
        curve(pg, "M" + p0[0] + "," + p0[1] + " A" + r + "," + r + " 0 0 1 " + p1[0] + "," + p1[1], [cx - r, cy - r, 2 * r, 2 * r], { "class": "socket" });
      }
      rect(pg, x - r / 2, y - r / 2, r, r, { "class": "square" });
    }

    // A small port on the side of a shape, where a line meets it (a
    // behaviour's port to its contracts, a call's port).
    function dot(parent, cx, cy, r, cls, key) {
      return circle(parent, cx, cy, r, { "class": cls }, key);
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
      area: area, label: label, lettered: lettered, bounds: bounds, rect: rect, border: border, rects: rects, poly: poly, circle: circle, curve: curve,
      cut: cut, text: text, bars: bars,
      line: line, path: path, segment: segment, head: head, markers: markers,
      port: port, dot: dot, shape: shape
    };
  };
})();
