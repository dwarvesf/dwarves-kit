# Verification: fix-figures-keychain

Figure rendering started its browser without the mock keychain flags, and the figure test knew only Chrome and Edge, so a host with Helium and no Chrome rendered with Edge. Under a temporary HOME, macOS then raised a keychain dialog (reported by the operator; not reproduced here).

## Cause and fix
| Cause | Fix |
|---|---|
| `lib/system-design/shots.mjs` passed no keychain flags | adds `--use-mock-keychain --password-store=basic` |
| `tests/test-doc-figures.sh` had its own two-entry browser list | reads the list from `shots.mjs` (Chrome, Helium, Chromium, Brave, Edge) |

Every browser start found in the repo:

| Start | Keychain flags |
|---|---|
| `lib/system-design/shots.mjs` | missing before, added here |
| `lib/proof-capture/bin/proof-capture` | already passed, asserted by its own suite. Its own discovery list has no Helium, so with no browser named it can pick Edge (with both flags); unchanged here |
| `lib/ui-verify/run.mjs` (Playwright `chromium.launch`) | already passed by Playwright 1.65.1 default switches; read in the installed bundle, `ignoreDefaultArgs` not used |
| late-helper wrapper in `tests/test-doc-figures.sh` | execs the browser with the argv `shots.mjs` built |

## Green run
```
Command: CHROME=/nonexistent bin/test-affected --no-cache
Exit: 0
Output:
test-affected: 2 to run, 4 at a time
PASS tests/test-doc-figures.sh
PASS tests/test-system-design.sh
test-affected: 2 selected, 2 pass, 0 cached, 0 fail, 0 timeout, 0 uncovered
Verdict: PASS
```

`CHROME=/nonexistent` makes the suite skip its real renders, so only the stub browser ran (36 passed, 0 failed).

One real render, Helium under a temporary HOME:
```
Command: env HOME=<scratch> CHROME=/Applications/Helium.app/Contents/MacOS/Helium DOC_FIGURES_ROOT=<scratch>/real bash lib/system-design/doc-figures render
Exit: 0
Output:
rendered 1 png figures into <scratch>/real/docs/figures
tiny-flow.png: PNG image data, 1876 x 376, 8-bit/color RGB, non-interlaced
Verdict: PASS
```

The browser pick, run alone on this host (the `browsers=` line and the loop taken from the test, no browser started):
```
Command: bash -c '<browsers= line and while loop from tests/test-doc-figures.sh>; echo "picked: $chrome"'
Exit: 0
Output:
picked: /Applications/Helium.app/Contents/MacOS/Helium
Verdict: PASS
```

## Negative control
Before the edit, a stub set as `CHROME` recorded this argv from the unchanged `shots.mjs` (neither flag):
```
--headless=new --remote-debugging-port=0 --no-first-run --disable-gpu --disable-sync --disable-extensions --hide-scrollbars --user-data-dir=<tmp> about:blank
```

Flags removed:
```
Command: bash lib/gate/negctl.sh "$PWD" "CHROME=/nonexistent bash tests/test-doc-figures.sh" "sed -i.bak \"s/ '--use-mock-keychain', '--password-store=basic',//\" lib/system-design/shots.mjs && rm lib/system-design/shots.mjs.bak"
Exit: 1
Output:
  FAIL shots.mjs starts the browser with --use-mock-keychain
  FAIL shots.mjs starts the browser with --password-store=basic
doc-figures: 34 passed, 2 failed (36 checks)
Verdict: PASS (red under the mutation, green after restore)
```

Helium entry removed from the list:
```
Command: bash lib/gate/negctl.sh "$PWD" "CHROME=/nonexistent bash tests/test-doc-figures.sh" "sed -i.bak \"/Helium.app\\/Contents/d\" lib/system-design/shots.mjs && rm lib/system-design/shots.mjs.bak"
Exit: 1
Output:
  FAIL the shots.mjs browser list tries Helium before Edge
doc-figures: 35 passed, 1 failed (36 checks)
Verdict: PASS (red under the mutation, green after restore)
```

## Not proven
- Nobody watched the screen, so the absence of the dialog is not observed. The argv is what is proven.
- The real renders inside `tests/test-doc-figures.sh` did not run on this host.
- Edge was not started.
