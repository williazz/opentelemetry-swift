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

## private-frame-sender, private-frame-receiver and private-frame-options

The unmodified cross-origin recorder posts its event to the parent window before the top-level
recorder's `emit` callback. Page scripts can observe that message, even when the recorder itself
runs in an isolated WebKit content world. Masking only at the top of the frame tree is too late.

The three hooks route masked cross-origin traffic through [`private-frames.js`](private-frames.js).
The child sanitizes the event and the isolated worlds exchange an authenticated encrypted envelope
using their per-attachment generation. The receiver passes decrypted events through rrweb's existing
origin checks and node mapping, then the main frame sanitizes them again. Without Web Crypto the
masked recorder disables cross-origin capture. Unmasked capture uses rrweb's original transport.
