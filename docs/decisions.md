# Decisions

Choices made while turning `Financeiro.xlsx` into an app. They were made without anyone to ask, so each one says why.

## How the spreadsheet maps to the app

| Spreadsheet | App |
| --- | --- |
| `Template` sheet | **Template** page (`template_items`) |
| Each month sheet (`Março`, `Abril`…) | A **month** (`months`) with its own copy of the items (`month_items`) |
| BRL table (Nome / BRL / Pago) | BRL expense items |
| EUR table (Nome / Valor / Pago) | EUR expense items |
| `Entrada` in Resultado BRL | BRL **income** item (`kind: income`) — a list, so salary + extras can be separate lines |
| `Saída` / `Líquido` | Computed: sum of expenses / income − expenses |
| `Entrada` in Resultado EUR (`Líquido BRL × (1 − Taxa Wise) ÷ Preço Euro`) | The BRL net, converted at the rate with no fee |
| `Preço Euro` (GOOGLEFINANCE) | **Live rate** from the backend; can be **locked** per month (`lockedRates`) |
| `Taxa Wise` | Not counted. The app doesn't record transfers or what they cost |
| Allowance (`Líquido EUR ÷ (EOMONTH(TODAY()) − TODAY() + 1)`) + BRL equivalent | **Daily allowance** hero on the month page |
| Values typed as formulas (`=11.99+2.99`) | Amount inputs accept arithmetic; the expression is stored alongside the value. Numbers can be typed pt-BR style: `1.250,99`, `1250,99` and `2.500` (a dot followed by exactly three digits is a thousands separator, since money never has three decimals), plus `1250.99`. `R$`/`€` are ignored. |

All the arithmetic lives in one place, `packages/shared/src/summary.ts`, used by both the backend and the frontend, so optimistic edits show the same numbers the server would. Its tests reproduce the October sheet to the cent.

## Template vs. month

- **Creating a month copies the template.** Changing the template later never rewrites existing months. That's the same as copying a sheet.
- **Fixed vs. variable.** Template items have a `variable` flag ("muda todo mês"). Variable items are copied with their estimate (or empty) and marked `needsReview` in the new month, so the UI shows what still needs a real value. Typing an amount, or explicitly confirming it, clears the flag. Empty amounts (`null`) are "preencher" and count as 0.
- **Copy from the previous month** is offered as an alternative source. It copies amounts and resets `paid`; items linked to variable template items are flagged again.
- **"Salvar no template"** on a month item writes its name/value into the template, updating the linked item or creating a new linked one. This replaces editing the Template sheet after noticing a value changed for good.

## Currency and rate

- **A fixed list of currencies** (Postgres enum, made from `currencies` in `packages/shared/src/schemas.ts`): the 30 that Frankfurter publishes the ECB's reference rates for, so each one has a rate against any other. A user picks which of them they use. Adding one to the list takes a migration.
  - Amounts are stored with two decimals in every currency, including those normally written without any, such as the yen.
