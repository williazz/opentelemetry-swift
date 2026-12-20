import fs from "node:fs";
import { chromium } from "@playwright/test";
import * as css from "css-tree";

const jobs = JSON.parse(fs.readFileSync(0, "utf8"));
const property = /^-?[a-zA-Z][a-zA-Z0-9-]{0,127}$/;
const names = new Set();
const tags = new Set(`a abbr address area article aside audio b base bdi bdo blockquote body br button canvas caption cite
  code col colgroup data datalist dd del details dfn dialog div dl dt em embed fieldset figcaption figure footer form
  h1 h2 h3 h4 h5 h6 head header hgroup hr html i iframe img input ins kbd label legend li link main map mark menu
  meta meter nav noscript object ol optgroup option output p picture pre progress q rp rt ruby s samp section select
  slot small source span strong style sub summary sup table tbody td template textarea tfoot th thead time title tr
  track u ul var video wbr svg circle clipPath defs desc ellipse g image line linearGradient mask path pattern polygon
  polyline radialGradient rect stop symbol text tspan use`.split(/\s+/));
const pseudos = new Set(`root scope empty first-child last-child only-child first-of-type last-of-type only-of-type
  focus focus-visible focus-within hover active disabled enabled checked indeterminate required optional read-only
  read-write placeholder-shown valid invalid link any-link before after first-letter first-line selection marker
  placeholder not is where has nth-child nth-last-child nth-of-type nth-last-of-type`.split(/\s+/));
const attributes = new Set("id class disabled checked selected required hidden readonly multiple open".split(" "));
const images = new Set(["background-image", "mask-image", "-webkit-mask-image", "list-style-image", "border-image-source", "background"]);
const listStyles = new Set("disc circle square decimal decimal-leading-zero lower-alpha upper-alpha lower-roman upper-roman".split(" "));
const mediaValues = new Map([
  ["hover", ["hover", "none"]],
  ["orientation", ["landscape", "portrait"]],
  ["prefers-color-scheme", ["dark", "light"]],
  ["prefers-reduced-motion", ["reduce", "no-preference"]],
]);
const platformFonts = new Set([
  "Arial", "Helvetica", "Helvetica Neue", "Times", "Times New Roman", "Georgia", "Verdana", "Tahoma",
  "Trebuchet MS", "Courier", "Courier New", "Monaco", "Menlo", "Consolas", "SFMono-Regular", "SF Mono",
  "Roboto", "Segoe UI", "Lucida Grande", "Lucida Console", "Apple Color Emoji", "Segoe UI Emoji",
  "Segoe UI Symbol", "Noto Color Emoji", "Liberation Mono", "Liberation Sans", "Linux Libertine",
  "Source Serif 4", "Source Serif Pro", "Inter", "Inter Variable", "Roboto Mono", "Fira Sans", "Fira Code",
].map(name => name.toLowerCase()));

function generatedName(name) {
  const match = /^p([0-9a-z]{1,7})-([0-9a-z]{1,7})-([0-9a-z]{1,3})$/.exec(name);
  return match && match.slice(1).every((part, i) =>
    (part === "0" || !part.startsWith("0")) && parseInt(part, 36) < [2 ** 32, 2 ** 32, 8192][i]);
}

function parse([mode, text, prop]) {
  if (prop && property.test(prop)) names.add(prop);
  if (mode === "property" || mode === "priority" || text.length > 524288 || /[\r\f\0]/.test(text)) return;
  const source = mode === "value" ? `${prop}:${text}` : text;
  const stack = [];
  let invalid = false;
  css.tokenize(source, (type, start, end) => {
    const name = css.tokenNames[type];
    if (name === "function-token") stack.push(")");
    if (name === "bad-string-token" || name === "bad-url-token") invalid = true;
    if (name === "comment-token" && !source.slice(start, end).endsWith("*/")) invalid = true;
    if (end !== start + 1) return;
    const char = source[start];
    if ("([{".includes(char)) stack.push(")]}"["([{".indexOf(char)]);
    if (")]}".includes(char) && stack.pop() !== char) invalid = true;
  });
  if (invalid || stack.length) return;
  try {
    const ast = css.parse(source, {
      context: mode === "value" ? "declaration" : mode, positions: true,
      onParseError(_error, fallback) { if (fallback !== null) invalid = true; },
    });
    if (invalid || (mode === "value" && (ast.property !== prop || ast.important))) return;
    css.walk(ast, { visit: "Declaration", enter(d) {
      if (property.test(d.property)) names.add(d.property);
      if (d.property === "transition" || d.property === "transition-property") {
        d.value.children?.forEach(n => { if (n.type === "Identifier" && property.test(n.name)) names.add(n.name); });
      }
    } });
    return ast;
  } catch {
    return;
  }
}

