// AND/OR condition tree editor for rules and reminders. Names are fetched live from Paperless-ngx
// through /instances/<id>/meta.json; the tree is serialised into a hidden input as JSON.
(function () {
  "use strict";
  var host = document.getElementById("conditions-editor");
  if (!host) return;
  var L = JSON.parse(host.getAttribute("data-labels") || "{}");
  var input = document.getElementById(host.getAttribute("data-input"));
  var instanceSelect = document.getElementById(host.getAttribute("data-instance-select"));
  var fieldSelect = host.getAttribute("data-fields-select") ? document.getElementById(host.getAttribute("data-fields-select")) : null;
  var noChangedTag = host.hasAttribute("data-no-changed-tag");
  var fallback = host.getAttribute("data-fallback");
  var meta = null;
  var root;

  try { root = JSON.parse(input.value || "null"); } catch (e) { root = null; }
  if (!root || root.kind !== "group") root = root ? { kind: "group", op: "and", children: [root] } : { kind: "group", op: "and", children: [] };

  function el(tag, props, children) {
    var e = document.createElement(tag);
    Object.keys(props || {}).forEach(function (k) {
      if (k === "text") e.textContent = props[k]; else if (k === "class") e.className = props[k]; else e[k] = props[k];
    });
    (children || []).forEach(function (c) { e.appendChild(c); });
    return e;
  }
  function save() { input.value = root.children.length ? JSON.stringify(root) : "null"; }
  function option(value, text, selected) { var o = el("option", { value: value, text: text }); o.selected = !!selected; return o; }

  function select(options, current, onchange) {
    var s = el("select");
    options.forEach(function (o) { s.appendChild(option(o[0], o[1], o[0] === current)); });
    s.addEventListener("change", function () { onchange(s.value); });
    return s;
  }

  function idPicker(list, node) {
    if (!list) {
      var t = el("input", { type: "text", placeholder: L.unavailable || "ids", value: (node.ids || []).join(",") });
      t.addEventListener("input", function () {
        node.ids = t.value.split(",").map(function (x) { return parseInt(x, 10); }).filter(function (n) { return !isNaN(n); });
        save();
      });
      return t;
    }
    var s = el("select", { multiple: true });
    list.forEach(function (item) { s.appendChild(option(String(item.id), item.name, (node.ids || []).indexOf(item.id) !== -1)); });
    s.addEventListener("change", function () {
      node.ids = Array.prototype.filter.call(s.options, function (o) { return o.selected; }).map(function (o) { return parseInt(o.value, 10); });
      save();
    });
    return s;
  }

  function newNode(kind) {
    if (kind === "group") return { kind: "group", op: "and", children: [] };
    if (kind === "tags") return { kind: "tags", mode: "any", ids: [] };
    if (kind === "custom_field") return { kind: "custom_field", field_id: meta && meta.custom_fields[0] ? meta.custom_fields[0].id : 0, operator: "eq", value: "" };
    if (kind === "changed_tag") return { kind: "changed_tag", ids: [] };
    return { kind: kind, ids: [], negate: false };
  }

  function renderLeaf(node, parent, idx) {
    var row = el("div", { class: "cond-row" });
    var kinds = [["tags", L.tags], ["correspondent", L.correspondent], ["document_type", L.document_type], ["storage_path", L.storage_path], ["custom_field", L.custom_field]];
    if (!noChangedTag) kinds.push(["changed_tag", L.changed_tag]);
    row.appendChild(select(kinds, node.kind, function (v) { parent.children[idx] = newNode(v); draw(); }));
    if (node.kind === "tags") {
      row.appendChild(select([["any", L.any], ["all", L.all], ["none", L.none]], node.mode, function (v) { node.mode = v; save(); }));
      row.appendChild(idPicker(meta && meta.tags, node));
    } else if (node.kind === "changed_tag") {
      row.appendChild(idPicker(meta && meta.tags, node));
    } else if (node.kind === "custom_field") {
      var fields = meta ? meta.custom_fields : null;
      if (fields) row.appendChild(select(fields.map(function (f) { return [String(f.id), f.name]; }), String(node.field_id), function (v) { node.field_id = parseInt(v, 10); save(); }));
      else { var fi = el("input", { type: "number", value: node.field_id }); fi.addEventListener("input", function () { node.field_id = parseInt(fi.value, 10) || 0; save(); }); row.appendChild(fi); }
      row.appendChild(select([["eq", "="], ["ne", "≠"], ["gt", ">"], ["gte", "≥"], ["lt", "<"], ["lte", "≤"], ["contains", "∋"], ["exists", "✓"], ["not_exists", "∅"]], node.operator, function (v) { node.operator = v; save(); }));
      var val = el("input", { type: "text", value: node.value === null || node.value === undefined ? "" : String(node.value) });
      val.addEventListener("input", function () { node.value = val.value; save(); });
      row.appendChild(val);
    } else {
      var lists = { correspondent: "correspondents", document_type: "document_types", storage_path: "storage_paths" };
      row.appendChild(idPicker(meta && meta[lists[node.kind]], node));
      var neg = el("label", { class: "check" }, [el("input", { type: "checkbox", checked: !!node.negate }), el("span", { text: L.negate })]);
      neg.firstChild.addEventListener("change", function () { node.negate = neg.firstChild.checked; save(); });
      row.appendChild(neg);
    }
    row.appendChild(el("button", { type: "button", class: "btn small bad", text: L.remove }));
    row.lastChild.addEventListener("click", function () { parent.children.splice(idx, 1); draw(); });
    return row;
  }

  function renderGroup(node, parent, idx) {
    var box = el("div", { class: "cond-group" });
    var head = el("div", { class: "cond-row" });
    head.appendChild(select([["and", L.all], ["or", L.any]], node.op, function (v) { node.op = v; save(); }));
    var addC = el("button", { type: "button", class: "btn small", text: L.add_cond });
    addC.addEventListener("click", function () { node.children.push(newNode("tags")); draw(); });
    var addG = el("button", { type: "button", class: "btn small", text: L.add_group });
    addG.addEventListener("click", function () { node.children.push(newNode("group")); draw(); });
    head.appendChild(addC); head.appendChild(addG);
    if (parent) {
      var rm = el("button", { type: "button", class: "btn small bad", text: L.remove });
      rm.addEventListener("click", function () { parent.children.splice(idx, 1); draw(); });
      head.appendChild(rm);
    }
    box.appendChild(head);
    node.children.forEach(function (child, i) {
      box.appendChild(child.kind === "group" ? renderGroup(child, node, i) : renderLeaf(child, node, i));
    });
    return box;
  }

  function draw() {
    host.textContent = "";
    host.appendChild(renderGroup(root, null, 0));
    save();
  }

  function populateFieldSelect() {
    if (!fieldSelect || !meta) return;
    var current = fieldSelect.getAttribute("data-current");
    fieldSelect.textContent = "";
    meta.custom_fields.filter(function (f) { return f.data_type === "date"; }).forEach(function (f) {
      fieldSelect.appendChild(option(String(f.id), f.name, String(f.id) === current));
    });
  }

  function load() {
    var id = (instanceSelect && instanceSelect.value) || fallback;
    if (!id) { draw(); return; }
    host.textContent = L.loading || "…";
    fetch("/instances/" + encodeURIComponent(id) + "/meta.json", { credentials: "same-origin" })
      .then(function (r) { if (!r.ok) throw new Error("meta"); return r.json(); })
      .then(function (m) { meta = m; populateFieldSelect(); draw(); })
      .catch(function () { meta = null; draw(); });
  }
  if (instanceSelect) instanceSelect.addEventListener("change", load);
  load();
})();
