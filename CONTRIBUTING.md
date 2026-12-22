# Working on Margin

- [Set up a new Mac](#set-up-a-new-mac)
- [Local and live](#local-and-live)
- [Make a change](#make-a-change)
- [Publish](#publish)
- [Back up and restore](#back-up-and-restore)
- [Security](#security)
- [The website and server](#the-website-and-server)
- [The Mac app](#the-mac-app)
- [The iPhone and iPad app](#the-iphone-and-ipad-app)
- [Words](#words)
- [Start your own copy on Cloudflare](#start-your-own-copy-on-cloudflare)

## Set up a new Mac

Only want to use Margin? Open https://notes.ankitkr.com and enter your passcode. The rest is for changing the code.

**1. Install the tools**

- [Node](https://nodejs.org) 24
- Xcode, from the App Store. Open it once so it finishes installing. Only the Mac and iPhone apps need it.
- XcodeGen, for the iPhone app: `brew install xcodegen`

**2. Get the code and run it**

```bash
git clone https://github.com/arre-ankit/margin.git
cd margin
npm install
npm run dev
```

Open http://localhost:5173. The library is empty, because notes are never in Git.

**3. Check that everything works**

```bash
npm run check
npm test
(cd packages/engine && swift test)
(cd apps/mac && swift test)
```

**4. Get ready to publish and back up**

- Sign in: `npx cf auth login`
- Create `apps/web/.env.production.local` with one line, `APP_PASSCODE=<your passcode>`. Publishing sends this passcode to the live app, so it has to be the one you already use. It's never in Git, so keep it in a password manager.
- Copy `~/Margin Backups` from the old Mac if you want the older backups too.
- Run `npm run publish -- --check`. It checks everything and makes a backup, but publishes nothing.

**5. Sign in to Xcode**

In Xcode's settings, add your Apple account, so the apps are signed with your certificate. Without one the Mac app still builds, but asks for its permissions again after every build.

## Local and live

|            | Local                             | Live                           |
| ---------- | --------------------------------- | ------------------------------ |
| Website    | http://localhost:5173             | https://notes.ankitkr.com      |
| Mac app    | Margin Local                      | Margin                         |
| iPhone app | Margin Local, blue icon           | Margin, yellow icon            |
| Notes      | test notes, only on this Mac      | your real notes, on Cloudflare |
| Changes    | as soon as you save (the website) | only when you publish          |

Try things in local. The two never share notes, so nothing you do there can touch the real ones.

Local notes are in `apps/web/.cloudflare/state`. Deleting that folder deletes them.

Locally, search matches words only. Search by meaning, reading handwriting and answers from your notes need Workers AI, so they run in the live app. `npm run dev:ai` turns them on locally, using your Cloudflare account.

## Make a change

1. Change it, and try it in local.
2. Run `npm run check` and `npm test`. For Swift, also run `swift test` in `packages/engine` and `apps/mac`. `npm run format` fixes formatting.
3. Commit one finished thing at a time.
4. Push to GitHub. This saves the code; it doesn't change the live app.
5. Publish when you want it live.

Commit titles follow [Conventional Commits](https://www.conventionalcommits.org): what kind of change, where, and what it does.

```
feat(web): add the PDF reader
fix(server): find books by their full title
refactor(engine): share the Mac app's engine
```

- **Kinds:** `feat` something new, `fix` a repair, `refactor` same behavior but tidier, `docs`, `test`, `chore` upkeep
- **Where:** `web`, `server`, `db`, `mac`, `ios`, `engine`, `scripts`. Leave it out when a change covers several.

Never commit passcodes, notes, `ddia/` or `skills/`. `.gitignore` already leaves them out.

## Publish

```bash
npm run publish -- "feat(web): what changed"
```

It stops at the first problem, in this order:

1. Refuses database changes that could lose notes
2. Runs every check and test
3. Backs up your real notes
4. Updates the live website and server
5. Confirms every note is still there
6. Marks the commit with a `published-` tag and rebuilds Margin for the Mac

Afterwards, quit and reopen Margin, and push the tag with `git push --tags`. The message is only used if there are changes you haven't committed.

- Always publish this way. `cf deploy` on its own skips the backup.
- Files in `apps/web/migrations/` may only add things. Never edit one that has been published; add a new one.
- The iPhone app isn't part of publishing. It's installed from Xcode.

## Back up and restore

| Command                                | What it does                                                                       |
| -------------------------------------- | ---------------------------------------------------------------------------------- |
| `npm run backup`                       | Copies all live notes, PDFs and pictures to `~/Margin Backups`                     |
| `npm run restore -- "<backup folder>"` | Shows what a backup would put back. Add `--yes` to do it. Only adds what's missing |

Add `--local` to either for the local library.

- Backups run when you publish or use the command, not on a schedule.
- They're only on this Mac, so copy `~/Margin Backups` somewhere else now and then.
- Each backup is a folder with the date, holding your notes. PDFs and pictures are in `files`, next to them, and shared by every backup. Keep them together.
- Deleted things stay in the Trash for 30 days, then are removed for good.
- Backups leave out Face ID and Touch ID keys. After a full loss, sign in with the passcode and set them up again.

## Security

Everything except signing in and out needs a sign-in. Until `APP_PASSCODE` is set, the live server refuses every request.

| What                         | Limit                                                                            |
| ---------------------------- | -------------------------------------------------------------------------------- |
| Wrong passcodes, one network | 5, then a 15-minute wait that doubles each time. The same wrong one counts once. |
| Wrong passcodes, everyone    | 50 a day, then only Face ID and devices already signed in                        |
| Uploads                      | 5 GB a day                                                                       |
| Questions to the AI          | 200 a day                                                                        |
| Pictures read by the AI      | 300 a day. After that they're saved, but not read.                               |
| Deleting for good            | 50 a day                                                                         |

Daily limits start again at midnight UTC, and are in `apps/web/server/limits.ts`. Sign-in limits are in `auth.ts`.

- **Sign out** ends that sign-in for good. **Sign out everywhere** ends all of them, but the Mac and iPhone apps remember the passcode and sign themselves back in.
- **To change the passcode,** edit `apps/web/.env.production.local` and publish. Every device is signed out and every Face ID on the website is removed. Then enter it once on each device. Notes saved meanwhile wait on the device.
- **If you lose a device,** change the passcode.
- Changes are only taken from Margin's own pages, so another website can't use your sign-in.

To try the lock locally, put `APP_PASSCODE=anything` in `apps/web/.env.locked` and run `npm run dev:locked`.

## The website and server

`apps/web` is published as one thing: `client/` is the interface (React), `server/` is the API (Hono on a Cloudflare Worker), and `migrations/` is the database.

- Face ID and Touch ID on the website only work at the address where they were set up.
- Adding a book looks it up in Open Library, and takes the chapters from the Library of Congress or Open Library. Both are free and need no key. The server asks them, not your device. The Library of Congress only offers plain HTTP, and it's sent the title and the author's surname.

## The Mac app

```bash
apps/mac/build.sh        # both apps
apps/mac/build.sh local  # only Margin Local
```

They're made in `apps/mac/build`. Drag Margin to Applications before turning on "Open when I log in". Publishing then updates it there.

- Put your passcode in Margin's Settings once to connect it.
- Margin Local has its own notes, settings, permissions and shortcuts: ⌃⌥⇧ instead of ⌃⌥.
- Notes waiting to be sent are in `~/Library/Application Support/Margin Capture`, or `Margin Capture (local)`.
- The Touch ID lock hides the window. It doesn't encrypt the offline copy.
- `apps/mac/Sources/Shared` is a link to `packages/engine/Shared`, because a Swift package can't use files outside its own folder.
- `open --env MARGIN_PROFILE=test apps/mac/build/Margin.app` runs it with separate settings and a separate offline copy. It still sends notes to the address in its Settings.

## The iPhone and iPad app

```bash
apps/ios/build.sh          # Margin Local, for the simulator
apps/ios/build.sh Release  # Margin, for the simulator
apps/ios/install.sh        # Margin, on your iPhone
```

**On your iPhone:** connect it by cable, unlock it, and run `install.sh`. It installs over the version that's there, so notes, settings and anything not synced yet stay. Don't delete the app to update it: that loses notes that haven't synced.

- The first time, turn on Developer Mode in Settings, Privacy & Security, then trust your Apple account in Settings, General, VPN & Device Management.
- With a free Apple account the app stops opening after 7 days. Run `install.sh` again and it carries on. A paid one lasts up to a year.

It needs iOS 26.1 or later. Margin Local only works in the simulator for now, because it looks for the local server on the same device.

- The screens are in `apps/ios/Margin`, and Share to Margin is in `apps/ios/Share`.
- Change `apps/ios/project.yml`, not the Xcode project. The project is made from it, so changes made in Xcode are lost.

## Words

Every app takes its names for things from `packages/words/words.json`. After changing it, run `npm run words` and rebuild the Mac and iPhone apps. The tests fail if they differ, or if an old name comes back.

## Start your own copy on Cloudflare

Margin is already set up at notes.ankitkr.com. This is only for making a second, separate one. Run these in `apps/web`.

The database, files and search index are called `interview-prep`, the project's first name. Renaming them would mean moving every note, so they stay.

1. `npx cf auth login`
2. `npx cf d1 create --name interview-prep`, then paste the id it prints into `DATABASE_ID` in `cloudflare.config.ts`
3. `npx cf r2 buckets create --name interview-prep-files`
4. `npx cf vectorize create --name interview-prep-entries --index-config-dimensions 1024 --index-config-metric cosine`
5. Change `domains` and the `triggers.fetch` address in `cloudflare.config.ts` to your own
6. `npx cf d1 migrations apply <DATABASE_ID>`
7. Put `APP_PASSCODE=<a long passphrase>` in `.env.production.local`, and run `npx cf deploy --secrets-file .env.production.local`
