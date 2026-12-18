'use strict';
const $ = id => document.getElementById(id);
const {steps, contexts, graphs, warnings} = JSON.parse($('data').textContent);
const add = (parent, tag, text = '') => {
  const child = document.createElement(tag);
  child.textContent = text;
  parent.append(child);
  return child;
};
const key = (node, ctx) => `${node}:${ctx}`;
const operation = s => s.wp ? s.phase : 'Evaluate';
const byNode = new Map(), byId = new Map(), visits = new Map(), channels = new Map();
for (const graph of graphs) {
  for (const node of graph.nodes) byNode.set(node, graph);
  $('fun').add(new Option(graph.name, graph.name));
}
contexts.forEach((ctx, i) => $('context').add(new Option(`Context ${i+1}`, i+1)));
$('context').disabled = contexts.length === 0;
const nodes = new Set();
steps.forEach((s, i) => {
  byId.set(s.id, i);
  nodes.add(s.node);
  const k = key(s.node, s.context);
  if (!visits.has(k)) visits.set(k, []);
  visits.get(k).push(i);
  for (const {system} of s.messages) {
    if (channels.has(system)) continue;
    const label = add($('channels'), 'label');
    const input = add(label, 'input');
    input.type = 'checkbox';
    input.checked = true;
    input.onchange = showMessages;
    label.append(system);
    channels.set(system, input);
  }
});
for (const node of nodes) $('node').add(new Option(`Node ${node}`, node));
for (const warning of warnings) add($('warnings'), 'div', warning);
$('summary').textContent = `TD3 · ${steps.length} decisions · ${steps.filter(s => s.changed).length} changes`;

let index = 0, matches = [], cursor = 0, timer, pinned, watch;
let displayedGraph, graphNodes = [], zoom = 1;
const filters = ['fun', 'context', 'node', 'op', 'search', 'changed'];
const query = () => $('search').value.toLowerCase();
const includes = (m, q) => !q || m.system.toLowerCase().includes(q) || m.text.toLowerCase().includes(q);

function filter() {
  stop();
  const q = query();
  matches = [];
  steps.forEach((s, i) => {
    if ($('fun').value && $('fun').value !== byNode.get(s.node)?.name) return;
    if ($('context').value && +$('context').value !== s.context) return;
    if ($('node').value && $('node').value !== s.node) return;
    if ($('op').value && $('op').value !== operation(s)) return;
    if ($('changed').checked && !s.changed) return;
    if (q && !s.messages.some(m => includes(m, q))) return;
    matches.push(i);
  });
  $('matches').textContent = `${matches.length} / ${steps.length}`;
  $('seek').max = Math.max(0, matches.length - 1);
  for (const id of ['seek','first','prev','play','next','last']) $(id).disabled = matches.length < 2;
  for (const id of ['flow', 'inspector', 'trace']) $(id).hidden = !matches.length;
  if (!matches.length) {
    $('position').textContent = 'No matches';
    $('history').textContent = 'Try resetting the filters.';
    return;
  }
  const target = matches.findIndex(i => i >= index);
  go(target < 0 ? 0 : target);
}

function clearFilters() {
  for (const id of filters) {
    if ($(id).type === 'checkbox') $(id).checked = false;
    else $(id).value = '';
  }
  filter();
}

// Keep the full history for each key, even when some steps are filtered out.
function latest(node) {
  const list = visits.get(key(node, steps[index].context)) || [];
  let lo = 0, hi = list.length;
  while (lo < hi) {
    const mid = Math.floor((lo + hi) / 2);
    if (list[mid] <= index) lo = mid + 1;
    else hi = mid;
  }
  return list[lo-1];
}

function neighbor(dir, test) {
  for (let p = cursor + dir; p >= 0 && p < matches.length; p += dir)
    if (test(steps[matches[p]])) return p;
  return -1;
}

function link(button, pos) {
  button.disabled = pos < 0 || pos >= matches.length;
  button.onclick = () => go(pos);
}

function historyList() {
  const list = $('history');
  list.replaceChildren();
  // Keep the DOM bounded on large traces, including while scrubbing.
  const first = Math.max(0, Math.min(cursor - 50, matches.length - 101));
  for (let p = first; p < Math.min(first + 101, matches.length); p++) {
    const i = matches[p], s = steps[i];
    const row = add(list, 'button');
    row.title = `${s.label} · ${s.location}\nContext ${s.context || 'unknown'} · ${s.changed?'changed':'unchanged'}`;
    add(row, 'small', i+1);
    add(row, 'span', `${s.changed?'●':'○'} ${s.node}`);
    add(row, 'span', operation(s)).className = operation(s);
    row.classList.toggle('active', p === cursor);
    link(row, p);
  }
  const current = list.querySelector('.active');
  list.scrollTop = current.offsetTop - list.firstChild.offsetTop - list.clientHeight / 2 + 17;
}

