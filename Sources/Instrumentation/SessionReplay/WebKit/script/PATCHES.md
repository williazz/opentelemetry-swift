# Patches to rrweb

`build.mjs` bundles `@rrweb/record` 2.4.0 from npm, unmodified on disk, and applies these patches to its dist file as
it bundles ([`patches.mjs`](patches.mjs)). Each patch must match exactly once, so upgrading rrweb fails the build
until every patch is checked against the new code. There is no rrweb fork.

## no-untainted-iframe

rrweb reads DOM accessors from "untainted" prototypes, in case the page has patched them. When a prototype looks
patched, it appends a hidden `about:blank` iframe to the page's body to take a clean copy, and in Safari it leaves
that iframe in place. Its check always fails for `Element`, because it tests `querySelector` and `querySelectorAll`
as getters though they are methods, so every recorded page gets the iframe.

In an app, that iframe is a frame navigation the app's `WKNavigationDelegate` sees. react-native-webview 13.16.0
crashes on it: the frame's `mainDocumentURL` is nil and it dereferences it. A recorder must not change the page it
records, so the patch makes rrweb use the page's own prototypes. A page that patches DOM accessors may be recorded
through its patches.
