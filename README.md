# maimoni

Monthly BRL → EUR budget, replacing the `Financeiro.xlsx` workbook.
Each month is a copy of a template: fixed values carry over, variable ones (credit-card bills, energy…) are flagged for review, BRL net is converted at the live EUR→BRL rate and whatever EUR is left becomes a daily allowance for the rest of the month.

```
apps/frontend     Nuxt 4 + Nuxt UI 4 (client-rendered SPA, proxies /api/** to the backend)
apps/backend      Hono on Bun, Drizzle ORM + Postgres, Zod 4 validation
packages/shared   Zod schemas, API types and the month calculations used by both sides
docs/             API contract and design decisions
.mise/tasks       All project tasks (mise run <task>)
```

## Installing the mobile app

- **Android**: add `https://github.com/roziscoding/maimoni` to [Obtainium](https://obtainium.imranr.dev), which installs the APK from the GitHub releases and keeps it updated. Every release so far is a pre-release, so turn on ***Include prereleases*** when adding the app.
- **iOS**: there is no public build. [Open an issue](https://github.com/roziscoding/maimoni/issues/new) asking for access and it will be considered case by case.

## Requirements

[mise](https://mise.jdx.dev) (installs Bun 1.4.2 from `mise.toml`), Docker with Compose.

## Getting started

```sh
mise install          # tools
mise run dev          # builds and runs the dev stack on http://app.maimoni.localhost
```

`dev` runs the apps in Docker under [Compose Watch](https://docs.docker.com/compose/how-tos/file-watch/): saved files are synced into the containers, so the backend restarts and Nuxt hot-reloads, and a changed `package.json`, `bun.lock` or Dockerfile rebuilds the image. The individual `dev:backend` and `dev:frontend` tasks run the apps directly on the host instead, on ports `3001` and `3000`, with the stack's Postgres. Run them together: the frontend on the host proxies to `localhost:3001`, which the stack's backend doesn't publish.

`mise.toml` holds the local defaults, so a `.env` file is optional; create one from `.env.example` only to override them.

## Running everything in Docker

There are two Compose files:

- **`compose.dev.yaml`** is used by the development, database and log tasks. It builds the `dev` targets, which copy `apps/*` and `packages/shared` into the image, and its watch rules keep them in sync with the host. A stack started without watch keeps running the code it was built with. The backend container also reads `apps/backend/.env` when the file exists (gitignored), which is where optional settings such as the Google and Apple keys go; variables set on the host don't reach it. Only Postgres (`127.0.0.1:5434`, user and password `maimoni`) is published, for the tasks run on the host. The apps are reached through a Traefik container on port `80` of `127.0.0.1`, by hostname:
  - `http://app.maimoni.localhost`: the frontend.
  - `http://api.maimoni.localhost`: the backend. The Android emulator reaches it on `http://10.0.2.2` (`--dart-define=SERVER_URL=http://10.0.2.2`), since it can't resolve `*.localhost`.
  - `http://studio.maimoni.localhost`: [Drizzle Gateway](https://gateway.drizzle.team), master password `maimoni`, which starts with a connection to the dev database.
  - `http://mail.maimoni.localhost`: every email the backend sends, caught by [MailDotNull](https://github.com/maildotnull/maildotnull), which answers Resend's API. The backend points `RESEND_BASE_URL` at it with a fake key, so the dev stack never sends real email even with `RESEND_API_KEY` in `apps/backend/.env`. A restart empties the inbox.

  When another program holds port 80, set `TRAEFIK_PORT` and add it to the URLs.
- **`compose.yaml`** is production. It uses the `runtime` images and runs migrations in a one-shot service before starting the backend. Nothing is published on the host: expose it through a reverse proxy pointed at the frontend's port `3000` on the stack's network (the frontend proxies `/api/**` to the backend), and at the backend's port `3001` for the mobile app. Every setting comes from the environment with a default (listed at the top of `compose.yaml`), so all of them can be replaced from Coolify's UI; `POSTGRES_PASSWORD`, `BETTER_AUTH_SECRET`, `BETTER_AUTH_URL` and `DRIZZLE_GATEWAY_MASTERPASS` are required. It has its own project name (`maimoni-prod`) and volumes, so it never touches the dev database.

Both stacks run Drizzle Gateway, which is Drizzle Studio in the browser. Database connections are added in its UI and kept in its volume: host `postgres`, port `5432`, and the Postgres user, password and database of that stack. In production it listens on port `4983` of the stack's network and has full access to any database connected to it, so only proxy it somewhere private.

```sh
mise run dev                       # build and run the dev stack in the foreground
mise run compose up -d --build     # build and run it in the background
mise run compose watch             # sync saved files into a stack running in the background
mise run logs:backend              # formatted backend logs
mise run logs:frontend             # formatted frontend logs
mise run compose down              # stop the dev stack

POSTGRES_PASSWORD=... docker compose up -d --build   # production (compose.yaml)
```

Both Dockerfiles install dependencies in a layer built only from the `package.json` files and `bun.lock`, so code changes don't reinstall them.

## Tasks

| Task | What it does | Runs first |
| --- | --- | --- |
| `install` | `bun install` for every workspace | |
| `dev` | dev stack in Docker, in the foreground and watch mode | |
| `envs` | write `apps/backend/.env` (Resend, Google and Apple secrets) from 1Password; the references at the top of the task point at the maintainer's vault | |
| `dev:backend` / `dev:frontend` | one side only | `db:migrate` / `install` |
| `db:up` / `db:down` | start (and wait for) / stop the dev Postgres container | |
| `db:migrate` | apply pending migrations to `DATABASE_URL` | `install`, `db:up` |
| `db:studio` | Drizzle Studio | `db:migrate` |
| `db:generate` | generate a Drizzle migration from `apps/backend/src/db/schema.ts` (no database needed) | `install` |
| `test` | shared + backend tests (backend runs on in-memory PGlite, no Docker needed) | `install` |
| `build` | production build of the frontend | `install` |
| `compose` | run arbitrary Docker Compose commands against `compose.dev.yaml` | |
| `logs:backend` / `logs:frontend` | follow one service's structured logs with `pino-pretty` | |

## Environment

| Variable | Used by | Default |
| --- | --- | --- |
| `DATABASE_URL` | backend, drizzle-kit | `postgres://maimoni:maimoni@localhost:5434/maimoni` |
| `PORT` | backend | `3001` |
| `NUXT_API_BASE` | frontend server (proxy target) | `http://localhost:3001` |
| `BETTER_AUTH_SECRET` | backend (signs sessions) | dev value in `mise.toml`; required in `compose.yaml` |
| `BETTER_AUTH_URL` | backend (public URL of the frontend) | `http://localhost:3000`; required in `compose.yaml` |
| `BETTER_AUTH_TRUSTED_ORIGINS` | backend (extra comma-separated origins for `/api/auth`) | none |
| `AUTH_TRUSTED_PROXIES` | backend (comma-separated addresses or CIDR ranges of the reverse proxy, so the auth rate limits count the address it saw instead of a client-sent `X-Forwarded-For`) | none |
| `AUTH_SIGNUP_ENABLED` | backend (`true` allows sign up with email, Google or Apple) | `false` |
| `FLAG_ENABLE_PURGE` | backend (`true` serves `DELETE /api/data`, which deletes all of a user's months and template items) | `false`; `true` in `mise.toml` and `compose.dev.yaml` |
| `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` | backend (Google sign in, off without both) | none |
| `GOOGLE_IOS_CLIENT_ID` | backend (iOS OAuth client ID, for native Google sign in on iOS) | none |
| `APPLE_CLIENT_ID` / `APPLE_TEAM_ID` / `APPLE_KEY_ID` / `APPLE_PRIVATE_KEY` | backend (Apple sign in, off without all four: the Services ID, the team ID, the Sign in with Apple key's ID and its `.p8` contents, where line breaks may be written as `\n`). The backend signs the client secret itself when it starts; it lasts 180 days | none |
| `APPLE_APP_BUNDLE_IDENTIFIER` | backend (iOS bundle ID, for native Apple sign in; with `APPLE_TEAM_ID`, the mobile app can use passkeys on iOS) | none |
| `PASSKEY_RP_ID` | backend (passkey relying party) | hostname of `BETTER_AUTH_URL` |
| `ANDROID_APP_PACKAGE` / `ANDROID_APP_CERT_SHA256` | backend (Android application ID and comma-separated SHA-256 fingerprints of its signing certificates; with both, the mobile app can use passkeys) | none |
| `RESEND_API_KEY` | backend ([Resend](https://resend.com) key for password reset emails; none are sent without it) | none |
| `RESEND_FROM` | backend (sender of those emails, on a domain verified in Resend) | `maimoni <onboarding@resend.dev>`, which only reaches the Resend account's own address |
| `POSTGRES_PASSWORD` | `compose.yaml` (production) | required, no default |
| `DRIZZLE_GATEWAY_MASTERPASS` | `compose.yaml` (password asked by Drizzle Gateway's UI) | required, no default |
| `POSTGRES_PORT` | Postgres port published by `compose.dev.yaml` | `5434` |
| `TRAEFIK_PORT` | port of the `*.maimoni.localhost` hostnames in `compose.dev.yaml` | `80` |

See [`docs/decisions.md`](docs/decisions.md) for how the spreadsheet maps to the app and why, and [`docs/api.md`](docs/api.md) for the API.
