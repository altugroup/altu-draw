// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The one page the offscreen web view shows. It holds a single text box
/// styled exactly as the web app's (`.box` in
/// web/src/app/_components/board/text/text.module.css, with KaTeX's
/// stylesheet), so a formula is set by the same code with the same fonts.
///
/// Everything comes from the app itself through the `altu-latex:` scheme
/// (`LatexSchemeHandler`); the content security policy allows nothing else,
/// so the page cannot reach the network.
enum LatexPage {
    static let scheme = "altu-latex"
    static let url = URL(string: "\(scheme)://app/index.html")!

    static let html = """
    <!DOCTYPE html>
    <html>
    <head>
    <meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src \(scheme): 'unsafe-inline'; style-src \(scheme): 'unsafe-inline'; font-src \(scheme):">
    <meta name="viewport" content="width=device-width, initial-scale=1, user-scalable=no">
    <link rel="stylesheet" href="katex/katex.min.css">
    <style>
    @font-face { font-family: "Hanken Grotesk"; src: url("font/HankenGrotesk.ttf"); font-weight: 100 900; }
    html, body { margin: 0; padding: 0; background: transparent; overflow: hidden; }
    #stage { position: absolute; left: 0; top: 0; transform-origin: 0 0; }
    .box {
      position: absolute; box-sizing: border-box; margin: 0; border: 0; border-radius: 0; background: transparent;
      font-family: "Hanken Grotesk", system-ui, sans-serif; font-weight: 600; letter-spacing: -0.005em;
      white-space: pre-wrap; overflow-wrap: anywhere; word-break: break-word;
      -webkit-user-select: none; user-select: none;
    }
    .box .katex-display { margin: 0.25em 0; }
    </style>
    <script src="katex/katex.min.js"></script>
    <script>
    const escapeHtml = (text) => text.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
    // web/src/app/_components/board/text/latex.ts `latexToHtml`, from the
    // segments the engine's `splitLatex` found.
    function toHtml(segments) {
      return segments.map((part) => part.tex === undefined
        ? escapeHtml(part.text)
        : katex.renderToString(part.tex, { displayMode: part.display, output: "htmlAndMathml", throwOnError: false })
      ).join("");
    }
    // Two frames, so styles and fonts have been applied — or 60 ms, for a
    // web view that is not on screen gets no animation frames.
    const frames = (n) => new Promise((done) => {
      let finished = false;
      const finish = () => { if (!finished) { finished = true; done(); } };
      const step = () => (n-- > 0 ? requestAnimationFrame(step) : finish());
      step();
      setTimeout(finish, 60);
    });
    // Set the box and say how big it came out. Sizes are CSS px before the
    // stage's scale: the box's offsetHeight, and the rectangle its content
    // covers relative to the box's top-left corner (a formula may be wider
    // than its box).
    async function show(job) {
      // A new stage each time: a layer WebKit kept from the last box would
      // be painted at that box's scale and stretched.
      const stage = document.createElement("div");
      stage.id = "stage";
      stage.style.transform = `translate(${job.left}px, ${job.top}px) scale(${job.scale})`;
      const box = document.createElement("div");
      box.className = "box";
      box.style.cssText = `left:0;top:0;color:${job.color};font-size:${job.fontSize}px;line-height:${job.lineHeight};` +
        `padding:${job.padY}px ${job.padX}px;width:${job.width}px;min-height:${job.minHeight}px`;
      if (job.plain !== undefined) box.textContent = job.plain;
      else box.innerHTML = `<span>${toHtml(job.segments)}</span>`;
      stage.appendChild(box);
      document.getElementById("stage").replaceWith(stage);
      void box.offsetHeight;
      await document.fonts.ready;
      await frames(2);
      const scale = job.scale;
      const origin = box.getBoundingClientRect();
      let minX = 0, minY = 0, maxX = box.offsetWidth, maxY = box.offsetHeight;
      // What a formula draws is in KaTeX's `.base` and `.tag` spans (its
      // hidden MathML and the oversized SVG behind a root sign are not
      // where anything is seen).
      for (const element of box.querySelectorAll(".katex-html > .base, .katex-html > .tag")) {
        const rect = element.getBoundingClientRect();
        if (rect.width === 0 && rect.height === 0) continue;
        minX = Math.min(minX, (rect.left - origin.left) / scale);
        minY = Math.min(minY, (rect.top - origin.top) / scale);
        maxX = Math.max(maxX, (rect.right - origin.left) / scale);
        maxY = Math.max(maxY, (rect.bottom - origin.top) / scale);
      }
      const out = { height: box.offsetHeight, minX, minY, maxX, maxY };
      if (job.measure) {
        // Where every UTF-16 unit of the plain text was set (tests).
        const node = box.firstChild;
        const range = document.createRange();
        out.chars = [];
        for (let i = 0; node && i < node.length; i += 1) {
          range.setStart(node, i);
          range.setEnd(node, i + 1);
          const r = range.getClientRects()[0];
          out.chars.push(r ? [(r.left - origin.left) / scale, (r.top - origin.top) / scale, r.width / scale, r.height / scale] : null);
        }
      }
      return out;
    }
    </script>
    </head>
    <body><div id="stage"></div></body>
    </html>
    """
}
