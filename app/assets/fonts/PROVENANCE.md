# Bundled font sources

Downloaded from the official Google Fonts repository on 2026-10-18. These are
the same font families required by the existing LINKX product specification,
in native TTF form (the legacy web client uses WOFF2 subsets). No runtime font
downloads are used. Full OFL 1.1 license texts are included in this directory.

| File | Official source | SHA-256 |
| --- | --- | --- |
| Geist.ttf | https://github.com/google/fonts/blob/main/ofl/geist/Geist%5Bwght%5D.ttf | 73894e0448cae90a92b6c2f8732b7bb9acb7b94c418bff559dad4a18e1de9659 |
| NotoSansSC.ttf | https://github.com/google/fonts/blob/main/ofl/notosanssc/NotoSansSC%5Bwght%5D.ttf | a3041811a78c361b1de50f953c805e0244951c21c5bd412f7232ef0d899af0da |
| ChakraPetch-Regular.ttf | https://github.com/google/fonts/blob/main/ofl/chakrapetch/ChakraPetch-Regular.ttf | 98fcd638baa5c81ff0316b7538ce330ee3b23b1302726de3526d5933a8ecf986 |
| ChakraPetch-Medium.ttf | https://github.com/google/fonts/blob/main/ofl/chakrapetch/ChakraPetch-Medium.ttf | d480f4f97405fac3600652e2e14fd0b14339031c0af4da11582994878f04d919 |

Required weights: Geist Sans / Noto Sans SC 400, 500, 600, 900;
Chakra Petch 400, 500. The full Chinese variable font is deliberately bundled
for offline native rendering, rather than downloading web subsets on demand.
