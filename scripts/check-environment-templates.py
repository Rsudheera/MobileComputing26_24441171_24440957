"""Read-only repository configuration check; no cloud credentials required."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
EXPECTED = {
    "development": "https://gbyvposqacszorbagsuy.supabase.co",
    "staging": "",
    "production": "",
}
KEYS = {"APP_ENV", "SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY"}

def read_template(path):
    values = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, sep, value = line.partition("=")
        if not sep or key in values:
            raise ValueError(f"Invalid or duplicate setting in {path.name}")
        values[key] = value
    return values

def main():
    for env, url in EXPECTED.items():
        values = read_template(ROOT / f".env.{env}.example")
        if set(values) != KEYS:
            raise ValueError(f"Unexpected settings in {env} template")
        if values != {"APP_ENV": env, "SUPABASE_URL": url, "SUPABASE_PUBLISHABLE_KEY": ""}:
            raise ValueError(f"Invalid or non-placeholder value in {env} template")
    baseline = ROOT / "supabase/migrations/20261130172047_enable_pg_graphql.sql"
    if not baseline.is_file():
        raise ValueError("Missing applied GraphQL baseline migration")
    for path in (ROOT / "supabase/migrations").glob("*.sql"):
        if not re.fullmatch(r"[0-9]{14}_[a-zA-Z0-9_]+\.sql", path.name):
            raise ValueError(f"Invalid migration filename: {path.name}")
    versions = [p.name.split("_", 1)[0] for p in (ROOT / "supabase/migrations").glob("*.sql")]
    if len(versions) != len(set(versions)):
        raise ValueError("Duplicate migration version")
    print("Environment template and migration filename checks passed.")

if __name__ == "__main__":
    main()
