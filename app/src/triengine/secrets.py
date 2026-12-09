"""Secrets Manager access with a small in-memory cache.

Lambda reuses the execution environment between invocations ("warm starts"),
so module-level state survives. Caching the secret for a few minutes saves a
Secrets Manager call (and its cost and latency) on most requests.
"""

import json
import time
from typing import Any

import boto3

_cache: dict[str, tuple[float, dict[str, Any]]] = {}


def _client():
    return boto3.client("secretsmanager")


def get_json(secret_id: str, max_age: int = 300) -> dict[str, Any]:
    now = time.monotonic()
    hit = _cache.get(secret_id)
    if hit and now - hit[0] < max_age:
        return hit[1]
    raw = _client().get_secret_value(SecretId=secret_id)["SecretString"]
    value = json.loads(raw)
    _cache[secret_id] = (now, value)
    return value


def put_json(secret_id: str, value: dict[str, Any]) -> None:
    _client().put_secret_value(SecretId=secret_id, SecretString=json.dumps(value))
    _cache[secret_id] = (time.monotonic(), value)


def clear_cache() -> None:
    _cache.clear()
