"""Idempotent DB migration + seed. Run as a Kubernetes Job."""
import json
import os
from pathlib import Path

import psycopg
from psycopg.types.json import Jsonb

DDL = """
CREATE TABLE IF NOT EXISTS portfolio_sections (
    section_key TEXT PRIMARY KEY,
    payload     JSONB NOT NULL,
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
"""


def main() -> None:
    url = os.environ["DATABASE_URL"]
    seed = json.loads((Path(__file__).parent / "seed.json").read_text())
    with psycopg.connect(url) as conn:
        conn.execute(DDL)
        for key, payload in seed.items():
            conn.execute(
                """INSERT INTO portfolio_sections (section_key, payload)
                   VALUES (%s, %s)
                   ON CONFLICT (section_key)
                   DO UPDATE SET payload = EXCLUDED.payload, updated_at = now()""",
                (key, Jsonb(payload)),
            )
    print(f"seeded {len(seed)} sections: {', '.join(seed)}")


if __name__ == "__main__":
    main()
