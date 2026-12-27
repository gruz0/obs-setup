# Working in this repo

- **Work on a branch,** never directly on `master`.
- **Don't commit until the result has been seen and approved.** For anything visual, show
  the rendered images or pages first. Commit only when asked.
- **Never `git push`.** The owner pushes.
- **This repo is public.** Before committing, check for secrets and private details in
  files and screenshots. The streaming profile's `basic.ini` holds the YouTube login: never
  print that file or its `[YouTube]` section.
- **Change the live OBS config only with OBS closed,** or OBS overwrites it on exit. Lua and
  PowerShell scripts can be copied while it runs.
- `TODO.md` is a local, untracked list. Keep it up to date, but don't commit it.
