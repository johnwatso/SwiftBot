const test = require('node:test');
const assert = require('node:assert/strict');
const { fixture, webkit } = require('./fixture.cjs');

// The Announcer's text channels use the shared channel picker: chips for what is chosen, a capped
// result list, a shared Show more button and the arrow keys, with the stored order kept on save.
for (const engine of [undefined, webkit]) test('Shared channel picker: Show more, keys and Announcer save ' + (engine ? 'WebKit' : 'Chrome'), async t => {
  const { open } = await fixture(t, { engine });
  const p = await open(1440);
  await p.goto('/#announcer');
  await p.locator('#announcerView .ub-item-main').first().click();
  const picker = p.locator('#acChannelPicker .ch-picker');
  const chips = picker.locator('.ac-chip');
  await chips.first().waitFor();
  assert.deepEqual(await chips.allInnerTexts(), ['#general', '#announcements']);

  const input = picker.getByRole('combobox', { name: 'Text channels' });
  const listbox = picker.getByRole('listbox');
  const options = listbox.getByRole('option');
  const more = picker.locator('[data-ac-load-more]');
  await input.focus();
  assert.equal(await input.getAttribute('aria-expanded'), 'true');
  assert.equal(await options.count(), 50);
  assert.equal(await picker.locator('.ac-combo-more span').innerText(), '192 more');
  assert.equal(await more.innerText(), 'Show 50 more');
  assert.ok(await more.evaluate(el => el.matches('.tertiary-action') && !el.closest('[role="listbox"]')));

  await more.click();
  await p.mouse.move(0, 0); // a pointer resting on the list makes the option under it active
  assert.equal(await options.count(), 100);
  assert.ok(await input.evaluate(el => el === document.activeElement), 'Show more keeps focus in the search field');

  // Typing resets the batch; a query matching only chosen channels says so.
  await input.fill('genera');
  assert.equal(await picker.locator('.ac-combo-empty').innerText(), 'Already selected');
  await input.fill('');
  assert.equal(await options.count(), 50);

  // Arrowing past the last result reveals the next batch and keeps the active option visible.
  for (let i = 0; i < 51; i++) await input.press('ArrowDown');
  assert.equal(await options.count(), 100);
  const active = listbox.locator('.ac-combo-option.is-active');
  assert.equal(await active.getAttribute('data-index'), '50');
  const added = (await active.innerText()).trim();
  await input.press('Enter');
  assert.deepEqual(await chips.allInnerTexts(), ['#general', '#announcements', added]);

  // Removing a chip and saving posts the stored order, with the new channel last.
  await chips.first().getByRole('button').click();
  await input.press('Escape');
  assert.equal(await input.getAttribute('aria-expanded'), 'false');
  const [upsert] = await Promise.all([
    p.waitForRequest(r => r.url().endsWith('/api/announcer/config/upsert')),
    p.locator('#announcerEditorSave').click()
  ]);
  assert.deepEqual(upsert.postDataJSON().config.textChannels, ['announcements', added.replace(/^#/, '')]);
  assert.equal(upsert.headers()['x-admin-csrf'], 'preview-csrf-token', 'Writes carry the session CSRF token');
});

// A refused write shows people words: the caller's fallback, or the server's own message, never the raw JSON body.
for (const engine of [undefined, webkit]) test('Refused writes show a readable message ' + (engine ? 'WebKit' : 'Chrome'), async t => {
  const { open } = await fixture(t, { engine });
  const p = await open(1440);
  await p.goto('/#sweep');
  const scan = p.locator('#sweepScan');
  await scan.waitFor();
  p.writeStatus = 503;
  await scan.click();
  await p.waitForSelector('#message.error');
  assert.equal(await p.innerText('#message'), 'Scan failed.');
});
