import { createPrivateCSS } from "./private-css.js";

const mask = (value) => value.replace(/\S/g, "*");
const words = (value) => value.trim().split(/\s+/u).filter(Boolean);
const tagNames = new Set(words(`a abbr address area article aside audio b base bdi bdo blockquote body br button
  canvas caption cite code col colgroup data datalist dd del details dfn dialog div dl dt em embed fieldset figcaption
  figure footer form h1 h2 h3 h4 h5 h6 head header hgroup hr html i iframe img input ins kbd label legend li link main
  map mark menu meta meter nav noscript object ol optgroup option output p picture pre progress q rp rt ruby s samp
  section select slot small source span strong style sub summary sup table tbody td template textarea tfoot th thead
  time title tr track u ul var video wbr svg circle clipPath clippath defs desc ellipse g image line linearGradient
  lineargradient mask path pattern polygon polyline radialGradient radialgradient rect stop symbol text tspan use`));
const numeric = /^-?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?(?:%|px|em|rem)?$/i;
const numberFields = new Set(words("width height rows cols colspan rowspan cellpadding cellspacing border size start span tabindex x y x1 y1 x2 y2 cx cy rx ry r offset opacity stroke-width rr_width rr_height rr_scrollLeft rr_scrollTop rr_mediaCurrentTime rr_mediaVolume rr_mediaPlaybackRate"));
const boolFields = new Set(words("hidden disabled checked selected multiple readonly required open reversed controls loop muted autoplay playsinline inert rr_mediaLoop rr_mediaMuted"));
const inputTypes = new Set(words("button checkbox color date datetime-local email file hidden image month number password radio range reset search submit tel text time url week"));
const references = new Set(words("for list headers aria-activedescendant aria-controls aria-describedby aria-details aria-errormessage aria-flowto aria-labelledby aria-owns"));
const svgReferences = new Set(words("a image use pattern linearGradient lineargradient radialGradient radialgradient textPath textpath"));
const citationTags = new Set(words("blockquote q del ins"));
const textFields = /^(?:alt|title|placeholder|label|value|abbr|summary|download|aria-(?:label|description|placeholder|roledescription|valuetext|braillelabel|brailleroledescription))$/;
const geometryFields = new Set(words("d points viewBox viewbox transform"));
const geometry = /^(?:[\s,.\d+\-eEAaCcHhLlMmQqSsTtVvZz]|matrix|translate|scale|rotate|skewX|skewY|[()])*$/;
const viewportDirective = /^(?:(?:width|height)=(?:device-width|device-height|[0-9.]+)|(?:initial-scale|maximum-scale|minimum-scale)=[0-9.]+|user-scalable=(?:yes|no|0|1)|viewport-fit=(?:auto|cover|contain))$/;
const placeholderStyle = "x{}";
const textBlocks = new Set(words("p div h1 h2 h3 h4 h5 h6 blockquote figcaption"));

function maskedBlockHeight(element) {
  if (!textBlocks.has(element?.localName) || !element.isConnected || element.childNodes.length !== 1 ||
      element.firstChild.nodeType !== Node.TEXT_NODE || !/\S/.test(element.firstChild.data)) return 0;
  const style = element.ownerDocument.defaultView?.getComputedStyle(element);
  if (style?.display !== "block" || style.writingMode !== "horizontal-tb" ||
      style.overflow !== "visible" || !style.height.endsWith("px")) return 0;
  const height = Math.round(parseFloat(style.height));
  return height > 0 && Number.isFinite(height) ? height : 0;
}

function privateURL(value) {
  const raw = value.trim();
  if (!raw) return "";
  try {
    const url = new URL(raw, document.baseURI);
    if (!url.host || url.protocol !== location.protocol || url.host !== location.host ||
        /^(?:javascript|data|blob|file):$/.test(url.protocol)) return "";
    const path = url.pathname.split("/").map((segment) => {
      try { return "*".repeat(decodeURIComponent(segment).length); }
      catch { return "*".repeat(segment.length); }
    }).join("/");
    return `${url.protocol}//${url.host}${path}`;
  } catch { return ""; }
}

