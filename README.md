# DayungApp

DayungApp is a Flutter client backed by Supabase. Privileged SuperAdmin actions now run through a Supabase Edge Function instead of Render.

## Workspace Structure

- `lib/`: Flutter mobile and desktop client code
- `backend/`: legacy Express backend kept only as a reference for SMS-related work
- `assets/`: Images, fonts, and animations
- `docs/`: Security and operational policy documents
- `supabase/functions/`: Supabase Edge Functions for privileged server-side actions

## Setup

### Flutter client

Provide Flutter client config either through a local `.env` file or through `--dart-define` values for:

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `OPENROUTESERVICE_API_KEY`

If `.env` exists locally, the app will use it automatically.

`--dart-define` values override `.env` values when both are present.

If neither is configured yet, the app now opens a setup screen instead of crashing on startup.

Example:

```bash
flutter run \
	--dart-define=SUPABASE_URL=https://your-project.supabase.co \
	--dart-define=SUPABASE_ANON_KEY=your_supabase_anon_key \
	--dart-define=OPENROUTESERVICE_API_KEY=your_openrouteservice_api_key
```

For iOS, create `ios/Flutter/Secrets.xcconfig` from `ios/Flutter/Secrets.xcconfig.example` and set:

- `GOOGLE_MAPS_API_KEY`

Then run the Flutter app normally.

### Supabase Edge Function

Deploy the bundled Supabase function for privileged SuperAdmin actions:

```bash
supabase login
supabase link
supabase functions deploy superadmin-admin
```

More detail is in `docs/supabase-edge-functions.md`.

### Semaphore SMS announcements
SMS announcements are sent by the authenticated Express backend. Semaphore credentials
must stay on that server; never add them to the Flutter `.env` or app build flags.

1. Create a Semaphore account and get an API key. Configure and verify a sender name
   in Semaphore if you want to specify one.
2. Link the Supabase project and apply the SMS history table migration:

   ```bash
   supabase link
   supabase db push
   ```

3. In `backend/`, install dependencies with `npm install` and create `.env` from
   `.env.example`. Set:

- `SUPABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY`
- `SEMAPHORE_API_KEY`
- `SEMAPHORE_SENDER_NAME` (optional; use an approved Semaphore sender name)
- `CORS_ALLOWED_ORIGINS` (comma-separated production app origins; localhost is allowed for development)
- `PORT`

4. Start the backend with `npm start` and confirm `GET /health` returns `{ "ok": true }`.
   Deploy this backend to a public HTTPS host for real devices; `localhost` only works
   from the development machine itself.
5. Run/build Flutter with the backend origin (no trailing slash):

   ```bash
   flutter run --dart-define=SUPERADMIN_BACKEND_URL=https://your-api.example.com
   ```

   Use the same `--dart-define` when building the release app.
   When this URL is configured, both sending and save-only announcements use the backend,
   which writes their history to the Supabase project configured on that server.
6. Sign in as a Super Admin and enable SMS broadcast in System Settings. This server-side
   switch defaults to off, is stored in the global Supabase `system_settings` row, and is
   also enforced for President announcements. Apply the system settings SQL in
   `docs/supabase-system-settings.sql` if that table is not already present.
7. Sign in as the President assigned to a unit, open **Announcement for SMS**, choose
   the unit if prompted, and send a short test message to opted-in numbers first.
   Delivery goes to approved members and unit officers with saved mobile numbers.

The backend validates the Supabase session and President/unit assignment before sending.
Semaphore processes recipients in batches of up to 1,000 numbers. SMS charges and
sender-name restrictions are subject to your Semaphore account.

## Security Notes

- Do not hardcode real secrets in tracked Dart source files.
- Do not commit `ios/Flutter/Secrets.xcconfig`.
- The Edge Function `superadmin-admin` is intended to be authenticated and superadmin-scoped.
- The backend route `/send-announcement-sms` is authenticated, President-scoped, and gated by the SMS system setting.
- Sensitive document buckets should use private access policies and signed URLs at the infrastructure level.

## Audit and Quality Checks

Flutter:

```bash
flutter analyze
flutter test
```

Backend:

```bash
cd backend
npm run lint
npm run audit:deps
```

## Security Documentation

See [docs/security-policies.md](docs/security-policies.md) for:

- password policy
- access policy
- logging policy
- backup strategy
- incident response plan
