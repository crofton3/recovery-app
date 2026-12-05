# Achilles

A free iPhone app for tracking recovery from Achilles surgery, all in one place.

<p align="center">
  <img src="docs/public/screenshots/today.png" width="19%" alt="Today: WHOOP rings, nutrition and water" />
  <img src="docs/public/screenshots/train.png" width="19%" alt="Train: session logger with PR badges" />
  <img src="docs/public/screenshots/achilles.png" width="19%" alt="Achilles: rehab phase and milestones" />
  <img src="docs/public/screenshots/fuel.png" width="19%" alt="Fuel: food entry and totals" />
  <img src="docs/public/screenshots/trends.png" width="19%" alt="Trends: WHOOP charts" />
</p>

<p align="center"><sub>Screenshots use made-up demo data.</sub></p>

## Why I made it

After surgery I wanted one spot for everything I was trying to keep track of: where I am in rehab, which milestones I've hit, how my pain and swelling are trending, how strong and mobile each side is, what I lifted, what I ate, and how my body is recovering according to my WHOOP or Apple Watch.

Every app I looked at did one of those things, or wanted a subscription to do several. I wanted something free that tracks my recovery and milestones together, so I built it.

## What it does

- **Today:** recovery, strain and sleep as activity rings, from WHOOP or Apple Health, plus calories, protein, water, today's workout and a daily pain and swelling check.
- **Train:** a session logger with last-time values and PR badges, a weekly schedule with planned sets and reps, and a GPS run tracker with run/walk intervals and voice cues.
- **Achilles:** rehab phase, milestone checklist, pain and swelling trend, left and right strength and range of motion, and a PT log.
- **Fuel:** quick food entry, an end-of-day total, and daily targets.
- **Trends:** recovery, sleep, load and HRV charts, recovery against training days, walking asymmetry through rehab, and body weight and waist.
- **Apple Health:** reads your Watch data into its own Readiness and Load scores, and copies food, water, check-ins, runs and lifts back into Health.

It's built for one person on one iPhone. There are no accounts, no ads and no analytics. Your data lives in your own free database.

## Setup and docs

Everything about setting it up, connecting WHOOP or Apple Health, and how it works is in the docs site in [`docs/`](docs). Start with [Getting started](docs/content/getting-started.mdx).

## A few honest notes

- It's a personal project. I use it and fix what breaks, and it may not fit your recovery.
- It isn't medical advice or a medical device. Follow your surgeon and physical therapist.
- The database has no sign-in yet. Read the [security notes](docs/content/security.mdx) before storing anything you care about.
- The rehab phases and milestones are placeholders. Replace them with your own plan.

## Built with

SwiftUI and Swift Charts, HealthKit, Supabase, and the WHOOP API.

## License

[MIT](LICENSE)