export function privateEvents(mirror, assetURL, emit) {
  const css = createPrivateCSS(assetURL);
  const heights = new WeakMap();
  const observer = emit && new ResizeObserver((entries) => {
    const attributes = [];
    for (const { target } of entries) {
      const id = mirror.getId(target);
      if (!target.isConnected || mirror.getNode(id) !== target) {
        observer.unobserve(target);
      } else if (heights.has(target) && heights.get(target) !== maskedBlockHeight(target)) {
        attributes.push({ id, attributes: {} });
      }
    }
    if (attributes.length) emit({
      type: 3, timestamp: Date.now(),
      data: { source: 0, adds: [], removes: [], texts: [], attributes },
    });
  });
  const names = (value) => words(value).map((name) => css.token(name)).filter(Boolean).join(" ");
  const sheet = (value) => css.sheet(value) || placeholderStyle;

  function fitBlock(element, attrs, initial) {
    if (!observer) return false;
    const height = maskedBlockHeight(element);
    const previous = heights.get(element);
    if (!height && !previous) return false;
    if (!initial && height === previous && !Object.hasOwn(attrs, "style")) return false;
    const style = initial ? attrs.style : css.declarations(element.getAttribute("style") || "");
    if (height) {
      heights.set(element, height);
      observer.observe(element);
      attrs.style = `${style || ""}height:${height}px;overflow:clip;`;
    } else {
      heights.delete(element);
      observer.unobserve(element);
      attrs.style = style || null;
    }
    return true;
  }

  function styles(diff) {
    const clean = {};
    for (const [name, entry] of Object.entries(diff)) {
      const prop = css.property(name);
      if (!prop) continue;
      const value = Array.isArray(entry) ? entry[0] : entry;
      const safe = typeof value === "string" && css.declaration(name, value);
      clean[prop] = !safe ? false : Array.isArray(entry) && entry[1] === "important" ? [safe, "important"] : safe;
    }
    return clean;
  }

  function attributes(raw, tag, svg) {
    const clean = {};
    for (const [name, value] of Object.entries(raw || {})) {
      if (name.startsWith("data-")) {
        const key = css.dataName(name);
        if (key) clean[key] = value === "" ? "" : typeof value === "string" && css.dataValue(value) || null;
        continue;
      }
      if (name === "style" && value && typeof value === "object") { clean.style = styles(value); continue; }
      const navigation = name === "href" && (tag === "a" || tag === "area") ||
        name === "action" && tag === "form" || name === "formaction" && (tag === "button" || tag === "input") ||
        name === "cite" && citationTags.has(tag);
      const svgReference = svg && (name === "href" || name === "xlink:href") && svgReferences.has(tag);
      const image = name === "src" && tag === "img" || svgReference && tag === "image";
      const slot = name === "slot" || (name === "name" && tag === "slot");
      if (value === null) {
        if (name === "id" || name === "class" || name === "style" || name === "_cssText" || numberFields.has(name) ||
            boolFields.has(name) || references.has(name) || textFields.test(name) || navigation || svgReference || image ||
            name === "dir" || name === "type" || slot || name === "part")
          clean[name] = null;
        continue;
      }
      if (typeof value !== "string" && typeof value !== "boolean" && typeof value !== "number") continue;
      const str = String(value);
      if (name === "id" || slot) clean[name] = css.token(str);
      else if (name === "class" || name === "part" || references.has(name)) clean[name] = names(str);
      else if (name === "style") clean.style = css.declarations(str);
      else if (name === "_cssText") clean._cssText = sheet(str);
      else if (textFields.test(name)) clean[name] = mask(str);
      else if (image) {
        const alias = assetURL(str, "image");
        if (alias) clean[name] = alias;
      } else if (svgReference && str.startsWith("#")) clean[name] = "#" + css.token(str.slice(1));
      else if (navigation) clean[name] = privateURL(str);
      else if (boolFields.has(name)) clean[name] = typeof value === "boolean" ? value : "";
      else if (numberFields.has(name) && numeric.test(str)) clean[name] = value;
      else if (name === "dir" && /^(?:ltr|rtl|auto)$/.test(str)) clean.dir = str;
      else if (tag === "input" && name === "type" && inputTypes.has(str)) clean.type = str;
      else if (name === "name" && tag === "meta" && str === "viewport") clean.name = str;
      else if (name === "content" && tag === "meta" && raw.name === "viewport")
        clean.content = str.toLowerCase().split(",").map((s) => s.replace(/\s+/g, "")).filter((s) => viewportDirective.test(s)).join(",");
      else if (svg && geometryFields.has(name) && geometry.test(str)) clean[name] = str;
      else if (svg && /^(?:fill|stroke|stroke-linecap|stroke-linejoin|clip-path|mask|stop-color)$/.test(name)) {
        const safe = css.declaration(name, str);
        if (safe) clean[name] = safe;
      }
    }
    return clean;
  }

  function node(item, parentTag) {
    if (item.type === 1) { item.name = "html"; item.publicId = ""; item.systemId = ""; }
    if (item.type === 2) {
      if (!tagNames.has(item.tagName)) item.tagName = item.isSVG ? "g" : css.customTag(item.tagName) || "div";
      item.attributes = attributes(item.attributes, item.tagName, item.isSVG);
    } else if (typeof item.textContent === "string") {
      item.textContent = parentTag === "style" || item.isStyle ? sheet(item.textContent) : mask(item.textContent);
    }
    for (const child of item.childNodes || []) node(child, item.tagName);
  }

  function mark(item) {
    if (item.type === 2) {
      const element = mirror.getNode(item.id);
      css.mark(element, item.attributes);
      fitBlock(element, item.attributes, true);
    }
    for (const child of item.childNodes || []) mark(child);
  }

  const sanitizeRules = (rules) => { for (const entry of rules || []) entry.rule = sheet(entry.rule); };
  function sanitize(event) {
    const data = event.data;
    if (event.type === 4) { data.href = privateURL(data.href || ""); return true; }
    if (event.type === 2) { observer?.disconnect(); node(data.node); mark(data.node); return true; }
    if (event.type === 5) {
      if (data.tag === "otel.safe-area") return true;
      if (data.tag !== "otel.animate") return false;
      for (const animation of data.payload.a || []) {
        for (const frame of animation.kf || []) {
          for (const [key, val] of Object.entries(frame)) {
            if (typeof val === "number") {
              if (key !== "offset" && !css.property(key.replace(/[A-Z]/g, (s) => "-" + s.toLowerCase()))) delete frame[key];
              continue;
            }
            const prop = key.replace(/[A-Z]/g, (s) => "-" + s.toLowerCase());
            const safe = typeof val === "string" && css.declaration(prop, val);
            if (safe) frame[key] = safe; else delete frame[key];
          }
        }
        if (animation.t) for (const key of Object.keys(animation.t)) if (typeof animation.t[key] !== "number") delete animation.t[key];
      }
      return true;
    }
    if (event.type !== 3) return event.type === 0 || event.type === 1;
    switch (data.source) {
    case 0: {
      const changedBlocks = new Set();
      for (const change of data.adds || []) changedBlocks.add(change.parentId);
      for (const change of data.removes || []) changedBlocks.add(change.parentId);
      for (const add of data.adds || []) node(add.node, mirror.getNode(add.parentId)?.localName);
      for (const add of data.adds || []) mark(add.node);
      for (const entry of data.attributes || []) {
        const el = mirror.getNode(entry.id);
        const changed = entry.attributes;
        entry.attributes = attributes(entry.attributes, el?.localName, el?.namespaceURI === "http://www.w3.org/2000/svg");
        css.mark(el, entry.attributes, changed);
        fitBlock(el, entry.attributes, false);
        changedBlocks.delete(entry.id);
      }
      for (const text of data.texts || []) if (typeof text.value === "string") {
        const parent = mirror.getNode(text.id)?.parentElement;
        text.value = parent?.localName === "style" ? sheet(text.value) : mask(text.value);
        if (parent) changedBlocks.add(mirror.getId(parent));
      }
      for (const id of changedBlocks) {
        const attrs = {};
        if (fitBlock(mirror.getNode(id), attrs, false)) (data.attributes ??= []).push({ id, attributes: attrs });
      }
      return true;
    }
    case 5:
      if (typeof data.text === "string") data.text = mask(data.text);
      return true;
    case 8:
      sanitizeRules(data.adds);
      for (const key of ["replace", "replaceSync"]) if (typeof data[key] === "string") data[key] = sheet(data[key]);
      return true;
    case 13:
      if (data.set) {
        const prop = css.property(data.set.property);
        if (!prop) return false;
        const value = css.declaration(data.set.property, data.set.value);
        if (!value) { data.remove = { property: prop }; delete data.set; }
        else data.set = { property: prop, value, priority: data.set.priority === "important" ? "important" : "" };
      } else if (data.remove) {
        const prop = css.property(data.remove.property);
        if (!prop) return false;
        data.remove = { property: prop };
      }
      return true;
    case 15:
      for (const style of data.styles || []) sanitizeRules(style.rules);
      return true;
    default:
      return [1, 2, 3, 4, 6, 7, 12, 14].includes(data.source);
    }
  }
  sanitize.disconnect = () => observer?.disconnect();
  return sanitize;
}
