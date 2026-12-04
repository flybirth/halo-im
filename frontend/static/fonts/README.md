# LINKX product fonts

All font assets are bundled locally for H5, Android and iOS. Runtime font CDN requests are not allowed.

- Geist Sans: <https://github.com/vercel/geist-font>, variable weight 100–900, SIL OFL 1.1.
- Chakra Petch: <https://github.com/google/fonts/tree/main/ofl/chakrapetch>, weights 400 and 500, SIL OFL 1.1.
- Noto Sans SC: <https://github.com/google/fonts/tree/main/ofl/notosanssc>, variable weight 400–900, SIL OFL 1.1.

`npm run fonts:sync` refreshes the official assets. Noto Sans SC is stored in Unicode-range WOFF2 subsets so clients only load the glyph ranges used on the current screen.
