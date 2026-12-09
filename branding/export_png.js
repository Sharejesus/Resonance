// Renders the logo SVGs to PNG with the preinstalled Playwright Chromium.
// Run after make_logo.py: node branding/export_png.js
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const D = __dirname + path.sep;
const jobs = [
  // [svg, png, css width, css height, scale]
  ['logo.svg', 'logo-1024.png', 512, 512, 2],
  ['logo-mark.svg', 'logo-mark.png', 384, 240, 2],
  ['logo-wordmark.svg', 'logo-wordmark.png', 1400, 400, 1],
  ['icon-ios.svg', 'icon-ios-1024.png', 512, 512, 2],
  ['icon-macos.svg', 'icon-macos-1024.png', 512, 512, 2],
  ['icon-android-foreground.svg', 'icon-android-foreground-1024.png', 512, 512, 2],
];
(async () => {
  const b = await chromium.launch();
  for (const [svg, png, w, h, scale] of jobs) {
    const p = await b.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: scale });
    await p.setContent(`<style>html,body{margin:0;background:transparent}svg{display:block}</style>${fs.readFileSync(D + svg, 'utf8')}`);
    await p.screenshot({ path: D + png, omitBackground: true });
    await p.close();
  }
  await b.close();
  console.log('rendered', jobs.map(j => j[1]).join(' '));
})();
