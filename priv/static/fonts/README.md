# Fonts

The interface typefaces, served from this directory instead of Google
Fonts (task 037): no third-party request on page load, no CSP exception,
and the interface keeps its fonts without outside network access.

Every file is an unmodified `woff2` from the project's official release —
no subsetting, no conversion. Each covers Latin and Cyrillic, including
the Ukrainian `ґ є і ї` (checked against the `cmap` of every file).

Both families are licensed under the SIL Open Font License 1.1, which
requires the license to travel with the fonts: the full texts, exactly
as the projects publish them, are `OFL-IBM-Plex-Sans.txt` and
`OFL-Spectral.txt` next to this file.

## IBM Plex Sans

- Project: https://github.com/IBM/plex
- Release: `@ibm/plex-sans@1.3.6` (font version 3.006),
  https://github.com/IBM/plex/releases/tag/%40ibm/plex-sans%401.3.6
- Archive: `ibm-plex-sans.zip`, sha256
  `a52bd405930040a6bfdb5c8aff67f1b7205538999986e2186d8f8895ca6a5de1`;
  files taken from `ibm-plex-sans/fonts/complete/woff2/`
- License: `OFL-IBM-Plex-Sans.txt` (from the same directory of the
  archive), Copyright © 2017 IBM Corp., Reserved Font Name "Plex"

| File | Style | sha256 |
|---|---|---|
| `IBMPlexSans-Regular.woff2` | 400 | `78efbe80177406a1b80d5925e706e3366290bf0d5309d7b0bd2d7f0d607f3c4c` |
| `IBMPlexSans-Italic.woff2` | 400 italic | `5eeffbe5e6de923ce1ae2d1fa4d3986cfeb2433770b3cb44ad31fdbaf6443c62` |
| `IBMPlexSans-Medium.woff2` | 500 | `0497fab52b9c10f9efbec00be509b16d449a1e277098f03af929ef1e7cbddb54` |
| `IBMPlexSans-SemiBold.woff2` | 600 | `0fe2655c3c88b0b4c578b0046333fde7fb60d18419b9d07b4a1e115ac893e7f6` |
| `OFL-IBM-Plex-Sans.txt` | license | `91c25c350d3cac39da2736d74f7ba37ef648f5237a4e330a240615bc8d8c4360` |

## Spectral

- Project: https://github.com/productiontype/Spectral (Production Type)
- Version: 2.005. The project publishes no release archives; the
  built webfonts live in the repository itself. Files taken from
  `fonts/webfonts/` at commit `dbc06862d7030eedb1b01b60cdad8f6102f4ddfa`
- License: `OFL-Spectral.txt` (`ofl.txt` at the same commit),
  Copyright 2017 The Spectral Project Authors

| File | Style | sha256 |
|---|---|---|
| `Spectral-Medium.woff2` | 500 | `b37cc7323297963b97274394e2f106aee5f7307282560959532d965f85f409ae` |
| `Spectral-Italic.woff2` | 400 italic | `d45faab3fee201166b3b89b3c2765aba3ef7d6faf75f89a4c82cac37ccf44c82` |
| `Spectral-MediumItalic.woff2` | 500 italic | `65106260fa123895d37fbfbda89b7055c7ebd50dbe7ba59d1bcd8dd58d9af526` |
| `OFL-Spectral.txt` | license | `6df9374cc60c5b64f15280ff4cc43596f0dbcafb46d3bbfd48385f5f78da60f2` |

## Checking

    shasum -a 256 priv/static/fonts/*.woff2 priv/static/fonts/*.txt