const trees = jobs.map(parse);
const browser = await chromium.launch({ timeout: 30000 });
let known, font;
try {
  const page = await browser.newPage({ offline: true, serviceWorkers: "block" });
  const result = await page.evaluate(properties => {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync("@font-face{font-family:Fixture;src:local(Fixture);font-weight:400;font-style:normal;font-stretch:normal;font-display:auto}");
    const descriptors = sheet.cssRules[0].style;
    return [properties.filter(name => {
      if (!CSS.supports(name, "initial")) return false;
      const style = document.createElement("div").style;
      style.setProperty(name, "initial");
      return style.length > 0;
    }), properties.filter(name => descriptors.getPropertyValue(name) !== "")];
  }, [...names]);
  [known, font] = result.map(list => new Set(list));
} finally {
  await browser.close();
}

function intervals([mode, text, prop, assets], index) {
  if (mode === "property" || mode === "priority") return known.has(prop) ? [[0, text.length, "CSS syntax"]] : [];
  const ast = trees[index];
  if (!ast) return [];
  const offset = mode === "value" ? prop.length + 1 : 0;
  const spans = [];
  const aliases = new Map(assets);
  function token(node, value, delta = 0, kind = "CSS syntax") {
    const start = node.loc.start.offset + delta - offset;
    if (start >= 0 && text.startsWith(value, start)) spans.push([start, start + value.length, kind]);
  }
  function familyNames(value) {
    let entry = [];
    function finish() {
      if (!entry.length) return;
      const first = entry[0];
      const raw = text.slice(first.loc.start.offset - offset, entry.at(-1).loc.end.offset - offset);
      if (entry.length === 1 && first.type === "String") {
        if (platformFonts.has(first.value.toLowerCase())) token(first, first.value, 1);
      } else if (entry.every(n => n.type === "Identifier") && platformFonts.has(raw.toLowerCase())) {
        token(first, raw);
      }
      entry = [];
    }
    value.children.forEach(n => {
      if (n.type === "Operator" && n.value === ",") finish();
      else entry.push(n);
    });
    finish();
  }
  function generatedColor(d) {
    if (d.value.type !== "Raw" || !d.property.startsWith("--") || !generatedName(d.property.slice(2))) return;
    const raw = d.value.value;
    const value = raw.trim();
    if (!value.startsWith("color-mix(") || /[\\'"]|\/\*/.test(value)) return;
    const resolved = value.replace(/var\(--([a-z0-9-]+)\)/g, (ref, name) => generatedName(name) ? "black" : ref);
    if (css.lexer.matchProperty("color", resolved).matched) token(d.value, "color-mix", raw.indexOf(value));
  }
  function declaration(d, descriptor) {
    if (!descriptor && d.property.startsWith("--")) return generatedColor(d);
    if (!(descriptor ? font : known).has(d.property)) return;
    token(d, d.property);
    if (d.important === true && text.slice(d.loc.end.offset - offset - 9, d.loc.end.offset - offset) === "important") {
      token(d, "important", d.loc.end.offset - d.loc.start.offset - 9);
    }
    const match = descriptor ? css.lexer.matchAtruleDescriptor("font-face", d.property, d.value) : css.lexer.matchDeclaration(d);
    if (match.matched && d.property === "font-family" && !descriptor) familyNames(d.value);
    if (match.matched && descriptor && d.property === "src") {
      d.value.children.forEach(n => {
        if (n.type === "Function" && ["format", "local"].includes(n.name)) token(n, n.name);
      });
    }
    css.walk(d.value, n => {
      if (n.type === "Url" && aliases.has(n.value)) {
        const prefix = descriptor && d.property === "src" ? "font/" : images.has(d.property) ? "image/" : null;
        const raw = text.slice(n.loc.start.offset - offset, n.loc.end.offset - offset);
        if (prefix && aliases.get(n.value).startsWith(prefix) && raw.includes(n.value)) {
          token(n, n.value, raw.indexOf(n.value), "asset metadata");
        }
      }
      if (!match.matched) return;
      if (n.type === "Identifier") {
        const trace = match.getTrace(n) ?? [];
        if (trace.some(t => t.type === "Keyword" && t.name === n.name) ||
            (trace.some(t => t.name === "single-transition-property") && known.has(n.name)) ||
            (d.property === "list-style-type" && trace.some(t => t.name === "counter-style-name") && listStyles.has(n.name))) {
          token(n, n.name);
        }
      }
      if (n.type === "Function" && /^(?:repeat|minmax|fit-content|calc|min|max|clamp|(?:repeating-)?(?:linear|radial|conic)-gradient|rgba?|hsla?|cubic-bezier|steps|translate[XYZ]?|rotate|scale|matrix|blur)$/.test(n.name)) token(n, n.name);
    });
  }
  css.walk(ast, function(n) {
    if (n.type === "Atrule") {
      if (!["media", "supports", "font-face", "font-feature-values", "keyframes"].includes(n.name)) return css.walk.skip;
      token(n, n.name, 1);
      if (n.name === "font-feature-values") return css.walk.skip;
    } else if (n.type === "AtrulePrelude" && !["media", "supports"].includes(this.atrule?.name)) {
      return css.walk.skip;
    } else if (n.type === "Declaration") {
      declaration(n, this.atrule?.name === "font-face");
      return css.walk.skip;
    } else if (n.type === "TypeSelector" && tags.has(n.name)) token(n, n.name);
    else if (n.type === "PseudoClassSelector" && pseudos.has(n.name)) token(n, n.name, 1);
    else if (n.type === "PseudoElementSelector" && pseudos.has(n.name)) token(n, n.name, 2);
    else if (n.type === "PseudoElementSelector" && n.name === "part" && n.children?.size === 1 &&
             n.children.first.type === "Raw" && generatedName(n.children.first.value)) token(n, "part", 2);
    else if (n.type === "AttributeSelector" && attributes.has(n.name.name)) token(n.name, n.name.name);
    else if (n.type === "AttributeSelector" && n.name.name.startsWith("data-") && generatedName(n.name.name.slice(5))) token(n.name, "data");
    else if (n.type === "MediaQuery" && ["all", "screen", "print"].includes(n.mediaType)) {
      const start = n.loc.start.offset - offset;
      const modifier = /^(?:only|not)\s+/.exec(text.slice(start, n.loc.end.offset - offset));
      token(n, n.mediaType, modifier?.[0].length ?? 0);
    }
    else if (n.type === "Feature" && this.atrule?.name === "media" &&
             (/^(?:min-|max-)?(?:width|height)$/.test(n.name) || mediaValues.has(n.name))) {
      token(n, n.name, 1);
      if (n.value?.type === "Identifier" && mediaValues.get(n.name)?.includes(n.value.name)) token(n.value, n.value.name);
    }
  });
  spans.sort((a, b) => a[0] - b[0]);
  let position = 0, extra = 0;
  for (const span of spans) {
    while (position < span[0]) {
      if (text.codePointAt(position) > 0xffff) { extra++; position++; }
      position++;
    }
    span[0] -= extra;
    span[1] -= extra;
  }
  return spans;
}

process.stdout.write(JSON.stringify(jobs.map(intervals)));