// Copy only Graphviz geometry and labels, discarding links (Goblint emits
// javascript:show_info), handlers, styles, external references and arbitrary IDs.
function buildGraph(text) {
  const doc = new DOMParser().parseFromString(text, 'image/svg+xml');
  const tags = new Set(['svg','g','ellipse','polygon','path','polyline','text','title']);
  const attrs = new Set(['viewBox','transform','d','points','x','y','cx','cy','rx','ry',
    'font-size','font-family','text-anchor','stroke-width','stroke-dasharray']);
  function copy(src, dest) {
    if (src.localName === 'a') {
      for (const c of src.children) copy(c, dest);
      return;
    }
    if (!tags.has(src.localName)) return;
    const el = document.createElementNS('http://www.w3.org/2000/svg', src.localName);
    for (const a of src.attributes) if (attrs.has(a.name)) el.setAttribute(a.name, a.value);
    if (['graph','node','edge'].includes(src.getAttribute('class')))
      el.classList.add(src.getAttribute('class'));
    if (el.classList.contains('node')) {
      const node = src.querySelector('title')?.textContent;
      graphNodes.push({node, el});
      el.onclick = () => { pinned = pinned === node ? null : node; showGraph(); };
    }
    if (['text','title'].includes(src.localName)) el.textContent = src.textContent;
    else for (const c of src.children) copy(c, el);
    dest.append(el);
  }
  copy(doc.documentElement, $('graph'));
}

function scale(factor) {
  zoom = Math.max(1, Math.min(20, factor));
  $('graph').style.width = $('graph').style.height = `${zoom * 100}%`;
}

function watchText(value) {
  if (!watch) return '';
  return value.split('\n').filter(x => watch.test(x)).map(x => x.trim()).join('\n') || 'No matching line';
}

function showGraph() {
  const s = steps[index], graph = byNode.get(s.node) || null;
  if (displayedGraph !== graph) {
    displayedGraph = graph;
    graphNodes = [];
    scale(1);
    $('functionName').textContent = graph?.name || 'Control flow';
    $('graph').replaceChildren();
    if (graph?.svg) buildGraph(graph.svg);
    if (!graphNodes.length) $('graph').textContent = 'Graph unavailable for this node.';
  }
  const selected = pinned || s.node;
  $('watches').replaceChildren();
  for (const {node, el} of graphNodes) {
    const at = latest(node);
    el.classList.toggle('current', node === s.node);
    el.classList.toggle('seen', at !== undefined);
    el.classList.toggle('pinned', node === pinned);
    const title = el.querySelector('title');
    const summary = at === undefined ? '' : watchText(steps[at].value);
    if (title) title.textContent = at === undefined ? `Node ${node}: no decision yet` :
      `${steps[at].label} · step ${at+1}\n${summary || steps[at].value}`;
    if (summary) {
      const row = add($('watches'),'button');
      row.onclick = el.onclick;
      row.classList.toggle('active', selected === node);
      add(row,'small',node);
      add(row,'code',summary);
    }
  }
  const peek = $('peek'), at = latest(selected);
  peek.replaceChildren();
  add(peek, 'strong', `Node ${selected} · ${at === undefined ? 'no state recorded yet' : `step ${at+1}`}`);
  const same = t => t.context === s.context && t.node === selected;
  for (const dir of [-1,1]) link(add(peek,'button',dir === 1 ? 'Next' : 'Previous'), neighbor(dir,same));
  if (at !== undefined) {
    const value = steps[at].value;
    if (watch) add(peek,'pre',watchText(value));
    const d = add(peek,'details');
    add(d,'summary','Last recorded value');
    add(d,'pre',value);
  }
}

function showValues() {
  const s = steps[index];
  const before = [...$('values').children].map(d => d.open);
  $('values').replaceChildren();
  $('watchError').textContent = '';
  watch = null;
  if ($('watch').value) {
    try { watch = new RegExp($('watch').value); }
    catch (e) { $('watchError').textContent = e.message; }
  }
  const values = [s.old, s.rhs, s.value];
  const lines = values.map(v => v.split('\n'));
  const sets = lines.map(xs => new Set(xs.map(x => x.trim())));
  ['Old value','Equation result','New value'].forEach((label, k) => {
    const d = add($('values'),'details');
    d.open = before[k] ?? (k === 2);
    const header = add(d,'summary',label+'  ');
    if (watch) add(header,'code',watchText(values[k]));
    else if (values[k].length < 65) add(header,'code',values[k]);
    const pre = add(d,'pre');
    lines[k].forEach((line, n) => {
      const changed = !sets[k === 0 ? 1 : k-1].has(line.trim());
      if ((watch && watch.test(line)) || ($('diff').checked && changed)) add(pre,'mark',line);
      else pre.append(line);
      if (n < lines[k].length - 1) pre.append('\n');
    });
  });
  showGraph();
}

