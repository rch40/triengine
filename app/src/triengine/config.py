"""Settings read from Lambda environment variables (set by Terraform)."""

import os
from dataclasses import dataclass
from functools import lru_cache


@dataclass(frozen=True)
class Settings:
    queue_url: str
    webhook_secret_id: str
    oauth_secret_id: str
    raw_bucket: str
    table_name: str
    secret_cache_seconds: int


@lru_cache
def get_settings() -> Settings:
    env = os.environ
    return Settings(
        queue_url=env.get("QUEUE_URL", ""),
        webhook_secret_id=env.get("WEBHOOK_SECRET_ID", ""),
        oauth_secret_id=env.get("OAUTH_SECRET_ID", ""),
        raw_bucket=env.get("RAW_BUCKET", ""),
        table_name=env.get("TABLE_NAME", ""),
        secret_cache_seconds=int(env.get("SECRET_CACHE_SECONDS", "300")),
    )
