# SwiftBot Website

This folder contains the production website published at
[swiftbot.dev](https://swiftbot.dev).

## Structure

- `public/` is the static site deployed to GitHub Pages.
- `../docs/appcast.xml` is the live stable Sparkle feed, managed by ShipHook,
  and is what `SUFeedURL` resolves to. `../docs/release-notes/` holds the notes
  for ShipHook-published versions. Deployment overlays `docs/` onto `public/`,
  so the docs copy wins when both exist — which is why there is deliberately no
  `public/appcast.xml`.
- `public/beta/appcast.xml` is the live beta feed (currently an empty channel).
  `docs/` has no beta counterpart, so this file is served as-is.
- `public/release-notes/` contains the pre-ShipHook release-note archive
  (versions up to 1.22.5, plus older releases the docs copy does not carry).
- `public/help/` contains the help and knowledge-base pages.
- `styles/tailwind.src.css` contains the tracked Tailwind source.
- `tailwind.config.js` configures the generated Tailwind stylesheet.

## Editing

Most pages are plain HTML, CSS, and JavaScript. After changing Tailwind classes,
rebuild the generated stylesheet from the repository root.

```sh
npx --yes tailwindcss@3.4.19 -c Website/tailwind.config.js \
  -i Website/styles/tailwind.src.css \
  -o Website/public/assets/css/tailwind.css --minify
```

The config resolves HTML relative to its own directory. A compatibility list,
the dark selection and footer colours, and the HTML `hidden` attribute handling
reproduce the existing stylesheet byte for byte. Review those choices before
pruning utilities or adding a `.hidden` class. To check reproduction without
changing the site, select a temporary output with `-o` and compare it with
`Website/public/assets/css/tailwind.css` using `cmp`.

## Release ownership

ShipHook owns stable publishing at [swiftbot.dev/appcast.xml](https://swiftbot.dev/appcast.xml).
Leave the feeds and release metadata unchanged during ordinary website work.

The legacy Xcode tool supports explicit beta publishing only. Its wrapper
runs the standalone Swift source with Xcode's Swift toolchain. Run
`scripts/publish_sparkle_release.sh --help` for usage. Missing, repeated and
stable channels are rejected before packaging. For an authorised beta, use a
signed app or an archive with one top-level app, a matching marketing version
and a numeric build. Use a simple ZIP name containing letters, digits, dots,
hyphens or underscores. The origin must be a GitHub HTTPS or SSH remote.

**An authenticated GitHub CLI makes this a publishing command.** It creates
or updates the `v<version>-beta` prerelease and replaces a matching asset.
Without an authenticated CLI it only prepares local files. Check the asset
and signature before committing `public/beta/appcast.xml` and any
`public/beta/release-notes/<version>.html`. Sparkle follows the beta item's
explicit release notes link. The app's fallback for missing links still
points to the shared `/release-notes/` archive.

## Deployment

`.github/workflows/deploy-website.yml` overlays `docs/` release metadata onto
`Website/public/`, then uploads that merged folder as the GitHub Pages artifact
whenever website or docs files change on `main`. The published folder becomes
the domain root, so public URLs remain `/appcast.xml`, `/help/`, and
`/release-notes/`.
