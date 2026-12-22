# Margin

A private library for all your notes: books with chapters and annotated PDFs, videos with timed notes, coding problems (first try, thinking, solution), pages about anything, and links between any of them. Things you simply like (pictures, animations, links, videos, skills) have a side of their own, called Finds. Use it to study, work, read, or keep whatever you want to remember.

It runs as a website, a Mac app, and an iPhone and iPad app, all showing the same notes. The website is live at https://notes.ankitkr.com.

## Try it

```bash
npm install
npm run dev
```

Open http://localhost:5173. It starts with an empty library that stays on your Mac.

## What's where

```
apps/
  web/       the website (client/) and the server behind it (server/)
  mac/       the Mac app
  ios/       the iPhone and iPad app
packages/
  engine/    saving, syncing and screens shared by the Mac and iPhone apps
  words/     the names for things, shared by every app
scripts/     publish, back up, restore
```

## How it fits together

```
iPhone app    Mac app    Website
       \         |         /
             one server
            /          \
   D1: your notes    R2: PDFs and pictures
```

The Mac and iPhone apps save to the device first and send it afterwards, so they work offline.

[CONTRIBUTING.md](CONTRIBUTING.md) covers setting up a new Mac, building each app, publishing and backups.
