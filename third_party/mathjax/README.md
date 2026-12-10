# Offline mathematical typesetting

The app vendors MathJax **4.1.3** and `@mathjax/mathjax-newcm-font` **4.1.3** under
`entry/src/main/resources/rawfile/mathjax/`. Both npm packages declare Apache-2.0.
The complete license is available in `rawfile/open-source/mathjax.txt` and the
app's open-source notices.

The runtime contains `startup.js`, `core.js`, the TeX base input, the AMS and
newcommand dependency, SVG output, and New Computer Modern SVG font data
including all 40 dynamic font-data modules. No CDN, remote font, speech worker,
or external page is used. Original distribution JavaScript is kept unchanged.
`index.html` is the app's local host: it sets explicit colors and dimensions,
and converts SVG text nodes to embedded, 3x-resolution glyph images because
the native SVG decoder does not paint those nodes. Mathematical paths remain
vector graphics.

To refresh the vendor files, obtain the two exact-version archives with
`npm pack mathjax@4.1.3` and `npm pack @mathjax/mathjax-newcm-font@4.1.3` in a
temporary directory. Copy only the components listed above and the font package's
`svg.js` and `svg/dynamic/*.js`; preserve the app-specific `index.html`. Recheck
package licenses, all local dependency paths and native rendering before changing
the pinned versions.

The supported language is mathematical TeX/AMS notation, not complete LaTeX
documents or arbitrary packages. Unknown commands, custom definitions and
external-resource commands fall back to the original source. Individual formulas
are limited to 8,192 logical pixels per side and four million logical pixels in
total; oversized output also falls back to source before native image decoding. Rendering does not
alter stored messages or inference inputs. Chat and share cards consume the same
typesetter, with width-specific layout for display formulas.

Run `scripts/test_math_rendering.cjs` for delimiter, Markdown, streaming,
selection-offset and local-asset checks. Real-device acceptance must also cover
Chinese text, nested fractions, integrals, matrices, mathematical line breaks,
wide-matrix scrolling, Light/Dark share previews and saved images. The engine's
first-use memory and time costs should be measured with formulas present;
conversations without formulas do not mount the Web typesetter.
