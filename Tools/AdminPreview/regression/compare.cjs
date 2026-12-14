// Pair two visual.cjs capture folders for human review.
//   node compare.cjs <before-dir> <after-dir> <out-dir>
// For every page and width that exists in both folders, writes one WebP:
// light on the top row, dark below, before on the left, after on the right.
// Output belongs in a review artifact or the remediation evidence folder,
// never in Website/ (screenshots.mjs owns the published showcase images).
const fs = require('node:fs');
const path = require('node:path');
const sharp = require('sharp');

const [before, after, out] = process.argv.slice(2);
if (!before || !after || !out) {
  console.error('Usage: node compare.cjs <before-dir> <after-dir> <out-dir>');
  process.exit(2);
}
fs.mkdirSync(out, { recursive: true });

const label = (text, width) => Buffer.from(
  `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="28">
     <rect width="100%" height="100%" fill="#2b2d33"/>
     <text x="10" y="19" font-family="-apple-system,Helvetica,sans-serif" font-size="14" fill="#f2f2f5">${text}</text>
   </svg>`);

(async () => {
  const names = fs.readdirSync(after).filter(f => f.endsWith('.png'));
  if (process.env.STRICT_VISUAL) {
    const base = fs.readdirSync(before).filter(f => f.endsWith('.png'));
    if (!names.length || names.sort().join('\n') !== base.sort().join('\n')) throw Error('Capture sets differ or are empty');
    const changed = names.filter(file => !fs.readFileSync(path.join(before, file)).equals(fs.readFileSync(path.join(after, file))));
    const report = ['## WebUI visual review', '', changed.length + ' of ' + names.length + ' captures changed.',
      'Review the side-by-side artifact before approving. Left is base, right is PR. Light is above dark.', '',
      ...changed.map(file => '- ' + file)].join('\n') + '\n';
    fs.writeFileSync(path.join(out, 'review.md'), report);
    if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, report);
  }
  const pairs = new Map();
  for (const file of names) {
    const match = file.match(/^(.+)-(\d+)-(light|dark)\.png$/);
    if (!match || !fs.existsSync(path.join(before, file))) continue;
    const key = match[1] + '-' + match[2];
    pairs.set(key, [...(pairs.get(key) || []), match[3]]);
  }
  if (process.env.STRICT_VISUAL && pairs.size * 2 !== names.length) throw Error('Incomplete light/dark pairs');
  for (const [key, themes] of pairs) {
    const width = Number(key.split('-').pop());
    const column = width < 600 ? 390 : 720;
    const tiles = [];
    let top = 0;
    for (const theme of ['light', 'dark'].filter(t => themes.includes(t))) {
      let rowHeight = 0;
      const row = [];
      for (const [index, dir] of [before, after].entries()) {
        const image = sharp(path.join(dir, `${key}-${theme}.png`)).resize({ width: column });
        const buffer = await image.png().toBuffer();
        const { height } = await sharp(buffer).metadata();
        rowHeight = Math.max(rowHeight, height);
        row.push({ input: label(`${index ? 'After' : 'Before'} · ${theme}`, column), left: index * (column + 8), top });
        row.push({ input: buffer, left: index * (column + 8), top: top + 28 });
      }
      tiles.push(...row);
      top += rowHeight + 28 + 8;
    }
    await sharp({ create: { width: column * 2 + 8, height: top, channels: 3, background: '#777a80' } })
      .composite(tiles).webp({ quality: 72 }).toFile(path.join(out, key + '.webp'));
    console.log('wrote', key);
  }
})();
