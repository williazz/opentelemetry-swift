const words = (text) => new Set(text.trim().split(/\s+/));
const properties = words(`
  display position top right bottom left inset z-index float clear visibility overflow overflow-x overflow-y
  box-sizing width height min-width min-height max-width max-height aspect-ratio
  padding padding-top padding-right padding-bottom padding-left margin margin-top margin-right margin-bottom margin-left
  padding-inline-start padding-inline-end padding-block-start padding-block-end
  margin-inline-start margin-inline-end margin-block-start margin-block-end
  padding-inline padding-block margin-inline margin-block
  inset-inline-start inset-inline-end inset-block-start inset-block-end
  border-inline-start-width border-inline-start-style border-inline-start-color
  border-inline-end-width border-inline-end-style border-inline-end-color
  border-block-start-width border-block-start-style border-block-start-color
  border-block-end-width border-block-end-style border-block-end-color
  flex flex-grow flex-shrink flex-basis flex-flow flex-direction flex-wrap order align-items align-self align-content
  justify-content justify-items justify-self place-content place-items place-self gap column-gap row-gap
  grid-template-columns grid-template-rows grid-auto-flow grid-auto-rows grid-auto-columns
  grid-column grid-row grid-column-start grid-column-end grid-row-start grid-row-end
  grid-template-areas column-width break-inside caption-side scrollbar-gutter color-scheme unicode-bidi
  -webkit-border-horizontal-spacing -webkit-border-vertical-spacing text-decoration-thickness text-underline-offset
  scroll-margin-top scroll-padding-top font-feature-settings text-autospace appearance content
  counter-reset counter-increment column-count
  color opacity background background-color background-image background-size background-position
  background-position-x background-position-y background-repeat background-origin background-clip background-attachment
  border border-top border-right border-bottom border-left border-width border-style border-color
  border-top-width border-right-width border-bottom-width border-left-width
  border-top-style border-right-style border-bottom-style border-left-style
  border-top-color border-right-color border-bottom-color border-left-color
  border-radius border-top-left-radius border-top-right-radius border-bottom-left-radius border-bottom-right-radius
  border-image-source border-collapse border-spacing outline outline-width outline-style outline-color outline-offset box-shadow
  font font-family font-size font-weight font-style font-stretch line-height letter-spacing word-spacing
  text-align text-transform text-decoration text-decoration-line text-decoration-color text-decoration-style
  white-space-collapse text-wrap-mode text-wrap-style font-variant-caps font-variant-numeric
  font-variant-ligatures font-variant-east-asian font-variant-position font-variant-alternates
  text-overflow text-shadow text-indent white-space overflow-wrap word-break vertical-align direction writing-mode
  list-style-type list-style-image list-style-position object-fit object-position pointer-events
  transform transform-origin transform-style translate rotate scale perspective perspective-origin backface-visibility
  clip-path filter backdrop-filter mask-image -webkit-mask-image -webkit-backdrop-filter
  -webkit-line-clamp -webkit-box-orient -webkit-text-fill-color
  fill fill-opacity fill-rule stroke stroke-width stroke-opacity stroke-linecap stroke-linejoin stroke-dasharray
  stroke-dashoffset stroke-miterlimit clip-rule marker-start marker-mid marker-end
  animation animation-name animation-delay animation-duration animation-iteration-count animation-timing-function
  animation-direction animation-fill-mode animation-play-state animation-timeline animation-range-start animation-range-end
  transition transition-property transition-duration transition-delay transition-timing-function transition-behavior
`);
const tags = words(`
  a abbr address article aside audio b bdi bdo blockquote body br button canvas caption circle cite code col colgroup
  data datalist dd defs del details dfn dialog div dl dt ellipse em fieldset figcaption figure footer form g h1 h2 h3 h4 h5 h6
  header hgroup hr html i iframe image img input ins kbd label legend li line main mark marker mask menu meter nav ol
  object optgroup option output p path pattern picture polygon polyline pre progress q rect s samp section select slot small source
  span stop strong sub summary sup svg symbol table tbody td text textarea tfoot th thead time tr tspan u ul use var video wbr
`);
const svgTags = words("clipPath linearGradient radialGradient foreignObject textPath");
const pseudos = words(`
  root scope empty first-child last-child only-child first-of-type last-of-type only-of-type focus focus-visible
  focus-within hover active disabled enabled checked indeterminate required optional read-only read-write
  placeholder-shown valid invalid link visited any-link before after first-letter first-line selection marker placeholder
  host defined popover-open
`);
const genericFamilies = words(`
  serif sans-serif monospace cursive fantasy system-ui ui-serif ui-sans-serif ui-monospace ui-rounded
  math fangsong emoji -apple-system blinkmacsystemfont
`);
const platformFamilies = new Set([
  "Arial", "Helvetica", "Helvetica Neue", "Times", "Times New Roman", "Georgia", "Verdana", "Tahoma",
  "Trebuchet MS", "Courier", "Courier New", "Monaco", "Menlo", "Consolas", "SFMono-Regular", "SF Mono",
  "Roboto", "Segoe UI", "Lucida Grande", "Lucida Console", "Apple Color Emoji", "Segoe UI Emoji",
  "Segoe UI Symbol", "Noto Color Emoji", "Liberation Mono", "Liberation Sans", "Linux Libertine",
  "Source Serif 4", "Source Serif Pro", "Inter", "Inter Variable", "Roboto Mono", "Fira Sans", "Fira Code",
].map((name) => name.toLowerCase()));
const globalKeywords = words("initial inherit unset revert revert-layer");
const keywords = words(`
  normal auto none all initial inherit unset revert revert-layer currentcolor transparent
  block inline inline-block inline-flex inline-grid flex grid contents flow-root table inline-table table-row
  table-cell table-caption table-column table-column-group table-header-group table-footer-group table-row-group list-item
  -webkit-box -webkit-inline-box vertical horizontal
  static relative absolute sticky fixed visible hidden clip scroll overlay border-box content-box padding-box text
  left right top bottom center start end stretch baseline self-start self-end flex-start flex-end
  space-between space-around space-evenly safe unsafe auto-fill auto-fit min-content max-content fit-content
  row column row-reverse column-reverse wrap wrap-reverse nowrap dense both contain cover scale-down fill
  repeat repeat-x repeat-y no-repeat round space local padding-box border-box content-box
  solid dashed dotted double groove ridge inset outset thin medium thick separate collapse
  smaller larger xx-small x-small small large x-large xx-large bold bolder lighter italic oblique
  condensed expanded ultra-condensed extra-condensed semi-condensed semi-expanded extra-expanded ultra-expanded
  underline overline line-through wavy underline uppercase lowercase capitalize ellipsis pre pre-wrap pre-line
  break-spaces preserve preserve-breaks preserve-spaces balance pretty stable keep-all break-all break-word
  anywhere justify match-parent middle sub super text-top text-bottom small-caps tabular-nums lining-nums
  common-ligatures no-common-ligatures proportional-nums all-small-caps light dark both-edges
  isolate isolate-override embed plaintext avoid avoid-column avoid-page round bevel miter butt square
  ltr rtl horizontal-tb vertical-rl vertical-lr inside outside disc circle square decimal decimal-leading-zero
  lower-alpha upper-alpha lower-roman upper-roman flat preserve-3d nearest-side farthest-corner closest-side
  closest-corner farthest-side ellipse at to in srgb srgb-linear display-p3 hsl hwb lab lch oklab oklch xyz xyz-d50 xyz-d65
  evenodd nonzero butt round square miter bevel painted visiblepainted
  ease ease-in ease-out ease-in-out linear step-start step-end jump-start jump-end jump-none jump-both
  infinite reverse alternate alternate-reverse forwards backwards running paused allow-discrete
  aliceblue antiquewhite aqua aquamarine azure beige bisque black blanchedalmond blue blueviolet brown burlywood
  cadetblue chartreuse chocolate coral cornflowerblue cornsilk crimson cyan darkblue darkcyan darkgoldenrod darkgray
  darkgreen darkgrey darkkhaki darkmagenta darkolivegreen darkorange darkorchid darkred darksalmon darkseagreen
  darkslateblue darkslategray darkslategrey darkturquoise darkviolet deeppink deepskyblue dimgray dimgrey dodgerblue
  firebrick floralwhite forestgreen fuchsia gainsboro ghostwhite gold goldenrod gray green greenyellow grey honeydew
  hotpink indianred indigo ivory khaki lavender lavenderblush lawngreen lemonchiffon lightblue lightcoral lightcyan
  lightgoldenrodyellow lightgray lightgreen lightgrey lightpink lightsalmon lightseagreen lightskyblue lightslategray
  lightslategrey lightsteelblue lightyellow lime limegreen linen magenta maroon mediumaquamarine mediumblue mediumorchid
  mediumpurple mediumseagreen mediumslateblue mediumspringgreen mediumturquoise mediumvioletred midnightblue mintcream
  mistyrose moccasin navajowhite navy oldlace olive olivedrab orange orangered orchid palegoldenrod palegreen
  paleturquoise palevioletred papayawhip peachpuff peru pink plum powderblue purple rebeccapurple red rosybrown
  royalblue saddlebrown salmon sandybrown seagreen seashell sienna silver skyblue slateblue slategray slategrey
  snow springgreen steelblue tan teal thistle tomato turquoise violet wheat white whitesmoke yellow yellowgreen
`);
const functions = words(`
  rgb rgba hsl hsla hwb lab lch oklab oklch color color-mix light-dark calc min max clamp minmax fit-content repeat
  linear-gradient radial-gradient conic-gradient repeating-linear-gradient repeating-radial-gradient
  matrix matrix3d translate translate3d translatex translatey translatez scale scale3d scalex scaley scalez
  rotate rotate3d rotatex rotatey rotatez skew skewx skewy perspective blur brightness contrast drop-shadow
  grayscale hue-rotate invert opacity saturate sepia inset circle ellipse polygon cubic-bezier steps linear
`);
const units = words("px em rem ex ch cap ic lh rlh vw vh vmin vmax svw svh lvw lvh dvw dvh cm mm in pt pc q fr deg grad rad turn s ms %");
const fragmentProperties = words("fill stroke clip-path filter mask-image -webkit-mask-image marker-start marker-mid marker-end");
const imageProperties = words("background-image mask-image -webkit-mask-image list-style-image border-image-source");
const emptyRule = ":not(*){}";
const bounded = (value, length) => typeof value === "string" && value.length > 0 && value.length <= length;
const customName = /^--[a-zA-Z0-9_-]{1,128}$/;

