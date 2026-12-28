// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only WITH AdditionRef-SDMap-output-exception
//
// The levels of detail of the UML view: what of an element shows at which
// zoom. uml.js asks only here; its drawing functions draw what the answer
// says and compare no zoom or threshold themselves.
//
// Each level of the drawing has a scale (see scale): its pixels per unit
// on screen (px), the size of its text on screen (font) and the zoom over
// Fit (fit). Every threshold below is in one of those measures or in the
// size of something on screen, and is named after what it decides.
//
// Nothing fades: whatever shows is drawn at full opacity, so that every
// zoom level at which the camera rests is crisp. A line that has just
// appeared is a hairline, without arrow heads, until the zoom has grown
// by T.hairline.span over the level at which it appeared (see line).
//
// Each level of structure takes its turn (component, part, bean, flow,
// call). At Fit the component diagram shows alone, with the component's
// main ports. From SECONDARY on, the diagrams inside the component's
// areas, its secondary ports and the delegations show, first as
// hairlines that run on to the border of their part; once they are full
// lines the parts have their own ports and show their beans. A bean shows
// the whole of its own level at once, once its text is BEAN px large: its
// ports, the lines from them, the contracts beside it and its behaviours.
// Only the next level, the flow inside a behaviour, waits for more zoom.
//
// A level does not appear out of nothing: GHOST.span of zoom before an
// inner diagram or a bean's own level shows, its boxes show as ghosts,
// light shapes without text, lines or ports (see ghost), so that a large
// box is not empty while one zooms towards what it holds.
(function () {
  "use strict";

  var T = {
    // Text: readable from TEXT px (font size on screen) on; below that,
    // from BARS on, each line is a grey bar of its width. A box's name
    // also shows as a small label of LABEL px until TEXT_FULL, so a name
    // once readable stays readable when zooming in further. The header of
    // a box whose inner diagram shows goes once it is HEADER_GONE large.
    text: { read: 5.5, bars: 1.5, full: 8, headerGone: 100 },
    // The small label: its font, and the least width (px) and characters
    // it needs.
    label: { px: 11, minWidth: 40, minChars: 3 },
    // Boxes: none below HIDE px, a plain outline below OUTLINE px.
    box: { hide: 2, outline: 40 },
    // Shapes (frames, regions, nodes, lifelines) more than LIMIT times as
    // wide or high as the drawn area are cut to it (see "Drawing rules" in
    // the README). Measured without a graphics card: from 2 to 10 no frame
    // took over 50 ms on deep maps, at 200 many took seconds; below 4 the
    // browser's layer work (Layerize) grew at ordinary zoom levels.
    shape: { limit: 4 },
    // Inner diagrams: loaded once their text would be LOAD px large
    // (started ahead from PREFETCH of that), shaded while loading once
    // PENDING px wide, shown once their typical box (the median width) is
    // CHILD px wide. Diagrams inside the component's areas wait for
    // SECONDARY over Fit, those inside its parts for the parts' ports.
    inner: { load: 0.2, prefetch: 0.4, pending: 160, child: 12 },
    // Zoom over Fit from which a component's secondary ports, its
    // delegations and the diagrams inside its areas show.
    fit: { secondary: 1.5 },
    // How much the zoom grows before a new line is a full line.
    hairline: { span: 1.5 },
    // Edges show once the typical box of their diagram is CHILD px wide,
    // and an edge only if at least MIN_LENGTH px long on screen.
    edge: { child: 60, minLength: 12 },
    // A bean shows its own level (ports, contracts, behaviours) once its
    // text is CONTENTS px large.
    bean: { contents: 8 },
    // The events between two parts: one line until the lines of each
    // event lie TRACK px apart, then a line each, a corridor only once its
    // lines lie GAP px apart.
    event: { track: 10, gap: 7 },
    // Flows (sequences and activities): drawn once their area is AREA px
    // wide and a step ROW px high; refs inside refs only REF_DEPTH deep.
    // A node of an activity opens once its area is AREA px wide and its
    // tag (TAG of its text's size) is readable.
    flow: { area: 60, row: 8, refDepth: 3, tag: 0.4 },
    // Data structures: their text reads, and turns to bars, as all text
    // does; a frame under a message is loaded and drawn from FRAME px wide,
    // and a structure only if at least MIN px; its classes show from SHOW
    // px wide (see structure).
    structure: { frame: 6, min: 2, show: 240 },
    // Ghosts: an inner diagram or a bean's own level shows as ghosts from
    // SPAN of zoom before it shows (two steps of the + key), each of its
    // boxes only if at least MIN px wide and high.
    ghost: { span: 2.25, min: 3 }
  };

  // The scale of a level: s world units per unit, k pixels per world unit
  // (the camera), `font` the size of text in units and `fit` the zoom of
  // Fit.
  function scale(s, k, font, fit) {
    var px = s * k;
    return { s: s, px: px, font: font * px, fit: k / fit };
  }

  // A text at `font` px on screen: "text" once readable, "bars" from
  // `bars` (by default T.text.bars) on, else "none".
  function text(font, bars) {
    if (font >= T.text.read) return "text";
    return font >= (has(bars) ? bars : T.text.bars) ? "bars" : "none";
  }

  // A line that shows once `value` reaches `from`: "none" before, a
  // "hairline" until `value` has grown by the span, then "full".
  function line(value, from) {
    if (value < from) return "none";
    return value < from * T.hairline.span ? "hairline" : "full";
  }

  // How the component level stands at a zoom over Fit: whether its
  // secondary ports, delegations and inner diagrams show (`secondary`),
  // and how the lines of that level are drawn (`lines`: "none",
  // "hairline" or "full"; the parts have their own ports once "full").
  function component(fit) {
    var lines = line(fit, T.fit.secondary);
    return { fit: fit, secondary: lines !== "none", lines: lines, partPorts: lines === "full" };
  }

  // How a data structure in the body of its shape (a table, an envelope,
  // a frame) shows when it is `width` px wide on screen: "full" (its
  // classes, by name until their members read) from SHOW px, else
  // "badge" (how many tables and classes it has).
  function structure(width) {
    return width >= T.structure.show ? "full" : "badge";
  }

  // Whether a box of `w` by `h` px on screen shows as a ghost.
  function ghost(w, h) { return w >= T.ghost.min && h >= T.ghost.min; }

  // A box of `w` by `h` px on screen: "none", "outline" or "full".
  function boxForm(w, h) {
    if (w < T.box.hide || h < T.box.hide) return "none";
    return w < T.box.outline ? "outline" : "full";
  }

  // What a box shows at scale `sc`: its text ("text", "bars", "none"), the
  // small label, its own level's contents (a bean's ports, contracts and
  // behaviours) or their ghosts (see ghost), its ports' names. `inner` is
  // the box's inner diagram, if it has one.
  function box(sc, inner) {
    var t = text(sc.font);
    if (t === "text" && inner && sc.font >= T.text.headerGone) t = "none";
    return {
      text: t,
      label: sc.font < T.text.full,
      contents: sc.font >= T.bean.contents,
      ghost: sc.font < T.bean.contents && sc.font * T.ghost.span >= T.bean.contents,
      readable: sc.font >= T.text.read,
      // The cards of a component's interfaces and the lines to them show
      // with the text of its inner diagram.
      cards: !!inner && sc.font / inner[4] >= T.text.read
    };
  }

  // What the inner diagram of a box shows, at the inner scale `sc`, with
  // its typical box `child` px wide. `depth` is 0 for the top level,
  // `part` whether the box is a part of a component, `comp` whether it is
  // a component, `zoom` the component level (see component). `ghost`:
  // whether its boxes show as ghosts, as it would show at GHOST.span times
  // the zoom.
  function inner(sc, widthPx, child, depth, part, comp, zoom) {
    var d = {
      load: depth === 0 || sc.font >= T.inner.load,
      prefetch: sc.font >= T.inner.load * T.inner.prefetch,
      pending: widthPx >= T.inner.pending,
      readable: sc.font >= T.text.read,
      beans: sc.font >= T.bean.contents
    };
    var waits = part ? !zoom.partPorts : !zoom.secondary;
    d.shown = depth === 0 || (child >= T.inner.child && !waits);
    // The gate of the component level, as a zoom over Fit: the areas wait
    // for SECONDARY, the parts for their ports (the lines full).
    var gate = !waits ? 0 : part ? T.fit.secondary * T.hairline.span : T.fit.secondary;
    d.ghost = !d.shown && child * T.ghost.span >= T.inner.child && zoom.fit * T.ghost.span >= gate;
    // The component's own diagram always shows its lines; they follow the
    // component level. Other diagrams' edges follow the size of their boxes.
    d.edges = comp ? (zoom.lines === "none" ? "hairline" : zoom.lines) : line(child, T.edge.child);
    return d;
  }

  // How many lines the events between two parts are split into (0, 1 or
  // 2) at the scale `sc`, given the gaps between the lines of a corridor
  // (`gaps`, in units, or null).
  function eventLevel(sc, lineHeight, zoom, gaps) {
    if (!zoom.secondary) return 0;
    var track = lineHeight * 1.46 * sc.px;
    var level = track < T.event.track ? 0 : track < 2 * T.event.track ? 1 : 2;
    if (gaps && level >= 2 && gaps[1] * sc.px < T.event.gap) level = 1;
    if (gaps && level >= 1 && gaps[0] * sc.px < T.event.gap) level = 0;
    return level;
  }

  // How a port shows: "none", "hairline" or "full". A bean's port shows
  // with the bean's contents; a component's main port always; a secondary
  // port and the port of a part follow the component level, a part's
  // port only once that level's lines are full.
  function port(p, zoom, contents) {
    if (p.bean) return contents ? "full" : "none";
    if (p.inner) return zoom.partPorts ? "full" : "none";
    if (p.secondary) return zoom.lines;
    return "full";
  }

  // Whether a flow of rows `row` units high at `px` pixels per unit is
  // drawn, and an area `w` units wide opens.
  function rows(row, px) { return row * px >= T.flow.row; }
  function area(w, px) { return w * px >= T.flow.area; }

  function has(v) { return v !== null && v !== undefined; }

  window.SDMAP_LOD = {
    T: T, scale: scale, text: text, line: line, component: component, boxForm: boxForm, ghost: ghost,
    box: box, inner: inner, eventLevel: eventLevel, port: port, rows: rows, area: area, structure: structure
  };
})();
