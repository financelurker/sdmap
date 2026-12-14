// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
//
// The tile view of the Software Documentation Map web page. Reads
// window.SDM_MAP (data.js) and draws it with Leaflet in a flat,
// non-geographic coordinate system. The page loads Leaflet, data.js and this
// script only when the tile view is first opened, then calls
// SDM_TILES.start(), which returns the Leaflet map. Everything shown comes
// from the data.
window.SDM_TILES = { start: function () {
  "use strict";

  var data = window.SDM_MAP;
  var nodes = data.nodes;
  var byId = {};
  var children = {};
  nodes.forEach(function (n, i) {
    n.index = i;
    byId[n.id] = n;
    (children[n.parent] = children[n.parent] || []).push(n);
  });

  var outgoing = {};
  var incoming = {};
  data.links.forEach(function (l) {
    var link = { from: nodes[l[0]], to: nodes[l[1]], type: data.link_types[l[2]], heuristic: l[3] === 1 };
    (outgoing[link.from.id] = outgoing[link.from.id] || []).push(link);
    (incoming[link.to.id] = incoming[link.to.id] || []).push(link);
  });

  var colors = {
    artifact: "#ffffff", area: "#f6f8fa", "package": "#dbe9f7", "class": "#c3dcf2",
    method: "#a9cbe8", library: "#e6dcf5", operation: "#d3f0d8", config_property: "#fbefc9",
    config_source: "#f3e3a3",
    dataset: "#f7d9c4", template: "#f5d0e1", trigger: "#d0eff0", resource_file: "#e9ecef"
  };

  // World coordinates have y growing downwards; Leaflet's lat grows upwards.
  function bounds(n) {
    var r = n.rect;
    return L.latLngBounds([-r[1], r[0]], [-(r[1] + r[3]), r[0] + r[2]]);
  }

  var world = L.latLngBounds([0, 0], [-data.world.height, data.world.width]);
  var map = L.map("map", {
    crs: L.CRS.Simple, minZoom: -20, maxZoom: 6, zoomSnap: 0.25, zoomDelta: 0.5,
    wheelPxPerZoomLevel: 120, preferCanvas: true, attributionControl: false
  });
  map.fitBounds(world);
  map.setMinZoom(map.getZoom() - 1);
  map.setMaxBounds(world.pad(0.2));

  // Layers: an element is shown if it belongs to no layer or to a shown one.
  var shownLayers = {};
  var overlays = {};
  data.layers.forEach(function (name) {
    shownLayers[name] = true;
    var dummy = L.layerGroup().addTo(map);
    dummy.on("add", function () { shownLayers[name] = true; redraw(); });
    dummy.on("remove", function () { shownLayers[name] = false; redraw(); });
    overlays[name] = dummy;
  });
  L.control.layers(null, overlays, { collapsed: false, position: "topright" }).addTo(map);

  function layerShown(n) {
    return n.layers.length === 0 || n.layers.some(function (l) { return shownLayers[l]; });
  }

  var drawn = L.layerGroup().addTo(map);
  var highlight = L.layerGroup().addTo(map);
  var selected = null;
  var MIN_PX = 3;
  var LABEL_PX = 60;
  var MAX_LABELS = 400;

  function redraw() {
    drawn.clearLayers();
    var view = map.getBounds().pad(0.1);
    var scale = Math.pow(2, map.getZoom());
    var labels = 0;
    var visible = {};
    nodes.forEach(function (n) {
      if (n.parent !== null && !visible[n.parent]) return;
      if (!layerShown(n)) return;
      var pxW = n.rect[2] * scale;
      var pxH = n.rect[3] * scale;
      if (pxW < MIN_PX || pxH < MIN_PX) return;
      var b = bounds(n);
      if (!view.intersects(b)) return;
      visible[n.id] = true;
      var rect = L.rectangle(b, {
        color: n === selected ? "#0969da" : "#8c959f",
        weight: n === selected ? 3 : 1,
        fillColor: colors[n.type] || "#ffffff",
        fillOpacity: 1
      });
      rect.on("click", function (e) { L.DomEvent.stopPropagation(e); select(n); });
      drawn.addLayer(rect);
      if (pxW >= LABEL_PX && pxH >= 16 && labels < MAX_LABELS) {
        labels++;
        var cls = "sdm-label depth-" + Math.min(n.depth, 3) + (n.type === "area" ? " area" : "");
        var icon = L.divIcon({ className: "", html: "", iconSize: null });
        var marker = L.marker(b.getNorthWest(), { icon: icon, interactive: false, keyboard: false });
        marker.options.icon.options.html =
          '<div class="' + cls + '" style="width:' + Math.floor(pxW - 4) + 'px">' + escapeHtml(n.name) + "</div>";
        drawn.addLayer(marker);
      }
    });
  }

  map.on("moveend zoomend", redraw);
  map.on("click", function () { select(null); });

  function center(n) { return bounds(n).getCenter(); }

  function drawHighlight() {
    highlight.clearLayers();
    if (!selected) return;
    var links = (outgoing[selected.id] || []).concat(incoming[selected.id] || []);
    links.forEach(function (l) {
      var other = l.from === selected ? l.to : l.from;
      highlight.addLayer(L.polyline([center(selected), center(other)], {
        color: l.from === selected ? "#0969da" : "#bf3989", weight: 2, opacity: 0.8, interactive: false,
        dashArray: l.heuristic ? "6 6" : null
      }));
    });
  }

  function select(n) {
    selected = n;
    redraw();
    drawHighlight();
    renderPanel(n);
  }

  function focus(n) {
    map.flyToBounds(bounds(n), { padding: [40, 40], duration: 0.6 });
    select(n);
  }

  // Panel
  var panel = document.getElementById("panel");
  var hint = panel.innerHTML;

  function escapeHtml(s) {
    return String(s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  function jump(n) {
    return '<a class="jump" data-index="' + n.index + '">' + escapeHtml(n.name) + "</a>";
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
      if (v.class) return v.class + ".class";
      if (v.name && v.type) return v.name + ": " + v.type.split(".").pop();
      return Object.keys(v).sort().map(function (k) { return k + ": " + value(v[k]); }).join("; ");
    }
    return String(v);
  }

  function renderPanel(n) {
    if (!n) { panel.innerHTML = hint; return; }
    var html = "<h2>" + escapeHtml(n.name) + '</h2><div class="type">' + escapeHtml(n.type) +
      (n.layers.length ? " · " + n.layers.map(escapeHtml).join(", ") : "") + "</div>";
    if (n.type !== "area") html += '<div class="key">' + escapeHtml(n.key) + "</div>";

    var path = [];
    for (var p = byId[n.parent]; p; p = byId[p.parent]) path.unshift(p);
    if (path.length) html += "<h3>Inside</h3>" + path.map(jump).join(" › ");

    var keys = Object.keys(n.attributes).sort().filter(function (k) {
      var v = n.attributes[k];
      return v !== null && v !== "" && !(Array.isArray(v) && v.length === 0);
    });
    if (keys.length) {
      html += "<h3>Details</h3><dl>";
      keys.forEach(function (k) {
        html += "<dt>" + escapeHtml(k) + "</dt><dd>" + escapeHtml(value(n.attributes[k])) + "</dd>";
      });
      html += "</dl>";
    }

    var kids = children[n.id] || [];
    if (kids.length) {
      html += "<h3>Contains (" + kids.length + ")</h3><ul>" +
        kids.slice(0, 200).map(function (k) { return "<li>" + jump(k) + "</li>"; }).join("") + "</ul>";
    }

    html += linkList("Links out", outgoing[n.id] || [], "to");
    html += linkList("Links in", incoming[n.id] || [], "from");
    panel.innerHTML = html;
  }

  function linkList(title, links, end) {
    if (!links.length) return "";
    var html = "<h3>" + title + " (" + links.length + ")</h3><ul>";
    links.slice(0, 200).forEach(function (l) {
      html += "<li>" + escapeHtml(l.type) + (l.heuristic ? " (heuristic)" : "") + " " + jump(l[end]) + "</li>";
    });
    return html + "</ul>";
  }

  panel.addEventListener("click", function (e) {
    var a = e.target.closest("a.jump");
    if (a) focus(nodes[Number(a.dataset.index)]);
  });

  // Search
  var search = document.getElementById("search");
  var results = document.getElementById("results");

  search.addEventListener("input", function () {
    var q = search.value.trim().toLowerCase();
    if (q.length < 2) { results.hidden = true; return; }
    var hits = nodes.filter(function (n) {
      return n.type !== "area" && (n.name.toLowerCase().indexOf(q) >= 0 || n.key.toLowerCase().indexOf(q) >= 0);
    }).slice(0, 30);
    results.innerHTML = hits.map(function (n) {
      return '<li tabindex="0" data-index="' + n.index + '">' + escapeHtml(n.name) +
        ' <span class="type">' + escapeHtml(n.type) + "</span></li>";
    }).join("");
    results.hidden = hits.length === 0;
  });

  function pick(e) {
    var li = e.target.closest("li");
    if (!li) return;
    results.hidden = true;
    focus(nodes[Number(li.dataset.index)]);
  }
  results.addEventListener("click", pick);
  results.addEventListener("keydown", function (e) { if (e.key === "Enter") pick(e); });

  // Header and footer
  document.getElementById("title").textContent = data.name;
  document.getElementById("sources").textContent = "Sources: " + data.sources.map(function (s) {
    return s.id + " (" + s.type + ", " + s.mode + ", snapshot " + s.snapshot.slice(0, 12) + ")";
  }).join("; ") + " · " + nodes.length + " nodes, " + data.links.length + " links";

  redraw();
  return map;
} };