function literalValue(value, property) {
  const lex = /\s+|#[a-f\d]+|[+-]?(?:\d*\.\d+|\d+)(?:e[+-]?\d+)?(?:[a-z]+|%)?|(?:--|-?[a-z_])[a-z\d_-]*\(?|[(),*/+-]/giy;
  let result = "";
  while (lex.lastIndex < value.length) {
    const match = lex.exec(value);
    if (!match) return "";
    const part = match[0].toLowerCase();
    if (/^\s/.test(part)) result += " ";
    else if (part === "var(") {
      const ref = /^\s*(--[a-zA-Z0-9_-]{1,128})\s*(?=[,)])/.exec(value.slice(lex.lastIndex));
      if (!ref) return "";
      const name = property(ref[1]);
      if (!name) return "";
      result += `var(${name}`;
      lex.lastIndex += ref[0].length;
    } else if (part[0] === "#") {
      if (![4, 5, 7, 9].includes(part.length)) return "";
      result += part;
    } else if (/^(?:--|-?[a-z_])/.test(part)) {
      if (!(part.endsWith("(") ? functions.has(part.slice(0, -1)) : keywords.has(part))) return "";
      result += part;
    } else if (/^[(),*/+-]$/.test(part)) result += part;
    else {
      const [, numeric, unit] = /^([+-]?(?:\d*\.\d+|\d+)(?:e[+-]?\d+)?)([a-z]+|%)?$/.exec(part);
      if ((unit && !units.has(unit)) || !Number.isFinite(+numeric)) return "";
      result += String(+numeric) + (unit || "");
    }
  }
  return result;
}

