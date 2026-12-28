---
name: stream-prep
description: Prepare a YouTube live stream for Mostly Shipping - draft the title, description and thumbnail, give the Manage Broadcast settings and open the pre-stream checklist. Use when the user is going to stream or asks to prepare a stream.
---

# Stream prep

Files are next to this one. Run commands from the repository root.

## 1. Find out what the stream is about

If it was not given, ask what they will work on, and whether it is a real stream or a test.
They may point at a project to read (README, recent commits).

Everything written here ends up public. Use only what the user said or confirms: no secrets,
client or employer names, private repository names or unannounced features.

## 2. Draft the text

- Three titles, 70 characters at most, saying in plain words what gets built.
- A description: two to four lines on today's goal, the links, then the music credit,
  `Music: StreamBeats by Harris Heller (streambeats.com)`.
  - LinkedIn: https://www.linkedin.com/in/alexanderkadyrov
  - Threads: https://www.threads.com/@alexkadyrovcom
  - X: https://x.com/alexkadyrovcom
- A thumbnail headline of five words at most.

Let the user choose and edit before going on.

## 3. Make the thumbnail

```sh
python3 .claude/skills/stream-prep/make_thumbnail.py "Headline" --kicker "LIVE BUILD"
```

Look at the image before showing it: the headline must be readable and clear of the cat.
It is written to `D:\Videos\Thumbnails` and stays out of the repository.
`default-thumbnail.jpg` is the fallback when there is no time for a new one.

## 4. Save the Manage Broadcast settings

Write a draft JSON file in the scratchpad and save it:

```json
{
  "title": "...",
  "description": "...",
  "privacy": "private",
  "category": "Science & Technology",
  "thumbnail": "D:\\Videos\\Thumbnails\\....png"
}
```

```sh
python3 broadcast.py save DRAFT.json
```

`privacy` is `public` for a real stream, `private` or `unlisted` for a test. Optional fields:
`made_for_kids` (false), `latency` (normal), `dvr` (true).

It copies both into a dated folder under `D:\Videos\StreamSettings`. Give the user the command to
run from WSL with OBS closed. Manage Broadcast then opens pre-filled:

```sh
./streaming.sh 'D:\Videos\StreamSettings\<folder>'
```

They check the fields and click **Create broadcast and start streaming**.

Tell them that for a broadcast starting now, OBS forces auto-start and auto-stop on and hides
those boxes: that click goes live once the delay has passed, with no Go Live step. Adding
`'06 - Starting'` to the command starts on the Starting page with the mic muted, so there is
time to check.

The 30 s stream delay means chat replies reach viewers over half a minute late. It is also the
safety net: "Stop Streaming (discard delay)" drops what has not been sent yet.

## 5. Start OBS

The pre-stream and after-stream checks are in `checklist.html`; do not repeat them here.
Remind them of the command from step 4: `./streaming.sh` opens the checklist and YouTube
Studio in Edge, which no OBS scene captures, so do not open them separately.

## 6. Offer an announcement post

Only if they want one, and only if the Say42 tools are available: call `list_destinations`
and `get_brand_context`, then save a draft. Never schedule or publish without the user's
explicit approval of the final text and time.
