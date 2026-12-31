// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only WITH AdditionRef-SDMap-output-exception
//
// The lists of the panel beside the diagrams. All of them are made here, so
// that each looks and works alike, however long it is.
//
// One field above the panel filters all lists at once, also what is folded
// away: a word that is typed has to occur in the name, the class, the kind
// or the calls of an entry. A heading then says how many of its entries
// match, and a list without any goes.
//
// Up to OPEN entries stand open below their heading. More are folded into
// groups that say how many they hold, and a group whose entries are again
// too many into the groups of the next level. Only what is unfolded is in
// the page, a long list in portions of PORTION as one scrolls to its end,
// so that the work depends on what is seen, not on how much there is. What
// a list says more of an entry, such as its chain of calls, is folded, too,
// where there are more than OPEN, until the filter leaves the few of it.
//
// The hits of the search come in the same portions (see scrolled()).
//
// Entries of the same name that stand together, such as the methods get() of
// two classes, are told apart by their class (see naming()).
(function () {
  "use strict";

  var OPEN = 50, PORTION = 100;

  function escapeHtml(s) {
    return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  }

  // What is shown of a qualified name: its last part.
  function short(key) { return /^[\w$.]+$/.test(key) ? key.slice(key.lastIndexOf(".") + 1) : key; }

  // What each of `items` is called among them. `names` gives the names of an
  // item from the shortest to the whole one: the first that only it has is
  // used, else the last. Parameters do not count, so that get(id) and
  // get(name) of two classes are told apart, but not those of one class.
  function naming(items, names) {
    var whole = new Map();
    items.forEach(function (item) {
      var all = names(item).map(bare), last = all[all.length - 1];
      all.forEach(function (name) { whole.set(name, !whole.has(name) || whole.get(name) === last ? last : null); });
    });
    return function (item) {
      var all = names(item);
      return all.find(function (name) { return whole.get(bare(name)) !== null; }) || all[all.length - 1];
    };
  }

  // A name without its parameters.
  function bare(name) { var at = name.indexOf("("); return at > 0 ? name.slice(0, at) : name; }

  // Long lists in the element `root`, which scrolls: fill() puts the first
  // portion of the `rows` into `ul`, each as the element that `make` gives,
  // and the next ones as one scrolls to its end; append() does so with a new
  // list at the end of `parent`. clear() forgets the lists.
  function scrolled(root) {
    // The last entry of each list that has more: once it is near, the next
    // portion follows.
    var ends = new Map();
    var watch = new IntersectionObserver(function (seen) {
      seen.forEach(function (s) {
        var more = s.isIntersecting && ends.get(s.target);
        if (!more) return;
        watch.unobserve(s.target);
        ends.delete(s.target);
        more();
      });
    }, { root: root, rootMargin: "800px" });

    // The rows from `from` on; those of the next portion come into a list of
    // their own behind it, which the browser lays out and paints only near
    // the screen (see `.portion` in map.css).
    function portion(ul, rows, from, make) {
      var part = document.createDocumentFragment(), to = Math.min(from + PORTION, rows.length);
      for (var i = from; i < to; i++) part.appendChild(make(rows[i]));
      ul.appendChild(part);
      if (to === rows.length) return;
      ends.set(ul.lastChild, function () {
        var next = document.createElement("ul");
        next.className = (ul.className.replace(/ ?\bportion$/, "") + " portion").trim();
        portion(next, rows, to, make);
        ul.after(next);
      });
      watch.observe(ul.lastChild);
    }

    return {
      append: function (parent, rows, make) { portion(parent.appendChild(document.createElement("ul")), rows, 0, make); },
      fill: function (ul, rows, make) { portion(ul, rows, 0, make); },
      clear: function () { watch.disconnect(); ends.clear(); }
    };
  }

  // The lists of `aside`, which scrolls, with the filter field `field` and
  // the content below it, `body`.
  function create(aside, field, body) {
    // The lists of the content shown now, and of what (a key); the words of
    // the filter, which groups are unfolded, and the timer of read().
    var lists = [], about = null, words = [], unfolded = {}, reading = null;
    var portions = scrolled(aside);

    // A list as a place in the content that show() fills: its heading, a
    // class for it and for the heading, the `items`, an item as HTML, what
    // more there is to say of it (`more`, HTML, if anything) and as the text
    // that the filter searches, the levels it is grouped by, each a
    // function that gives an item's group, and the items `below` an item, with
    // `fold` (of the item) only once it is unfolded or the filter searches, and
    // then only those that match, if any does. With `each`, what is folded below an
    // item counts, not the item, as if each stood for itself.
    // With `names` (see naming()), `html` also gets what the item is called
    // among those it stands with, and the filter finds it by its whole name.
    function list(o) {
      o.rows = o.items.map(function (item, n) { return { n: n, item: item, text: null, keys: [] }; });
      lists.push(o);
      return '<section class="list" data-list="' + (lists.length - 1) + '"></section>';
    }

    // Shows the content that `make` gives, with the lists that it makes.
    // The filter and the unfolded groups stay while it is `key`'s.
    function show(key, make) {
      if (key !== about) { about = key; unfolded = {}; field.value = ""; words = []; aside.scrollTop = 0; }
      lists = [];
      body.innerHTML = make();
      lists.forEach(function (o, i) { o.place = body.querySelector('section[data-list="' + i + '"]'); });
      field.parentNode.hidden = !lists.length;
      fill();
      clearTimeout(reading);
      reading = setTimeout(read, 0, lists, 0, 0);
    }

    // The texts that the filter searches and the groups, a part at a time
    // while nothing else is to do, so that the first word typed does not
    // wait for them.
    function read(of, n, from) {
      if (n === of.length) return;
      var rows = of[n].rows, to = Math.min(from + 1000, rows.length);
      for (var i = from; i < to; i++) {
        textOf(of[n], rows[i]);
        for (var level = 0; level < (of[n].groups || []).length; level++) groupOf(of[n], rows[i], level);
      }
      reading = to < rows.length ? setTimeout(read, 0, of, n, to) : setTimeout(read, 0, of, n + 1, 0);
    }

    function textOf(o, row) {
      if (row.text === null) row.text = (o.text(row.item) + (o.names ? " " + o.names(row.item).pop() : "")).toLowerCase();
      return row.text;
    }

    function groupOf(o, row, level) {
      if (row.keys[level] === undefined) row.keys[level] = o.groups[level](row.item);
      return row.keys[level];
    }

    function fill() {
      portions.clear();
      lists.forEach(function (o, i) {
        var hits = matching(o), count = (words.length ? size(o, hits, under) + " of " : "") + size(o, o.rows, all);
        o.place.hidden = !hits.length;
        o.place.textContent = "";
        if (!hits.length) return;
        var head = document.createElement("h3");
        head.className = o.head || "";
        head.textContent = o.title + " (" + count + ")";
        o.place.appendChild(head);
        o.brief = hits.length > OPEN;
        o.place.appendChild(entries(o, hits, o.rows, 0, String(i)));
      });
    }

    function matching(o) {
      if (!words.length) return o.rows;
      return o.rows.filter(function (row) { return found(textOf(o, row)); });
    }

    function found(text) { return words.every(function (w) { return text.indexOf(w) >= 0; }); }

    function all(o, row) { return o.below ? o.below(row.item) : []; }

    // The items below that of a row, of a folded one only those that match.
    function under(o, row) {
      var inner = all(o, row);
      if (!words.length || !o.fold || !o.fold(row.item)) return inner;
      if (row.line === undefined) {
        var line = document.createElement("p");
        line.innerHTML = o.html(row.item);
        row.line = line.textContent.toLowerCase() + " ";
      }
      var hits = inner.filter(function (item) { return found(row.line + o.text(item).toLowerCase()); });
      return hits.length ? hits : inner;
    }

    // How many entries the rows are, `below` giving those of a folded one.
    function size(o, rows, below) {
      if (!o.each) return rows.length;
      return rows.reduce(function (sum, row) { return sum + (o.fold(row.item) ? below(o, row).length : 1); }, 0);
    }

    // The rows, or the groups they are in on the given level. They are named
    // among the rows `all`, so that the filter changes no name.
    function entries(o, rows, all, level, path) {
      var ul = document.createElement("ul"), groups = null, levels = (o.groups || []).length;
      ul.className = o.cls || "";
      for (var many = size(o, rows, under); many > OPEN && level < levels && !groups; level++) groups = grouped(o, rows, level);
      var name = all === o.rows && o.name;
      if (!groups && !name) name = called(o, all.map(function (row) { return row.item; }));
      if (all === o.rows) o.name = name;
      portions.fill(ul, groups || rows, groups ? function (g) { return fold(o, g, level, path + "|" + g.key); } : function (row) {
        return entry(o, row, name(row.item), path + "#" + row.n);
      });
      return ul;
    }

    function called(o, items) { return o.names ? naming(items, o.names) : function () {}; }

    // An entry, with what more there is to say of it.
    function entry(o, row, name, path) {
      var li = document.createElement("li"), html = o.html(row.item, name), inner = under(o, row);
      if (o.fold && o.fold(row.item) && !words.length) {
        li.appendChild(folded(html, path, function (details) { below(details, o, inner); }));
        return li;
      }
      if (o.more && o.brief) li.appendChild(folded(html, path, function (details) { details.insertAdjacentHTML("beforeend", o.more(row.item)); }));
      else li.innerHTML = html + (o.more ? o.more(row.item) : "");
      below(li, o, inner);
      return li;
    }

    // Appends `items` as a list, each with those below it.
    function below(li, o, items) {
      if (!items.length) return;
      var ul = document.createElement("ul"), name = called(o, items);
      items.forEach(function (item) {
        var inner = document.createElement("li");
        inner.innerHTML = o.html(item, name(item));
        below(inner, o, o.below(item));
        ul.appendChild(inner);
      });
      li.appendChild(ul);
    }

    // The groups of the rows by their names, or null if all are in one.
    // Two of the same short name show their whole names.
    function grouped(o, rows, level) {
      var groups = new Map(), names = new Map();
      rows.forEach(function (row) {
        var key = groupOf(o, row, level), g = groups.get(key);
        if (g) g.rows.push(row); else groups.set(key, { key: key, name: short(key), rows: [row] });
      });
      if (groups.size < 2) return null;
      groups.forEach(function (g) { names.set(g.name, (names.get(g.name) || 0) + 1); });
      groups.forEach(function (g) { if (names.get(g.name) > 1) g.name = g.key; });
      return Array.from(groups.values()).sort(function (a, b) { return a.name < b.name ? -1 : a.name > b.name ? 1 : 0; });
    }

    // A group of entries.
    function fold(o, group, level, path) {
      var li = document.createElement("li");
      li.className = "group";
      li.appendChild(folded(escapeHtml(group.name) + ' <span class="type">' + size(o, group.rows, under) + "</span>", path, function (details) {
        details.appendChild(entries(o, group.rows, group.rows, level, path));
      }));
      li.querySelector("summary").title = group.key;
      return li;
    }

    // What `add` puts below `summary` (HTML) when it is unfolded.
    function folded(summary, path, add) {
      var details = document.createElement("details");
      details.innerHTML = "<summary>" + summary + "</summary>";
      function unfold() { if (details.open && !details.children[1]) add(details); }
      details.open = !!unfolded[path];
      unfold();
      details.addEventListener("toggle", function () { unfolded[path] = details.open; unfold(); });
      return details;
    }

    field.addEventListener("input", function () {
      words = field.value.toLowerCase().split(/\s+/).filter(Boolean);
      fill();
      // What matches is in view, below the filter.
      var first = lists.filter(function (o) { return !o.place.hidden; })[0], top = first && first.place.getBoundingClientRect().top;
      if (first && (top < field.getBoundingClientRect().bottom || top > aside.getBoundingClientRect().bottom - 100)) first.place.scrollIntoView();
    });

    return { list: list, show: show };
  }

  window.SDMAP_LIST = { bare: bare, create: create, naming: naming, scrolled: scrolled, short: short };
})();