function mediaCondition(condition) {
  if (!bounded(condition, 256)) return "";
  if (condition.includes(" or ")) {
    const alternatives = condition.split(" or ").map(mediaCondition);
    return alternatives.every(Boolean) ? alternatives.join(" or ") : "";
  }
  const terms = condition.toLowerCase().split(/\s+and\s+/);
  const safe = [];
  for (const term of terms) {
    if (!safe.length && /^(all|screen|print)$/.test(term)) safe.push(term);
    else {
      const dimensions = /^\(((?:min-|max-)?(?:width|height))\s*(:|<=?|>=?)\s*(?:calc\()?(\d{1,5}(?:\.\d{1,4})?)(px|em|rem)\)?\)$/.exec(term);
      const orientation = /^\(orientation:\s*(landscape|portrait)\)$/.exec(term);
      const scheme = /^\(prefers-color-scheme:\s*(dark|light)\)$/.exec(term);
      const motion = /^\(prefers-reduced-motion:\s*(reduce|no-preference)\)$/.exec(term);
      if (dimensions) safe.push(`(${dimensions[1]} ${dimensions[2]} ${+dimensions[3]}${dimensions[4]})`);
      else if (/^\(hover: (hover|none)\)$/.test(term)) safe.push(term);
      else if (orientation) safe.push(`(orientation:${orientation[1]})`);
      else if (scheme) safe.push(`(prefers-color-scheme:${scheme[1]})`);
      else if (motion) safe.push(`(prefers-reduced-motion:${motion[1]})`);
      else return "";
    }
  }
  return safe.join(" and ");
}

