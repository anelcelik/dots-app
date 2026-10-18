// Wires up the Plausible tracker loaded in index.html <head>. Kept as its
// own same-origin file rather than an inline <script> block: this app's
// CSP has no 'unsafe-inline' on script-src (see nginx.conf), so an inline
// init call gets silently dropped by the browser and no pageview ever
// fires. This queuing shim is Plausible's own recommended snippet — it
// works whichever of this file / the async tracker script loads first.
window.plausible = window.plausible || function () { (plausible.q = plausible.q || []).push(arguments); };
plausible.init = plausible.init || function (i) { plausible.o = i || {}; };
plausible.init();
