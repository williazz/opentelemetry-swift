import { readFile } from "node:fs/promises";

/**
 * Source patches to @rrweb/record's dist file, applied as it is bundled. Each must match exactly once, so a new rrweb
 * version that moves the code fails the build instead of shipping unpatched. PATCHES.md says why each exists.
 */
const PATCHES = [
  {
    name: "private-frame-sender",
    find: 'window.parent.postMessage(message, "*");',
    replace: 'if (options.frameRelay) options.frameRelay.send(message); else window.parent.postMessage(message, "*");',
  },
  {
    name: "private-frame-receiver",
    find: "this.recordCrossOriginIframes = options.recordCrossOriginIframes;",
    replace: `this.recordCrossOriginIframes = options.recordCrossOriginIframes;
      if (options.frameRelay) this.messageHandler = message => {
        if (message.source && this.crossOriginIframeMap.has(message.source))
          options.frameRelay.receive(message, verified => this.handleMessage(verified));
      };`,
  },
  {
    name: "private-frame-options",
    find: "\t\trecordCrossOriginIframes,\n",
    replace: "\t\trecordCrossOriginIframes,\n\t\tframeRelay: options.frameRelay,\n",
  },
  {
    name: "no-untainted-iframe",
    find: '\tlet iframeEl;\n\ttry {\n\t\tiframeEl = document.createElement("iframe");',
    replace: '\tuntaintedBasePrototype[key] = defaultPrototype;\n\treturn defaultPrototype;\n\tlet iframeEl;\n\ttry {\n\t\tiframeEl = document.createElement("iframe");',
  },
];

export const rrwebPatches = {
  name: "rrweb-patches",
  setup(build) {
    build.onLoad({ filter: /@rrweb[\\/]record[\\/]dist[\\/]record\.js$/ }, async (args) => {
      let contents = await readFile(args.path, "utf8");
      for (const patch of PATCHES) {
        const count = contents.split(patch.find).length - 1;
        if (count !== 1) throw new Error(`rrweb patch ${patch.name} matched ${count} times in ${args.path}`);
        contents = contents.replace(patch.find, patch.replace);
      }
      return { contents, loader: "js" };
    });
  },
};
