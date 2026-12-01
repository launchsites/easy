# Easy’s local fallback fonts

Easy bundles these fonts under the [SIL Open Font License 1.1](OFL.txt). The font files retain their original copyright and license records.

- The Noto Sans fonts are from Debian’s `fonts-noto-core` package, version `20201225-2`. They are copyright Google Inc. and Google LLC, 2010–2020. Easy repackages the regular faces as WOFF2. [Noto fonts](https://github.com/notofonts/notofonts.github.io)
- Easy CJK Fallback derives from the regular Japanese face in Debian’s `fonts-noto-cjk` package, version `1:20240730+repack1-1`. It is copyright Adobe, 2014–2021. The subset keeps the basic unified ideographs, compatibility ideographs, kana, Hangul, and their everyday punctuation and width variants. [Noto CJK](https://github.com/notofonts/noto-cjk)
- Easy Color Emoji derives from the full Google Fonts Noto Color Emoji v50 font, copyright Google Inc., 2022. Easy retains the COLRv1 paints and drops the alternate SVG table for CanvasKit. The source font SHA-256 is `4ef9eded85340042ca294f99d5102a7db26d690f6a5edb952395458ee3580600`. [Source font](https://fonts.gstatic.com/s/notocoloremoji/v50/Yq6P-KqIXTD0t4D9z1ESnKM3-HpFab4.ttf) · [Noto Emoji](https://github.com/googlefonts/noto-emoji)

The browser loads these fonts from Easy’s own origin after the first frame. The offline cache keeps them available on reload. Characters outside the bundled coverage stay in the original text and can still be saved, selected, or exported.
