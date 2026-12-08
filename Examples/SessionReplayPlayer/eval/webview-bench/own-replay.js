// Rebuilds own-capture.js events into a sandboxed iframe (no scripts) and applies them up to a time.
window.OwnReplay = class OwnReplay {
  constructor(container, events, { width, height }) {
    this.events = events;
    this.start = events.length ? events[0].ts : 0;
    this.cursor = 0;
    this.nodes = new Map();
    this.sheetsById = new Map();
    this.scrolls = new Map();
    this.iframe = document.createElement('iframe');
    this.iframe.setAttribute('sandbox', 'allow-same-origin');
    Object.assign(this.iframe.style, { width: `${width}px`, height: `${height}px`, border: '0', display: 'block' });
    container.appendChild(this.iframe);
  }

  seek(offsetMs) {
    const until = this.start + offsetMs;
    if (this.cursor > 0 && this.events[this.cursor - 1].ts > until) {
      this.cursor = 0;
    }
    while (this.cursor < this.events.length && this.events[this.cursor].ts <= until) {
      this.apply(this.events[this.cursor++]);
    }
    this.applyScrolls();
  }

  apply({ type, data }) {
    if (type === 'full') return this.rebuild(data);
    if (!this.doc) return;
    if (type === 'mut') return this.mutate(data);
    if (type === 'scroll') return this.scrolls.set(data[0], [data[1], data[2]]);
    if (type === 'input') return this.setInput(this.nodes.get(data[0]), data[1], data[2]);
    if (type === 'shadow') {
      const host = this.nodes.get(data[0]);
      if (host) this.fillShadow(host, data[1]);
      return;
    }
    if (type === 'adopted') {
      const target = data[0] === 0 ? this.doc : this.nodes.get(data[0]);
      if (target) target.adoptedStyleSheets = this.sheets(data[1]);
      return;
    }
    if (type === 'rule') {
      const sheet = this.nodes.get(data[0])?.sheet;
      try {
        if (data.length === 3) sheet?.insertRule(data[2], data[1]);
        else sheet?.deleteRule(data[1]);
      } catch {}
    }
  }

  rebuild({ node, scroll, adopted, doctype }) {
    this.nodes.clear();
    this.sheetsById.clear();
    this.scrolls.clear();
    const doc = this.iframe.contentDocument;
    doc.open();
    const [name, publicId, systemId] = doctype || [];
    const declaration = !name ? '' : `<!DOCTYPE ${name}${publicId ? ` PUBLIC "${publicId}"` : ''}${systemId ? `${publicId ? '' : ' SYSTEM'} "${systemId}"` : ''}>`;
    doc.write(`${declaration}<html></html>`);
    doc.close();
    this.doc = doc;
    doc.replaceChild(this.build(node), doc.documentElement);
    doc.adoptedStyleSheets = this.sheets(adopted);
    this.scrolls.set(0, scroll);
  }

  sheets(refs) {
    const Sheet = this.iframe.contentWindow.CSSStyleSheet;
    return refs.map((ref) => {
      if (typeof ref === 'number') return this.sheetsById.get(ref);
      const sheet = new Sheet();
      sheet.replaceSync(ref[1]);
      this.sheetsById.set(ref[0], sheet);
      return sheet;
    }).filter(Boolean);
  }

  fillShadow(host, { i, ad, c }) {
    let root = host.shadowRoot;
    if (!root) {
      try { root = host.attachShadow({ mode: 'open' }); } catch { return; }
    }
    root.replaceChildren(...c.map((child) => this.build(child)));
    root.adoptedStyleSheets = this.sheets(ad);
    this.nodes.set(i, root);
  }

  build(n) {
    const doc = this.doc;
    if ('x' in n) {
      const text = doc.createTextNode(n.x);
      this.nodes.set(n.i, text);
      return text;
    }
    const inlined = n.n === 'link' && n.css != null;
    const el = n.ns ? doc.createElementNS(n.ns, n.n) : doc.createElement(inlined ? 'style' : n.n);
    for (const [name, value] of Object.entries(n.a)) {
      if (inlined && (name === 'href' || name === 'rel')) continue;
      this.setAttribute(el, name, value);
    }
    if (n.css != null) el.textContent = n.css;
    for (const child of n.c || []) el.appendChild(this.build(child));
    if (n.sh) this.fillShadow(el, n.sh);
    if ('v' in n) this.setInput(el, n.v, n.ck);
    if (n.s) this.scrolls.set(n.i, n.s);
    this.nodes.set(n.i, el);
    return el;
  }

  setAttribute(el, name, value) {
    if (/^on/i.test(name) || (el.localName === 'iframe' && (name === 'src' || name === 'srcdoc'))) return;
    try {
      if (value == null) el.removeAttribute(name);
      else el.setAttribute(name, value);
    } catch {}
  }

  setInput(el, value, checked) {
    if (!el || !('value' in el)) return;
    el.value = value;
    if ('checked' in el) el.checked = Boolean(checked);
  }

  mutate({ r, a, at, t, css, ad = [] }) {
    for (const id of r) this.nodes.get(id)?.remove();
    for (const { p, b, n } of a) {
      const parent = this.nodes.get(p);
      if (!parent) continue;
      let before = b == null ? null : this.nodes.get(b);
      if (before && before.parentNode !== parent) before = null;
      parent.insertBefore(this.build(n), before || null);
    }
    for (const [id, name, value] of at) {
      const el = this.nodes.get(id);
      if (el) this.setAttribute(el, name, value);
    }
    for (const [id, value] of t) {
      const node = this.nodes.get(id);
      if (node) node.data = value;
    }
    for (const [id, value] of css) {
      const el = this.nodes.get(id);
      if (el && value != null) el.textContent = value;
    }
    for (const [id, cssList] of ad) {
      const target = id === 0 ? this.doc : this.nodes.get(id);
      if (target) target.adoptedStyleSheets = this.sheets(cssList);
    }
  }

  applyScrolls() {
    for (const [id, [x, y]] of this.scrolls) {
      if (id === 0) this.iframe.contentWindow.scrollTo(x, y);
      else {
        const el = this.nodes.get(id);
        if (el) { el.scrollLeft = x; el.scrollTop = y; }
      }
    }
  }
};
