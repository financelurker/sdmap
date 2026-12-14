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
  // The screen rect of a box's frame; a frame cut to the drawn area keeps
  // the box's full rect in data-rect.
  const frameRect = (rect) => {
    if (!rect.dataset.rect) return rect.getBoundingClientRect();
    const [x, y, w, h] = rect.dataset.rect.split(",").map(Number);
    const m = rect.getScreenCTM();
    const a = new DOMPoint(x, y).matrixTransform(m), b = new DOMPoint(x + w, y + h).matrixTransform(m);
    return { left: a.x, top: a.y, right: b.x, bottom: b.y, width: b.x - a.x, height: b.y - a.y };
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

  const boxes = Array.from(svg.querySelectorAll("g.box"));
  for (const g of boxes) {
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

    // An inner diagram, edges and labels included, stays inside its box.
    const inner = g.querySelector(":scope > g.inner");
    if (inner && inner.childElementCount > 0) {
      const r = inner.getBoundingClientRect();
      if (r.left < frame.left - tol || r.right > frame.right + tol || r.top < frame.top - tol || r.bottom > frame.bottom + tol) {
        report("inner diagram outside its box (" + rectText(r) + " in " + rectText(frame) + ")", g);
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
  const stage = svg.parentNode.getBoundingClientRect();
  const area = {
    left: stage.left - stage.width / 2 - 2, right: stage.right + stage.width / 2 + 2,
    top: stage.top - stage.height / 2 - 2, bottom: stage.bottom + stage.height / 2 + 2
  };
  const pointsRect = (node) => {
    const b = node.getBBox(), m = node.getScreenCTM();
    const corners = [[b.x, b.y], [b.x + b.width, b.y], [b.x, b.y + b.height], [b.x + b.width, b.y + b.height]]
      .map(([x, y]) => new DOMPoint(x, y).matrixTransform(m));
    const xs = corners.map((p) => p.x), ys = corners.map((p) => p.y);
    const left = Math.min(...xs), top = Math.min(...ys), right = Math.max(...xs), bottom = Math.max(...ys);
    return { left, top, right, bottom, width: right - left, height: bottom - top };
  };
  for (const line of svg.querySelectorAll("polyline.edge, line.xref")) {
    const r = pointsRect(line);
    if (r.left < area.left || r.right > area.right || r.top < area.top || r.bottom > area.bottom) {
      report("line beyond the drawn area (" + rectText(r) + ")", line);
    }
  }
  return problems;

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