function showMessages() {
  const q = query(), all = steps[index].messages;
  const list = all.filter(m => channels.get(m.system).checked && includes(m,q));
  $('messages').replaceChildren();
  $('messages').scrollTop = 0;
  $('count').textContent = `${list.length} / ${all.length}`;
  for (const m of list) {
    const d = add($('messages'),'details');
    const heading = add(d,'summary');
    add(heading,'small',`${m.line}  `);
    add(heading,'strong',`${m.system}  `);
    add(heading,'code',m.text.split('\n')[0]);
    add(d,'pre',m.text);
  }
}

function go(pos, playing = false) {
  if (!playing || pos >= matches.length-1) stop();
  if (pos < 0 || pos >= matches.length) return;
  cursor = pos;
  index = matches[pos];
  pinned = null;
  const s = steps[index];
  $('position').textContent = `Step ${index+1} / ${steps.length}`;
  $('seek').value = pos;
  link($('first'), cursor ? 0 : -1);
  link($('prev'), cursor-1);
  link($('next'), cursor+1);
  link($('last'), cursor < matches.length-1 ? matches.length-1 : -1);
  const same = t => t.node === s.node && t.context === s.context;
  link($('previousVisit'), neighbor(-1,same));
  link($('nextVisit'), neighbor(1,same));
  $('reuse').hidden = !s.reused;
  if (s.reused) {
    const list = visits.get(key(s.node,s.context));
    const prev = list[list.indexOf(index)-1];
    $('reuse').disabled = prev === undefined;
    $('reuse').textContent = prev === undefined ? 'Reused result' : `Reused from step ${prev+1}`;
    $('reuse').onclick = () => { clearFilters(); go(prev); };
  }
  $('title').textContent = `${operation(s)} · node ${s.node}`;
  $('status').textContent = `${s.changed?'Changed':'Unchanged'} · context ${s.context || 'unknown'}`;
  $('label').textContent = s.label;
  $('location').textContent = s.location;
  const stack = [];
  for (let t = s; t; t = steps[byId.get(t.parent)]) stack.push(`${t.node} @ ${t.context || '?'}`);
  $('stack').textContent = stack.reverse().join(' → ');
  $('ctx').textContent = contexts[s.context-1] || 'Context absent from trace';
  historyList();
  showValues();
  showMessages();
}

function stop() {
  clearInterval(timer);
  timer = null;
  $('play').textContent = 'Play';
}

$('play').onclick = () => {
  if (timer) return stop();
  if (cursor === matches.length-1) go(0);
  timer = setInterval(() => go(cursor+1,true), 1100);
  $('play').textContent = 'Pause';
};
$('seek').oninput = () => go(+$('seek').value);
$('clear').onclick = clearFilters;
for (const id of filters) $(id).oninput = filter;
$('watch').oninput = showValues;
$('diff').onchange = showValues;
$('help').onclick = () => $('keys').showModal();
$('zoomIn').onclick = () => scale(zoom*1.4);
$('zoomOut').onclick = () => scale(zoom/1.4);
$('fit').onclick = () => scale(1);
document.addEventListener('keydown', e => {
  if ($('keys').open || e.ctrlKey || e.metaKey || e.altKey || ['INPUT','SELECT'].includes(e.target.tagName)) return;
  if (e.key === '/') { e.preventDefault(); $('search').focus(); return; }
  if (!matches.length) return;
  if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
    const dir = e.key === 'ArrowLeft' ? -1 : 1;
    go(e.shiftKey ? neighbor(dir, s => s.changed) : cursor+dir);
  } else if (e.key === 'ArrowUp') $('previousVisit').click();
  else if (e.key === 'ArrowDown') $('nextVisit').click();
  else if (e.key === 'Home') go(0);
  else if (e.key === 'End') go(matches.length-1);
  else if (e.key === ' ' && !['BUTTON','SUMMARY'].includes(e.target.tagName)) $('play').click();
  else return;
  e.preventDefault();
});
filter();