- **A month is worked out in one currency, its main one.** It is the user's main currency when the month is created, stored on the month, so changing the main currency later leaves the months that exist as they were. The months that existed before this are in EUR.
- **Rates are quoted against the month's main currency:** how many units of each other currency one unit of it is worth. With EUR as the main one that is reais per euro, as `Preço Euro` was.
- **Live rate sources, in order:** Frankfurter (the ECB's reference rate, published once per working day), then open.er-api (updated once a day). No API keys needed, and nothing is asked of Wise. The rate is a daily reference, so it differs a little from what a transfer gets at the moment it is made. The providers are asked once a day for each base currency in use: the first request of a day (UTC) fetches the rates and stores them in `exchange_rates`, one row per quoted currency, and every other request that day reads those rows. If every provider fails, the last stored rates are served with `stale: true`, and the UI shows a badge.
- **Lock per month, per currency.** While a currency's rate is unlocked in a month it follows the live rate, as the spreadsheet did. Locking freezes it, so past months stop moving. The locked rates are a map on the month (`locked_rates`). Imported months are left unlocked because the workbook only had the GOOGLEFINANCE fallback value, which was the same in every sheet.
- **The conversion is a projection, with no fee.** What is left in each other currency is converted into the main one at the rate, in full. Transfers that were actually made, and what they cost, aren't recorded.
- **A net below zero is converted too.** A currency with more expenses than income has to be covered from the main one, so its deficit comes out of the month's net. Before the main currency existed, a negative BRL net was left out of the EUR result.

## Allowance

- **Current month:** the month's net, in its main currency, ÷ remaining days including today, like the sheet.
- **Future months:** divided by every day of the month.
- **Past months:** no allowance; the page shows "mês encerrado" with the final net instead. The sheet's `TODAY()` made old sheets show meaningless numbers.
- **Equivalents in the other currencies:** allowance × rate, with no fee, matching the sheet's BRL equivalent.

### Daily spending ("Hoje")

- **Kept apart from the month's obligations.** Day-to-day spends live in their own table (`daily_spends`). They never appear in the month's lists or in its totals. They only feed the allowance.
- **Any of the user's currencies.** A spend keeps its own currency and amount. One in a currency other than the month's main one costs the allowance what it would have become at the rate: amount ÷ rate, using the month's rate for that currency (locked or live). It isn't stored converted, so it follows the rate until that rate is locked. Without a rate, such spends count as zero until one is available.
- **An open day instead of the calendar day.** Each month has an `activeDay`: the day spends are recorded on. Until a day is first closed it's simply today (the 1st for a future month), so the numbers match the sheet's formula.
- **The formula:** day budget = (net − spends on days before the open day) ÷ days from the open day to the end of the month. What's left today = day budget − spends on the open day. A spend only reduces today; it doesn't change the budget until the day is closed.
- **"Fechar o dia"** moves the open day forward, and the same formula spreads the leftover (or the overspend) over the remaining days. Nothing extra is stored, so editing or deleting an old spend re-spreads automatically.
  - **Where it moves:** to today when earlier days were left open, or to tomorrow when today is the open day (closing at night). Past the last day, the month shows as fully closed.
  - **Undo:** the toast after closing offers "Desfazer", which restores the previous open day.
- **Days that aren't closed** keep their budget even after the calendar moves on, and new spends still go to that open day. A banner asks you to close it.

### Closed days calendar ("Dias fechados")

- **A calendar instead of a list.** Each day shows its result (budget − spent) in green or red, with a bar that fills from the left with what was left over (full when nothing was spent) or from the right with what went over (full at a whole day's budget over). Clicking a day shows its numbers and its spends, which can still be edited.
- **Past budgets are rebuilt, not stored.** `dayResults()` replays the month as if each day had been closed in order: a closed day's budget is (EUR net − spends on earlier days) ÷ days from it to the end of the month. The open day uses the same figures as Hoje, and upcoming days show what they'd get if the open day closed now. They use today's rate and fee, so they move with the month's numbers until its rate is locked.
- **The month total compares against the original plan.** "Sobrou/passou" is (closed days × net ÷ days in month) − what was spent on them. Adding up the daily results would double count, because what's left on one day rolls into the next days' budgets.
- **Weeks start on Monday**, as in Spain.
- **Months without daily spends** (before tracking existed) show an empty state instead of a calendar of meaningless all-green days.
- **The client decides what "today" is** and sends the day with each spend, so midnight follows your browser's timezone, not the server's (UTC in Docker).

## Initial data

- **The spreadsheet was imported once,** with a one-off script that has since been removed; the starting data now lives in a database dump instead.
- **Months were dated 2026**, since the workbook had no year. There was no `Maio` sheet, so May is absent.
- **Variable flags were inferred:** a template item became variable when its template value was empty or differed between month sheets (Nubank, BTG, Plano de Saúde in BRL, Mãe, Energia, Internet, Entrada).

## Stack & structure

- **Layout:** Bun workspaces with `apps/frontend`, `apps/backend` and `packages/shared` (Zod 4 schemas, API types, calculations). The shared package is consumed as TypeScript source; no build step.
- **Backend:** Hono on `Bun.serve`, Drizzle ORM with the `bun-sql` driver (Bun's native Postgres client, no `pg`/`postgres.js`), validation with `@hono/zod-validator`.
- **Emails:** React Email components in `apps/backend/src/emails`, rendered to HTML and plain text together and sent through Resend's SDK. `MailLayout` (`layout.tsx`) is every email's frame in the web app's dark theme: the wordmark, a card with the heading, the paragraphs and an optional action button, and small print under it. A new email is a function in `emails/index.tsx` that wraps its content in `MailLayout`.
- **Money and rate columns:**
  - Money is `numeric(14,2)`, rates `numeric(12,6)`, fees `numeric(6,5)`, all read as JS numbers through Drizzle's numeric `mode: 'number'`.
  - Values are rounded to cents at the edges. Personal-budget sums are well within double precision.
- **Frontend:** Nuxt 4 as a client-rendered SPA (`ssr: false`; Vite's dev SSR failed to load zod from the shared package under Bun), Nuxt UI 4, with your `main.css` and `app.config.ts` verbatim. The browser only talks to Nuxt; a Nitro catch-all (`server/api/[...path].ts`) proxies `/api/**` to `NUXT_API_BASE`, so there's no CORS and the backend doesn't need to be public.
- **Auth:** Better Auth in the backend (`apps/backend/src/auth.ts`), mounted at `/api/auth`. Pages still send `noindex`.
  - Sign in with email and password, Google, Apple or a passkey. Google and Apple are enabled only when their credentials are set.
  - Sign up is disabled everywhere unless `AUTH_SIGNUP_ENABLED` is `true`, which opens it for email, Google and Apple with no allowlist. With it off, an admin creates users on the web's **Usuários** page. It either sets the password there (for test accounts, such as App Review's) or creates the user without one and emails the reset link to choose it. `email_verified` is checked by default, so Google and Apple sign in link to the user with the same email.
  - User management is Better Auth's `admin` plugin, at `/api/auth/admin/*`. Only the `admin` role has permissions, and only to list, create, ban, delete and change the role of users: no passwords, impersonation or session handling. The page shows each user's role and lets an admin give or take the `admin` role of anyone but themselves. To reset a password, the page sends the user the same emailed link as `POST /api/password-reset`. Everyone else gets the `user` role, with none. Banning ends every session of the user and blocks sign in until unbanned.
  - The first admin is set by hand. For a user who already exists:

    ```sql
    UPDATE "user" SET role = 'admin' WHERE email = 'me@example.com';
    ```

    Users can also still be inserted by hand, with the email in lowercase, since Better Auth looks it up that way. Add `role` to make the new user an admin:

    ```sql
    INSERT INTO "user" (name, email, email_verified, role) VALUES ('Name', 'me@example.com', true, 'admin');
    ```

  - Password reset: `POST /api/password-reset` always answers 204, so it can't be used to find out which emails have an account. It wraps Better Auth's `request-password-reset`, which answers 200 with a body. A user with no way to sign in yet (no password, Google or Apple account: one an admin created without a password) gets a welcome email with the same link instead, which opens the page as `/reset-password?welcome=1` to greet them too. Resetting a password through the link sets `email_verified`, since opening it proves the email is theirs. The email is sent through Resend's SDK (`apps/backend/src/services/mail.ts`) after the response: the endpoint answers before Better Auth looks the email up, so the response takes the same time either way. Resetting a password signs out every session of that user.
  - The web app uses the session cookie through the Nuxt proxy. The mobile app sends `Authorization: Bearer <token>` (Better Auth's `bearer` plugin; the token comes in the `set-auth-token` header of the sign in response).
  - Each sign in is an independent session:
    - Signing out on the web doesn't sign out the mobile app, and the other way around.
    - A password reset ends all of them.
    - `GET /api/sessions` lists them and `DELETE /api/sessions/:id` ends one from any other. They stand in for Better Auth's `list-sessions` and `revoke-session`, which only answer a session less than a day old and send every session's token to the client.
  - The mobile app's session:
    - The token is kept in the platform's secure storage.
    - On start the app checks it with `GET /api/auth/get-session`, which answers `null` for a token the server no longer accepts.
    - A 401 from a data route ends the session and shows the login screen. The account's copy on the device stays, with the edits it hasn't sent.
    - Signing out in the settings deletes that copy, after offering to send those edits. Signing out in the middle of the first-run setup doesn't ask: a copy with edits left stays for the next sign in.
    - Signing out ends the session on the device at once and keeps the token in secure storage until the server confirms it ended the session. A sign out made offline is sent again when the app next starts.
  - The mobile app signs in to Google and Apple with the platform SDKs and posts the provider's ID token to `/api/auth/sign-in/social`.
    - `GOOGLE_IOS_CLIENT_ID` adds the iOS OAuth client as an accepted audience of Google ID tokens, next to the web client.
    - `APPLE_APP_BUNDLE_IDENTIFIER` is the audience of Apple identity tokens from the app.
  - The mobile app signs in with passkeys through the system's passkey sheet:
    - Android assertions carry `android:apk-key-hash:<hash>` as their origin, so the passkey plugin's `origin` lists one per fingerprint in `ANDROID_APP_CERT_SHA256`, next to the web origin.
    - The challenge travels in a cookie. The verify request is the only one where the app sends a cookie, together with an `Origin` header, since Better Auth refuses a cookie without one.
    - The backend builds the association files (`assetlinks.json`, `apple-app-site-association`) and the frontend serves them at `/.well-known/*`.
  - Data is per user. Every user-owned table has its own `user_id`, so row-level security can check it without joins. Month items and spends reference their month through `(month_id, user_id)`, so their owner can't differ from the month's. Cached exchange rates stay shared.
  - The `0005_auth` migration assigns data that already exists to a placeholder owner (`owner@maimoni.invalid`). To keep that data, update the placeholder instead of inserting a new user:

    ```sql
    UPDATE "user" SET name = 'Name', email = 'me@example.com', email_verified = true
    WHERE id = '00000000-0000-4000-8000-000000000001';
    ```
- **UI language:** pt-BR, keeping the sheet's vocabulary (Entrada, Saída, Líquido, Pago). Money is formatted with `Intl.NumberFormat('pt-BR')`.
- **TypeScript is pinned to `^5.9`.** npm `latest` is TS 7 (the native port), which Vue tooling may not support yet. Bun runs TS directly anyway.
- **Migrations:**
  - Generated with `drizzle-kit generate` (`drizzle/0000_init.sql`).
  - The triggers that raise record versions aren't in the Drizzle schema, which can't describe them. They are in `0017_bump_record_versions`, made with `drizzle-kit generate --custom`. A new table with a `version` needs its own.
  - In Docker, the backend applies them on start (`MIGRATE_ON_START=true` in compose).
  - Locally, run `mise run db:migrate` yourself; dev never migrates implicitly.
- **Docker:** both images build from the repo root (they need the workspace lockfile and `packages/shared`). Postgres 18 data lives in the `postgres` named volume.

## Mobile app with an account, offline

- **The app works on a copy.** Signed in, it reads and writes a SQLite copy of the account's data (`AccountRepository`, `apps/mobile/lib/data/account_repository.dart`). Screens read without waiting for the server, except the first time after signing in and when the device has no exchange rates for a month's main currency yet.
- **Electric was left out.** It only syncs from Postgres to the client, has no Dart client, and needs a service of its own. The hard part, sending edits made offline, would still be ours.
- **What works offline:** creating, editing and deleting items, spends and template items, and editing a month (open day, note, locked rates).
- **What needs a connection:** creating and deleting months, saving an item to the template, reordering the template, currencies and clearing the data. They touch several records at once, or could end in two months for the same date. The app sends the pending edits first, so the server acts on what is on screen.
- **Edits go out one record at a time.** The outbox has one row per edited record: what the server last answered, and what was last sent. The new values are in the record itself, so any number of edits waiting to be sent goes out as one request: a POST for a new record, or a PATCH with the fields that changed and the version they changed from.
- **Conflicts are settled by field.** On a 409 the app merges its fields into `current`:
  - A field only one side changed takes that side's value, and the PATCH goes out again.
  - A field both changed keeps the server's value. The app lists it under ***Alterações para revisar***, with ***Usar o meu***.
  - A record deleted here and changed elsewhere comes back and goes to the same list. So does an edit the server refuses for good.
- **A lost answer isn't a conflict.** What is sent is stored first and sent again unchanged until its outcome is known. A repeated POST answers the first record, and a repeated PATCH gets a 409 whose `current` already has the values.
- **Pulling replaces everything.** `GET /api/sync/snapshot` answers the whole account, which is small, so there are no cursors or records of deletions. It is only applied while the outbox is empty.
- **When it syncs:** on start, on return to the app, on pull to refresh, and after an action that needs a connection. An edit is sent as soon as it is made, without pulling, and tried again every 30 seconds while it can't be sent.
- **The server is deployed first.** An older server would ignore ids and versions without an error. The app sends nothing before a snapshot, which an older server answers with 404.
- **One account at a time.** The copy is tied to the user id. Signing in with another account asks before deleting edits left unsent.
- **Never in the system backup.** The copy is in `files/account`, apart from the local mode's folders.

## Mobile app without an account

- **Two modes, never both.** The mobile app is used either with an account or with the data only on the device. There is no sync between them. The web always needs an account.
- **One interface for both.** Screens and stores call `repository` (`lib/data/repository.dart`), which is `AccountRepository` when signed in and `LocalRepository` otherwise. `AccountRepository` keeps its copy through a `LocalRepository` of its own. `LocalRepository` follows the server's rules for months, items, spends, template and currencies, and fails with the same `ApiException`.
- **Rates come straight from the providers.** Without an account the app asks Frankfurter, then Open ER API, keeps the last answer per base currency, and serves it as stale when neither answers.
- **One file format.** `packages/shared/src/export.ts` is what `GET /api/data/export` answers and what the app exports and imports. `export.fixture.json` holds both sides to it: the shared test checks it against the schema, and the app's test imports and re-exports it unchanged.
- **Moving between modes:**
  - Device to device: export a file, then import it on the welcome screen or in the settings. Importing replaces everything on the device.
  - Device to account: signing in deletes the device's data, after offering an export. Nothing is uploaded or merged.
  - Account to device: signing out offers to bring a copy of the account's data, read from `GET /api/data/export`.
- **System backup, only for the database.** The database sits in `files/local` while its backup is on and in `files/local-nobackup` otherwise. Android's backup rules include only `local/`. On iOS the other folder is marked excluded from backup. The local setup asks whether to turn it on, and the settings have a switch. A database restored from a backup opens in the local mode.

## Testing

- **Shared:** calculation and expression tests, including the October sheet as a fixture.
- **Backend:** API tests run the real Hono app against **PGlite** (in-memory Postgres in the test process) with the real migrations, so they need no Docker and never touch a real database.
- **Mobile:** `test/flutter_test_config.dart` makes the signed in app read and write through the fake server of each test. `test/account_repository_test.dart` covers the copy on the device, against a fake server that follows the version rules.
