const { chromium } = require('playwright'); const fs = require('fs');
(async () => {
  const dir = process.argv[2], out = process.argv[3]; fs.mkdirSync(out, { recursive: true });
  const b = await chromium.launch(); const p = await b.newPage({ viewport: { width: 1024, height: 1536 } });
  for (const f of fs.readdirSync(dir).filter(f => f.endsWith('.svg'))) {
    await p.goto('file://' + dir + '/' + f); await p.screenshot({ path: out + '/' + f.replace('.svg', '.png') });
  }
  await b.close();
})();
