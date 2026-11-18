// The materializer's oracle (Tests/QuickJS/MaterializerTests.cpp, Tests/JSC/JSCMaterializerTests.cpp): a script that
// describes the global, every interface object and prototype (own keys in order, each property's kind, attributes and
// value, functions by name and length, [[Prototype]]s), and instances of the exotic, unforgeable and iterable
// interfaces, one line each. Two runtimes that make the same objects describe them alike.
#pragma once

namespace wr_test {

inline const char* const kDescribeInterfaces = R"JS((() => {
  const lines = [];
  const names = new Map();
  const g = globalThis;
  const interfaces = [];
  for (const k of Object.getOwnPropertyNames(g).sort()) {
    // A lazy global is made on its first read (on JSC it is an accessor until then).
    try { g[k]; } catch (e) {}
    const d = Object.getOwnPropertyDescriptor(g, k);
    if (d && typeof d.value === 'function' && d.value.prototype && Object.getOwnPropertySymbols(d.value.prototype).includes(Symbol.toStringTag)) {
      names.set(d.value, k);
      names.set(d.value.prototype, k + '.prototype');
      interfaces.push(k);
    }
  }
  names.set(Object.prototype, 'Object.prototype');
  names.set(Function.prototype, 'Function.prototype');
  names.set(Object.getPrototypeOf(Object.getPrototypeOf([][Symbol.iterator]())), '%IteratorPrototype%');
  names.set([].values, '%Array.prototype.values%');
  names.set([].keys, '%Array.prototype.keys%');
  names.set([].entries, '%Array.prototype.entries%');
  names.set([].forEach, '%Array.prototype.forEach%');
  const nameOf = v => v === null ? 'null' : names.has(v) ? names.get(v)
    : typeof v === 'function' ? 'fn ' + v.name + '/' + v.length
    : typeof v === 'object' ? 'object' : typeof v === 'symbol' ? String(v) : typeof v + ':' + String(v);
  const describe = (path, o) => {
    lines.push(path + ' [[Prototype]] ' + nameOf(Object.getPrototypeOf(o)));
    for (const k of Reflect.ownKeys(o)) {
      const d = Object.getOwnPropertyDescriptor(o, k);
      const key = typeof k === 'symbol' ? '[' + k.description + ']' : k;
      lines.push(path + '.' + key + ' ' + ('value' in d ? 'value ' + nameOf(d.value) + ' w' + +d.writable : 'get ' + nameOf(d.get) + ' set ' + nameOf(d.set))
                 + ' e' + +d.enumerable + ' c' + +d.configurable);
      if (typeof k === 'symbol' && k === Symbol.unscopables) describe(path + '[unscopables]', d.value);
    }
  };
  describe('globalThis', g);
  for (const k of interfaces) {
    describe(k, g[k]);
    describe(k + '.prototype', g[k].prototype);
  }
  const div = document.createElement('div');
  div.dataset.fooBar = 'x';
  div.className = 'a b';
  div.append('t', document.createElement('i'));
  describe('document', document);
  describe('div', div);
  describe('div.dataset', div.dataset);
  describe('div.childNodes', div.childNodes);
  describe('div.children', div.children);
  describe('div.classList', div.classList);
  describe('div.attributes', div.attributes);
  describe('div.style', div.style);
  const params = new URLSearchParams('a=1&b=2');
  describe('params', params);
  describe('params iterator prototype', Object.getPrototypeOf(params.entries()));
  lines.push('params entries ' + JSON.stringify([...params]));
  lines.push('childNodes values ' + [...div.childNodes].map(n => n.nodeName).join());
  return lines.join('\n');
})())JS";

} // namespace wr_test
