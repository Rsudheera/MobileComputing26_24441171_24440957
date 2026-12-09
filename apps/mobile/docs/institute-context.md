# MOB-03 Institute context and role management

Based on deployed AUTH-04 and AUTH-05 migrations and INS-02 registration.
Read only explicit permitted columns using Supabase Data API and current JWT.
No direct writes or private RPC calls. Provider state is memory-only and cleared on account change.
Owner has nine recognized permissions; staff only explicit operational grants.
Class and schedule mutations are owner-only. UI checks are not authorization.

Test: flutter pub get; dart format lib/features/institute lib/features/home test/institute_provider_test.dart lib/app.dart; flutter analyze; flutter test; flutter run.
Use synthetic accounts: new account (explicit registration), one institute (automatic selection), multiple institutes (switch), staff with/without grants, revoked membership, suspended institute, network error, logout/account switch.
Staff invitation discovery is unavailable; zero visible memberships cannot distinguish invited, suspended, deactivated or new users. No automatic registration on empty results. Refresh on resume and manually; server checks remain authoritative between refreshes. No persistent selection or offline access. Staff fixtures require backend teammate. No hosted testing or compilation performed by assistant.
