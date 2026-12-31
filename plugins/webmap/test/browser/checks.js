// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Checks of what the UML view has drawn, run inside the page. Each returns
// a list of problems, empty when all is well. Playwright sends the function
// to the page as source, so it must not use anything defined outside it. They look at the SVG as the
// browser lays it out, in screen pixels, so they catch what a reader sees:
// text that runs out of its box, boxes on top of each other, diagrams that
// spill out of their parent, and numbers that are not numbers.

/* global document */

function renderProblems(limit) {
  // The screen rect of a frame; a frame cut to the drawn area keeps its
  // full rect in data-rect.
  const frameRect = (rect) => {
    if (!rect.dataset.rect) return rect.getBoundingClientRect();
    const [x, y, w, h] = rect.dataset.rect.split(",").map(Number);
    const m = rect.getScreenCTM();
    const a = new DOMPoint(x, y).matrixTransform(m), b = new DOMPoint(x + w, y + h).matrixTransform(m);
    return { left: a.x, top: a.y, right: b.x, bottom: b.y, width: b.x - a.x, height: b.y - a.y };
  };
  // The screen rect of a line's points, without its stroke and arrow
  // head: Firefox counts those in a line's bounding rect, Chromium does
  // not, and a delegation ends right at the frame of its component.
  const lineRect = (line) => {
    const m = line.getScreenCTM();
    const ps = Array.from(line.points, (p) => new DOMPoint(p.x, p.y).matrixTransform(m));
    const xs = ps.map((p) => p.x), ys = ps.map((p) => p.y);
    const left = Math.min(...xs), top = Math.min(...ys), right = Math.max(...xs), bottom = Math.max(...ys);
    return { left, top, right, bottom, width: right - left, height: bottom - top };
  };
  // The lines of a group of paths without their arrows, which Firefox counts
  // in a bounding box with the whole area of the marker.
  const pathsRect = (group) => {
    const ps = Array.from(group.querySelectorAll("path")).flatMap((path) => {
      const b = path.getBBox(), m = path.getScreenCTM();
      return [[b.x, b.y], [b.x + b.width, b.y + b.height]].map(([x, y]) => new DOMPoint(x, y).matrixTransform(m));
    });
    if (ps.length === 0) return { left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0 };
    const xs = ps.map((p) => p.x), ys = ps.map((p) => p.y);
    const left = Math.min(...xs), top = Math.min(...ys), right = Math.max(...xs), bottom = Math.max(...ys);
    return { left, top, right, bottom, width: right - left, height: bottom - top };
  };
  const problems = [];
  const report = (what, node) => {
    if (problems.length < limit) problems.push(what + ": " + describe(node));
  };
  const svg = document.getElementById("uml");

  // Attributes that were computed from missing or broken numbers.
  for (const node of svg.querySelectorAll("*")) {
    for (const a of node.attributes) {
      if (/NaN|Infinity|undefined|null/.test(a.value)) report("bad attribute " + a.name + "=" + a.value, node);
    }
  }

  // No frame is drawn far larger than the screen: uml.js cuts frames more
  // than HUGE_BOX (200) times as large as the drawn area (the screen and
  // its overscan), because huge shapes stall the browser's paint for
  // seconds. The limit here leaves room for any overscan up to 50 %.
  const screen = svg.getBoundingClientRect();
  const hugeW = 200 * 2 * screen.width, hugeH = 200 * 2 * screen.height;

  const boxes = Array.from(svg.querySelectorAll("g.box"));
  for (const g of boxes) {
    const drawn = g.querySelector(":scope > rect.frame").getBoundingClientRect();
    if (drawn.width > hugeW || drawn.height > hugeH) report("huge frame drawn (" + rectText(drawn) + ")", g);
    const frame = frameRect(g.querySelector(":scope > rect.frame"));
    // Below this size a box is a dot; there is nothing to read in it.
    if (frame.width < 24 || frame.height < 12) continue;
    const tol = 1.5 + frame.width * 0.002;

    // Text stays inside the frame of its box.
    const texts = Array.from(g.querySelectorAll(":scope > g.text > text, :scope > g.tiny-label > text"));
    const rects = texts.map((t) => t.getBoundingClientRect());
    rects.forEach((r, i) => {
      if (r.width === 0) return;
      if (r.left < frame.left - tol || r.right > frame.right + tol || r.top < frame.top - tol || r.bottom > frame.bottom + tol) {
        report("text outside its box (" + rectText(r) + " in " + rectText(frame) + ")", texts[i]);
      }
    });

    // Lines of text of one box do not run into each other. The small name
    // label lies on top of the text on purpose, over a strip that covers it,
    // until the text is large enough to read.
    const isLabel = texts.map((t) => t.parentNode.classList.contains("tiny-label"));
    for (let i = 0; i < rects.length; i++) {
      for (let j = i + 1; j < rects.length; j++) {
        if (isLabel[i] !== isLabel[j]) continue;
        const over = overlap(rects[i], rects[j]);
        if (over.h > 0.25 * Math.min(rects[i].height, rects[j].height) && over.w > 1) {
          report("text lines overlap", texts[j]);
        }
      }
    }

    // An inner diagram, edges and labels included, stays inside its box;
    // the cards of a component's interfaces lie outside it, apart from it.
    const inner = g.querySelector(":scope > g.inner");
    if (inner && inner.childElementCount > 0) {
      const parts = Array.from(inner.children).filter((c) => !c.classList.contains("card"));
      for (const c of parts) {
        const r = c.tagName === "polyline" ? lineRect(c) : c.classList.contains("feeds") ? pathsRect(c) : c.getBoundingClientRect();
        if (r.width === 0 && r.height === 0) continue;
        if (r.left < frame.left - tol || r.right > frame.right + tol || r.top < frame.top - tol || r.bottom > frame.bottom + tol) {
          report("inner diagram outside its box (" + rectText(r) + " in " + rectText(frame) + ")", g);
          break;
        }
      }
      for (const c of inner.querySelectorAll(":scope > g.card")) {
        const r = c.querySelector(":scope > rect.frame").getBoundingClientRect();
        if (overlap(r, frame).w > tol && overlap(r, frame).h > tol) report("card overlaps its component", c);
      }
    }
  }

  // A bean's behaviours: each lies inside its bean (and inside the frame
  // of their grid) and apart from the others, with its name and its flow
  // inside it. In a flow, texts do not run into each other, and the text
  // of a state mark stays in its mark.
  for (const g of boxes) {
    const frame = frameRect(g.querySelector(":scope > rect.frame"));
    if (frame.width < 24 || frame.height < 12) continue;
    const tol = 1.5 + frame.width * 0.002;
    const grid = g.querySelector(":scope > g.behaviours > rect.behaviours-frame");
    const outer = grid ? frameRect(grid) : frame;
    const items = Array.from(g.querySelectorAll(":scope > g.behaviours g.behaviour"));
    const rects = items.map((b) => frameRect(b.querySelector(":scope > rect.behaviour-frame")));
    rects.forEach((r, i) => {
      if (!inside(r, outer, tol)) report("behaviour outside its bean (" + rectText(r) + " in " + rectText(outer) + ")", items[i]);
      const itol = 1.5 + r.width * 0.002;
      for (const t of items[i].querySelectorAll(":scope > text")) {
        const tr = t.getBoundingClientRect();
        if (tr.width > 0 && !inside(tr, r, itol)) report("behaviour name outside its box", t);
      }
      const flow = items[i].querySelector(":scope > g.flow");
      if (flow && flow.childElementCount > 0 && !inside(pointsRect(flow), r, itol)) report("flow outside its behaviour", items[i]);
      for (let j = i + 1; j < rects.length; j++) {
        const over = overlap(r, rects[j]);
        if (over.w > 1 && over.h > 1) report("behaviours overlap", items[j]);
      }
    });
  }
  for (const flow of svg.querySelectorAll("g.flow")) {
    const texts = Array.from(flow.querySelectorAll(":scope > text")).map((t) => [t, t.getBoundingClientRect()]).filter((x) => x[1].width > 0);
    for (let i = 0; i < texts.length; i++) {
      for (let j = i + 1; j < texts.length; j++) {
        const over = overlap(texts[i][1], texts[j][1]);
        if (over.h > 0.25 * Math.min(texts[i][1].height, texts[j][1].height) && over.w > 1) report("flow texts overlap", texts[j][0]);
      }
    }
    for (const mark of flow.querySelectorAll(":scope > text.flow-state-text")) {
      const pill = mark.previousElementSibling;
      const r = mark.getBoundingClientRect();
      if (pill && r.width > 0 && !inside(r, pill.getBoundingClientRect(), 1.5)) report("state mark text outside its mark", mark);
    }
  }

  // No line starts or ends inside the square of a port: a delegation
  // meets a component's port, as a part's line meets its own, at the edge
  // of the square, so that an arrow there stops at it.
  for (const comp of boxes) {
    const squares = Array.from(comp.querySelectorAll(":scope > g.ports > g.port:not(.inner):not(.bean) > rect.square"))
      .map((q) => q.getBoundingClientRect()).filter((r) => r.width >= 4);
    if (squares.length === 0) continue;
    for (const line of comp.querySelectorAll(":scope > g.inner > polyline.edge.delegation")) {
      const m = line.getScreenCTM();
      const n = line.points.length;
      for (const p of [line.points[0], line.points[n - 1]]) {
        const at = new DOMPoint(p.x, p.y).matrixTransform(m);
        for (const r of squares) {
          const tol = Math.max(1, r.width * 0.02);
          if (at.x > r.left + tol && at.x < r.right - tol && at.y > r.top + tol && at.y < r.bottom - tol) {
            report("line ends inside a port's square (" + rectText(r) + ")", line);
          }
        }
      }
    }
  }

  // The ports of a behaviour lie on its sides, within its height: many
  // contracts share one port, on a bus, rather than running past it.
  for (const regions of svg.querySelectorAll("g.regions")) {
    const bean = regions.parentNode;
    // Behaviours too small for a box of their own are one outline.
    if (bean.querySelector(":scope > g.behaviours path.behaviour-frame")) continue;
    const items = Array.from(bean.querySelectorAll(":scope > g.behaviours g.behaviour > rect.behaviour-frame")).map(frameRect);
    if (items.length === 0) continue;
    const view = svg.closest("#uml-stage").getBoundingClientRect();
    for (const port of regions.querySelectorAll(":scope > circle.region-port")) {
      const r = port.getBoundingClientRect();
      if (r.bottom < view.top || r.top > view.bottom || r.right < view.left || r.left > view.right) continue;
      const cy = r.top + r.height / 2, cx = r.left + r.width / 2;
      const tol = r.height;
      if (!items.some((b) => cy >= b.top - 1 && cy <= b.bottom + 1 && cx >= b.left - tol && cx <= b.right + tol)) {
        report("port of a behaviour beside it, off its sides", port);
      }
    }
  }

  // Boxes side by side in one diagram do not overlap.
  const groups = new Map();
  for (const g of boxes) {
    const list = groups.get(g.parentNode) || [];
    list.push(g);
    groups.set(g.parentNode, list);
  }
  for (const list of groups.values()) {
    const rects = list.slice(0, 1500).map((g) => frameRect(g.querySelector(":scope > rect.frame")));
    for (let i = 0; i < rects.length; i++) {
      for (let j = i + 1; j < rects.length; j++) {
        const over = overlap(rects[i], rects[j]);
        if (over.w > 1 && over.h > 1) report("boxes overlap (" + rectText(rects[i]) + " and " + rectText(rects[j]) + ")", list[j]);
      }
    }
  }

  // Edges and selection lines are cut to the drawn area, the screen plus
  // half its size on every side (OVERSCAN in uml.js). A dashed line far
  // longer than that makes the browser draw every dash and freeze. A line
  // is measured by its points (getBBox on screen): Firefox counts the arrow
  // heads into getBoundingClientRect, and they grow with the zoom.
  const stage = svg.closest("#uml-stage").getBoundingClientRect();
  const area = {
    left: stage.left - stage.width / 2 - 2, right: stage.right + stage.width / 2 + 2,
    top: stage.top - stage.height / 2 - 2, bottom: stage.bottom + stage.height / 2 + 2
  };
  for (const line of svg.querySelectorAll("polyline.edge, line.xref")) {
    const r = pointsRect(line);
    if (r.left < area.left || r.right > area.right || r.top < area.top || r.bottom > area.bottom) {
      report("line beyond the drawn area (" + rectText(r) + ")", line);
    }
  }

  // The geometry budget of the drawing gate (see "Drawing rules" in the
  // README): no shape is far larger than the drawn area, which is twice
  // the screen; the gate cuts at four times that.
  const budget = 9 * Math.max(stage.width, stage.height);
  for (const root of [svg, document.getElementById("uml-deep")]) {
    if (!root) continue;
    for (const shape of root.querySelectorAll("rect, line, polyline, path, circle")) {
      if (shape.closest("defs")) continue;
      const r = pointsRect(shape);
      if (r.width > budget || r.height > budget) report("shape over the geometry budget (" + rectText(r) + ")", shape);
    }
  }

  // Nor does anything painted lie far beside the drawn area: the browser
  // makes one picture of all that is painted, and Chromium at times never
  // came to an end with one half a million pixels wide.
  const all = { left: 0, top: 0, right: 0, bottom: 0 };
  for (const shape of svg.querySelectorAll("rect, line, polyline, path, circle, text")) {
    if (shape.closest("defs, [display=none]")) continue;
    // The last redraw can be of another zoom (LOD_STEP in uml.js).
    const r = pointsRect(shape), far = 1.5 * Math.max(stage.width, stage.height);
    if (!r.width && !r.height) continue;
    if (shape.tagName !== "text" && (r.left > area.right + far || r.right < area.left - far || r.top > area.bottom + far || r.bottom < area.top - far)) {
      report("shape beside the drawn area (" + rectText(r) + ")", shape);
    }
    all.left = Math.min(all.left, r.left); all.right = Math.max(all.right, r.right);
    all.top = Math.min(all.top, r.top); all.bottom = Math.max(all.bottom, r.bottom);
  }
  const most = 20 * Math.max(stage.width, stage.height);
  if (all.right - all.left > most || all.bottom - all.top > most) {
    report("picture too large (" + Math.round(all.right - all.left) + " x " + Math.round(all.bottom - all.top) + ")", svg);
  }
  return problems;

  // A node's rect on screen from its points (getBBox), without the arrow
  // heads that Firefox counts into getBoundingClientRect.
  function pointsRect(node) {
    const b = node.getBBox(), m = node.getScreenCTM();
    const corners = [[b.x, b.y], [b.x + b.width, b.y], [b.x, b.y + b.height], [b.x + b.width, b.y + b.height]]
      .map(([x, y]) => new DOMPoint(x, y).matrixTransform(m));
    const xs = corners.map((p) => p.x), ys = corners.map((p) => p.y);
    const left = Math.min(...xs), top = Math.min(...ys), right = Math.max(...xs), bottom = Math.max(...ys);
    return { left, top, right, bottom, width: right - left, height: bottom - top };
  }

  function inside(r, o, tol) {
    return r.left >= o.left - tol && r.right <= o.right + tol && r.top >= o.top - tol && r.bottom <= o.bottom + tol;
  }

  function overlap(a, b) {
    return {
      w: Math.min(a.right, b.right) - Math.max(a.left, b.left),
      h: Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top)
    };
  }

  function rectText(r) {
    return [r.left, r.top, r.width, r.height].map((v) => Math.round(v)).join(",");
  }

  function describe(node) {
    const box = node.closest && node.closest("g.box");
    const text = (node.textContent || "").slice(0, 60);
    return (box ? "box " + box.getAttribute("data-h") : node.tagName) + (text ? " \"" + text + "\"" : "");
  }
}

module.exports = { renderProblems };
