# Margin

A private library for all your notes: books with chapters and annotated PDFs, videos with timed notes, coding problems (first try, thinking, solution), pages about anything, and links between any of them. Use it to study, work, read, or keep whatever you want to remember.

## Run it on your Mac

```bash
npm install
npm run dev
```

Open http://localhost:5173. Local data lives in `.cloudflare/state`; deleting that folder deletes it. Search uses keywords locally. Search by meaning, handwriting reading and "Ask my notes" need Workers AI, so they turn on once deployed.

It is live at https://notes.ankitkr.com. To publish changes, see below.

## Put it on Cloudflare (once)

The database, files and search index are called `interview-prep`, the project's first name. Renaming them would mean moving every note, so they stay.

1. `npx cf auth login`
2. `npx cf d1 create --name interview-prep`, then paste the id it prints into `DATABASE_ID` in `cloudflare.config.ts`
3. `npx cf r2 buckets create --name interview-prep-files`
4. `npx cf vectorize create --name interview-prep-entries --index-config-dimensions 1024 --index-config-metric cosine`
5. `npx cf d1 migrations apply <DATABASE_ID>`
6. Put `APP_PASSCODE=<a long passphrase>` in a file git ignores, such as `.env.production.local`, and run `npx cf deploy --secrets-file .env.production.local`

The deployed app refuses every request until `APP_PASSCODE` is set.

## Face ID and Touch ID

After signing in with the passcode, open Security and choose "Set up Face ID". The passcode stays as a backup.

A passkey only works on the web address where it was made, so passkeys made at the old `workers.dev` address don't work at `notes.ankitkr.com`.

To try the lock screen locally, put `APP_PASSCODE=anything` in `.env.locked` and run `npx cf dev --mode locked`.

## Working on it safely

Build and try things locally (`npm run dev`, Margin Local). Your real notes are only online, and publishing moves code, never notes.

| Command                                | What it does                                                                                                                                  |
| -------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| `npm run publish -- "what changed"`    | Checks, tests and backs up first, and stops if any of that fails. Then publishes, confirms every note is still there, and rebuilds Margin.app |
| `npm run publish -- --check`           | The same checks and backup, without publishing                                                                                                |
| `npm run backup`                       | Copies all online notes, PDFs and pictures to `~/Margin Backups`                                                                              |
| `npm run restore -- "<backup folder>"` | Shows what a backup would put back. Add `--yes` to do it. Only adds what's missing                                                            |

Add `--local` to back up or restore the local library.

- Always publish with this command, not `cf deploy`, or there's no backup.
- Files in `migrations/` may only add things. Publishing refuses ones that drop, rename or rewrite.
- Deleted things stay in the Trash for 30 days, then are removed for good every night.
- Backups leave out sign-in keys. After a full loss, sign in with the passcode and set up Face ID again.

## Mac app

`mac/build.sh` builds two separate apps, each the same library as its website plus capture from any app:

- `Margin.app` is the real one, connected to the online address.
- `Margin Local.app` is for development, connected to `npm run dev`. Its data, settings, permissions and shortcuts (⌃⌥⇧ instead of ⌃⌥) are its own.

Drag Margin to Applications before turning on "Open when I log in".

- Open a page and press "Capture here". Highlights, screenshots and (if you turn it on) anything you copy go there until you change it.
- Margin opens with Touch ID or your Mac password (Settings, Security). It's off by default in Margin Local. It hides the window; it doesn't encrypt the offline copy on disk.
- Everything is written to `~/Library/Application Support/Margin Capture` (or `Margin Capture (local)`) first and synced afterwards, so you can create pages and capture offline.
- Put your passcode in Margin's Settings once to connect it.
- `open --env MARGIN_PROFILE=test mac/build/Margin.app` runs it with separate settings and a separate offline library. It still syncs to the address in its Settings.

## iPhone and iPad app

`ios/build.sh` makes the Xcode project and builds it. It needs [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) and iOS 26.1.

- The Debug build is **Margin Local** (connects to `npm run dev`, for the simulator). `ios/build.sh Release` is the real **Margin**. They can be installed side by side.
- It shares its engine with the Mac app: `engine/Core` (saving, syncing, formatting) and `engine/Shared` (words, colors, notes, lock). Its own screens are in `ios/Margin`, and "Share to Margin" is in `ios/Share`.
- Change `ios/project.yml`, not the Xcode project, which is made from it.

## Book search

Adding a book looks it up in Open Library (title, author, cover) and takes the chapters from the Library of Congress, or Open Library if it has none. Both are free and need no key. The server asks them, not your device; the Library of Congress only offers plain HTTP, and it's sent the title and author's surname.

## Words

Both apps take their names for things from `shared/words.json`. After changing it, run `npm run words` and rebuild the Mac app. The tests fail if the two differ or an old name comes back.

## Layout

- `src/` API (Hono on a Worker), sign-in, AI
- `web/` interface (React)
- `engine/` what the Mac and iPhone apps share (Swift); test with `swift test`
- `mac/` Mac app; test with `swift test`
- `ios/` iPhone and iPad app
- `shared/` words both apps and the website use
- `migrations/` database schema

`npm run check` and `npm test` check the code.
