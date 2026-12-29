// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only WITH AdditionRef-SDMap-output-exception
//
// The layout of a data structure's class diagram and of a table's data
// model. A build writes what a diagram shows (see
// SdmapWebmap.Structures), and the page lays it out here when it
// needs it, in the units of the boxes' text: a font of 20, characters 13
// wide, lines 26 high, with integer coordinates.
//
// Layers. The boxes stand in layers by the longest path from the root,
// which is on top. An edge to a box that is still being followed depth
// first from the root (a cycle) is a back edge; the others go down, one
// layer or more. Two classes that refer to each other have one line
// without arrow heads (kind "both") instead of an edge and a back edge. A
// layer much wider than the diagram is high wraps into several rows, so
// that the diagram stays near the aspect ratio asked for (width to
// height).
//
// Order. In each layer, boxes are first in the order of the fields that
// reach them, then moved towards the middle of their neighbours a few
// times (barycenters), ties broken by the order in which a depth first
// walk from the root reaches them. Boxes are placed from left to right,
// each below the middle of the boxes that refer to it, then moved right
// towards the middle of the boxes it refers to where there is room.
//
// Edges. An edge leaves the source's bottom and enters the target's top;
// one to a box above leaves the source's side at the row of its field.
// Each end has a port of its own on its side, where the line can run
// straight to the other box clear of the boxes between, else as close to
// the other box as the side allows; ports on one side keep at least the
// font size apart. The lines are routed around the boxes, at least the
// font size away from them (see "Routes").
//
// Labels. An association's label (role and multiplicity, such as
// `pets 0..*`) stands at the end of its line, beside its last part.
//
// The layout is a pure function of the structure. It runs in a thread of
// its own (see window.SDMAP_STRUCTURES), so that the map moves on
// meanwhile; everything it needs is inside `layouts`, whose source that
// thread gets.
(function () {
  "use strict";

  function layouts() {
    var FONT = 20, CHAR = 13, LINE = 26, HEAD = 48, LABEL = 0.62;
    // Between boxes, around them, between lines side by side, and between a
    // data model's two sides.
    var GAP = 100, CLEAR = 20, SPACE = 12, CORRIDOR = 180;
    var ASPECT = 1.6;
    // The sides of a box and the ways out of them.
    var UP = 0, DOWN = 1, LEFT = 2, RIGHT = 3;
    var BACK = [DOWN, UP, RIGHT, LEFT], DX = [0, 0, -1, 1], DY = [-1, 1, 0, 0];

    function round(x) { return x < 0 ? -Math.floor(-x + 0.5) : Math.floor(x + 0.5); }
    function half(x) { return Math.trunc(x / 2); }
    function clamp(v, lo, hi) { return Math.min(Math.max(v, lo), hi); }
    function up(a, b) { return a - b; }
    function chars(text) { return Array.from(text).length; }

    // ---- Routes ----
    //
    // Orthogonal routing of the lines of a diagram around its boxes, after
    // the method of Wybrow, Marriott and Stuckey ("Orthogonal Connector
    // Routing", Graph Drawing 2009), in integer units.
    //
    // Obstacles. Each box, grown by the clearance on every side, is an
    // obstacle that no line enters, apart from the short stub from a port
    // straight out through the clearance.
    //
    // Grid. The coordinates that matter are the sides of the obstacles, the
    // middles between neighbouring ones, and the ends of the stubs. A line
    // runs along these coordinates only. The nodes of the grid are numbered
    // column by column: node = column * rows + row.
    //
    // Search. Each line is the cheapest path from the end of its start stub
    // to the end of its finish stub: its length, a penalty for each bend
    // and one for each line that it crosses of those routed before. The
    // search is A* with twice the Manhattan distance (plus one bend where
    // the end is in neither row nor column) as the estimate, which finds a
    // path close to the cheapest in a fraction of the steps. A search that
    // takes too many steps starts again with five times the distance, and
    // after far too many the line runs straight with one bend. Lines are
    // routed in a fixed order, shortest first.
    //
    // Nudging. Parts of several lines that run on the same coordinate and
    // overlap are spread apart, evenly, as far as the room between the
    // boxes beside them allows, in the order of where they come from and go
    // to, so that they cross as little as possible.
    //
    // Easing. The cheapest path hugs the obstacles. At the end each part
    // between the stubs moves on to twice the clearance from the boxes
    // beside it, or to the middle where they are closer together, unless
    // that brings it too close to another line or makes it cross more.
    var BEND = 60, CROSS = 40, TRIES = [[2, 3000], [5, 200000]];

    // The tables of the search, kept from one diagram to the next: per
    // state its cost and the way to the state before it, in the last two
    // bits, the states that have one, and the heap of open states with
    // their keys.
    // `searched` counts the steps of all searches, for tests.
    var NONE = 0x7fffffff, searched = 0;
    var best = new Int32Array(0), touched = new Int32Array(0), touchedCount = 0;
    var heapKeys = new Float64Array(16384), heapStates = new Int32Array(16384);
    // A key holds the estimated cost of a path and, below one KEY, its cost
    // so far, which stays far smaller.
    var KEY = 16777216;

    function stub(port) { return [port[0] + DX[port[2]] * CLEAR, port[1] + DY[port[2]] * CLEAR, port[2]]; }

    function distinct(numbers) {
      return numbers.sort(up).filter(function (v, i) { return !i || v !== numbers[i - 1]; });
    }

    function withMiddles(cs) {
      if (!cs.length) return [];
      var all = [cs[0] - 40].concat(cs, [cs[cs.length - 1] + 40]);
      for (var i = 1; i < cs.length; i++) if (cs[i] - cs[i - 1] > 8) all.push(half(cs[i] + cs[i - 1]));
      return distinct(all);
    }

    function places(cs) {
      var at = new Map();
      cs.forEach(function (c, i) { at.set(c, i); });
      return at;
    }

    // The points without repeated ones and those on a straight line.
    function simplify(points) {
      var apart = points.filter(function (p, i) { return !i || p[0] !== points[i - 1][0] || p[1] !== points[i - 1][1]; });
      var kept = [];
      apart.forEach(function (p, i) {
        var a = kept[kept.length - 1], b = apart[i + 1];
        if (a && b && ((a[0] === p[0] && p[0] === b[0]) || (a[1] === p[1] && p[1] === b[1]))) return;
        kept.push(p);
      });
      return kept;
    }

    function wayTo(a, b) { return b[0] > a[0] ? RIGHT : b[0] < a[0] ? LEFT : b[1] > a[1] ? DOWN : UP; }

    // The points of each line, from its start port to its finish port.
    // `requests` are the ports ({ start, finish }, each [x, y, side]);
    // `avoid` are lines already drawn, which the new ones cross only at a
    // cost; they are not moved.
    function route(boxes, requests, avoid) {
      var stubs = requests.map(function (r) { return [stub(r.start), stub(r.finish)]; });
      var grid = gridOf(boxes, stubs), routes = new Array(requests.length);
      avoid.forEach(grid.occupy);
      requests.map(function (r, i) {
        return [Math.abs(r.start[0] - r.finish[0]) + Math.abs(r.start[1] - r.finish[1]), i];
      }).sort(function (a, b) { return a[0] - b[0] || a[1] - b[1]; }).forEach(function (o) {
        var r = requests[o[1]], s = stubs[o[1]][0], f = stubs[o[1]][1];
        var path = grid.quick(s, f) || grid.search(s, f) || [[s[0], s[1]], [s[0], f[1]], [f[0], f[1]]];
        path = simplify([[r.start[0], r.start[1]]].concat(path, [[r.finish[0], r.finish[1]]]));
        routes[o[1]] = path;
        grid.occupy(path);
      });
      // Parts are spread along one axis at a time, so a line's parts can
      // together move into a box; such a line keeps its route unspread.
      var nudged = nudge(routes, boxes).map(function (p, i) {
        return intoBox(p, boxes) && !intoBox(routes[i], boxes) ? routes[i] : p;
      });
      return ease(nudged, boxes, avoid);
    }

    function gridOf(boxes, stubs) {
      var xs = [], ys = [];
      boxes.forEach(function (b) { xs.push(b.x - CLEAR, b.x + b.w + CLEAR); ys.push(b.y - CLEAR, b.y + b.h + CLEAR); });
      xs = withMiddles(distinct(xs));
      ys = withMiddles(distinct(ys));
      stubs.forEach(function (s) { xs.push(s[0][0], s[1][0]); ys.push(s[0][1], s[1][1]); });
      xs = distinct(xs);
      ys = distinct(ys);
      var W = xs.length, H = ys.length, xAt = places(xs), yAt = places(ys);
      // Per node: a bit for each way out of it that is free of obstacles,
      // and what crossing the lines that run to the right (across) and down
      // (along) from it costs.
      var open = new Uint8Array(W * H).fill(15), across = new Int32Array(W * H), along = new Int32Array(W * H);
      for (var c = 0; c < W; c++) { open[c * H] &= ~(1 << UP); open[c * H + H - 1] &= ~(1 << DOWN); }
      for (c = 0; c < H; c++) { open[c] &= ~(1 << LEFT); open[(W - 1) * H + c] &= ~(1 << RIGHT); }
      boxes.forEach(function (b) {
        var i1 = xAt.get(b.x - CLEAR), i2 = xAt.get(b.x + b.w + CLEAR), i, j;
        var j1 = yAt.get(b.y - CLEAR), j2 = yAt.get(b.y + b.h + CLEAR);
        for (i = i1; i <= i2; i++) {
          for (j = j1; j <= j2; j++) {
            var inX = i > i1 && i < i2, inY = j > j1 && j < j2;
            open[i * H + j] &= ~((inX && j > j1 ? 1 << UP : 0) | (inX && j < j2 ? 1 << DOWN : 0) |
              (inY && i > i1 ? 1 << LEFT : 0) | (inY && i < i2 ? 1 << RIGHT : 0));
          }
        }
      });
      return { occupy: occupy, quick: quick, search: search };

      // The index of the first coordinate after `v`.
      function after(cs, v) {
        var a = 0, b = cs.length;
        while (a < b) { var m = (a + b) >> 1; if (cs[m] <= v) a = m + 1; else b = m; }
        return a;
      }

      function occupy(points) {
        for (var q = 1; q < points.length; q++) {
          var x1 = points[q - 1][0], y1 = points[q - 1][1], x2 = points[q][0], y2 = points[q][1], k, lo, hi;
          if (y1 === y2 && yAt.has(y1)) {
            lo = Math.min(x1, x2); hi = Math.max(x1, x2);
            for (k = after(xs, lo); k < W && xs[k] < hi; k++) across[k * H + yAt.get(y1)] += CROSS;
          } else if (x1 === x2 && xAt.has(x1)) {
            lo = Math.min(y1, y2); hi = Math.max(y1, y2);
            for (k = after(ys, lo); k < H && ys[k] < hi; k++) along[xAt.get(x1) * H + k] += CROSS;
          }
        }
      }

      // How far a line gets in row `j` from column `a` toward `b` without
      // an obstacle or another line; with `back` 1, from how far one gets
      // to `a`: a line may start where another passes, but not end there.
      function reachX(j, a, b, back) {
        if (b > a) {
          while (a < b && (open[a * H + j] & 1 << RIGHT && !along[(a + 1 - back) * H + j])) a++;
          return a;
        }
        while (a > b && (open[a * H + j] & 1 << LEFT && !along[(a - 1 + back) * H + j])) a--;
        return a;
      }

      // The same in column `i` between rows.
      function reachY(i, a, b, back) {
        var c = i * H;
        if (b > a) {
          while (a < b && (open[c + a] & 1 << DOWN && !across[c + a + 1 - back])) a++;
          return a;
        }
        while (a > b && (open[c + a] & 1 << UP && !across[c + a - 1 + back])) a--;
        return a;
      }

      function free(a, b) {
        var i1 = xAt.get(a[0]), j1 = yAt.get(a[1]), i2 = xAt.get(b[0]), j2 = yAt.get(b[1]);
        return j1 === j2 ? reachX(j1, i1, i2, 0) === i2 : reachY(i1, j1, j2, 0) === j2;
      }

      // Whether a path leaves its start and arrives as asked, never turns
      // back, and is free.
      function clear(path, leave, arrive) {
        if (path.length < 2) return false;
        var last = leave, q;
        for (q = 1; q < path.length; q++) {
          var way = wayTo(path[q - 1], path[q]);
          if (way === BACK[last]) return false;
          last = way;
        }
        if (last !== arrive) return false;
        for (q = 1; q < path.length; q++) if (!free(path[q - 1], path[q])) return false;
        return true;
      }

      // Most lines need no search: the path with the fewest bends, up to
      // two, that is free and crosses no line, or null.
      function quick(s, f) {
        var arrive = BACK[f[2]], sx = s[0], sy = s[1], fx = f[0], fy = f[1], found = null;
        function attempt(path) {
          path = simplify(path);
          if ((!found || path.length < found.length) && clear(path, s[2], arrive)) found = path;
        }
        // The bends between `a` and `b`: from the start one gets as far as
        // `far`, to the finish from `near` on.
        function bends(a, b, far, near, cs, path) {
          for (var k = Math.min(near, far), end = b >= a ? far : near; k <= end; k++) {
            if (b >= a ? k < near : k < far) continue;
            if (!found || (found.length > 3 && (k === a || k === b || sx === fx || sy === fy))) attempt(path(cs[k]));
          }
        }
        attempt([[sx, sy], [fx, sy], [fx, fy]]);
        attempt([[sx, sy], [sx, fy], [fx, fy]]);
        var i1 = xAt.get(sx), i2 = xAt.get(fx), j1 = yAt.get(sy), j2 = yAt.get(fy);
        bends(i1, i2, reachX(j1, i1, i2, 0), reachX(j2, i2, i1, 1), xs, function (x) { return [[sx, sy], [x, sy], [x, fy], [fx, fy]]; });
        bends(j1, j2, reachY(i1, j1, j2, 0), reachY(i2, j2, j1, 1), ys, function (y) { return [[sx, sy], [sx, y], [fx, y], [fx, fy]]; });
        return found;
      }

      function search(s, f) {
        for (var t = 0; t < TRIES.length; t++) {
          var path = astar(s, f, TRIES[t][0], TRIES[t][1]);
          if (path) return path;
        }
        return null;
      }

      // A state of the search is a node and the way a line comes to it:
      // state = node * 4 + way, so that comparing states compares x, then
      // y, then the way.
      var stepX = null, stepY, restX, restY;
      function prepare() {
        var states = W * H * 4, i, j;
        if (touched.length < states) {
          best = new Int32Array(states).fill(NONE);
          touched = new Int32Array(states);
          touchedCount = 0;
        }
        stepX = new Int32Array(W); stepY = new Int32Array(H);
        restX = new Int32Array(W); restY = new Int32Array(H);
        for (i = 0; i + 1 < W; i++) stepX[i] = xs[i + 1] - xs[i];
        for (j = 0; j + 1 < H; j++) stepY[j] = ys[j + 1] - ys[j];
      }

      function astar(s, f, weight, limit) {
        if (!stepX) prepare();
        while (touchedCount) best[touched[--touchedCount]] = NONE;
        // Local names: the loop below runs many thousand times.
        var costs = best, seen = touched, keys = heapKeys, states = heapStates, size = 0, i, j;
        var goal = xAt.get(f[0]) * H + yAt.get(f[1]), arrive = BACK[f[2]];
        for (i = 0; i < W; i++) restX[i] = Math.abs(xs[i] - f[0]);
        for (j = 0; j < H; j++) restY[j] = Math.abs(ys[j] - f[1]);
        i = xAt.get(s[0]);
        j = yAt.get(s[1]);
        var start = ((i * H + j) << 2) | s[2];
        costs[start] = 0;
        seen[touchedCount++] = start;
        keys[0] = weight * (restX[i] + restY[j] + (restX[i] && restY[j] ? BEND : 0)) * KEY;
        states[0] = start;
        size = 1;
        for (var steps = 0; size && steps <= limit; steps++, searched++) {
          // An entry whose state has become cheaper since leads nowhere.
          var state = states[0], cost = costs[state] >> 2, node = state >> 2, way = state & 3;
          if (node === goal) return pathTo(state, start);
          i = (node / H) | 0;
          j = node - i * H;
          var ways = open[node] & ~(1 << (way ^ 1));
          if (size + 4 > keys.length) { growHeap(); keys = heapKeys; states = heapStates; }
          // The first entry leaves its place to the first one it leads to,
          // else to the last: that saves half of the work on the heap.
          var hole = true;
          for (var next = 0; next < 4; next++) {
            if (!(ways & (1 << next))) continue;
            var to, x, y, c = next === way ? cost : cost + BEND;
            if (next === UP) { to = node - 1; c += stepY[j - 1] + across[to]; x = restX[i]; y = restY[j - 1]; }
            else if (next === DOWN) { to = node + 1; c += stepY[j] + across[to]; x = restX[i]; y = restY[j + 1]; }
            else if (next === LEFT) { to = node - H; c += stepX[i - 1] + along[to]; x = restX[i - 1]; y = restY[j]; }
            else { to = node + H; c += stepX[i] + along[to]; x = restX[i + 1]; y = restY[j]; }
            if (to === goal && next !== arrive) c += BEND;
            var reached = (to << 2) | next, was = costs[reached];
            if (c >= was >> 2) continue;
            if (was === NONE) seen[touchedCount++] = reached;
            costs[reached] = (c << 2) | way;
            var k = (c + weight * (x + y + (x !== 0 && y !== 0 ? BEND : 0))) * KEY + c;
            if (hole) { hole = false; sink(keys, states, size, k, reached); }
            else rise(keys, states, size++, k, reached);
          }
          if (hole && --size) sink(keys, states, size, keys[size], states[size]);
        }
        return null;
      }

      function pathTo(state, start) {
        var node = state >> 2, path = [[xs[(node / H) | 0], ys[node % H]]];
        while (state !== start) {
          var way = state & 3, before = best[state] & 3;
          node -= DX[way] * H + DY[way];
          if (before !== way) path.push([xs[(node / H) | 0], ys[node % H]]);
          state = (node << 2) | before;
        }
        path.push([xs[(node / H) | 0], ys[node % H]]);
        return path.reverse();
      }
    }

    // The heap, smallest key first, ties by state.
    function growHeap() {
      var keys = new Float64Array(2 * heapKeys.length), states = new Int32Array(2 * heapKeys.length);
      keys.set(heapKeys);
      states.set(heapStates);
      heapKeys = keys;
      heapStates = states;
    }

    // Puts an entry in place of the first.
    function sink(keys, states, size, key, state) {
      var at = 0, parents = size >> 1;
      while (at < parents) {
        var child = 2 * at + 1, other = child + 1, k = keys[child];
        if (other < size) {
          var o = keys[other];
          if (o < k || (o === k && states[other] < states[child])) { child = other; k = o; }
        }
        if (key < k || (key === k && state <= states[child])) break;
        keys[at] = k;
        states[at] = states[child];
        at = child;
      }
      keys[at] = key;
      states[at] = state;
    }

    // Adds an entry at the end.
    function rise(keys, states, at, key, state) {
      while (at) {
        var parent = (at - 1) >> 1, k = keys[parent];
        if (k < key || (k === key && states[parent] <= state)) break;
        keys[at] = k;
        states[at] = states[parent];
        at = parent;
      }
      keys[at] = key;
      states[at] = state;
    }

    function intoBox(points, boxes) {
      for (var q = 1; q < points.length; q++) {
        var a = points[q - 1], b = points[q];
        var x1 = Math.min(a[0], b[0]), x2 = Math.max(a[0], b[0]), y1 = Math.min(a[1], b[1]), y2 = Math.max(a[1], b[1]);
        for (var k = 0; k < boxes.length; k++) {
          var o = boxes[k];
          if (x1 < o.x + o.w && x2 > o.x && y1 < o.y + o.h && y2 > o.y) return true;
        }
      }
      return false;
    }

    // The sides of the nearest boxes beside a part of a line: one that is
    // `vertical` at x = `at`, from y = `lo` to `hi`, or horizontal.
    function room(vertical, at, lo, hi, boxes) {
      var low = -Infinity, high = Infinity;
      for (var k = 0; k < boxes.length; k++) {
        var b = boxes[k], from = vertical ? b.y : b.x, to = from + (vertical ? b.h : b.w);
        if (from >= hi + CLEAR || to <= lo - CLEAR) continue;
        var near = vertical ? b.x : b.y, far = near + (vertical ? b.w : b.h);
        if (far <= at && far > low) low = far;
        if (near >= at && near < high) high = near;
      }
      return [low === -Infinity ? at - 400 : low, high === Infinity ? at + 400 : high];
    }

    function nudge(routes, boxes) {
      // The inner parts of the lines, by the coordinate they run on.
      var runs = new Map();
      routes.forEach(function (p, key) {
        for (var k = 1; k <= p.length - 3; k++) {
          var a = p[k], b = p[k + 1], vertical = a[0] === b[0], z = vertical ? 0 : 1, id = (vertical ? "v" : "h") + a[z];
          if (!runs.has(id)) runs.set(id, { vertical: vertical, at: a[z], parts: [] });
          runs.get(id).parts.push({
            key: key, k: k, lo: Math.min(a[1 - z], b[1 - z]), hi: Math.max(a[1 - z], b[1 - z]),
            ends: p[k - 1][z] + p[k + 2][z]
          });
        }
      });
      // By line and part: whether it is vertical, and how far it moves.
      var moves = routes.map(function () { return []; });
      runs.forEach(function (run) {
        overlapping(run.parts).forEach(function (g) { spreadParts(run, g); });
      });
      function spreadParts(run, g) {
        var n = g.parts.length;
        if (n < 2) return;
        var r = room(run.vertical, run.at, g.lo, g.hi, boxes), lo = r[0] + CLEAR, hi = r[1] - CLEAR, step, first;
        function centred(lo, hi) { return Math.max(Math.min(run.at - half(step * (n - 1)), hi - step * (n - 1)), lo); }
        if (hi - lo >= 2 * (n - 1)) {
          step = Math.min(SPACE, Math.trunc((hi - lo) / (n - 1)));
          first = centred(lo, hi);
        } else {
          // Too narrow for the clearance: evenly between the boxes.
          step = Math.min(SPACE, Math.trunc((r[1] - r[0]) / (n + 1)));
          if (step < 2) return;
          first = centred(r[0] + step, r[1] - step);
        }
        g.parts.reverse().sort(function (a, b) { return a.ends - b.ends || a.key - b.key; }).forEach(function (p, i) {
          moves[p.key][p.k] = [run.vertical, first + i * step - run.at];
        });
      }
      function moved(p, m) { return !m ? p : m[0] ? [p[0] + m[1], p[1]] : [p[0], p[1] + m[1]]; }
      return routes.map(function (p, key) {
        return p.map(function (q, i) { return moved(moved(q, moves[key][i - 1]), moves[key][i]); });
      });
    }

    function overlapping(parts) {
      var groups = [];
      parts.sort(function (a, b) { return a.lo - b.lo || a.hi - b.hi || a.key - b.key || a.k - b.k; }).forEach(function (p) {
        var g = groups[groups.length - 1];
        if (g && p.lo < g.hi) { g.hi = Math.max(g.hi, p.hi); g.parts.push(p); }
        else groups.push({ lo: p.lo, hi: p.hi, parts: [p] });
      });
      return groups;
    }

    // The parts of a line, four numbers each: whether it is vertical (1 or
    // 0), where, from, to.
    function partsOf(points) {
      var all = [];
      for (var q = 1; q < points.length; q++) {
        var a = points[q - 1], b = points[q], vertical = a[0] === b[0], from = vertical ? a[1] : a[0], to = vertical ? b[1] : b[0];
        all.push(vertical ? 1 : 0, vertical ? a[0] : a[1], Math.min(from, to), Math.max(from, to));
      }
      return all;
    }

    // The parts of all lines, by direction and by strips of 64 units of
    // where they are, so that a line is asked only for what is near it.
    function partIndex() {
      // The strip of 0 stands at OFFSET, since a line may start left of 0.
      var OFFSET = 64, strips = [[], []];
      function strip(at) { return Math.max((at >> 6) + OFFSET, 0); }
      return {
        add: function (key, parts) {
          for (var n = 0; n < parts.length; n += 4) {
            var c = strip(parts[n + 1]), by = strips[parts[n]];
            while (by.length <= c) by.push([]);
            by[c].push(key, parts[n + 1], parts[n + 2], parts[n + 3]);
          }
        },
        remove: function (key, parts) {
          for (var n = 0; n < parts.length; n += 4) {
            var l = strips[parts[n]][strip(parts[n + 1])], kept = 0;
            for (var r = 0; r < l.length; r += 4) {
              if (l[r] === key) continue;
              for (var q = 0; q < 4; q++) l[kept++] = l[r + q];
            }
            l.length = kept;
          }
        },
        // The places from `c1` to `c2` of the parts of other lines than
        // `key` that run beside `s1` to `s2`.
        places: function (vertical, key, c1, c2, s1, s2) {
          var found = [], own = strips[vertical];
          for (var c = strip(c1), end = Math.min(strip(c2), own.length - 1); c <= end; c++) {
            for (var l = own[c], r = 0; r < l.length; r += 4) {
              if (l[r + 1] >= c1 && l[r + 1] <= c2 && l[r + 2] <= s2 && l[r + 3] >= s1 && l[r] !== key) found.push(l[r + 1]);
            }
          }
          return found;
        },
        // How often the line through `points` crosses other lines than
        // `key`.
        crossings: function (points, key) {
          var count = 0;
          for (var q = 1; q < points.length; q++) {
            var a = points[q - 1], b = points[q], z = a[0] === b[0] ? 1 : 0, at = a[1 - z], own = strips[1 - z];
            var from = Math.min(a[z], b[z]), to = Math.max(a[z], b[z]);
            for (var c = strip(from), end = Math.min(strip(to), own.length - 1); c <= end; c++) {
              for (var l = own[c], r = 0; r < l.length; r += 4) {
                if (l[r + 1] >= from && l[r + 1] <= to && l[r + 2] <= at && l[r + 3] >= at && l[r] !== key) count++;
              }
            }
          }
          return count;
        }
      };
    }

    // The smallest area around the points of a line, as [x1, x2, y1, y2],
    // grown from `area`.
    function around(points, area) {
      area = area || [Infinity, -Infinity, Infinity, -Infinity];
      for (var n = 0; n < points.length; n++) {
        var x = points[n][0], y = points[n][1];
        if (x < area[0]) area[0] = x;
        if (x > area[1]) area[1] = x;
        if (y < area[2]) area[2] = y;
        if (y > area[3]) area[3] = y;
      }
      return area;
    }

    // Each inner part, line by line, moves away from the boxes beside it,
    // in a few rounds, since a line that moves makes room for others. A
    // line is looked at again only if it or a line in the area it was
    // asked about has moved.
    function ease(routes, boxes, avoid) {
      var index = partIndex(), parts = routes.map(partsOf);
      var areas = routes.map(function () { return null; }), again = routes.map(function () { return true; });
      parts.forEach(function (p, key) { index.add(key, p); });
      avoid.forEach(function (p) { index.add(-1, partsOf(p)); });
      routes = routes.slice();
      for (var round = 0, moved = true; round < 3 && moved; round++) {
        moved = false;
        for (var key = 0; key < routes.length; key++) {
          if (routes[key].length < 4 || !again[key]) continue;
          var was = routes[key], now = easeLine(key, was);
          again[key] = false;
          if (now === was) continue;
          moved = again[key] = true;
          routes[key] = now;
          index.remove(key, parts[key]);
          index.add(key, parts[key] = partsOf(now));
          touches(around(now, around(was)));
        }
      }
      return routes;

      function touches(m) {
        areas.forEach(function (a, k) { if (a && a[0] <= m[1] && a[1] >= m[0] && a[2] <= m[3] && a[3] >= m[2]) again[k] = true; });
      }

      function easeLine(key, was) {
        var p = was, inside = intoBox(p, boxes);
        areas[key] = [Infinity, -Infinity, Infinity, -Infinity];
        for (var k = 1; k <= p.length - 3; k++) {
          // A part of length zero runs along no axis; moving it would tilt
          // the line.
          if (p[k][0] === p[k + 1][0] && p[k][1] === p[k + 1][1]) continue;
          var eased = easePart(p, k, key, inside);
          if (eased !== p) { p = eased; inside = inside && intoBox(p, boxes); }
        }
        var short = simplify(p);
        return p === was && short.length === was.length ? was : short;
      }

      function easePart(p, k, key, inside) {
        var a = p[k], b = p[k + 1], vertical = a[0] === b[0] ? 1 : 0, z = 1 - vertical, at = a[z];
        var lo = Math.min(a[1 - z], b[1 - z]), hi = Math.max(a[1 - z], b[1 - z]);
        var r = room(vertical, at, lo, hi, boxes), margin = Math.min(2 * CLEAR, half(r[1] - r[0]));
        var low = r[0] + margin, high = r[1] - margin, q;
        var near = p.slice(k - 1, k + 3), least = Math.min(low, at) - SPACE, most = Math.max(high, at) + SPACE;
        around(vertical ? [[least, lo], [most, hi]] : [[lo, least], [hi, most]], around(near, areas[key]));
        if (!inside && at >= low && at <= high && !index.places(vertical, key, at - SPACE + 1, at + SPACE - 1, lo + 1, hi - 1).length) return p;
        // The nearest free place, in reach or next to a line beside this
        // part (along at least some of it), where the line crosses no more
        // others than before.
        var beside = Int32Array.from(index.places(vertical, key, low - SPACE, high + SPACE, lo + 1, hi - 1)).sort();
        var to = [], before = -1, nearest = clamp(at, low, high), last = -Infinity;
        for (q = 0; q <= beside.length; q++) {
          var next = q < beside.length ? beside[q] : Infinity;
          if (nearest - last >= SPACE && next - nearest >= SPACE) to.push(nearest);
          if (next - last >= 2 * SPACE) {
            if (last + SPACE >= low && last + SPACE <= high) to.push(last + SPACE);
            if (next - SPACE >= low && next - SPACE <= high) to.push(next - SPACE);
          }
          last = next;
        }
        if (to.length > 1) to.sort(function (a, b) { return Math.abs(a - at) - Math.abs(b - at) || a - b; });
        for (q = 0; q < to.length; q++) {
          if (q && to[q] === to[q - 1]) continue;
          var c = p.slice();
          c[k] = vertical ? [to[q], a[1]] : [a[0], to[q]];
          c[k + 1] = vertical ? [to[q], b[1]] : [b[0], to[q]];
          near = c.slice(k - 1, k + 3);
          if (before < 0) before = index.crossings(p.slice(k - 1, k + 3), key);
          if (index.crossings(near, key) <= before && !intoBox(inside ? c : near, boxes)) return c;
        }
        return p;
      }
    }

    // ---- Layers, order and places ----

    function textWidth(label) { return Math.ceil(chars(label) * CHAR * LABEL); }
    function labelWidth(text) { return text === null ? 1.2 * FONT : chars(text) * CHAR * LABEL + 1.2 * FONT; }

    // The layout of the boxes `ns` (their stereotype, name and members)
    // and the edges `es` ({ from, to, kind, row, label }, with the indices
    // of their boxes); the first box is the root. Gives { width, height,
    // boxes: [{ n, x, y, w, h }], edges: [{ from, to, kind, points, label:
    // { text } }] }; placeLabels gives the labels their places.
    function layout(ns, es, aspect) {
      var edges = es.map(function (e, i) { return { i: i, from: e.from, to: e.to, kind: e.kind, row: e.row, label: e.label }; });
      var graph = walk(ns, edges), rank = [];
      graph.order.forEach(function (n, i) { rank[n] = i; });
      var texts = ns.map(textSize);
      var layer = wrap(layersOf(ns.length, graph), graph.order, texts, aspect);
      var chain = chains(ns.length, graph, layer);
      orderRows(chain, rank);
      var size = sizes(ns.length, texts, chain), x = place(ns.length, chain, size, gaps(ns.length, edges));
      return output(ns.length, graph, chain, size, x);
    }

    // Depth first from the root, edges in their order: the boxes in the
    // order reached, the back edges and the others.
    function walk(ns, edges) {
      var out = ns.map(function () { return []; }), state = new Uint8Array(ns.length), order = [], back = [], forward = [];
      edges.forEach(function (e) { out[e.from].push(e); });
      (function visit(n) {
        state[n] = 1;
        order.push(n);
        out[n].forEach(function (e) {
          if (state[e.to] === 1) { back.push(e); return; }
          forward.push(e);
          if (!state[e.to]) visit(e.to);
        });
        state[n] = 2;
      })(0);
      // An association back to a box that has one to it is no line of its
      // own: the forward one stands for both, without arrow heads, as UML
      // draws an association that both ends navigate.
      var N = ns.length, pairs = new Set(forward.map(function (e) { return e.from * N + e.to; })), both = new Set();
      back = back.filter(function (e) {
        var pair = e.to * N + e.from;
        if (pairs.has(pair)) both.add(pair);
        return !pairs.has(pair);
      });
      forward.forEach(function (e) { if (both.has(e.from * N + e.to)) e.kind = "both"; });
      back.forEach(function (e) { e.kind = "back"; });
      return { order: order, forward: forward, back: back };
    }

    // The longest path from the root over the forward edges, which form no
    // cycle.
    function layersOf(N, graph) {
      var out = [], waits = new Int32Array(N), layer = new Array(N).fill(0), n;
      for (n = 0; n < N; n++) out.push([]);
      graph.forward.forEach(function (e) { out[e.from].push(e.to); waits[e.to]++; });
      var ready = graph.order.filter(function (n) { return !waits[n]; });
      for (var i = 0; i < ready.length; i++) {
        out[ready[i]].forEach(function (to) {
          layer[to] = Math.max(layer[to], layer[ready[i]] + 1);
          if (!--waits[to]) ready.push(to);
        });
      }
      return layer;
    }

    // The size a box needs for its text.
    function textSize(b) {
      var widest = Math.max(chars(b.name), b.stereotype ? chars(b.stereotype) + 2 : 2);
      b.members.forEach(function (m) { widest = Math.max(widest, chars(m)); });
      return [widest * CHAR + 1.6 * FONT, HEAD + LINE * Math.max(b.members.length, 1) + 0.5 * FONT];
    }

    // Layers that would make the diagram much wider than high wrap into
    // several rows, in the order reached, so that no row is wider than
    // about `aspect` times the height of the whole; the layers below move
    // down.
    function wrap(layer, order, texts, aspect) {
      var area = 0, widest = 0, layers = [];
      order.forEach(function (n) {
        area += (texts[n][0] + GAP) * (texts[n][1] + GAP);
        widest = Math.max(widest, texts[n][0]);
        (layers[layer[n]] = layers[layer[n]] || []).push(n);
      });
      var limit = Math.max(widest, Math.sqrt(area * aspect)), row = -1, rowOf = [];
      layers.forEach(function (ns) {
        var used = 0;
        row++;
        ns.forEach(function (n) {
          var w = texts[n][0] + GAP;
          if (used > 0 && used + w > limit) { row++; used = 0; }
          used += w;
          rowOf[n] = row;
        });
      });
      return rowOf;
    }

    // The rows, and for each forward edge its chain: its two boxes and
    // between them a dummy in each row that it passes. The dummies are
    // numbered after the N boxes; `edgeOf` has their edges.
    function chains(N, graph, layer) {
      var rows = [], up = [], down = [], edgeOf = [], next = N;
      function put(n, l) { (rows[l] = rows[l] || []).push(n); up[n] = []; down[n] = []; }
      graph.order.forEach(function (n) { put(n, layer[n]); });
      var list = graph.forward.map(function (e) {
        var nodes = [e.from];
        for (var l = layer[e.from] + 1; l < layer[e.to]; l++) {
          put(next, l);
          edgeOf[next] = e;
          nodes.push(next++);
        }
        nodes.push(e.to);
        for (var k = 1; k < nodes.length; k++) { up[nodes[k]].push(nodes[k - 1]); down[nodes[k - 1]].push(nodes[k]); }
        return { edge: e, nodes: nodes };
      });
      return { rows: rows, up: up, down: down, edgeOf: edgeOf, list: list, count: next, layer: layer };
    }

    // Sorts each row, first by the fields, then a few times by the middle
    // of the neighbours above and below.
    function orderRows(chain, rank) {
      var at = [], rows = chain.rows, first = [], r, t;
      var key1 = new Float64Array(chain.count), key2 = new Float64Array(chain.count);
      // Ties: a box before the dummies of its edges, in the order reached.
      var ties = chain.up.map(function (_, n) {
        var e = chain.edgeOf[n];
        return e ? rank[e.from] * 65536 + e.i + 1 : rank[n] * 65536;
      });
      function middle(neighbours, otherwise) {
        if (!neighbours.length) return otherwise;
        for (var sum = 0, i = 0; i < neighbours.length; i++) sum += at[neighbours[i]] || 0;
        return sum / neighbours.length;
      }
      function before(a, b) { return key1[a] - key1[b] || key2[a] - key2[b] || ties[a] - ties[b]; }
      function sort(row, keys) {
        row.forEach(keys);
        row.sort(before);
        row.forEach(function (n, i) { at[n] = i; });
      }
      function byAbove(n) { key1[n] = middle(chain.up[n], 0); key2[n] = 0; }
      function byBelow(n) { key1[n] = middle(chain.down[n], at[n]); key2[n] = 0; }
      rows.forEach(function (row) { sort(row, byAbove); });
      chain.list.forEach(function (c) {
        var n = c.nodes[1], e = c.edge;
        if (!first[n]) first[n] = [at[e.from], e.row === null ? 1000 + e.i : e.row];
      });
      for (r = 1; r < rows.length; r++) {
        sort(rows[r], function (n) { key1[n] = first[n] ? first[n][0] : 1000000; key2[n] = first[n] ? first[n][1] : 0; });
      }
      for (t = 0; t < 3; t++) {
        for (r = 1; r < rows.length; r++) sort(rows[r], byAbove);
        for (r = rows.length - 2; r >= 0; r--) sort(rows[r], byBelow);
      }
    }

    // Each box as large as its text, and wide enough for the labels of the
    // lines that come to it.
    function sizes(N, texts, chain) {
      var labels = new Array(N).fill(0), size = [];
      chain.list.forEach(function (c) { labels[c.edge.to] += labelWidth(c.edge.label); });
      for (var n = 0; n < chain.count; n++) size.push(n < N ? [Math.max(texts[n][0], labels[n] + FONT), texts[n][1]] : [0, 0]);
      return size;
    }

    // The room to the right of each box: more where the label of a line from
    // the box to itself, which stands there, needs it.
    function gaps(N, edges) {
      var gap = new Array(N).fill(GAP);
      edges.forEach(function (e) { if (e.from === e.to && e.label !== null) gap[e.to] = Math.max(gap[e.to], textWidth(e.label) + FONT); });
      return gap;
    }

    // Places each row left to right, each box below the middle of those
    // above that refer to it; then moves boxes right towards those they
    // refer to, from the bottom up, where there is room.
    function place(N, chain, size, gap) {
      var x = [], rows = chain.rows, centre = [], n;
      function mean(ns) { return ns.reduce(function (sum, n) { return sum + centre[n]; }, 0) / ns.length; }
      function put(n, at) { x[n] = at; centre[n] = at + size[n][0] / 2; }
      rows.forEach(function (row) {
        var next = 0;
        row.forEach(function (n) {
          var w = size[n][0];
          put(n, chain.up[n].length ? Math.max(next, mean(chain.up[n]) - w / 2) : next);
          next = x[n] + w + (n >= N ? 1.6 * FONT : gap[n]);
        });
      });
      for (var r = rows.length - 2; r >= 0; r--) {
        for (var row = rows[r], k = row.length - 1; k >= 0; k--) {
          n = row[k];
          if (n >= N || !chain.down[n].length) continue;
          var w = size[n][0], right = k + 1 < row.length ? x[row[k + 1]] - gap[n] : 1e9;
          var left = k > 0 ? x[row[k - 1]] + size[row[k - 1]][0] + (row[k - 1] < N ? gap[row[k - 1]] : GAP) : -1e9;
          var to = Math.min(Math.max(mean(chain.down[n]) - w / 2, left), right - w);
          if (to > x[n]) put(n, to);
        }
      }
      var least = Math.min.apply(null, x.filter(function (v) { return v !== undefined; }));
      return x.map(function (v) { return v - least; });
    }

    // ---- Boxes and lines ----

    // The boxes where the layers put them, a gap between the layers that
    // grows with the lines that pass it, and the lines around them.
    function output(N, graph, chain, size, x) {
      var edges = graph.forward.concat(graph.back).sort(function (a, b) { return a.i - b.i; });
      var layer = chain.layer, boxes = [], byNode = [], y = 0;
      chain.rows.forEach(function (row, l) {
        var highest = 0, passing = 0;
        edges.forEach(function (e) {
          if (Math.min(layer[e.from], layer[e.to]) <= l && Math.max(layer[e.from], layer[e.to]) > l) passing++;
        });
        row.forEach(function (n) {
          highest = Math.max(highest, size[n][1]);
          if (n >= N) return;
          var left = round(x[n]), top = round(y);
          byNode[n] = { n: n, x: left, y: top, w: round(x[n] + size[n][0]) - left, h: round(y + size[n][1]) - top };
          boxes.push(byNode[n]);
        });
        y += highest + (3.2 + 0.6 * Math.min(passing, 12)) * FONT;
      });
      boxes.sort(function (a, b) { return a.y - b.y || a.x - b.x; });
      var routes = route(boxes, ports(edges, byNode), []);
      var lines = edges.map(function (e, i) {
        return { from: e.from, to: e.to, kind: e.kind, points: routes[i], label: e.label === null ? null : { text: e.label } };
      });
      return frame(boxes, lines);
    }

    // The ports of each line. Each end of a line has an ideal place on its
    // side: where the line can run straight to the other box, clear of the
    // boxes between them, else as close to the other box as the side
    // allows. The ends on one side are then spread apart from their ideal
    // places; where the side is too short for that, they are spread evenly
    // along it, in the order of where they lead.
    function ports(edges, byNode) {
      var obstacles = byNode.filter(Boolean).map(function (b) {
        return { n: b.n, x: b.x - CLEAR, y: b.y - CLEAR, w: b.w + 2 * CLEAR, h: b.h + 2 * CLEAR };
      });
      // The ends (0 the finish, 1 the start of a line) by box and side.
      var used = new Map();
      function use(end) {
        var key = end.box.n * 4 + end.side;
        if (!used.has(key)) used.set(key, []);
        used.get(key).push(end);
      }
      edges.forEach(function (e, i) {
        var s = byNode[e.from], t = byNode[e.to], side = sidesOf(s, t, e.row);
        var start = { i: i, end: 1, box: s, side: side[0], row: e.row }, finish = { i: i, end: 0, box: t, side: side[1], row: null };
        start.other = finish;
        finish.other = start;
        use(start);
        use(finish);
      });
      function placed(hints) {
        var at = edges.map(function () { return []; });
        used.forEach(function (ends) { sidePorts(ends, obstacles, hints, at); });
        return at;
      }
      var first = placed(null);
      // Where the other end of a line could not take its ideal place (the
      // ports on its side pushed it away), this end follows it if it can,
      // so that the line still runs straight. The end on the side with
      // fewer ports follows; of two alike, the finish.
      var hints = edges.map(function () { return []; });
      used.forEach(function (ends) {
        ends.forEach(function (u) {
          var o = u.other, mine = ends.length, theirs = used.get(o.box.n * 4 + o.side).length;
          if (mine < theirs || (mine === theirs && u.end === 0)) hints[u.i][u.end] = first[o.i][o.end][o.side <= DOWN ? 0 : 1];
        });
      });
      return placed(hints).map(function (at) { return { start: at[1], finish: at[0] }; });
    }

    // Out of the source's bottom towards a target below, out of its side at
    // the row of the line's field towards one beside or above; into the
    // target's top from above, its bottom from below, its side from beside.
    function sidesOf(s, t, row) {
      if (t.y >= s.y + s.h) return [DOWN, UP];
      if (t.y + t.h <= s.y) return row !== null ? [facing(s, t), DOWN] : [UP, DOWN];
      return [facing(s, t), facing(t, s)];
    }

    function facing(a, b) { return b.x + half(b.w) >= a.x + half(a.w) ? RIGHT : LEFT; }

    // The part of a side where ports may lie: clear of the corners by half
    // the font size, and below the head on the left and right.
    function sideSpan(b, side) {
      return side <= DOWN ? [b.x + FONT / 2, b.x + b.w - FONT / 2] : [b.y + HEAD, b.y + b.h - FONT / 2];
    }

    function middleOf(box, side) { return side <= DOWN ? box.x + half(box.w) : box.y + half(box.h); }
    function rowOf(box, row) { return box.y + round(HEAD + LINE * (row + 1) - 0.45 * FONT); }

    // Puts the ports of the ends on one side of a box into `at`.
    function sidePorts(ends, obstacles, hints, at) {
      var b = ends[0].box, side = ends[0].side, span = sideSpan(b, side);
      var wanted = ends.map(function (u) {
        var hint = hints ? hinted(hints[u.i][u.end], u, obstacles) : null;
        return { u: u, at: hint !== null ? hint : ideal(u, obstacles), fixed: u.row !== null, toward: middleOf(u.other.box, side) };
      });
      function later(a, b) { return a.toward - b.toward || a.u.i - b.u.i || a.u.end - b.u.end; }
      wanted.sort(function (a, b) { return a.at - b.at || later(a, b); });
      if (!spread(wanted, span[0], span[1])) {
        wanted.sort(later).forEach(function (w, k) {
          if (!w.fixed) w.at = span[0] + Math.trunc((span[1] - span[0]) * (k + 1) / (wanted.length + 1));
        });
      }
      wanted.forEach(function (w) {
        at[w.u.i][w.u.end] = side === UP ? [w.at, b.y, UP] : side === DOWN ? [w.at, b.y + b.h, DOWN] :
          side === LEFT ? [b.x, w.at, LEFT] : [b.x + b.w, w.at, RIGHT];
      });
    }

    // Moves the ideal places apart by at least the font size, within the
    // side; a port at a member's row stays where it is. False, and nothing
    // moved, if they do not fit.
    function spread(wanted, lo, hi) {
      var at = [], last = lo - FONT, next = hi + FONT, k;
      wanted.forEach(function (w) { at.push(last = w.fixed ? w.at : Math.max(w.at, last + FONT)); });
      for (k = at.length - 1; k >= 0; k--) next = at[k] = wanted[k].fixed ? at[k] : Math.min(at[k], next - FONT);
      for (k = 0; k < at.length; k++) {
        if ((!wanted[k].fixed && (at[k] < lo || at[k] > hi)) || (k && at[k] - at[k - 1] < FONT)) return false;
      }
      wanted.forEach(function (w, k) { w.at = at[k]; });
      return true;
    }

    // Where on its side an end would best be: in line with the other end
    // where both sides face each other and the line can run straight, else
    // as close to the other box as the side allows.
    function ideal(u, obstacles) {
      var o = u.other, vertical = u.side <= DOWN;
      if (u.row !== null && !vertical) return rowOf(u.box, u.row);
      var span = sideSpan(u.box, u.side), other = sideSpan(o.box, o.side), to;
      var lo = Math.max(span[0], other[0]), hi = Math.min(span[1], other[1]);
      if (vertical === (o.side <= DOWN) && lo <= hi && (vertical || o.row === null)) {
        var at = straight(u.box, o.box, vertical, lo, hi, obstacles);
        if (at !== null) return at;
        to = middleOf(o.box, u.side);
      } else if (o.side >= LEFT && !vertical && o.row !== null) to = rowOf(o.box, o.row);
      else if (o.side >= LEFT && vertical) to = o.side === LEFT ? o.box.x : o.box.x + o.box.w;
      else to = middleOf(o.box, u.side);
      return clamp(to, span[0], span[1]);
    }

    // The other end's place, if this end can take it and the line then runs
    // straight; else null.
    function hinted(at, u, obstacles) {
      var vertical = u.side <= DOWN, span = sideSpan(u.box, u.side);
      if (at === undefined || (u.row !== null && !vertical)) return null;
      if (vertical !== (u.other.side <= DOWN) || at < span[0] || at > span[1]) return null;
      return straight(u.box, u.other.box, vertical, at, at, obstacles);
    }

    // The place in [lo, hi] nearest its middle where a straight line
    // between the boxes passes no other box, or null.
    function straight(b, o, vertical, lo, hi, obstacles) {
      var from = vertical ? Math.min(b.y + b.h, o.y + o.h) : Math.min(b.x + b.w, o.x + o.w);
      var to = vertical ? Math.max(b.y, o.y) : Math.max(b.x, o.x), middle = half(lo + hi);
      var blocked = [], tries = [lo, hi, middle], found = null;
      obstacles.forEach(function (g) {
        if (g.n === b.n || g.n === o.n) return;
        var start = vertical ? g.y : g.x, end = start + (vertical ? g.h : g.w);
        if (start >= Math.max(from, to) || end <= Math.min(from, to)) return;
        var c1 = vertical ? g.x : g.y, c2 = c1 + (vertical ? g.w : g.h);
        blocked.push([c1, c2]);
        tries.push(c1, c2, clamp(middle, c1, c2));
      });
      tries.forEach(function (at) {
        if (at < lo || at > hi) return;
        if (found !== null && (Math.abs(at - middle) - Math.abs(found - middle) || at - found) >= 0) return;
        if (blocked.every(function (c) { return at <= c[0] || at >= c[1]; })) found = at;
      });
      return found;
    }

    // ---- Labels ----
    //
    // A label belongs to the end of its line, beside the last part. Where a
    // box or another label is there, or a line runs through it, it takes the
    // best of the places along the line: never one on a box or a label if
    // another is free, then one near the end that few lines run through (it
    // goes up to APART places further to avoid one). The labels whose first
    // place is free are placed before the others.
    var TALL = 16, UNDER = 3, CELL = 256, STEPS = 150, APART = 3, OTHER = 1000, COVERED = 1e6;

    function placeLabels(boxes, lines) {
      var area = around(boxes.map(function (b) { return [b.x, b.y]; }));
      around(boxes.map(function (b) { return [b.x + b.w, b.y + b.h]; }), area);
      lines.forEach(function (l) { around(l.points, area); });
      // What lies in each cell of a grid; what is outside of it counts to
      // the cells at its edge.
      var W = cellOf(area[1], area[0], Infinity) + 1, H = cellOf(area[3], area[2], Infinity) + 1, cells = new Array(W * H).fill(null), looked = 0;
      function cellOf(v, from, last) { return clamp(Math.floor((v - from) / CELL), 0, last); }
      function add(x1, y1, x2, y2, line) {
        var r = { x1: x1, y1: y1, x2: x2, y2: y2, line: line, seen: 0 };
        var i2 = cellOf(x2, area[0], W - 1), j1 = cellOf(y1, area[2], H - 1), j2 = cellOf(y2, area[2], H - 1);
        for (var i = cellOf(x1, area[0], W - 1); i <= i2; i++) {
          for (var j = j1; j <= j2; j++) {
            var cell = cells[i * H + j];
            if (cell) cell.push(r); else cells[i * H + j] = [r];
          }
        }
      }
      // What a label of the width `w` costs at (x, y): `sum`, and `through`
      // for each line through it; anything above `most` is as good as that.
      function cost(x, y, w, sum, through, most) {
        var y1 = y + UNDER - TALL, x2 = x + w, y2 = y + UNDER;
        var i2 = cellOf(x2, area[0], W - 1), j1 = cellOf(y1, area[2], H - 1), j2 = cellOf(y2, area[2], H - 1);
        looked++;
        for (var i = cellOf(x, area[0], W - 1); i <= i2; i++) {
          for (var j = j1; j <= j2; j++) {
            var cell = cells[i * H + j];
            for (var k = 0; cell && k < cell.length && sum < most; k++) {
              var r = cell[k];
              if (r.x1 >= x2 || r.x2 <= x || r.y1 >= y2 || r.y2 <= y1 || r.seen === looked) continue;
              r.seen = looked;
              sum += r.line ? through : COVERED + (Math.min(r.x2, x2) - Math.max(r.x1, x)) * (Math.min(r.y2, y2) - Math.max(r.y1, y1));
            }
          }
        }
        return sum;
      }
      // Puts the label of a line at the best place; if `first`, only if the
      // first one is free. The places lie along the line from its end on:
      // beside its upright parts, right before left, and above and below
      // its level ones. On the other side a label is next to the line only
      // if no other line runs through it.
      function put(l, first) {
        var points = l.points, w = textWidth(l.label.text), far = 0, least = first ? 1 : Infinity;
        var n = points.length - 1, at = l.label.start ? 0 : n, on = at ? -1 : 1;
        function attempt(x, y, through) {
          var c = cost(x, y, w, far, through, least);
          if (c < least) { least = c; l.label.x = x; l.label.y = y; }
        }
        for (; n > 0 && far < Math.min(least, STEPS); n--, at += on) {
          var end = points[at], before = points[at + on], upright = end[0] === before[0];
          var way = upright ? up(end[1], before[1]) : up(end[0], before[0]), long = Math.abs(way);
          for (var d = 0; far < Math.min(least, STEPS) && (!d || d + (upright ? TALL : w) <= long); d += TALL, far++) {
            var x = way > 0 ? end[0] - 12 - w - d : end[0] + 10 + d, y = way > 0 ? end[1] - 9 - d : end[1] + 22 + d;
            attempt(upright ? end[0] + 10 : x, upright ? y : end[1] - 9, APART);
            if (first && l.label.x === undefined) return true;
            attempt(upright ? end[0] - 10 - w : x, upright ? y : end[1] + 19, OTHER);
          }
        }
        add(l.label.x, l.label.y + UNDER - TALL, l.label.x + w, l.label.y + UNDER, false);
        return false;
      }
      boxes.forEach(function (b) { add(b.x, b.y, b.x + b.w, b.y + b.h, false); });
      lines.forEach(function (l) {
        for (var i = 1; i < l.points.length; i++) {
          var p = l.points[i - 1], q = l.points[i];
          add(Math.min(p[0], q[0]), Math.min(p[1], q[1]), Math.max(p[0], q[0]), Math.max(p[1], q[1]), true);
        }
      });
      lines.filter(function (l) { return l.label && put(l, true); }).forEach(function (l) { put(l, false); });
    }

    // Everything moved to start at the margin; the size around it.
    function frame(boxes, lines) {
      var area = around(boxes.map(function (b) { return [b.x, b.y]; }));
      around(boxes.map(function (b) { return [b.x + b.w, b.y + b.h]; }), area);
      lines.forEach(function (l) { around(l.points, area); });
      lines.forEach(function (l) {
        if (l.label && l.label.x !== undefined) around([[l.label.x, l.label.y - FONT], [l.label.x + textWidth(l.label.text), l.label.y + UNDER]], area);
      });
      var dx = -area[0], dy = -area[2];
      boxes.forEach(function (b) { b.x += dx; b.y += dy; });
      lines.forEach(function (l) { shift(l, dx, dy); });
      return { width: area[1] + dx, height: area[3] + dy, boxes: boxes, edges: lines };
    }

    function shift(line, dx, dy) {
      line.points = line.points.map(function (p) { return [p[0] + dx, p[1] + dy]; });
      if (line.label && line.label.x !== undefined) { line.label.x += dx; line.label.y += dy; }
    }

    // ---- Whole diagrams ----

    structure.steps = function () { return searched; };

    // Lays out the structure `d` (see `whole`): its title, how many classes
    // were left out (`more`), its boxes [stereotype, name,
    // members, refs, number, targets], the root first (`refs`: the members with
    // an association, `targets`: [member, number] of those whose
    // association ends at an element with a number), its edges [from, to, kind, row,
    // label] (and a 1 if the line points the other way), and for a table's data model `sides`, how many of the
    // boxes are tables and whether the first is of a graph, and `maps`, the
    // pairs [class, table] of boxes. Gives what the page draws: its size,
    // the boxes [x, y, w, h, stereotype, name, members, root, refs, number,
    // targets], the edges [kind, points, label] with the points flat and
    // the label [text, x, y] or null, and the chains, with the boxes' new
    // indices.
    function structure(d) {
      var count = d.sides ? d.sides[0] : d.boxes.length;
      // The relationships of a graph read best side by side, tables and
      // their classes upright.
      var all = side(d, 0, count, !d.sides || d.sides[1] ? ASPECT : 0.8);
      if (d.sides) {
        tableEdges(all.edges, d.edges);
        if (count < d.boxes.length) all = beside(all, side(d, count, d.boxes.length, 0.8), d.maps);
      }
      placeLabels(all.boxes, all.edges);
      all = frame(all.boxes, all.edges);
      var at = [];
      all.boxes.forEach(function (b, i) { at[b.n] = i; });
      var out = {
        title: d.title,
        size: [all.width, all.height],
        boxes: all.boxes.map(function (b) {
          var t = d.boxes[b.n];
          return [b.x, b.y, b.w, b.h, t[0], t[1], t[2], b.n ? 0 : 1, t[3], t[4], t[5]];
        }),
        edges: all.edges.map(function (e) {
          return [e.kind, [].concat.apply([], e.points), e.label && [e.label.text, e.label.x, e.label.y]];
        }),
        more: d.more,
        hidden: d.hidden,
        tables: d.tables
      };
      function first(a, b) {
        for (var i = 0; i < a.length && i < b.length; i++) if (a[i][0] !== b[i][0] || a[i][1] !== b[i][1]) return a[i][0] - b[i][0] || a[i][1] - b[i][1];
        return a.length - b.length;
      }
      if (d.chains) {
        out.chains = d.chains.map(function (c) {
          return c.map(function (m) { return [at[m[0]], m[1]]; }).sort(function (a, b) { return a[0] - b[0] || a[1] - b[1]; });
        }).sort(first);
      }
      return out;
    }

    // The layout of the boxes from the index `from` up to `to`.
    function side(d, from, to, aspect) {
      var boxes = d.boxes.slice(from, to).map(function (b) { return { stereotype: b[0], name: b[1], members: b[2] }; });
      var edges = d.edges.filter(function (e) { return e[0] >= from && e[0] < to; }).map(function (e) {
        return { from: e[0] - from, to: e[1] - from, kind: e[2], row: e[3], label: e[4] };
      });
      var l = layout(boxes, edges, aspect);
      l.boxes.forEach(function (b) { b.n += from; });
      return l;
    }

    // An edge between tables whose foreign key is at the child points from
    // it to the parent, as does one of a graph whose relationship leads
    // there; one that starts at both has no arrow heads.
    function tableEdges(lines, edges) {
      var reverse = new Set();
      edges.forEach(function (e) { if (e[5]) reverse.add(e[0] + ":" + e[1]); });
      lines.forEach(function (l) {
        if (l.label) l.label.text = l.label.text.trim();
        if (l.label && l.label.text === "«start»") { l.kind = "both"; l.label = null; }
        if (l.label && !l.label.text) l.label = null;
        if (reverse.has(l.from + ":" + l.to)) turn(l);
      });
    }

    // The line the other way round; its label stays where it is.
    function turn(line) {
      line.points.reverse();
      if (line.label) line.label.start = true;
    }

    // The classes `r` to the right of the tables `l`, with a line from each
    // class to its tables.
    function beside(l, r, pairs) {
      var dx = l.width + CORRIDOR;
      r.boxes.forEach(function (b) { b.x += dx; });
      r.edges.forEach(function (e) {
        shift(e, dx, 0);
        if (!e.label || e.label.text.indexOf("«derive»") < 0) return;
        // To a projection: points to the class that it is derived from.
        e.kind = "derive";
        turn(e);
        e.label.text = "«derive»";
      });
      var edges = l.edges.concat(r.edges), boxes = l.boxes.concat(r.boxes);
      return { boxes: boxes, edges: edges.concat(mapsEdges(boxes, pairs, edges.map(function (e) { return e.points; }))) };
    }

    // From each class to each table that it stores its objects in: out of
    // the class's left side at its head, into the table's right side near
    // its head, straight where the two face each other; the lines at one
    // table at least 8 apart.
    function mapsEdges(boxes, pairs, drawn) {
      var byNode = [], last = [];
      boxes.forEach(function (b) { byNode[b.n] = b; });
      var lines = pairs.map(function (p) { return { from: byNode[p[0]], to: byNode[p[1]] }; });
      var sorted = lines.slice().sort(function (a, b) { return a.from.y - b.from.y || a.from.x - b.from.x || a.to.y - b.to.y; });
      sorted.forEach(function (m) {
        var b = m.from, t = m.to, before = last[t.n] === undefined ? t.y : last[t.n];
        var y = last[t.n] = clamp(Math.max(b.y + HEAD / 2, before + 8), t.y + 8, t.y + t.h - 8);
        m.start = [b.x, clamp(y, b.y + 8, b.y + HEAD - 8), LEFT];
        m.finish = [t.x + t.w, y, RIGHT];
      });
      route(boxes, lines, drawn).forEach(function (points, i) { lines[i].points = points; });
      return sorted.map(function (m) { return { kind: "maps", points: m.points, label: { text: "maps" } }; });
    }

    return structure;
  }

  // Lays out structures in a thread of its own: `lay(list, done)` calls
  // `done` with the layouts. A page opened from a folder may not start a
  // thread from a file, but from this source. Without threads the page does
  // it itself.
  var waiting = {}, asked = 0, worker = null, own = null;

  // A browser runs a function slowly until it has run it for a while, so the
  // thread lays out a made-up diagram a few times after its start, one at a
  // time so that a real one waits for no more than that.
  function practise(lay, times) {
    var boxes = [], edges = [];
    for (var i = 0; i < 40; i++) {
      boxes.push([null, "A" + i, ["a: A", "b: B", "c: C"], [], null, []]);
      if (i) edges.push([(i - 1) >> 1, i, "association", (i - 1) % 2, "a 1"]);
      if (i > 4) edges.push([i, i * 7 % 5, "association", 2, "c 1"]);
    }
    (function next() {
      lay({ title: "", more: 0, boxes: boxes, edges: edges });
      if (--times) setTimeout(next, 0);
    })();
  }

  function start() {
    try {
      var source = "var lay = (" + layouts + ")(); (" + practise + ")(lay, 20); onmessage = function (m) { postMessage([m.data[0], m.data[1].map(lay)]); };";
      var url = URL.createObjectURL(new Blob([source], { type: "text/javascript" }));
      worker = new Worker(url);
      worker.onmessage = function (m) {
        var w = waiting[m.data[0]];
        delete waiting[m.data[0]];
        w.done(m.data[1]);
      };
      worker.onerror = function () { worker = null; Object.keys(waiting).forEach(function (n) { var w = waiting[n]; delete waiting[n]; here(w); }); };
    } catch (e) { worker = null; }
  }

  function here(w) {
    own = own || layouts();
    w.done(w.list.map(own));
  }

  start();

  // A diagram [title, root] as a build writes it (see SdmapWebmap.Structures)
  // as `whole` takes it, [title, more, boxes]: breadth first from its root by
  // the classes that each class refers to (`refs`), at most `max` boxes, as
  // SdmapUml.Structure.of has them. `more` are those that these refer to but
  // that are left out.
  function found(item, refs, max) {
    var root = item[1], own = typeof root !== "number";
    var boxes = [root], seen = {}, left = {}, more = 0;
    var visit = function (n) {
      if (seen[n] || left[n]) return;
      if (boxes.length < max) { seen[n] = true; boxes.push(n); }
      else { left[n] = true; more++; }
    };
    if (own) root[4].forEach(function (l) { visit(l[0]); });
    else { seen[root] = true; refs[root].forEach(visit); }
    for (var i = 1; i < boxes.length; i++) refs[boxes[i]].forEach(visit);
    return [item[0], more, boxes];
  }

  // Where classes are used: a function that gives for a class the entries of
  // `used` (see SdmapWebmap.Structures) that lead to it by `refs`, in their
  // order. It goes back from the class, by those that refer to each one.
  function users(refs, used) {
    var from = {}, by = {}, classes = Object.keys(refs).map(Number);
    classes.forEach(function (n) { from[n] = []; by[n] = []; });
    classes.forEach(function (n) { refs[n].forEach(function (t) { from[t].push(n); }); });
    used.forEach(function (u, i) { u[2].forEach(function (t) { by[t].push(i); }); });
    return function (n) {
      var queue = [n], seen = {}, hit = {}, at = [];
      seen[n] = true;
      for (var i = 0; i < queue.length; i++) {
        by[queue[i]].forEach(function (u) { if (!hit[u]) { hit[u] = true; at.push(u); } });
        from[queue[i]].forEach(function (f) { if (!seen[f]) { seen[f] = true; queue.push(f); } });
      }
      return at.sort(function (a, b) { return a - b; }).map(function (u) { return used[u]; });
    };
  }

  // The structure of a diagram (`item`, see `found` and
  // SdmapWebmap.Structures), with its classes by their numbers: each box
  // with the lines to boxes in it, unless the diagram names its lines.
  // With `most`, only so many classes, and TABLES tables of a data model:
  // those nearest to the root, as they come first, and what is derived from
  // these classes. `hidden` is how many boxes it leaves out, `tables` how many
  // of them are tables. Classes of the same name are told apart.
  function whole(item, classes, most) {
    var at = {}, model = item[3];
    var boxes = item[2].map(function (b, i) {
      if (typeof b === "number") { at[b] = i; b = classes[b]; }
      return b;
    });
    var called = window.SDMAP_LIST.naming(boxes, function (b) { return b[5] ? [b[1], b[5]] : [b[1]]; });
    var edges = model ? model.edges : [];
    if (!model) boxes.forEach(function (b, i) {
      b[4].forEach(function (l) {
        var to = at[l[0]];
        if (to === undefined) return;
        edges.push(l.length > 1 ? [i, to, "association", l[1], l[2]] : [i, to, "generalization", null, null]);
      });
    });
    var place = most ? nearest(boxes, edges, model ? model.sides[0] : 0, most) : boxes.map(function (b, i) { return i; });
    var shown = function (i) { return place[i] >= 0; };
    boxes = boxes.filter(function (b, i) { return shown(i); });
    edges = edges.filter(function (e) { return shown(e[0]) && shown(e[1]); })
      .map(function (e) { return [place[e[0]], place[e[1]]].concat(e.slice(2)); });
    var targets = boxes.map(function () { return {}; });
    edges.forEach(function (e) { if (e[2] === "association" && e[3] !== null) targets[e[0]][e[3]] = boxes[e[1]][3]; });
    var d = { title: item[0], more: item[1], hidden: place.length - boxes.length, edges: edges };
    d.boxes = boxes.map(function (b, i) {
      // The members in their order, as the keys of an object are.
      var refs = Object.keys(targets[i]).map(Number);
      var to = refs.map(function (m) { return [m, targets[i][m]]; });
      return [b[0], called(b), b[2], refs, b[3], to.filter(function (t) { return t[1] !== null; })];
    });
    if (!model) return d;
    var tables = place.slice(0, model.sides[0]).filter(function (p) { return p >= 0; }).length;
    d.tables = model.sides[0] - tables;
    d.sides = [tables, model.sides[1]];
    d.maps = model.maps.filter(function (m) { return shown(m[0]) && shown(m[1]); }).map(function (m) { return [place[m[0]], place[m[1]]]; });
    var chains = (model.chains || []).map(function (c) {
      return c.filter(function (p) { return shown(p[0]); }).map(function (p) { return [place[p[0]], p[1]]; });
    }).filter(function (c) { return c.length > 1; });
    if (chains.length) d.chains = chains;
    return d;
  }

  var TABLES = 30;

  // The place of each box in a diagram of at most `most` classes, -1 for
  // those left out: the first TABLES tables, the first classes after all
  // tables, and the projections derived from these.
  function nearest(boxes, edges, tables, most) {
    var projection = function (i) { return i >= tables && boxes[i][0] === "projection"; };
    var left = most;
    var shown = boxes.map(function (b, i) { return i < tables ? i < TABLES : !projection(i) && left-- > 0; });
    edges.forEach(function (e) { if (projection(e[1]) && shown[e[0]]) shown[e[1]] = true; });
    var n = 0;
    return shown.map(function (s) { return s ? n++ : -1; });
  }

  window.SDMAP_STRUCTURES = {
    TABLES: TABLES,
    found: found,
    users: users,
    whole: whole,
    lay: function (list, done) {
      var w = { list: list, done: done };
      if (!worker) { here(w); return; }
      waiting[++asked] = w;
      worker.postMessage([asked, list]);
    },
    // For tests: whether a thread does it, and a function that lays out one
    // structure at once and counts the steps of its searches (`steps`).
    threaded: function () { return worker !== null; },
    layouts: layouts
  };
})();
