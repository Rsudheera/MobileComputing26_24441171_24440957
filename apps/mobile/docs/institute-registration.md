# Mobile institute registration (development)

Backend: ashensilva96/tuition-class-management-system, develop branch, docs/institute-registration.md and migration 20261204171407_ins_02_registration.sql.

Run flutter pub get, dart format lib/features/institute lib/features/home/presentation/screens/home_screen.dart, flutter analyze, flutter test, flutter run.

Use the backend development project URL and matching publishable key in your local .env. The existing example may point to a different project. Never use a service-role key. Confirm public signup and email verification settings with the backend owner.

Create an Auth account using the existing registration screen, verify email, sign in, then complete institute details. The home screen reads active institutes through RLS; registration calls register_institute with the verified email and a persisted UUID. No direct institute or membership inserts.

Use synthetic data only. Approved terms/version, onboarding rate limits, real HTTP JWT tests and email redirect verification remain release blockers. The terms checkbox is a development placeholder, not informed consent. Registration requires connectivity. If the outcome is uncertain, retry with identical details; changed details require support verification. Operational dashboard and explicit tenant permission gates remain future work.

This change has not been compiled or tested against hosted Supabase.