function supportsCondition(condition) {
  if (!bounded(condition, 256)) return "";
  const terms = condition.toLowerCase().replace(/\s+/g, " ").trim();
  const syntax = /\((?:-webkit-touch-callout|-webkit-hyphens|-webkit-mask-image|mask-image):\s*none\)|\((?:color|background-color):\s*light-dark\((?:red|black|white),\s*(?:red|black|white)\)\)|\(display:\s*(?:flex|grid)\)|\(text-decoration:\s*underline dotted\)|\((?:word-break|overflow-wrap):\s*(?:break-word|anywhere)\)|\b(?:not|and|or)\b|[() ]/gy;
  while (syntax.lastIndex < terms.length) if (!syntax.exec(terms)) return "";
  return terms;
}

/**
 * Create once per captured document. token() maps bare id/class/fragment identities.
 * dataName() and dataValue() map simple data attributes and exact-match selector operands.
 * sheet(), declarations() and selector() serialize only the supported CSS subset.
 * property() returns a supported name; declaration(name, value) returns only its value.
 * assetURL, when supplied, may return an opaque replay asset URL for a font or image.
 * Unsupported inputs return an empty string, never the original content.
 */
export function createPrivateCSS(assetURL) {
  const inert = document.implementation.createHTMLDocument("");
  const probe = inert.createElement("div");
  const output = inert.createElement("div").style;
  const ids = new Map();
  const markers = new Map();
  const nonce = globalThis.crypto?.getRandomValues
    ? Array.from(crypto.getRandomValues(new Uint32Array(2)), (n) => n.toString(36)).join("-")
    : "";

  function identity(kind, raw) {
    if (!nonce || !bounded(raw, 512)) return "";
    const key = kind + raw;
    if (ids.has(key)) return ids.get(key);
    if (ids.size >= 8192) return "";
    const result = `p${nonce}-${ids.size.toString(36)}`;
    ids.set(key, result);
    return result;
  }
  const token = (raw) => identity("i", raw);
  function property(name) {
    if (properties.has(name)) return name;
    if (!customName.test(name)) return "";
    const key = identity("v", name);
    return key ? "--" + key : "";
  }
  function dataName(raw) {
    if (!bounded(raw, 128) || !/^data-[a-z][a-z0-9-]*$/i.test(raw)) return "";
    const name = raw.toLowerCase();
    const id = name !== "data-mw" && name !== "data-parsoid" && token(name);
    return id ? "data-" + id : "";
  }
  function dataValue(raw) {
    return bounded(raw, 128) && /^[-a-z0-9_.:]+$/i.test(raw) ? token(raw) : "";
  }

  function marker(field, test) {
    if (markers.size >= 128 && !markers.has(test)) return "";
    const name = identity("s", test);
    if (!name) return "";
    const key = "data-" + name;
    markers.set(test, { field, key });
    return `[${key}]`;
  }

  function mark(element, attrs, changed) {
    if (!element?.matches) return;
    for (const [test, { field, key }] of markers) {
      if (changed && !Object.hasOwn(changed, field)) continue;
      if ((field === "width" || field === "height") && attrs[field] == null) continue;
      if (element.matches(test)) attrs[key] = "";
      else if (changed) attrs[key] = null;
    }
  }

  function selector(css) {
    if (!bounded(css, 4096)) return "";
    try { probe.matches(css); } catch { return ""; }
    const lex = /([.#])((?:[\w-]|\\[.:/@!%+-])+)|(::?)([\w-]+)(?:\((odd|even|[+-]?\d{1,5}|[+-]?\d{0,4}n(?:\s*[+-]\s*\d{1,4})?)\)|(\())?|(\[(?:disabled|checked|selected|required|hidden|readonly|multiple|open)\])|([a-z][a-z\d-]*)|([\s>+~*,)]+)/giy;
    const attr = /\[\s*(data-[a-z][a-z0-9-]*|id|class)\s*(?:(~?=)\s*(?:"([-a-z0-9_.:]+)"|'([-a-z0-9_.:]+)'|([-a-z0-9_]+))\s*)?\]/giy;
    const predicate = /\[\s*([a-z][a-z0-9-]*(?=\s*\])|typeof|role|rel|dir|lang|style|class|type|href|src|width|height|slot|part|name|aria-hidden|aria-expanded|aria-current|aria-selected|aria-pressed)\s*(?:[~$^*|]?=\s*(?:"[^"\\\n]{1,128}"|'[^'\\\n]{1,128}'|[-a-z0-9_]+)\s*(?:i\s*)?)?\]/giy;
    let result = "";
    while (lex.lastIndex < css.length) {
      attr.lastIndex = lex.lastIndex;
      const field = css[lex.lastIndex] === "[" && attr.exec(css);
      if (field) {
        const key = field[1].toLowerCase();
        const data = key.startsWith("data-");
        const name = data ? dataName(key) : key;
        const raw = field[3] || field[4] || field[5];
        const value = raw && (data ? dataValue(raw) : token(raw));
        if (!name || (raw && !value) || (field[2] === "~=" && key !== "class")) return "";
        result += raw ? `[${name}${field[2]}"${value}"]` : `[${name}]`;
        lex.lastIndex = attr.lastIndex;
        continue;
      }
      predicate.lastIndex = lex.lastIndex;
      const test = css[lex.lastIndex] === "[" && predicate.exec(css);
      if (test) {
        const id = marker(test[1].toLowerCase(), test[0]);
        if (!id) return "";
        result += id;
        lex.lastIndex = predicate.lastIndex;
        continue;
      }
      const m = lex.exec(css);
      if (!m) return "";
      if (m[1]) {
        const id = token(m[2].replace(/\\(.)/g, "$1"));
        if (!id) return "";
        result += m[1] + id;
      } else if (m[3]) {
        const pseudo = m[4].toLowerCase();
        if (m[6] && m[3] === "::" && pseudo === "part") {
          const part = /^([-a-z0-9_]+)\)/i.exec(css.slice(lex.lastIndex));
          const name = part && token(part[1]);
          if (!name) return "";
          result += `::part(${name})`;
          lex.lastIndex += part[0].length;
        } else if (m[5] && m[3] === ":" && /^(nth-(?:last-)?(?:child|of-type))$/.test(pseudo))
          result += `:${pseudo}(${m[5].toLowerCase().replace(/\s+/g, "")})`;
        else if (m[6] && m[3] === ":" && /^(not|is|where|has|host)$/.test(pseudo)) result += `:${pseudo}(`;
        else if (!m[5] && !m[6] && pseudos.has(pseudo)) result += m[3] + pseudo;
        else return "";
      } else if (m[7]) result += m[7].toLowerCase();
      else if (m[8] && tags.has(m[8].toLowerCase())) result += m[8].toLowerCase();
      else if (m[8] && svgTags.has(m[8])) result += m[8];
      else if (m[8] && m[8].includes("-")) {
        const tag = identity("t", m[8].toLowerCase());
        if (!tag) return "";
        result += tag;
      }
      else if (m[9]) result += m[9].replace(/\s+/g, " ");
      else return "";
    }
    return result;
  }

  function alias(raw, kind) {
    const ref = assetURL && assetURL(raw, kind);
    return bounded(ref, 128) && /^otel-asset:\/\/replay\/[a-z0-9]+$/.test(ref) ? `url("${ref}")` : "";
  }

  function family(raw, knownOnly = false) {
    const families = [];
    for (const entry of raw.split(",")) {
      const name = entry.trim();
      const match = /^(?:"([^"\\]*)"|'([^'\\]*)'|([a-z\d_-]+(?:\s+[a-z\d_-]+)*))$/i.exec(name);
      if (!match) return "";
      const simple = (match[1] || match[2] || match[3] || "").toLowerCase();
      const mapped = (match[3] && genericFamilies.has(simple)) || platformFamilies.has(simple) ? name : knownOnly ? "" : identity("f", simple);
      if (!mapped) return "";
      families.push(mapped);
    }
    return families.join(", ");
  }

  function safeValue(name, value) {
    if (!bounded(value, 4096)) return "";
    if (globalKeywords.has(value)) return value;
    if (/^(?:(?:padding|margin)-)?(?:top|right|bottom|left)$/.test(name) &&
        /^env\(safe-area-inset-(?:top|right|bottom|left)\)$/.test(value)) return value;
    if (name === "font-family" && !/var\(/i.test(value)) return family(value);
    if (name === "font-feature-settings") {
      return /^"(?:cv\d\d|ss\d\d|tnum|liga|kern|clig|calt|zero|onum|pnum|lnum|dlig|salt|frac|smcp)"(?: [01])?$/.test(value) ? value : "";
    }
    if (name === "font-variant-alternates" && value.startsWith("styleset(")) {
      const match = /^styleset\(([-a-z0-9_]+)\)$/i.exec(value);
      const set = match && identity("sset", match[1]);
      return set ? `styleset(${set})` : "";
    }
    if (name === "counter-increment" || name === "counter-reset") {
      if (value === "none") return value;
      if (!/^[a-z_][\w-]*(?: -?\d+)?(?: [a-z_][\w-]*(?: -?\d+)?)*$/i.test(value)) return "";
      return value.replace(/[a-z_][\w-]*/gi, (v) => identity("c", v));
    }
    if (name === "content") {
      if (value === "none" || value === "normal") return value;
      const syntax = /"[ \u00a0()[\].:|·^↑]{0,3}"|counter\(([a-z_][\w-]*)(, (?:decimal|lower-alpha|upper-alpha|lower-roman|upper-roman))?\)|[ /]/giy;
      let result = "";
      while (syntax.lastIndex < value.length) {
        const match = syntax.exec(value);
        if (!match) return "";
        result += match[1] ? `counter(${identity("c", match[1])}${match[2] || ""})` : match[0];
      }
      return result;
    }
    if (name.startsWith("--") && /["']/.test(value)) return family(value, true);
    if (/^(font|animation|transition|grid-row|grid-column)$/.test(name) && !/var\(/i.test(value)) return "";
    if (name === "animation-name") {
      const names = value.split(",").map((v) => v.trim());
      if (names.some((v) => !/^[\w-]+$/.test(v))) return "";
      const mapped = names.map((v) => v === "none" ? v : identity("a", v));
      return mapped.every(Boolean) ? mapped.join(", ") : "";
    }
    if (name === "transition-property") {
      const names = value.split(",").map((v) => v.trim());
      return names.every((v) => v === "all" || v === "none" || property(v)) ? names.join(", ") : "";
    }
    if (name === "list-style-type" && !/^(none|disc|circle|square|decimal|decimal-leading-zero|lower-alpha|upper-alpha|lower-roman|upper-roman)$/.test(value)) return "";
    if (name === "animation-timeline") return /^(auto|none)$/.test(value) ? value : "";
    if (name === "grid-template-areas" && /^(?:"[.a-z0-9_ -]+" *)+$/i.test(value))
      return value.replace(/[a-z_][a-z0-9_-]*/gi, (v) => identity("g", v));
    if (/^grid-(column|row)-(start|end)$/.test(name)) {
      if (/^(auto|(?:span )?[+-]?\d{1,5})$/.test(value)) return value;
      return /^[a-z_][a-z0-9_-]*$/i.test(value) ? identity("g", value) : "";
    }
    if (value.startsWith("url(")) {
      const match = /^url\(\s*(?:"([^"\\\x00-\x1f]+)"|'([^'\\\x00-\x1f]+)'|([^()'"\\\s]+))\s*\)$/i.exec(value);
      if (!match) return "";
      const url = match[1] || match[2] || match[3];
      if (url.startsWith("#")) {
        const id = fragmentProperties.has(name) && token(url.slice(1));
        return id ? `url("#${id}")` : "";
      }
      return imageProperties.has(name) ? alias(url, "image") : "";
    }
    return literalValue(value, property);
  }

  function collect(style) {
    if (style.length > 512) return "";
    let css = "";
    for (const shorthand of ["border", "border-radius", "border-top", "border-right", "border-bottom", "border-left", "margin", "padding", "padding-inline", "padding-block", "margin-inline", "margin-block", "background", "font", "flex", "border-inline-start", "border-inline-end", "border-block-start", "border-block-end"]) {
      const raw = style.getPropertyValue(shorthand);
      if (!raw.includes("var(")) continue;
      const safe = safeValue(shorthand, raw);
      if (safe) css += `${shorthand}:${safe}${style.getPropertyPriority(shorthand) === "important" ? "!important" : ""};`;
    }
    for (let i = 0; i < style.length; i++) {
      const name = property(style[i]);
      if (!name) continue;
      const value = safeValue(name, style.getPropertyValue(style[i]));
      if (value) css += `${name}:${value}${style.getPropertyPriority(style[i]) === "important" ? "!important" : ""};`;
    }
    return css;
  }

  function declarations(css) {
    if (!bounded(css, 32768)) return "";
    probe.style.cssText = css;
    output.cssText = collect(probe.style);
    return output.cssText;
  }

  function declaration(name, value) {
    const mapped = property(name);
    if (!mapped || !bounded(value, 4096)) return "";
    probe.style.cssText = "";
    probe.style.setProperty(name, value);
    output.cssText = collect(probe.style);
    return output.getPropertyValue(mapped);
  }

  function fontFace(style) {
    const name = family(style.getPropertyValue("font-family"));
    const src = style.getPropertyValue("src");
    if (!name || genericFamilies.has(name) || !bounded(src, 4096)) return "";
    const pieces = /\s*(url|local)\(\s*(?:"([^"\\\x00-\x1f]+)"|'([^'\\\x00-\x1f]+)'|([^()'"\\\s]+))\s*\)(?:\s+format\((?:["']?)(woff2?|truetype|opentype)(?:["']?)\))?\s*(,|$)/giy;
    const urls = [];
    while (pieces.lastIndex < src.length) {
      const m = pieces.exec(src);
      if (!m) return "";
      if (m[1].toLowerCase() !== "url") continue;
      const raw = m[2] || m[3] || m[4];
      let address = alias(raw, "font");
      if (!address) {
        const placeholder = identity("l", raw);
        if (!placeholder) continue;
        address = `url("otel-asset://replay/${placeholder.replace(/-/g, "")}")`;
      }
      urls.push(address + (m[5] ? ` format("${m[5].toLowerCase()}")` : ""));
    }
    if (!urls.length) return "";
    let descriptors = "";
    for (const descriptor of ["font-weight", "font-style", "font-stretch"]) {
      const value = safeValue(descriptor, style.getPropertyValue(descriptor));
      if (value) descriptors += `${descriptor}:${value};`;
    }
    const display = style.getPropertyValue("font-display");
    if (/^(auto|block|swap|fallback|optional)$/.test(display)) descriptors += `font-display:${display};`;
    const ranges = style.getPropertyValue("unicode-range");
    if (bounded(ranges, 2048) && /^u\+[a-f0-9?]{1,6}(?:-[a-f0-9]{1,6})?(?:,\s*u\+[a-f0-9?]{1,6}(?:-[a-f0-9]{1,6})?)*$/i.test(ranges))
      descriptors += `unicode-range:${ranges};`;
    return `@font-face{font-family:${name};src:${urls.join(",")};${descriptors}}`;
  }

  function sheet(css) {
    if (!bounded(css, 524288)) return "";
    const parser = inert.createElement("style");
    // A preceding qualified rule makes @import invalid, including on Safari without constructable stylesheets.
    parser.textContent = emptyRule + css;
    inert.head.appendChild(parser);
    let remaining = 4096;
    function rules(list, depth, start = 0) {
      if (depth > 8 || list.length - start > remaining) return "";
      remaining -= list.length - start;
      const parts = [];
      let retained = false;
      let length = 0;
      for (let i = start; i < list.length; i++) {
        const rule = list[i];
        let safe = "";
        if (rule.type === 1) {
          const target = selector(rule.selectorText);
          if (target) {
            output.cssText = collect(rule.style);
            if (output.cssText) safe = `${target}{${output.cssText}}`;
          }
        } else if (rule.type === 4 || rule.type === 12) {
          const condition = rule.type === 4 ? mediaCondition(rule.conditionText || rule.media.mediaText) : supportsCondition(rule.conditionText);
          const children = condition && rules(rule.cssRules, depth + 1);
          if (children) safe = `@${rule.type === 4 ? "media" : "supports"} ${condition}{${children}}`;
        } else if (rule.type === 14 && rule.fontFamily) {
          const font = family(rule.fontFamily);
          const sets = [];
          for (const block of rule.cssText.matchAll(/@styleset\s*\{([^{}]+)\}/gi)) {
            for (const definition of block[1].split(";")) {
              const m = /^\s*([-a-z0-9_]+)\s*:\s*([0-9]{1,2}(?: [0-9]{1,2})*)\s*$/i.exec(definition);
              const set = m && identity("sset", m[1]);
              if (set) sets.push(`${set}:${m[2]};`);
            }
          }
          if (font && sets.length) safe = `@font-feature-values ${font}{@styleset{${sets.join("")}}}`;
        } else if (rule.type === 5 && assetURL) safe = fontFace(rule.style);
        else if (rule.type === 7 && /^[\w-]+$/.test(rule.name)) {
          const name = identity("a", rule.name);
          const children = name && rules(rule.cssRules, depth + 1);
          if (children) safe = `@keyframes ${name}{${children}}`;
        } else if (rule.type === 8 && /^(?:from|to|\d{1,3}(?:\.\d{1,4})?%)(?:,\s*(?:from|to|\d{1,3}(?:\.\d{1,4})?%))*$/.test(rule.keyText)) {
          output.cssText = collect(rule.style);
          if (output.cssText) safe = `${rule.keyText}{${output.cssText}}`;
        }
        const serialized = safe || (rule.type === 8 ? "0%{}" : emptyRule);
        length += serialized.length;
        if (length > 1048576) return "";
        parts.push(serialized);
        retained ||= !!safe;
      }
      return retained ? parts.join("") : "";
    }
    try {
      return parser.sheet ? rules(parser.sheet.cssRules, 0, 1) : "";
    } finally {
      parser.remove();
    }
  }

  const customTag = (tag) => /^[a-z][a-z0-9]*-[a-z0-9-]+$/.test(tag) && identity("t", tag);
  return { token, dataName, dataValue, sheet, declarations, selector, property, declaration, mark, customTag };
}
