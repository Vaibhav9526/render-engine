# HeyClicky public web styles

Captured on **2026-12-03 UTC** from the CSS for the website's launcher, cards and changelog. [Homepage](https://www.heyclicky.com/) · [Mac page](https://www.heyclicky.com/for-mac) · [Changelog](https://www.heyclicky.com/changelog) · [Shared stylesheet](https://www.heyclicky.com/_next/static/immutable/chunks/2zvm40gtcex2l.css) · [Mac and homepage stylesheet](https://www.heyclicky.com/_next/static/immutable/chunks/27xnh_zcnzfgu.css) · [Changelog stylesheet](https://www.heyclicky.com/_next/static/immutable/chunks/1j1qsxijdzkx-.css)

## Fonts

| CSS family | Declaration | Use and licence |
| --- | --- | --- |
| Inter | Normal variable, 100–900 | Primary text through `--font-inter`, with a metrics-adjusted Arial fallback. [SIL OFL 1.1](../assets/reference/fonts/Inter-OFL.txt) · [Latin WOFF2](https://www.heyclicky.com/_next/static/immutable/media/83afe278b6a6bb3c-s.p.45535valc9rzk.woff2) |
| Geist Mono | Normal variable, 100–900 | Builder pricing title, copy and button through `--font-geist-mono`. [SIL OFL 1.1](../assets/reference/fonts/Geist-Mono-OFL.txt) · [Latin WOFF2](https://www.heyclicky.com/_next/static/immutable/media/797e433ab948586e-s.p.1v5bejj26fx9h.woff2) |
| Instrument Serif | Italic, 400 | Preloaded and exposed through `--font-instrument-serif`. I found no authored use in the inspected landing page and changelog rules. [SIL OFL 1.1](../assets/reference/fonts/Instrument-Serif-OFL.txt) · [Latin WOFF2](https://www.heyclicky.com/_next/static/immutable/media/7ebf22b5a21034f8-s.p.3strvg7o-g5v2.woff2) |
| System stacks | `-apple-system`, BlinkMacSystemFont, Segoe UI, Roboto, Helvetica Neue, Noto Sans and Arial, plus the generic and emoji fallbacks. The monospace stack starts with `ui-monospace`, SFMono-Regular and Menlo. | CSS fallback names. The site supplies no corresponding webfont binaries. |

The [provenance inventory](../assets/reference/PROVENANCE.md) lists all 15 WOFF2 subset URLs and their licence texts. Native ORE status text uses the system sans with CSS-inspired tracking. The WOFF2 files are web references.

## Colours

The application styles in these bundles assign colour values directly in component rules. The names in this table are CSS selectors or property descriptions.

| Surface or rule | Exact CSS values |
| --- | --- |
| Page and sticky menu | `html,body` text `#000`, surface `#f5f5f5`. `.menubar` surface `#f5f5f5`, divider `#0000000d`, menu text `#0000008c`, active and brand text `#000` |
| Hero and FAQ text | Headline and subtitle `#000`. FAQ card `#fff`, question `#000`, answer `#00000080` |
| Mac download `.btn.mac` | `linear-gradient(#edf4ff 0%, #d6e7ff 18%, #a2c7ff 50%, #99cbf8 80%, #a2d2f7 100%)`, border `#221898`, text `#000` |
| Windows download `.btn.os-win` | `linear-gradient(#fbfbfb 0%, #ededed 42%, #e4e4e4 100%)`, border `#626262`, text `#000` |
| Pricing card `.pr-card` | `linear-gradient(#ffffff4d 0%, #e7e7e74d 42%, #fbfbfb4d 100%)`. The pro card adds `linear-gradient(#0f7fff99 0%, #0f7fff00 40%)` above it |
| Manifesto `.doc` | Background `#fff`, prose `#00000080`, highlighted text `#000` over `#feea3d59` |
| Changelog version and selected tab | `linear-gradient(#d6e6ff 0%, #9ec5ff 42%, #d2f1f7 100%)`, border `#221898`, text `#000` |
| Changelog neutral tab and app-version chip | `linear-gradient(#fff 0%, #e7e7e7 42%, #fbfbfb 100%)`, border `#0000004d`, text `#000000b3` |
| Changelog copy | Headline `#000`, intro `#0009`, list copy `#000000b3`, list lead `#000000d9`, date and captions `#0006`, group heading and labels `#00000073` |
| Changelog media and play overlay | Media matte `#eef0f2`, border `#00000014`, play text and triangle `#fff`, progress track `#ffffff40`, progress fill `#fff` |
| SVG marks | Header mark `#000` stroke at `3` SVG units. Light favicon `#000` fill, dark favicon `#fff` fill |

## Type scale

Sizes and tracking are CSS pixels except where shown. Line height is unitless. Smaller values come from the site's mobile rules.

| Selector | Desktop size / mobile size | Weight | Line height | Tracking desktop / mobile |
| --- | --- | --- | --- | --- |
| `.headline` | 88 / 56 | 500 | 1.1 | −2.64 / −0.03em |
| `.subtitle` | 20 / 18 | 400 | 1.5 | −0.60 / −0.54 |
| `.menubar .menu-items` | 14 | Default, brand 500 | 1 | −0.42 |
| `.btn` | 18 | 500 | Inherited | −0.54 |
| `.btn-sub` | 12 | 400 | Inherited | −0.36 |
| `.manifesto .doc .txt` | 20, desktop base | 400 | 1.5 | −0.60 |
| `.pr-title` | 56 / 36 | 500 | 1.2 | −1.68 / −1.08 |
| `.pr-sub` | 20 / 17 | 400 | 1.5 | −0.60 / −0.51 |
| `.pr-price-char` | 56 / 44 | 500 | 1 | −1.68 / −1.32 |
| `.pr-card-title` | 28, desktop base | 500 | 1 | −0.84 |
| `.faq-title` | 56 / 36 | 500 | 1.2 / 1.1 | −1.68 / −1.08 |
| `.faq-q` | 20 / 18 | 500 | 1 / 1.2 | −0.60 |
| `.faq-a` | 16 / 15 | 400 | 1.5 | −0.48 |
| `.cl-title` | 26 | 500 | 1.2 | −0.78 |
| `.cl-intro` | 17 | Inherited | 1.55 | −0.40 |
| `.cl-items li` | 16 | Default, lead 500 | 1.55 | −0.40 |
| `.cl-version`, `.cl-date`, `.cl-media figcaption` | 13, 14, 13 | Chip 500, others inherited | Inherited | −0.39, −0.42, −0.39 |
| `.cl-group-head`, `.cl-reqs-label` | 12, 11 | 600 | Inherited | +0.40, +0.30 |

## Cursor and logo

The header SVG has a 48 × 31 viewBox and renders at 54 × 35 px on desktop, or 44 × 28.4 px in the mobile menu. CSS swaps its normal and closed-eye paths on a 7-second loop. The changelog's media hover hides the system pointer while the play control follows it. The triangle inside that control is a 20 × 20 SVG. I found no standalone app cursor or cursor diagram in the inspected pages and styles. [Public header art](https://www.heyclicky.com/) · [Play triangle](https://www.heyclicky.com/assets/play-tri.svg)

ORE uses the favicon geometry in its menu bar and the two header-logo poses in its notch. The Metal guide reuses the public play triangle as a blue follower accent. ORE retains its own hotspot and guidance timing.
