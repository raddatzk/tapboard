# tapboard presets

Profiles for apps and extras for every app, kept by the tapboard community. The app fetches this
folder's catalog from GitHub when it starts (Settings → General → "Get new presets from GitHub"), so
a merged preset reaches everyone without a new release. A copy from build time ships inside the app
for when GitHub can't be reached. In the app: **Open tapboard… → Presets**.

## One folder per preset

```
presets/
  index.json                ← generated, don't edit by hand
  davinci-resolve/
    davinci-resolve.yaml    ← the profile
  pomodoro/
    pomodoro.yaml
    pomodoro.js             ← a script the profile loads with `jsFile:`
```

- The folder name is the preset's id: lower-case letters, digits, `-`, `_` and `.`; file names follow
  the same rule. Each folder holds exactly one `.yaml` profile and the `.js` files it loads with
  `jsFile:`. Nothing else is downloaded.
- The **first comment line** is what the gallery shows: `# Name: what it does, in one sentence.`
- `match:` lists the apps' bundle identifiers (find one with `osascript -e 'id of app "Name"'`), or
  `["*"]` for an extra that applies in every app.
- The profile format is described in [docs/CONCEPT.md](../docs/CONCEPT.md) ("Profile format").
- Give shell commands, scripts and keys that don't explain themselves a `name:`
  (`{ shell: "…", name: "Toggle light" }`): the app shows it when the action runs. Keys listed in
  `_app-shortcuts/` or common to every app (copy, undo) don't need one; the app knows their names,
  in the Mac's language too.
- A preset must read without warnings. Keep it to what most people of that app would want;
  personal setups belong in your own profiles folder.

## Lists next to the presets

Folders starting with `_` are not presets but lists the app reads from the same catalog:

- `_app-shortcuts/<app>.yaml` – keys an app's people use, offered first in the action library while
  editing a profile for that app. One file per app (or family of apps):

  ```yaml
  # DaVinci Resolve: playback, marks and cuts, offered first in the action library.
  apps: [com.blackmagic-design.DaVinciResolve, com.blackmagic-design.DaVinciResolveLite]
  shortcuts:
    - { name: "Blade", key: "cmd+b" }
  ```

  Keys are written like in profiles (`shift+cmd+t`, `left`, `f5`). Use the app's own names for its
  commands, and its default keys, not your own.

  A name may come in several languages, English required: `name: { en: "Blade", de: "Schneiden" }`.
  The app shows the one for the Mac's language and falls back to English. Use the names the app
  itself shows in that language.
- `_conflicts/tools.yaml` – other apps that read the trackpad or move the pointer. While one runs,
  onboarding and Settings → Diagnostics warn about double actions. A name matches a running app with
  exactly that name, or whose bundle identifier has it as one part.

`make presets` checks these too (no unknown keys, every key readable) and lists them in `index.json`.

## Keys on every keyboard

Keys are written by the character they type (`cmd+z`), and tapboard finds that character on the
Mac's keyboard layout (on a German keyboard `z` sits where US has `y`). `[`, `]`, `\` and the
backtick need option on German, French, Spanish and Nordic layouts, and not every app takes them that
way, so prefer keys that work everywhere, such as arrows (`cmd+left` for back in browsers).
`make presets` prints a note for each of them. Don't click menu items by their title in AppleScript:
titles change with the app's language.

## Code in presets

Presets can run shell commands (`zsh:`), AppleScript (`osascript:`) and JavaScript (`js:`,
`jsFile:`). The catalog marks such presets, and the app shows every command before one is added.
Reviewers read every line of code in a pull request; prefer key presses, Shortcuts and URLs where
they do the job.

## Adding or changing a preset

1. Make the profile in the app (Open tapboard… → + → New Profile for an App), try it, then copy its
   file from the profiles folder (folder button at the bottom of the sidebar) into a new folder here.
2. Run `make presets`: it checks every preset and writes `index.json` (the names, apps, files and
   SHA-256 hashes the app uses to fetch and verify them).
3. Run `make test` (it fails when `index.json` is out of date) and open a pull request.

## How the app uses the catalog

- At start it fetches `index.json` from the `main` branch, then each preset whose hash changed, and
  checks every file against the hash before it keeps it (in Application Support). A preset that
  fails the check falls back to the copy in the app. Only these files are requested; nothing about
  the user is sent.
- Adding a preset switches it on; its files are not copied. It follows the catalog, or holds one
  version if the user chooses "Hold This Version" (then the gallery offers **Update**).
- Changing a zone of a preset writes a profile of the user's own with `extends: preset:<id>` and
  only the changed zones. Updates still reach every other zone. When an update changes a zone the
  user changed too, the app shows both and asks which to keep.
- So keep changes to a preset focused: every zone you change may reach someone who changed that
  zone themselves and has to choose.
