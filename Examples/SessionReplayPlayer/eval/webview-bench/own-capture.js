// Minimal DOM capture for session replay of web views. Skips iframe contents, closed shadow roots,
// canvas pixels, comments, scripts and edits to constructed stylesheets (replace, replaceSync).
window.ownCapture = function ownCapture(emit, { throttleMs = 100 } = {}) {
  const ids = new WeakMap();
  let nextId = 1;
  const idOf = (node) => ids.get(node);
  const OBSERVE = { childList: true, attributes: true, characterData: true, subtree: true };
  let observer = null;
  const unobserved = [];
  const event = (type, data) => emit({ type, ts: Date.now(), data });
  const SKIP = new Set(['SCRIPT', 'NOSCRIPT', 'TEMPLATE']);
  const URL_ATTRS = { IMG: ['src', 'srcset'], SOURCE: ['src', 'srcset'], LINK: ['href'], VIDEO: ['poster'], IMAGE: ['href'] };

  const absolute = (url, base = document.baseURI) => {
    try { return new URL(url, base).href; } catch { return url; }
  };
  const absoluteSrcset = (srcset) => srcset.split(',').map((part) => {
    const [url, ...descriptor] = part.trim().split(/\s+/);
    return [absolute(url), ...descriptor].join(' ');
  }).join(', ');
  const absoluteCss = (css, base) => css.replace(/url\(\s*(['"]?)([^'")]+)\1\s*\)/g,
    (match, quote, url) => (/^(data:|#)/.test(url) ? match : `url("${absolute(url, base)}")`));
  const sheetCss = (sheet) => {
    try {
      return absoluteCss(Array.from(sheet.cssRules, (rule) => rule.cssText).join('\n'), sheet.href || document.baseURI);
    } catch {
      return null;
    }
  };
  const attrValue = (el, name, value) => {
    if (value == null) return null;
    const urlAttrs = URL_ATTRS[el.tagName.toUpperCase()];
    if (urlAttrs && urlAttrs.includes(name)) return name === 'srcset' ? absoluteSrcset(value) : absolute(value);
    if (name === 'style') return absoluteCss(value, document.baseURI);
    return value;
  };
  const styleCss = (el) => {
    if (el.tagName === 'STYLE') return (el.sheet && sheetCss(el.sheet)) ?? el.textContent;
    if (el.tagName === 'LINK' && el.sheet && /stylesheet/i.test(el.rel)) return sheetCss(el.sheet);
    return null;
  };

  let readScroll = false;
  const serialize = (node) => {
    if (node.nodeType === Node.TEXT_NODE) {
      ids.set(node, ids.get(node) || nextId++);
      return { i: idOf(node), x: node.data };
    }
    if (node.nodeType !== Node.ELEMENT_NODE || SKIP.has(node.tagName)) return null;
    ids.set(node, ids.get(node) || nextId++);
    const out = { i: idOf(node), n: node.localName, a: {} };
    if (node.namespaceURI !== 'http://www.w3.org/1999/xhtml') out.ns = node.namespaceURI;
    for (const { name, value } of node.attributes) out.a[name] = attrValue(node, name, value);
    const css = styleCss(node);
    if (css != null) out.css = css;
    if ('value' in node && /^(INPUT|TEXTAREA|SELECT)$/.test(node.tagName)) {
      out.v = node.value;
      if (node.checked) out.ck = true;
    }
    if (readScroll && (node.scrollTop || node.scrollLeft)) out.s = [node.scrollLeft, node.scrollTop];
    if (node.tagName !== 'STYLE' && node.tagName !== 'IFRAME') {
      out.c = [];
      for (let child = node.firstChild; child; child = child.nextSibling) {
        const serialized = serialize(child);
        if (serialized) out.c.push(serialized);
      }
    }
    if (node.shadowRoot) out.sh = serializeShadow(node.shadowRoot);
    return out;
  };

  const adoptedCounts = new WeakMap();
  const sheetIds = new WeakMap();
  let nextSheetId = 1;
  const adoptedCss = (root) => {
    adoptedCounts.set(root, root.adoptedStyleSheets?.length || 0);
    return Array.from(root.adoptedStyleSheets || [], (sheet) => {
      if (sheetIds.has(sheet)) return sheetIds.get(sheet);
      sheetIds.set(sheet, nextSheetId);
      return [nextSheetId++, sheetCss(sheet) ?? ''];
    });
  };
  const serializeShadow = (root) => {
    if (!idOf(root)) {
      ids.set(root, nextId++);
      if (observer) observeRoot(root);
      else unobserved.push(root);
    }
    const c = [];
    for (let child = root.firstChild; child; child = child.nextSibling) {
      const serialized = serialize(child);
      if (serialized) c.push(serialized);
    }
    return { i: idOf(root), ad: adoptedCss(root), c };
  };

  const fullSnapshot = () => {
    readScroll = true;
    const node = serialize(document.documentElement);
    readScroll = false;
    event('full', {
      href: location.href,
      doctype: document.doctype && [document.doctype.name, document.doctype.publicId, document.doctype.systemId],
      vp: [innerWidth, innerHeight],
      scroll: [scrollX, scrollY],
      adopted: adoptedCss(document),
      node,
    });
  };

  const isSerialized = (node) => node.nodeType === Node.TEXT_NODE
    || (node.nodeType === Node.ELEMENT_NODE && !SKIP.has(node.tagName));
  const onMutations = (records) => {
    const removes = [];
    const added = new Set();
    const attrs = new Map();
    const texts = new Map();
    const styles = new Set();
    const sheetHolders = new Set([document]);
    for (const record of records) {
      const target = record.target;
      if (target instanceof ShadowRoot) sheetHolders.add(target);
      else if (target.shadowRoot) sheetHolders.add(target.shadowRoot);
      if (record.type === 'childList') {
        if (target.nodeName === 'STYLE') { styles.add(target); continue; }
        for (const node of record.removedNodes) if (idOf(node)) removes.push(idOf(node));
        for (const node of record.addedNodes) if (isSerialized(node)) added.add(node);
      } else if (record.type === 'attributes') {
        if (!idOf(target)) continue;
        attrs.set(`${idOf(target)} ${record.attributeName}`, [target, record.attributeName]);
      } else if (record.type === 'characterData') {
        if (target.parentNode?.nodeName === 'STYLE') styles.add(target.parentNode);
        else if (idOf(target)) texts.set(target, target.data);
      }
    }
    const roots = [...added].filter((node) => {
      if (!node.isConnected || !node.parentNode) return false;
      for (let p = node.parentNode; p; p = p.parentNode) if (added.has(p)) return false;
      return true;
    });
    roots.sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING ? 1 : -1));
    const adds = roots.map((node) => {
      let next = node.nextSibling;
      while (next && !(idOf(next) && isSerialized(next))) next = next.nextSibling;
      return { p: idOf(node.parentNode), b: next ? idOf(next) : null, n: serialize(node) };
    }).filter((add) => add.p);
    const inAdded = (node) => {
      for (let p = node; p; p = p.parentNode) if (added.has(p)) return true;
      return false;
    };
    const attributes = [];
    for (const [target, name] of attrs.values()) {
      if (inAdded(target)) continue;
      attributes.push([idOf(target), name, attrValue(target, name, target.getAttribute(name))]);
    }
    const textChanges = [...texts].filter(([node]) => !inAdded(node)).map(([node, data]) => [idOf(node), data]);
    const css = [...styles].filter((el) => idOf(el)).map((el) => [idOf(el), styleCss(el)]);
    const adopted = [...sheetHolders].filter((root) => (root === document || idOf(root))
      && (root.adoptedStyleSheets?.length || 0) !== (adoptedCounts.get(root) || 0)).map((root) => {
      adoptedCounts.set(root, root.adoptedStyleSheets.length);
      return [root === document ? 0 : idOf(root), adoptedCss(root)];
    });
    if (removes.length || adds.length || attributes.length || textChanges.length || css.length || adopted.length) {
      event('mut', { r: removes, a: adds, at: attributes, t: textChanges, css, ad: adopted });
    }
  };

  for (const method of ['insertRule', 'deleteRule']) {
    const native = CSSStyleSheet.prototype[method];
    CSSStyleSheet.prototype[method] = function (...args) {
      const result = native.apply(this, args);
      const id = this.ownerNode && idOf(this.ownerNode);
      if (id) event('rule', method === 'insertRule' ? [id, args[1] ?? 0, args[0]] : [id, args[0]]);
      return result;
    };
  }

  const nativeAttachShadow = Element.prototype.attachShadow;
  Element.prototype.attachShadow = function (...args) {
    const root = nativeAttachShadow.apply(this, args);
    if (idOf(this) && args[0]?.mode === 'open') event('shadow', [idOf(this), serializeShadow(root)]);
    return root;
  };
  for (const proto of [Document.prototype, ShadowRoot.prototype]) {
    const descriptor = Object.getOwnPropertyDescriptor(proto, 'adoptedStyleSheets');
    if (!descriptor?.set) continue;
    Object.defineProperty(proto, 'adoptedStyleSheets', {
      ...descriptor,
      set(sheets) {
        descriptor.set.call(this, sheets);
        const id = this === document ? (observer ? 0 : null) : idOf(this);
        if (id != null) event('adopted', [id, adoptedCss(this)]);
      },
    });
  }

  const throttled = new Map();
  const throttle = (key, fn) => {
    if (throttled.has(key)) { throttled.get(key).fn = fn; return; }
    fn();
    const entry = { fn: null };
    throttled.set(key, entry);
    setTimeout(() => {
      throttled.delete(key);
      if (entry.fn) entry.fn();
    }, throttleMs);
  };
  const onScroll = (e) => {
    const target = e.target === document ? document.scrollingElement : e.target;
    const id = e.target === document ? 0 : idOf(target);
    if (id == null) return;
    throttle(`s${id}`, () => {
      if (id === 0) event('scroll', [0, scrollX, scrollY]);
      else event('scroll', [id, target.scrollLeft, target.scrollTop]);
    });
  };
  const onInput = (e) => {
    const target = e.target;
    if (!idOf(target) || !('value' in target)) return;
    throttle(`i${idOf(target)}`, () => event('input', [idOf(target), target.value, Boolean(target.checked)]));
  };
  const onResize = () => throttle('vp', () => event('vp', [innerWidth, innerHeight]));

  function observeRoot(root) {
    observer.observe(root, OBSERVE);
    root.addEventListener('scroll', onScroll, { capture: true, passive: true });
  }

  const start = () => {
    fullSnapshot();
    observer = new MutationObserver(onMutations);
    observer.observe(document, OBSERVE);
    unobserved.splice(0).forEach(observeRoot);
    document.addEventListener('scroll', onScroll, { capture: true, passive: true });
    document.addEventListener('input', onInput, { capture: true, passive: true });
    document.addEventListener('change', onInput, { capture: true, passive: true });
    window.addEventListener('resize', onResize, { passive: true });
  };
  if (document.readyState === 'complete') start();
  else window.addEventListener('load', start, { once: true });
};
