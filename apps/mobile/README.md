# School Management System (tuition_mobile_app)

Flutter mobile app backed by [Supabase](https://supabase.com).

## Setup

1. Install dependencies:

   ```sh
   flutter pub get
   ```

2. Create your local env file from the template and fill in the values from
   **Supabase Dashboard → Project Settings → API Keys**:

   ```sh
   cp .env.example .env
   ```

   | Key                        | Value                                                 |
   | -------------------------- | ----------------------------------------------------- |
   | `SUPABASE_URL`             | Project URL, e.g. `https://xyz.supabase.co`           |
   | `SUPABASE_PUBLISHABLE_KEY` | Publishable key (`sb_publishable_...`) or legacy `anon` key |

   `.env` is git-ignored. Never put the secret / `service_role` key in the app.

3. Run:

   ```sh
   flutter run
   ```

### Email confirmation

By default, Supabase requires new users to confirm their email before they can
log in. The app handles this: after registering, it asks the user to check
their inbox and returns to the login screen.

To skip confirmation during development, turn off **Confirm email** under
**Authentication → Sign In / Providers → Email** in the Supabase dashboard.
New users are then signed in straight after registering.

## Project structure

```
lib/
├── main.dart                 # Loads .env, initialises Supabase, runs the app
├── app.dart                  # MaterialApp, theme, router, providers
├── core/                     # Shared, feature-agnostic code
│   ├── config/env.dart       # Typed access to .env values
│   ├── router/               # go_router setup and route paths (auth redirects)
│   ├── theme/                # App theme
│   ├── utils/                # Validators, helpers
│   └── widgets/              # Reusable widgets
└── features/                 # One folder per feature
    ├── auth/
    │   ├── data/             # AuthRepository (all Supabase auth calls)
    │   └── presentation/
    │       ├── providers/    # AuthProvider (ChangeNotifier)
    │       ├── screens/      # Login, Register
    │       └── widgets/      # Auth-only widgets
    └── home/
        └── presentation/screens/
```

New features go in `lib/features/<feature>/` following the same
`data/` + `presentation/` split.
