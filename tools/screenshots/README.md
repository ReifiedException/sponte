# README screenshots

`run.sh` regenerates the five pictures in `docs/images/` that the READMEs
show (task 042):

| File | Frame |
|---|---|
| `board-en.png`, `board-uk.png`, `board-ru.png` | the personal board, all four zones filled |
| `task-en.png` | a task page: picture, people, link, history |
| `graph-en.png` | the whole picture as a graph: a hard chain and a soft link |

```sh
tools/screenshots/run.sh
```

Run it from anywhere; it works from the repository root. It:

1. installs Playwright here (`npm ci`, the version pinned in
   `package-lock.json`) and its Chromium (`npx playwright install
   chromium`) — both are no-ops when already in place;
2. builds the assets (`mix assets.build`);
3. starts `server.exs` on port 4020 (`SHOTS_PORT` to change it) with its
   own database, `sponte_shots`, dropped and rebuilt every run, and a
   scenario written for the frames — one set of fictional people and
   tasks per interface language, dated relative to now;
4. signs in, shoots, and stops the server.

`sponte_dev` and port 4000 are never touched. A second run overwrites
the five files; the date in the frames is the date of the run, so the
pictures are not byte-for-byte reproducible and are not meant to be.

**Needs:** PostgreSQL running with the dev credentials, the project's
Elixir/Erlang (`.tool-versions`) and dependencies (`mix deps.get`), Node
with npm, `lsof`.

**The frame:** a window 1280 wide at density 2 (`SHOTS_SCALE` to lower
it if a picture grows past 400 KB), light theme, browser time zone
`Etc/UTC`, no scrollbars, caret or flash messages; the picture is the
page's content column. The shooting browser skips the app's CSP only to
inject that frame style. The task page is shot in a window taller than
the page, so that the sticky action bar stays after the history instead
of lying over it (follow-up 26).
